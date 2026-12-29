import AVFoundation
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import os
import ScreenCaptureKit
import WebRTC

/// Captures the main macOS display (video) and system audio using ScreenCaptureKit.
public final class MacScreenCapturer: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private static let logger = Logger(subsystem: "com.beamlink.macos", category: "ScreenCapture")
    private static let silenceThreshold: Int32 = 24
    private static let silenceHangoverPackets = 15

    private let videoQueue = DispatchQueue(label: "com.beamlink.screenshare.video")
    private let audioQueue = DispatchQueue(label: "com.beamlink.screenshare.audio")
    private var stream: SCStream?
    private var silentPacketStreak = 0
    private var capturedFrameCount = 0
    private let onVideoFrame: @Sendable (RTCVideoFrame) -> Void
    private let onAudioPcm: @Sendable (Data) -> Void
    private let onStopped: @Sendable (String?) -> Void

    public init(
        onVideoFrame: @escaping @Sendable (RTCVideoFrame) -> Void,
        onAudioPcm: @escaping @Sendable (Data) -> Void,
        onStopped: @escaping @Sendable (String?) -> Void
    ) {
        self.onVideoFrame = onVideoFrame
        self.onAudioPcm = onAudioPcm
        self.onStopped = onStopped
    }

    public func start(
        maxWidth: Int = 1920,
        fps: Int = 30,
        captureAudio: Bool = true,
        targetDisplayID: CGDirectDisplayID? = nil
    ) async throws {
        silentPacketStreak = 0
        capturedFrameCount = 0
        let display: SCDisplay?
        if let targetDisplayID {
            var matched: SCDisplay?
            for attempt in 1...12 {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                if let found = content.displays.first(where: { $0.displayID == targetDisplayID }) {
                    matched = found
                    break
                }
                Self.logger.info("Waiting for displayID=\(targetDisplayID, privacy: .public) in SCShareableContent (attempt \(attempt, privacy: .public)/12; saw \(content.displays.map(\.displayID), privacy: .public))")
                try? await Task.sleep(nanoseconds: 150_000_000)
            }
            guard let matched else {
                throw NSError(
                    domain: "MacScreenCapturer",
                    code: -2,
                    userInfo: [NSLocalizedDescriptionKey: "Target virtual display did not appear in ScreenCaptureKit."]
                )
            }
            display = matched
        } else {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            display = content.displays.first
        }
        guard let display else {
            throw NSError(
                domain: "MacScreenCapturer",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "No display available to capture."]
            )
        }

        Self.logger.info("Starting capture on display \(display.width, privacy: .public)x\(display.height, privacy: .public) fps=\(fps, privacy: .public) captureAudio=\(captureAudio, privacy: .public)")

        do {
            try await startStream(for: display, maxWidth: maxWidth, fps: fps, captureAudio: captureAudio)
        } catch {
            if captureAudio && CGPreflightScreenCaptureAccess() {
                Self.logger.warning("ScreenCaptureKit failed with audio enabled (\(error.localizedDescription, privacy: .public)); retrying video-only.")
                try await startStream(for: display, maxWidth: maxWidth, fps: fps, captureAudio: false)
            } else {
                Self.logger.error("ScreenCaptureKit start failed: \(error.localizedDescription, privacy: .public)")
                throw error
            }
        }
    }

    private func startStream(for display: SCDisplay, maxWidth: Int, fps: Int, captureAudio: Bool) async throws {
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let config = SCStreamConfiguration()

        let mode = CGDisplayCopyDisplayMode(display.displayID)
        let srcW = mode?.pixelWidth ?? (display.width * 2)
        let srcH = mode?.pixelHeight ?? (display.height * 2)
        let targetW = min(srcW, maxWidth)
        let targetH = max(2, Int((Double(srcH) * Double(targetW) / Double(srcW)).rounded()) & ~1)
        config.width = targetW & ~1
        config.height = targetH
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(max(1, fps)))
        config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        config.showsCursor = true
        config.queueDepth = 3
        if captureAudio {
            config.capturesAudio = true
            config.excludesCurrentProcessAudio = true
            config.sampleRate = 48_000
            config.channelCount = 1
        }

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: videoQueue)
        if captureAudio {
            try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: audioQueue)
        }
        try await stream.startCapture()
        self.stream = stream
        Self.logger.info("SCStream started (\(config.width, privacy: .public)x\(config.height, privacy: .public), audio=\(captureAudio, privacy: .public))")
    }

    public func stop() async {
        guard let active = stream else { return }
        stream = nil
        try? await active.stopCapture()
    }

    public func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard CMSampleBufferIsValid(sampleBuffer) else { return }
        autoreleasepool {
            switch type {
            case .screen:
                guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
                let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
                let timeStampNs = Int64(CMTimeGetSeconds(pts) * 1_000_000_000.0)
                let rtcBuffer = RTCCVPixelBuffer(pixelBuffer: pixelBuffer)
                let frame = RTCVideoFrame(buffer: rtcBuffer, rotation: ._0, timeStampNs: timeStampNs)
                capturedFrameCount += 1
                if capturedFrameCount == 1 || capturedFrameCount % 150 == 0 {
                    let w = CVPixelBufferGetWidth(pixelBuffer)
                    let h = CVPixelBufferGetHeight(pixelBuffer)
                    Self.logger.info("Captured frame #\(self.capturedFrameCount, privacy: .public) (\(w, privacy: .public)x\(h, privacy: .public))")
                }
                onVideoFrame(frame)
            case .audio:
                guard let (pcmData, maxAbs) = Self.extractInt16MonoPcm(from: sampleBuffer), !pcmData.isEmpty else { return }
                if maxAbs <= Self.silenceThreshold {
                    silentPacketStreak += 1
                    if silentPacketStreak > Self.silenceHangoverPackets {
                        return
                    }
                } else {
                    silentPacketStreak = 0
                }
                onAudioPcm(pcmData)
            default:
                break
            }
        }
    }

    public func stream(_ stream: SCStream, didStopWithError error: Error) {
        self.stream = nil
        Self.logger.error("SCStream stopped with error: \(error.localizedDescription, privacy: .public)")
        onStopped(error.localizedDescription)
    }

    /// Converts ScreenCaptureKit Float32 PCM audio buffers into compact Int16 mono PCM packets (48 kHz),
    /// returning the peak absolute amplitude for silence gating.
    private static func extractInt16MonoPcm(from sampleBuffer: CMSampleBuffer) -> (Data, Int32)? {
        guard let desc = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee else {
            return nil
        }
        guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { return nil }
        var totalLength = 0
        var dataPointer: UnsafeMutablePointer<Int8>?
        let status = CMBlockBufferGetDataPointer(
            blockBuffer,
            atOffset: 0,
            lengthAtOffsetOut: nil,
            totalLengthOut: &totalLength,
            dataPointerOut: &dataPointer
        )
        guard status == kCMBlockBufferNoErr, let ptr = dataPointer, totalLength > 0 else { return nil }

        let isFloat = (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0
        let channels = max(1, Int(asbd.mChannelsPerFrame))
        let isNonInterleaved = (asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0

        if isFloat {
            let floatCount = totalLength / MemoryLayout<Float>.size
            let sampleCount = floatCount / channels
            guard sampleCount > 0 else { return nil }
            let floats = UnsafeRawPointer(ptr).bindMemory(to: Float.self, capacity: floatCount)
            var out = Data(count: sampleCount * MemoryLayout<Int16>.size)
            var maxAbs: Int32 = 0
            out.withUnsafeMutableBytes { rawOut in
                let dst = rawOut.bindMemory(to: Int16.self)
                for i in 0..<sampleCount {
                    let s = isNonInterleaved ? floats[i] : floats[i * channels]
                    let clamped = max(-1.0, min(1.0, s))
                    let sample = Int16(clamped * Float(Int16.max))
                    let absVal = abs(Int32(sample))
                    if absVal > maxAbs { maxAbs = absVal }
                    dst[i] = sample
                }
            }
            return (out, maxAbs)
        }

        let data = Data(bytes: ptr, count: totalLength)
        var maxAbs: Int32 = 0
        data.withUnsafeBytes { raw in
            let samples = raw.bindMemory(to: Int16.self)
            for s in samples {
                let absVal = abs(Int32(s))
                if absVal > maxAbs { maxAbs = absVal }
            }
        }
        return (data, maxAbs)
    }
}
