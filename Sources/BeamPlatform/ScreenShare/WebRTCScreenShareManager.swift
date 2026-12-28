import BeamCore
import Foundation
@preconcurrency import WebRTC

public enum ScreenShareRole: Sendable, Equatable {
    case idle
    case sharing // Mac -> Android
    case viewing // Android -> Mac
}

/// Manages a peer-to-peer WebRTC session for two-way screen share + low-latency system/device audio data channel.
public final class WebRTCScreenShareManager: NSObject, @unchecked Sendable {
    public static let audioChannelLabel = "beamlink-audio"
    public static let controlChannelLabel = "beamlink-control"

    private let factory: RTCPeerConnectionFactory
    private let queue = DispatchQueue(label: "com.beamlink.webrtc")
    private var peerConnection: RTCPeerConnection?
    private var localVideoSource: RTCVideoSource?
    private var localVideoCapturer: RTCVideoCapturer?
    private var audioDataChannel: RTCDataChannel?
    private var controlDataChannel: RTCDataChannel?
    private var capturer: MacScreenCapturer?
    private let audioPlayer = PcmAudioPlayer()
    private var pendingRemoteIce: [RTCIceCandidate] = []
    private var hasRemoteDescription = false

    public private(set) var activeSessionId: String?
    public private(set) var role: ScreenShareRole = .idle

    public var isRemoteAudioMuted: Bool {
        get { audioPlayer.isMuted }
        set { audioPlayer.isMuted = newValue }
    }

    public var onOfferCreated: (@Sendable (RtcOfferPayload) -> Void)?
    public var onAnswerCreated: (@Sendable (RtcAnswerPayload) -> Void)?
    public var onIceCandidate: (@Sendable (RtcIcePayload) -> Void)?
    public var onRemoteVideoTrack: (@Sendable (RTCVideoTrack?) -> Void)?
    public var onControlEvent: (@Sendable (RemoteControlEvent) -> Void)?
    public private(set) var latestRemoteVideoTrack: RTCVideoTrack?
    public var onStateChanged: (@Sendable (ScreenShareRole, String) -> Void)?
    public var onSessionStopped: (@Sendable (String?) -> Void)?

    public override init() {
        RTCInitializeSSL()
        let encoderFactory = RTCDefaultVideoEncoderFactory()
        let decoderFactory = RTCDefaultVideoDecoderFactory()
        self.factory = RTCPeerConnectionFactory(encoderFactory: encoderFactory, decoderFactory: decoderFactory)
        super.init()
    }

    public func startSharing(iceConfig: IceServerConfig, captureAudio: Bool = true) async throws {
        await stopInternal(sendSignal: false)
        let sessionId = UUID().uuidString.lowercased()
        activeSessionId = sessionId
        role = .sharing
        hasRemoteDescription = false
        pendingRemoteIce.removeAll()
        onStateChanged?(.sharing, "Starting screen share...")

        let pc = makePeerConnection(iceConfig: iceConfig)
        self.peerConnection = pc

        let videoSource = factory.videoSource(forScreenCast: true)
        let videoCapturer = RTCVideoCapturer(delegate: videoSource)
        let videoTrack = factory.videoTrack(with: videoSource, trackId: "screen0")
        let sender = pc.add(videoTrack, streamIds: ["beamlink-screen"])
        if let sender {
            let params = sender.parameters
            params.degradationPreference = NSNumber(value: RTCDegradationPreference.maintainResolution.rawValue)
            if let encoding = params.encodings.first {
                encoding.maxBitrateBps = NSNumber(value: 8_000_000)
                encoding.minBitrateBps = NSNumber(value: 1_500_000)
                encoding.maxFramerate = NSNumber(value: 60)
                encoding.scaleResolutionDownBy = NSNumber(value: 1.0)
            }
            sender.parameters = params
        }
        self.localVideoSource = videoSource
        self.localVideoCapturer = videoCapturer

        if captureAudio {
            let dcConfig = RTCDataChannelConfiguration()
            dcConfig.isOrdered = false
            dcConfig.maxRetransmits = 0
            if let dc = pc.dataChannel(forLabel: Self.audioChannelLabel, configuration: dcConfig) {
                dc.delegate = self
                self.audioDataChannel = dc
            }
        }
        let ctrlConfig = RTCDataChannelConfiguration()
        ctrlConfig.isOrdered = true
        if let ctrl = pc.dataChannel(forLabel: Self.controlChannelLabel, configuration: ctrlConfig) {
            ctrl.delegate = self
            self.controlDataChannel = ctrl
        }

        let screenCapturer = MacScreenCapturer(
            onVideoFrame: { [weak self] frame in
                guard let self, let source = self.localVideoSource, let cap = self.localVideoCapturer else { return }
                source.capturer(cap, didCapture: frame)
            },
            onAudioPcm: { [weak self] data in
                self?.sendAudioChunk(data)
            },
            onStopped: { [weak self] reason in
                guard let self else { return }
                Task {
                    await self.stopInternal(sendSignal: true)
                    self.onSessionStopped?(reason ?? "Screen capture stopped.")
                }
            }
        )
        self.capturer = screenCapturer
        try await screenCapturer.start(maxWidth: 1920, fps: 60, captureAudio: captureAudio)

        let constraints = RTCMediaConstraints(
            mandatoryConstraints: [
                "OfferToReceiveVideo": "false",
                "OfferToReceiveAudio": "false"
            ],
            optionalConstraints: nil
        )
        pc.offer(for: constraints) { [weak self] sdp, error in
            guard let self, let sdp, error == nil else {
                self?.onSessionStopped?(error?.localizedDescription ?? "Failed to create WebRTC offer.")
                return
            }
            pc.setLocalDescription(sdp) { [weak self] err in
                guard let self else { return }
                if let err {
                    self.onSessionStopped?(err.localizedDescription)
                    return
                }
                self.onOfferCreated?(RtcOfferPayload(
                    sessionId: sessionId,
                    sdp: sdp.sdp,
                    hasAudio: captureAudio
                ))
                self.onStateChanged?(.sharing, "Connecting to Android...")
            }
        }
    }

    public func handleRemoteOffer(_ payload: RtcOfferPayload, iceConfig: IceServerConfig) async {
        await stopInternal(sendSignal: false)
        activeSessionId = payload.sessionId
        role = .viewing
        hasRemoteDescription = false
        pendingRemoteIce.removeAll()
        audioPlayer.start()
        onStateChanged?(.viewing, "Receiving Android screen...")

        let pc = makePeerConnection(iceConfig: iceConfig)
        self.peerConnection = pc

        let remoteSdp = RTCSessionDescription(type: .offer, sdp: payload.sdp)
        pc.setRemoteDescription(remoteSdp) { [weak self] err in
            guard let self else { return }
            if let err {
                self.onSessionStopped?(err.localizedDescription)
                return
            }
            self.hasRemoteDescription = true
            self.drainPendingIce()

            let constraints = RTCMediaConstraints(
                mandatoryConstraints: [
                    "OfferToReceiveVideo": "true",
                    "OfferToReceiveAudio": "false"
                ],
                optionalConstraints: nil
            )
            pc.answer(for: constraints) { [weak self] answer, ansErr in
                guard let self, let answer, ansErr == nil else {
                    self?.onSessionStopped?(ansErr?.localizedDescription ?? "Failed to create WebRTC answer.")
                    return
                }
                pc.setLocalDescription(answer) { [weak self] setErr in
                    guard let self else { return }
                    if let setErr {
                        self.onSessionStopped?(setErr.localizedDescription)
                        return
                    }
                    self.onAnswerCreated?(RtcAnswerPayload(
                        sessionId: payload.sessionId,
                        sdp: answer.sdp
                    ))
                }
            }
        }
    }

    public func handleRemoteAnswer(_ payload: RtcAnswerPayload) {
        guard payload.sessionId == activeSessionId, let pc = peerConnection else { return }
        let remoteSdp = RTCSessionDescription(type: .answer, sdp: payload.sdp)
        pc.setRemoteDescription(remoteSdp) { [weak self] err in
            guard let self else { return }
            if let err {
                self.onSessionStopped?(err.localizedDescription)
                return
            }
            self.hasRemoteDescription = true
            self.drainPendingIce()
        }
    }

    public func handleRemoteIce(_ payload: RtcIcePayload) {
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

    public func sendControlEvent(_ event: RemoteControlEvent) {
        guard let dc = controlDataChannel, dc.readyState == .open,
              let data = try? JSONEncoder().encode(event) else { return }
        dc.sendData(RTCDataBuffer(data: data, isBinary: false))
    }

    public func stop() async -> ScreenShareStopPayload? {
        let sid = activeSessionId
        await stopInternal(sendSignal: false)
        return sid.map { ScreenShareStopPayload(sessionId: $0) }
    }

    public func handleRemoteStop(_ payload: ScreenShareStopPayload) async {
        guard payload.sessionId == activeSessionId else { return }
        await stopInternal(sendSignal: false)
        onSessionStopped?(payload.reason)
    }

    private func stopInternal(sendSignal: Bool) async {
        let cap = capturer
        capturer = nil
        await cap?.stop()
        audioPlayer.stop()
        audioDataChannel?.delegate = nil
        audioDataChannel?.close()
        audioDataChannel = nil
        controlDataChannel?.delegate = nil
        controlDataChannel?.close()
        controlDataChannel = nil
        peerConnection?.delegate = nil
        peerConnection?.close()
        peerConnection = nil
        localVideoCapturer = nil
        localVideoSource = nil
        latestRemoteVideoTrack = nil
        hasRemoteDescription = false
        pendingRemoteIce.removeAll()
        onRemoteVideoTrack?(nil)
        role = .idle
        activeSessionId = nil
        onStateChanged?(.idle, "Stopped")
    }

    private func makePeerConnection(iceConfig: IceServerConfig) -> RTCPeerConnection {
        let rtcConfig = RTCConfiguration()
        rtcConfig.iceServers = iceConfig.makeRTCIceServers()
        rtcConfig.sdpSemantics = .unifiedPlan
        rtcConfig.continualGatheringPolicy = .gatherContinually
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        guard let pc = factory.peerConnection(with: rtcConfig, constraints: constraints, delegate: self) else {
            fatalError("Failed to create RTCPeerConnection")
        }
        return pc
    }

    private func drainPendingIce() {
        queue.async { [weak self] in
            guard let self, let pc = self.peerConnection else { return }
            let queued = self.pendingRemoteIce
            self.pendingRemoteIce.removeAll()
            for c in queued {
                pc.add(c) { _ in }
            }
        }
    }

    private func sendAudioChunk(_ data: Data) {
        guard let dc = audioDataChannel, dc.readyState == .open else { return }
        // Prevent buffer bloat / memory growth if the link momentarily stalls.
        guard dc.bufferedAmount < 64_000 else { return }
        let maxPacket = 1920
        var offset = 0
        while offset < data.count {
            let end = min(offset + maxPacket, data.count)
            let slice = data.subdata(in: offset..<end)
            dc.sendData(RTCDataBuffer(data: slice, isBinary: true))
            offset = end
        }
    }
}

extension WebRTCScreenShareManager: RTCPeerConnectionDelegate {
    public func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}

    public func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {
        if let track = stream.videoTracks.first {
            onRemoteVideoTrack?(track)
        }
    }

    public func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    public func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}

    public func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
        switch newState {
        case .connected, .completed:
            onStateChanged?(role, role == .sharing ? "Sharing screen (P2P live)" : "Viewing screen (P2P live)")
        case .failed:
            onStateChanged?(role, "Connection failed (try configuring TURN)")
        case .disconnected:
            onStateChanged?(role, "Reconnecting stream...")
        default:
            break
        }
    }

    public func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}

    public func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        guard let sid = activeSessionId else { return }
        onIceCandidate?(RtcIcePayload(
            sessionId: sid,
            candidate: candidate.sdp,
            sdpMid: candidate.sdpMid,
            sdpMLineIndex: Int(candidate.sdpMLineIndex)
        ))
    }

    public func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}

    public func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {
        if dataChannel.label == Self.audioChannelLabel {
            dataChannel.delegate = self
            audioDataChannel = dataChannel
        } else if dataChannel.label == Self.controlChannelLabel {
            dataChannel.delegate = self
            controlDataChannel = dataChannel
        }
    }

    public func peerConnection(_ peerConnection: RTCPeerConnection, didAdd rtpReceiver: RTCRtpReceiver, streams mediaStreams: [RTCMediaStream]) {
        if let videoTrack = rtpReceiver.track as? RTCVideoTrack {
            onRemoteVideoTrack?(videoTrack)
        }
    }
}

extension WebRTCScreenShareManager: RTCDataChannelDelegate {
    public func dataChannelDidChangeState(_ dataChannel: RTCDataChannel) {}

    public func dataChannel(_ dataChannel: RTCDataChannel, didReceiveMessageWith buffer: RTCDataBuffer) {
        if dataChannel.label == WebRTCScreenShareManager.controlChannelLabel && !buffer.isBinary {
            if let event = try? JSONDecoder().decode(RemoteControlEvent.self, from: buffer.data) {
                onControlEvent?(event)
            }
            return
        }
        guard buffer.isBinary, role == .viewing else { return }
        audioPlayer.enqueuePcm(buffer.data)
    }
}
