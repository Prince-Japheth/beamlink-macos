import AVFoundation
import BeamCore
import Foundation
import os
@preconcurrency import WebRTC

public enum CameraMicRole: Sendable, Equatable {
    case idle
    case sharing // Mac camera/mic -> Android
    case viewing // Android camera/mic -> Mac
}

/// Bidirectional WebRTC camera & microphone bridge on macOS.
/// Runs independently of screen sharing so both features stay clean and reliable.
public final class CameraMicWebRTCManager: NSObject, @unchecked Sendable {
    public static let micPcmChannelLabel = "beamlink-mic-pcm"
    private static let logger = Logger(subsystem: "com.beamlink.macos", category: "CameraMic")

    private let factory: RTCPeerConnectionFactory
    private let queue = DispatchQueue(label: "com.beamlink.cammic")
    private var peerConnection: RTCPeerConnection?
    private var cameraCapturer: RTCCameraVideoCapturer?
    private var localVideoSource: RTCVideoSource?
    private var localAudioTrack: RTCAudioTrack?
    private var remoteAudioTrack: RTCAudioTrack?
    private var micDataChannel: RTCDataChannel?
    private let virtualMicOutput = VirtualMicPcmOutput()
    private let speakerMonitor = PcmAudioPlayer()
    public let mjpegServer = LocalMjpegCameraServer()
    private var pendingRemoteIce: [RTCIceCandidate] = []
    private var hasRemoteDescription = false

    public private(set) var activeSessionId: String?
    public private(set) var role: CameraMicRole = .idle
    public private(set) var activeMode: String = "both"
    public private(set) var latestRemoteVideoTrack: RTCVideoTrack?
    public private(set) var isMuted: Bool = false
    public private(set) var isUsingVirtualMic: Bool = false
    public var monitorOnSpeakers: Bool = false {
        didSet {
            if role == .viewing && (activeMode == "mic" || activeMode == "both") {
                if monitorOnSpeakers || !isUsingVirtualMic {
                    speakerMonitor.start()
                } else {
                    speakerMonitor.stop()
                }
            }
        }
    }

    public var onOfferCreated: (@Sendable (MediaOfferPayload) -> Void)?
    public var onAnswerCreated: (@Sendable (MediaAnswerPayload) -> Void)?
    public var onIceCandidate: (@Sendable (MediaIcePayload) -> Void)?
    public var onRemoteVideoTrack: (@Sendable (RTCVideoTrack?) -> Void)?
    public var onStateChanged: (@Sendable (CameraMicRole, String) -> Void)?
    public var onSessionStopped: (@Sendable (String?) -> Void)?

    public override init() {
        RTCInitializeSSL()
        self.factory = RTCPeerConnectionFactory(
            encoderFactory: RTCDefaultVideoEncoderFactory(),
            decoderFactory: RTCDefaultVideoDecoderFactory()
        )
        super.init()
    }

    public func startStreaming(mode: String, iceConfig: IceServerConfig) async {
        await stopInternal()
        let sid = UUID().uuidString.lowercased()
        activeSessionId = sid
        role = .sharing
        activeMode = mode
        isMuted = false
        hasRemoteDescription = false
        pendingRemoteIce.removeAll()
        onStateChanged?(.sharing, "Starting Mac \(Self.label(for: mode))...")

        let wantVideo = mode == "camera" || mode == "both"
        let wantAudio = mode == "mic" || mode == "both"

        let pc = makePeerConnection(iceConfig: iceConfig)
        self.peerConnection = pc

        var attachedVideo = false
        if wantVideo {
            let vSource = factory.videoSource()
            self.localVideoSource = vSource
            let capturer = RTCCameraVideoCapturer(delegate: vSource)
            self.cameraCapturer = capturer
            if let device = RTCCameraVideoCapturer.captureDevices().first {
                let formats = RTCCameraVideoCapturer.supportedFormats(for: device)
                let chosenFormat = formats.first { f in
                    let dims = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
                    return dims.width >= 1280 && dims.height >= 720
                } ?? formats.last
                if let format = chosenFormat {
                    let fps = Int(min(30.0, format.videoSupportedFrameRateRanges.first?.maxFrameRate ?? 30.0))
                    try? await capturer.startCapture(with: device, format: format, fps: max(15, fps))
                    let track = factory.videoTrack(with: vSource, trackId: "maccam0")
                    track.isEnabled = true
                    pc.add(track, streamIds: ["beamlink-cammic"])
                    attachedVideo = true
                }
            }
        }
        let hasVideo = attachedVideo

        if wantAudio {
            let aSource = factory.audioSource(with: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil))
            let aTrack = factory.audioTrack(with: aSource, trackId: "macmic0")
            aTrack.isEnabled = true
            self.localAudioTrack = aTrack
            pc.add(aTrack, streamIds: ["beamlink-cammic"])
        }

        let constraints = RTCMediaConstraints(
            mandatoryConstraints: [
                "OfferToReceiveVideo": "false",
                "OfferToReceiveAudio": "false"
            ],
            optionalConstraints: nil
        )
        pc.offer(for: constraints) { [weak self] sdp, error in
            guard let self, let sdp, error == nil else {
                self?.onSessionStopped?(error?.localizedDescription ?? "Failed to create camera/mic offer.")
                return
            }
            pc.setLocalDescription(sdp) { [weak self] err in
                guard let self else { return }
                if let err {
                    self.onSessionStopped?(err.localizedDescription)
                    return
                }
                self.onOfferCreated?(MediaOfferPayload(
                    sessionId: sid,
                    sdp: sdp.sdp,
                    hasVideo: hasVideo,
                    hasAudio: wantAudio,
                    mode: mode,
                    facing: "front"
                ))
                self.onStateChanged?(.sharing, "Connecting Mac \(Self.label(for: mode))...")
            }
        }
    }

    public func handleRemoteOffer(_ payload: MediaOfferPayload, iceConfig: IceServerConfig) async {
        await stopInternal()
        activeSessionId = payload.sessionId
        role = .viewing
        activeMode = payload.mode
        isMuted = false
        hasRemoteDescription = false
        pendingRemoteIce.removeAll()

        if payload.hasVideo {
            mjpegServer.start()
        }
        if payload.hasAudio {
            if let devID = VirtualMicRouter.findVirtualMicDeviceID(),
               virtualMicOutput.start(deviceID: devID) {
                isUsingVirtualMic = true
                virtualMicOutput.isMuted = isMuted
                if monitorOnSpeakers {
                    speakerMonitor.isMuted = isMuted
                    speakerMonitor.start()
                }
            } else {
                isUsingVirtualMic = false
                speakerMonitor.isMuted = isMuted
                speakerMonitor.start()
            }
        }
        let micNote = isUsingVirtualMic ? " → BeamLink Phone Mic" : ""
        onStateChanged?(.viewing, "Receiving Android \(Self.label(for: payload.mode))\(micNote)...")

        let pc = makePeerConnection(iceConfig: iceConfig)
        self.peerConnection = pc
        let remoteSdp = RTCSessionDescription(type: .offer, sdp: payload.sdp)
        pc.setRemoteDescription(remoteSdp) { [weak self] err in
            guard let self else { return }
            if let err {
                Self.logger.error("setRemoteDescription failed: \(err.localizedDescription, privacy: .public)")
                self.onSessionStopped?(err.localizedDescription)
                return
            }
            self.hasRemoteDescription = true
            self.drainPendingIce()

            let constraints = RTCMediaConstraints(
                mandatoryConstraints: [
                    "OfferToReceiveVideo": payload.hasVideo ? "true" : "false",
                    "OfferToReceiveAudio": payload.hasAudio ? "true" : "false"
                ],
                optionalConstraints: nil
            )
            pc.answer(for: constraints) { [weak self] answer, ansErr in
                guard let self, let answer, ansErr == nil else {
                    self?.onSessionStopped?(ansErr?.localizedDescription ?? "Failed to create camera/mic answer.")
                    return
                }
                pc.setLocalDescription(answer) { [weak self] setErr in
                    guard let self else { return }
                    if let setErr {
                        self.onSessionStopped?(setErr.localizedDescription)
                        return
                    }
                    self.onAnswerCreated?(MediaAnswerPayload(sessionId: payload.sessionId, sdp: answer.sdp))
                }
            }
        }
    }

    public func handleRemoteAnswer(_ payload: MediaAnswerPayload) {
        guard payload.sessionId == activeSessionId, let pc = peerConnection else { return }
        let remoteSdp = RTCSessionDescription(type: .answer, sdp: payload.sdp)
        pc.setRemoteDescription(remoteSdp) { [weak self] err in
            guard let self, err == nil else { return }
            self.hasRemoteDescription = true
            self.drainPendingIce()
        }
    }

    public func handleRemoteIce(_ payload: MediaIcePayload) {
        guard payload.sessionId == activeSessionId else { return }
        let candidate = RTCIceCandidate(
            sdp: payload.candidate,
            sdpMLineIndex: Int32(payload.sdpMLineIndex),
            sdpMid: payload.sdpMid
        )
        queue.async { [weak self] in
            guard let self else { return }
            if self.hasRemoteDescription, let pc = self.peerConnection {
                pc.add(candidate) { _ in }
            } else {
                self.pendingRemoteIce.append(candidate)
            }
        }
    }

    public func toggleMute() {
        isMuted.toggle()
        if role == .sharing {
            localAudioTrack?.isEnabled = !isMuted
        } else {
            remoteAudioTrack?.isEnabled = false
            virtualMicOutput.isMuted = isMuted
            speakerMonitor.isMuted = isMuted
        }
    }

    public func stop() async -> MediaStreamStopPayload? {
        let sid = activeSessionId ?? "stop-any"
        await stopInternal()
        return MediaStreamStopPayload(sessionId: sid, reason: "Stopped by Mac")
    }

    public func handleRemoteStop(_ payload: MediaStreamStopPayload) async {
        let matches = payload.sessionId == activeSessionId
            || payload.sessionId == "stop-any"
            || activeSessionId == nil
        guard matches else { return }
        await stopInternal()
        onSessionStopped?(payload.reason)
    }

    private func stopInternal() async {
        latestRemoteVideoTrack?.remove(mjpegServer)
        mjpegServer.stop()
        virtualMicOutput.stop()
        speakerMonitor.stop()
        micDataChannel?.delegate = nil
        micDataChannel?.close()
        micDataChannel = nil
        await cameraCapturer?.stopCapture()
        cameraCapturer = nil
        localVideoSource = nil
        localAudioTrack = nil
        remoteAudioTrack = nil
        latestRemoteVideoTrack = nil
        peerConnection?.delegate = nil
        peerConnection?.close()
        peerConnection = nil
        activeSessionId = nil
        hasRemoteDescription = false
        pendingRemoteIce.removeAll()
        isMuted = false
        isUsingVirtualMic = false
        role = .idle
        onRemoteVideoTrack?(nil)
        onStateChanged?(.idle, "Idle")
    }

    private func makePeerConnection(iceConfig: IceServerConfig) -> RTCPeerConnection {
        let config = RTCConfiguration()
        config.iceServers = iceConfig.makeRTCIceServers()
        config.sdpSemantics = .unifiedPlan
        config.continualGatheringPolicy = .gatherContinually
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        guard let pc = factory.peerConnection(with: config, constraints: constraints, delegate: self) else {
            fatalError("Failed to create CameraMic RTCPeerConnection")
        }
        return pc
    }

    private func drainPendingIce() {
        queue.async { [weak self] in
            guard let self, let pc = self.peerConnection else { return }
            let queued = self.pendingRemoteIce
            self.pendingRemoteIce.removeAll()
            for c in queued { pc.add(c) { _ in } }
        }
    }

    private static func label(for mode: String) -> String {
        switch mode {
        case "camera": return "camera"
        case "mic": return "mic"
        default: return "camera & mic"
        }
    }
}

extension CameraMicWebRTCManager: RTCPeerConnectionDelegate {
    public func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}

    public func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {
        if let vt = stream.videoTracks.first {
            latestRemoteVideoTrack?.remove(mjpegServer)
            latestRemoteVideoTrack = vt
            vt.add(mjpegServer)
            onRemoteVideoTrack?(vt)
        }
        if let at = stream.audioTracks.first {
            remoteAudioTrack = at
            // When routing PCM DataChannel into virtual mic / speaker monitor, keep WebRTC track muted
            // so audio never plays twice.
            at.isEnabled = !isUsingVirtualMic && !monitorOnSpeakers && !isMuted
        }
    }

    public func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    public func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}

    public func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
        switch newState {
        case .connected, .completed:
            let micNote = (role == .viewing && isUsingVirtualMic) ? " → BeamLink Phone Mic" : ""
            let msg = role == .sharing
                ? "Streaming Mac \(Self.label(for: activeMode)) to Android"
                : "Viewing Android \(Self.label(for: activeMode))\(micNote)"
            onStateChanged?(role, msg)
        case .failed, .closed:
            guard peerConnection === self.peerConnection, role != .idle else { return }
            Task { @MainActor [weak self] in
                await self?.stopInternal()
                self?.onSessionStopped?("Camera/Mic connection closed.")
            }
        default:
            break
        }
    }

    public func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}

    public func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        guard let sid = activeSessionId else { return }
        onIceCandidate?(MediaIcePayload(
            sessionId: sid,
            candidate: candidate.sdp,
            sdpMid: candidate.sdpMid,
            sdpMLineIndex: Int(candidate.sdpMLineIndex)
        ))
    }

    public func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}

    public func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {
        if dataChannel.label == Self.micPcmChannelLabel {
            Self.logger.info("Opened beamlink-mic-pcm data channel (isUsingVirtualMic=\(self.isUsingVirtualMic))")
            dataChannel.delegate = self
            micDataChannel = dataChannel
            // Prefer the raw 48kHz Int16 PCM channel; silence WebRTC's duplicate track.
            remoteAudioTrack?.isEnabled = false
        }
    }

    public func peerConnection(_ peerConnection: RTCPeerConnection, didAdd rtpReceiver: RTCRtpReceiver, streams mediaStreams: [RTCMediaStream]) {
        if let vt = rtpReceiver.track as? RTCVideoTrack {
            latestRemoteVideoTrack?.remove(mjpegServer)
            latestRemoteVideoTrack = vt
            vt.add(mjpegServer)
            onRemoteVideoTrack?(vt)
        } else if let at = rtpReceiver.track as? RTCAudioTrack {
            remoteAudioTrack = at
            at.isEnabled = !isUsingVirtualMic && !monitorOnSpeakers && !isMuted
        }
    }
}

extension CameraMicWebRTCManager: RTCDataChannelDelegate {
    public func dataChannelDidChangeState(_ dataChannel: RTCDataChannel) {}

    public func dataChannel(_ dataChannel: RTCDataChannel, didReceiveMessageWith buffer: RTCDataBuffer) {
        guard dataChannel.label == Self.micPcmChannelLabel,
              buffer.isBinary,
              role == .viewing,
              !isMuted else {
            return
        }
        if isUsingVirtualMic {
            virtualMicOutput.enqueuePcm(buffer.data)
        }
        if monitorOnSpeakers || !isUsingVirtualMic {
            speakerMonitor.enqueuePcm(buffer.data)
        }
    }
}

