import AVFoundation
import AudioToolbox
import CoreAudio
import Foundation
import os

/// Discovers, installs, and uninstalls the bundled `BeamLinkMic.driver` CoreAudio HAL virtual mic
/// (or falls back to BlackHole if the user already has it installed).
public final class VirtualMicRouter: @unchecked Sendable {
    public static let virtualMicUID = "com.beamlink.virtualmic.device"
    public static let installedDriverPath = "/Library/Audio/Plug-Ins/HAL/BeamLinkMic.driver"

    public static var isDriverFilePresent: Bool {
        FileManager.default.fileExists(atPath: installedDriverPath)
    }

    public static var isDriverInstalled: Bool {
        findVirtualMicDeviceID() != nil
    }

    public static func findVirtualMicDeviceID() -> AudioDeviceID? {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &propertyAddress,
            0,
            nil,
            &dataSize
        ) == noErr, dataSize > 0 else {
            return nil
        }

        let count = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var devices = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &propertyAddress,
            0,
            nil,
            &dataSize,
            &devices
        ) == noErr else {
            return nil
        }

        var fallbackBlackHole: AudioDeviceID?
        for dev in devices {
            if let uid = stringProperty(dev, selector: kAudioDevicePropertyDeviceUID), uid == virtualMicUID {
                return dev
            }
            if let name = stringProperty(dev, selector: kAudioObjectPropertyName) {
                if name.localizedCaseInsensitiveContains("BeamLink Phone Mic") {
                    return dev
                }
                if fallbackBlackHole == nil && name.localizedCaseInsensitiveContains("BlackHole") {
                    fallbackBlackHole = dev
                }
            }
        }
        return fallbackBlackHole
    }

    public static func virtualMicDeviceName() -> String? {
        guard let dev = findVirtualMicDeviceID() else { return nil }
        return stringProperty(dev, selector: kAudioObjectPropertyName) ?? "BeamLink Phone Mic"
    }

    public static func defaultInputDeviceID() -> AudioDeviceID? {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID: AudioDeviceID = 0
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &addr,
            0,
            nil,
            &size,
            &deviceID
        ) == noErr, deviceID != kAudioObjectUnknown else {
            return nil
        }
        return deviceID
    }

    public static func defaultInputDeviceName() -> String? {
        guard let dev = defaultInputDeviceID() else { return nil }
        return stringProperty(dev, selector: kAudioObjectPropertyName)
    }

    public static func isVirtualMicDefaultInput() -> Bool {
        guard let currentID = defaultInputDeviceID(),
              let targetID = findVirtualMicDeviceID() else {
            return false
        }
        return currentID == targetID
    }

    private static func stringProperty(_ deviceID: AudioDeviceID, selector: AudioObjectPropertySelector) -> String? {
        var addr = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var cfStr: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &cfStr) == noErr,
              let value = cfStr?.takeRetainedValue() else {
            return nil
        }
        return value as String
    }

    public static func installDriverFromBundle() async -> Result<String, Error> {
        guard let driverURL = Bundle.main.resourceURL?.appendingPathComponent("BeamLinkMic.driver"),
              FileManager.default.fileExists(atPath: driverURL.path) else {
            return .failure(NSError(
                domain: "VirtualMicRouter",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "Bundled BeamLinkMic.driver not found inside BeamLink.app."]
            ))
        }

        let escapedSrc = driverURL.path.replacingOccurrences(of: "'", with: "'\\''")
        let shellCmd = "rm -rf '\(installedDriverPath)' && mkdir -p /Library/Audio/Plug-Ins/HAL && cp -R '\(escapedSrc)' '\(installedDriverPath)' && chown -R root:wheel '\(installedDriverPath)' && (killall -9 coreaudiod 2>/dev/null || launchctl kickstart -kp system/com.apple.audio.coreaudiod)"
        let escapedForAppleScript = shellCmd
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let script = "do shell script \"\(escapedForAppleScript)\" with administrator privileges"

        let result: Result<Void, Error> = await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                proc.arguments = ["-e", script]
                let errPipe = Pipe()
                proc.standardError = errPipe
                do {
                    try proc.run()
                    proc.waitUntilExit()
                    if proc.terminationStatus == 0 {
                        cont.resume(returning: .success(()))
                    } else {
                        let msg = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "Installation cancelled or failed."
                        cont.resume(returning: .failure(NSError(
                            domain: "VirtualMicRouter",
                            code: Int(proc.terminationStatus),
                            userInfo: [NSLocalizedDescriptionKey: msg]
                        )))
                    }
                } catch {
                    cont.resume(returning: .failure(error))
                }
            }
        }

        switch result {
        case .failure(let err):
            return .failure(err)
        case .success:
            for _ in 0..<20 {
                try? await Task.sleep(nanoseconds: 250_000_000)
                if let name = virtualMicDeviceName() {
                    return .success("\(name) installed and ready!")
                }
            }
            return .failure(NSError(
                domain: "VirtualMicRouter",
                code: -2,
                userInfo: [NSLocalizedDescriptionKey: "Driver copied, but macOS audio hasn't listed BeamLink Phone Mic yet. Click Finish Setup or restart your Mac."]
            ))
        }
    }

    public static func uninstallDriver() async -> Result<String, Error> {
        let script = "do shell script \"rm -rf '\(installedDriverPath)' && (killall -9 coreaudiod 2>/dev/null || launchctl kickstart -kp system/com.apple.audio.coreaudiod)\" with administrator privileges"
        return await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                proc.arguments = ["-e", script]
                let errPipe = Pipe()
                proc.standardError = errPipe
                do {
                    try proc.run()
                    proc.waitUntilExit()
                    if proc.terminationStatus == 0 {
                        cont.resume(returning: .success("BeamLink Phone Mic removed."))
                    } else {
                        let msg = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "Uninstall cancelled or failed."
                        cont.resume(returning: .failure(NSError(
                            domain: "VirtualMicRouter",
                            code: Int(proc.terminationStatus),
                            userInfo: [NSLocalizedDescriptionKey: msg]
                        )))
                    }
                } catch {
                    cont.resume(returning: .failure(error))
                }
            }
        }
    }
}

/// Streams incoming Int16 48kHz mono PCM packets directly to a target CoreAudio device
/// (such as "BeamLink Phone Mic") so every Mac app can pick it as a real microphone.
public final class VirtualMicPcmOutput: @unchecked Sendable {
    private static let logger = Logger(subsystem: "com.beamlink.macos", category: "VirtualMicPcmOutput")
    private var engine = AVAudioEngine()
    private var playerNode = AVAudioPlayerNode()
    private let format: AVAudioFormat
    private let lock = NSLock()
    private var isRunning = false
    private var activeDeviceID: AudioDeviceID = 0
    private var packetCounter: Int = 0

    public var isMuted: Bool = false {
        didSet {
            lock.lock()
            playerNode.volume = isMuted ? 0.0 : 1.0
            lock.unlock()
        }
    }

    public init(sampleRate: Double = 48_000, channels: AVAudioChannelCount = 1) {
        // AVAudioMixerNode on macOS requires canonical Float32 non-interleaved PCM.
        self.format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: sampleRate,
            channels: channels,
            interleaved: false
        )!
    }

    @discardableResult
    public func start(deviceID: AudioDeviceID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if isRunning && activeDeviceID == deviceID { return true }
        stopLocked()

        let newEngine = AVAudioEngine()
        let newPlayer = AVAudioPlayerNode()
        guard let outputUnit = newEngine.outputNode.audioUnit else {
            Self.logger.error("VirtualMicPcmOutput: outputNode.audioUnit is nil")
            return false
        }
        var target = deviceID
        let status = AudioUnitSetProperty(
            outputUnit,
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &target,
            UInt32(MemoryLayout<AudioDeviceID>.size)
        )
        guard status == noErr else {
            Self.logger.error("VirtualMicPcmOutput: AudioUnitSetProperty CurrentDevice(\(deviceID)) failed with \(status)")
            return false
        }

        newEngine.attach(newPlayer)
        newEngine.connect(newPlayer, to: newEngine.mainMixerNode, format: format)
        newEngine.prepare()
        do {
            try newEngine.start()
            newPlayer.volume = isMuted ? 0.0 : 1.0
            newPlayer.play()
            self.engine = newEngine
            self.playerNode = newPlayer
            self.activeDeviceID = deviceID
            self.isRunning = true
            self.packetCounter = 0
            Self.logger.info("VirtualMicPcmOutput started on deviceID=\(deviceID) sampleRate=\(self.format.sampleRate)")
            return true
        } catch {
            Self.logger.error("VirtualMicPcmOutput engine.start() failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    public func enqueuePcm(_ data: Data) {
        lock.lock()
        guard isRunning, !isMuted, !data.isEmpty else {
            lock.unlock()
            return
        }
        let node = playerNode
        packetCounter += 1
        let count = packetCounter
        lock.unlock()

        let frameCount = data.count / MemoryLayout<Int16>.size
        guard frameCount > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frameCount)),
              let dst = buffer.floatChannelData?[0] else {
            return
        }
        buffer.frameLength = AVAudioFrameCount(frameCount)
        var peak: Float = 0
        data.withUnsafeBytes { raw in
            guard let src = raw.bindMemory(to: Int16.self).baseAddress else { return }
            let scale: Float = 1.0 / 32768.0
            for i in 0..<frameCount {
                let s = Float(src[i]) * scale
                dst[i] = s
                let a = abs(s)
                if a > peak { peak = a }
            }
        }
        if count == 1 || count % 100 == 0 {
            Self.logger.info("VirtualMicPcmOutput pkt#\(count) frames=\(frameCount) peak=\(String(format: "%.3f", peak), privacy: .public)")
        }
        node.scheduleBuffer(buffer, completionHandler: nil)
    }

    public func stop() {
        lock.lock()
        defer { lock.unlock() }
        stopLocked()
    }

    private func stopLocked() {
        if isRunning {
            playerNode.stop()
            engine.stop()
            isRunning = false
            activeDeviceID = 0
        }
    }
}

