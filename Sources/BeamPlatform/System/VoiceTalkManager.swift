import AVFoundation
import Foundation

/// Lightweight push-to-talk (walkie-talkie) recorder and instant auto-player for macOS.
/// Records compact mono AAC (.m4a, 16 kHz / 32 kbps) up to 30 seconds and cleans up temp files immediately.
@MainActor
public final class VoiceTalkManager: NSObject, ObservableObject {
    public static let maxDurationSeconds: TimeInterval = 30.0

    @Published public private(set) var isRecording = false
    @Published public private(set) var isPlaying = false
    @Published public private(set) var recordingElapsed: TimeInterval = 0

    private var recorder: AVAudioRecorder?
    private var recordingURL: URL?
    private var recordStartDate: Date?
    private var tickTimer: Timer?

    private var player: AVAudioPlayer?
    private var playingURL: URL?

    public var onAutoStop: ((URL) -> Void)?

    public override init() {
        super.init()
    }

    public func startRecording() -> Bool {
        if isRecording { return true }
        stopPlayback()

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("beamlink-ptt-\(UUID().uuidString.lowercased()).m4a")

        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 32_000,
            AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue
        ]

        do {
            let rec = try AVAudioRecorder(url: tempURL, settings: settings)
            rec.isMeteringEnabled = false
            guard rec.prepareToRecord(), rec.record(forDuration: Self.maxDurationSeconds) else {
                try? FileManager.default.removeItem(at: tempURL)
                return false
            }
            recorder = rec
            recordingURL = tempURL
            recordStartDate = Date()
            recordingElapsed = 0
            isRecording = true

            tickTimer?.invalidate()
            let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.isRecording, let start = self.recordStartDate else { return }
                    let elapsed = Date().timeIntervalSince(start)
                    self.recordingElapsed = min(elapsed, Self.maxDurationSeconds)
                    if elapsed >= Self.maxDurationSeconds {
                        if let url = self.stopRecording() {
                            self.onAutoStop?(url)
                        }
                    }
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            tickTimer = timer
            return true
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            return false
        }
    }

    /// Stops recording and returns the recorded `.m4a` URL if long enough (>= 0.25s).
    /// Returns `nil` and deletes the file if the press was too brief.
    public func stopRecording() -> URL? {
        tickTimer?.invalidate()
        tickTimer = nil

        guard isRecording, let rec = recorder else {
            return nil
        }

        let elapsed = recordStartDate.map { Date().timeIntervalSince($0) } ?? 0
        let url = recordingURL

        rec.stop()
        recorder = nil
        recordingURL = nil
        recordStartDate = nil
        isRecording = false
        recordingElapsed = 0

        guard let url else { return nil }
        let fileSize = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
        if elapsed < 0.25 || fileSize < 256 {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        return url
    }

    public func playIncoming(fileURL: URL) {
        stopPlayback()
        do {
            let avPlayer = try AVAudioPlayer(contentsOf: fileURL)
            avPlayer.delegate = self
            avPlayer.volume = 1.0
            avPlayer.prepareToPlay()
            if avPlayer.play() {
                player = avPlayer
                playingURL = fileURL
                isPlaying = true
            } else {
                try? FileManager.default.removeItem(at: fileURL)
            }
        } catch {
            try? FileManager.default.removeItem(at: fileURL)
        }
    }

    public func stopPlayback() {
        player?.stop()
        player = nil
        if let url = playingURL {
            try? FileManager.default.removeItem(at: url)
            playingURL = nil
        }
        isPlaying = false
    }
}

extension VoiceTalkManager: @preconcurrency AVAudioPlayerDelegate {
    public func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            self?.stopPlayback()
        }
    }

    public func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        Task { @MainActor [weak self] in
            self?.stopPlayback()
        }
    }
}

