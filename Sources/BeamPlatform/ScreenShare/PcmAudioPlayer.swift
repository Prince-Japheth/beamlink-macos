import AVFoundation
import Foundation

/// Plays incoming Int16 48kHz mono PCM device audio streamed over the WebRTC audio data channel.
public final class PcmAudioPlayer: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private let format: AVAudioFormat
    private var isRunning = false
    public var isMuted: Bool = false {
        didSet {
            playerNode.volume = isMuted ? 0.0 : 1.0
        }
    }

    public init(sampleRate: Double = 48_000, channels: AVAudioChannelCount = 1) {
        self.format = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: sampleRate,
            channels: channels,
            interleaved: true
        )!
        engine.attach(playerNode)
        engine.connect(playerNode, to: engine.mainMixerNode, format: format)
    }

    public func start() {
        guard !isRunning else { return }
        do {
            try engine.start()
            playerNode.volume = isMuted ? 0.0 : 1.0
            playerNode.play()
            isRunning = true
        } catch {
            isRunning = false
        }
    }

    public func enqueuePcm(_ data: Data) {
        guard isRunning, !isMuted, !data.isEmpty else { return }
        let frameCount = UInt32(data.count / MemoryLayout<Int16>.size)
        guard frameCount > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount),
              let dst = buffer.int16ChannelData?[0] else {
            return
        }
        buffer.frameLength = frameCount
        data.withUnsafeBytes { raw in
            guard let src = raw.bindMemory(to: Int16.self).baseAddress else { return }
            dst.update(from: src, count: Int(frameCount))
        }
        playerNode.scheduleBuffer(buffer, completionHandler: nil)
    }

    public func stop() {
        guard isRunning else { return }
        isRunning = false
        playerNode.stop()
        engine.stop()
    }
}

