import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import ScreenCaptureKit
import WebRTC

/// Captures the main macOS display (video) and system audio using ScreenCaptureKit.
public final class MacScreenCapturer: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let videoQueue = DispatchQueue(label: "com.beamlink.screenshare.video")
    private let audioQueue = DispatchQueue(label: "com.beamlink.screenshare.audio")
    private var stream: SCStream?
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

    public func start(maxWidth: Int = 1920, fps: Int = 60, captureAudio: Bool = true) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first else {
            throw NSError(
                domain: "MacScreenCapturer",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "No display available to capture."]
            )
        }

        let filter = SCContentFilter(display: display, excludingWindows: [])
        let config = SCStreamConfiguration()

        let srcW = display.width
        let srcH = display.height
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
                onVideoFrame(frame)
            case .audio:
                guard let pcmData = Self.extractInt16MonoPcm(from: sampleBuffer), !pcmData.isEmpty else { return }
                onAudioPcm(pcmData)
            default:
                break
            }
        }
    }

    public func stream(_ stream: SCStream, didStopWithError error: Error) {
        self.stream = nil
        onStopped(error.localizedDescription)
    }

    /// Converts ScreenCaptureKit Float32 PCM audio buffers into compact Int16 mono PCM packets (48 kHz).
    private static func extractInt16MonoPcm(from sampleBuffer: CMSampleBuffer) -> Data? {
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
            let sampleCount = isNonInterleaved ? (floatCount / channels) : (floatCount / channels)
            guard sampleCount > 0 else { return nil }
            let floats = UnsafeRawPointer(ptr).bindMemory(to: Float.self, capacity: floatCount)
            var out = Data(count: sampleCount * MemoryLayout<Int16>.size)
            out.withUnsafeMutableBytes { rawOut in
                let dst = rawOut.bindMemory(to: Int16.self)
                for i in 0..<sampleCount {
                    let s = isNonInterleaved ? floats[i] : floats[i * channels]
                    let clamped = max(-1.0, min(1.0, s))
                    dst[i] = Int16(clamped * Float(Int16.max))
                }
            }
            return out
        }
        return Data(bytes: ptr, count: totalLength)
    }
}

