import BeamCore
import Foundation
import os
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

    private static let logger = Logger(subsystem: "com.beamlink.macos", category: "WebRTC")
    private static let minBitrateKbps = 6_000
    private static let startBitrateKbps = 14_000
    private static let maxBitrateKbps = 28_000

    private let factory: RTCPeerConnectionFactory
    private let queue = DispatchQueue(label: "com.beamlink.webrtc")
    private var peerConnection: RTCPeerConnection?
    private var localVideoSender: RTCRtpSender?
    private var localVideoSource: RTCVideoSource?
    private var localVideoCapturer: RTCVideoCapturer?
    private var audioDataChannel: RTCDataChannel?
    private var controlDataChannel: RTCDataChannel?
    private var capturer: MacScreenCapturer?
    private let portraitDisplay = VirtualPortraitDisplay()
    private var lastCaptureAudio = true
    private var portraitGeneration = 0
    private var isSettingUpPortrait = false
    private var savedWindowFrame: (pid: pid_t, origin: CGPoint, size: CGSize)?
    private let audioPlayer = PcmAudioPlayer()
    private var pendingRemoteIce: [RTCIceCandidate] = []
    private var hasRemoteDescription = false
    private var statsLoggedForSession: String?
    private var disconnectWorkItem: DispatchWorkItem?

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
        self.localVideoSender = sender
        applyHighQualitySenderParameters()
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
        self.lastCaptureAudio = captureAudio
        do {
            try await screenCapturer.start(maxWidth: 2880, fps: 30, captureAudio: captureAudio)
        } catch {
            await stopInternal(sendSignal: false)
            throw error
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
                self?.onSessionStopped?(error?.localizedDescription ?? "Failed to create WebRTC offer.")
                return
            }
            let tunedText = SdpVideoTuning.tune(
                sdp.sdp,
                preferH264: true,
                minBitrateKbps: Self.minBitrateKbps,
                startBitrateKbps: Self.startBitrateKbps,
                maxBitrateKbps: Self.maxBitrateKbps
            )
            let tunedSdp = RTCSessionDescription(type: .offer, sdp: tunedText)
            pc.setLocalDescription(tunedSdp) { [weak self] err in
                guard let self else { return }
                if let err {
                    Self.logger.error("setLocalDescription(offer) failed: \(err.localizedDescription, privacy: .public)")
                    self.onSessionStopped?(err.localizedDescription)
                    return
                }
                Self.logger.info("Sending tuned WebRTC offer for session \(sessionId, privacy: .public)")
                self.onOfferCreated?(RtcOfferPayload(
                    sessionId: sessionId,
                    sdp: tunedSdp.sdp,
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

        let tunedOfferText = SdpVideoTuning.tune(
            payload.sdp,
            preferH264: true,
            minBitrateKbps: Self.minBitrateKbps,
            startBitrateKbps: Self.startBitrateKbps,
            maxBitrateKbps: Self.maxBitrateKbps
        )
        let remoteSdp = RTCSessionDescription(type: .offer, sdp: tunedOfferText)
        pc.setRemoteDescription(remoteSdp) { [weak self] err in
            guard let self else { return }
            if let err {
                Self.logger.error("setRemoteDescription(offer) failed: \(err.localizedDescription, privacy: .public)")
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
                let tunedAnswerText = SdpVideoTuning.tune(
                    answer.sdp,
                    preferH264: true,
                    minBitrateKbps: Self.minBitrateKbps,
                    startBitrateKbps: Self.startBitrateKbps,
                    maxBitrateKbps: Self.maxBitrateKbps
                )
                let tunedAnswer = RTCSessionDescription(type: .answer, sdp: tunedAnswerText)
                pc.setLocalDescription(tunedAnswer) { [weak self] setErr in
                    guard let self else { return }
                    if let setErr {
                        Self.logger.error("setLocalDescription(answer) failed: \(setErr.localizedDescription, privacy: .public)")
                        self.onSessionStopped?(setErr.localizedDescription)
                        return
                    }
                    Self.logger.info("Sending tuned WebRTC answer for session \(payload.sessionId, privacy: .public)")
                    self.onAnswerCreated?(RtcAnswerPayload(
                        sessionId: payload.sessionId,
                        sdp: tunedAnswer.sdp
                    ))
                }
            }
        }
    }

    public func handleRemoteAnswer(_ payload: RtcAnswerPayload) {
        guard payload.sessionId == activeSessionId, let pc = peerConnection else { return }
        let tunedAnswerText = SdpVideoTuning.tune(
            payload.sdp,
            preferH264: true,
            minBitrateKbps: Self.minBitrateKbps,
            startBitrateKbps: Self.startBitrateKbps,
            maxBitrateKbps: Self.maxBitrateKbps
        )
        let remoteSdp = RTCSessionDescription(type: .answer, sdp: tunedAnswerText)
        pc.setRemoteDescription(remoteSdp) { [weak self] err in
            guard let self else { return }
            if let err {
                Self.logger.error("setRemoteDescription(answer) failed: \(err.localizedDescription, privacy: .public)")
                self.onSessionStopped?(err.localizedDescription)
                return
            }
            self.hasRemoteDescription = true
            self.applyHighQualitySenderParameters()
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
        let sid = activeSessionId ?? "stop-any"
        // Send instant stop over WebRTC control DataChannel before tearing down the PC
        sendControlEvent(RemoteControlEvent(kind: "stop"))
        await stopInternal(sendSignal: false)
        return ScreenShareStopPayload(sessionId: sid)
    }

    public func handleRemoteStop(_ payload: ScreenShareStopPayload) async {
        let matches = payload.sessionId == activeSessionId
            || payload.sessionId == "stop-any"
            || activeSessionId == nil
        guard matches else { return }
        await stopInternal(sendSignal: false)
        onSessionStopped?(payload.reason)
    }

    public func setPortraitMode(width: Int, height: Int) async {
        guard role == .sharing, let cap = capturer else { return }
        let ratio = height > 0 && width > 0 ? Double(height) / Double(width) : (20.0 / 9.0)
        let targetW = 720
        let targetH = max(960, min(1920, Int((Double(targetW) * ratio).rounded()) & ~1))
        if isSettingUpPortrait || (portraitDisplay.displayID != 0 && portraitDisplay.width == targetW && portraitDisplay.height == targetH) {
            return
        }
        isSettingUpPortrait = true
        defer { isSettingUpPortrait = false }

        portraitGeneration += 1
        let gen = portraitGeneration
        guard let newID = portraitDisplay.create(width: targetW, height: targetH) else {
            Self.logger.warning("Could not create virtual portrait display; keeping main display.")
            return
        }
        MacInputInjector.activeDisplayID = newID
        try? await Task.sleep(nanoseconds: 450_000_000)
        guard portraitGeneration == gen, role == .sharing, capturer === cap else {
            if role != .sharing || capturer !== cap {
                MacInputInjector.activeDisplayID = nil
                portraitDisplay.destroy()
            }
            return
        }
        let saved = Self.moveFrontmostWindow(to: newID, savingInto: savedWindowFrame)
        if let saved {
            self.savedWindowFrame = saved
        }
        await cap.stop()
        guard portraitGeneration == gen, role == .sharing, capturer === cap else {
            if role != .sharing || capturer !== cap {
                MacInputInjector.activeDisplayID = nil
                portraitDisplay.destroy()
                restoreSavedWindowFrame()
            }
            return
        }
        do {
            try await cap.start(maxWidth: 1080, fps: 30, captureAudio: lastCaptureAudio, targetDisplayID: newID)
            Self.logger.info("Switched capture to virtual portrait display id=\(newID, privacy: .public) (\(targetW, privacy: .public)x\(targetH, privacy: .public))")
        } catch {
            Self.logger.error("Failed to switch capture to portrait display: \(error.localizedDescription, privacy: .public)")
            MacInputInjector.activeDisplayID = nil
            portraitDisplay.destroy()
            restoreSavedWindowFrame()
            if role == .sharing, capturer === cap {
                try? await cap.start(maxWidth: 2880, fps: 30, captureAudio: lastCaptureAudio, targetDisplayID: nil)
            }
        }
    }

    public func clearPortraitMode() async {
        guard portraitDisplay.displayID != 0 else { return }
        portraitGeneration += 1
        MacInputInjector.activeDisplayID = nil
        if role == .sharing, let cap = capturer {
            await cap.stop()
            portraitDisplay.destroy()
            restoreSavedWindowFrame()
            try? await Task.sleep(nanoseconds: 250_000_000)
            let mainID = CGMainDisplayID()
            try? await cap.start(maxWidth: 2880, fps: 30, captureAudio: lastCaptureAudio, targetDisplayID: mainID)
        } else {
            portraitDisplay.destroy()
            restoreSavedWindowFrame()
        }
    }

    private func restoreSavedWindowFrame() {
        guard let saved = savedWindowFrame else { return }
        savedWindowFrame = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            let axApp = AXUIElementCreateApplication(saved.pid)
            var focusedRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &focusedRef) == .success,
                  let focused = focusedRef else { return }
            let win = focused as! AXUIElement
            var pos = saved.origin
            var size = saved.size
            if let posVal = AXValueCreate(.cgPoint, &pos) {
                AXUIElementSetAttributeValue(win, kAXPositionAttribute as CFString, posVal)
            }
            if let sizeVal = AXValueCreate(.cgSize, &size) {
                AXUIElementSetAttributeValue(win, kAXSizeAttribute as CFString, sizeVal)
            }
        }
    }

    private static func moveFrontmostWindow(
        to displayID: CGDirectDisplayID,
        savingInto existing: (pid: pid_t, origin: CGPoint, size: CGSize)?
    ) -> (pid: pid_t, origin: CGPoint, size: CGSize)? {
        let bounds = CGDisplayBounds(displayID)
        let menuBarOffset: CGFloat = 28
        let dockOffset: CGFloat = 76
        let targetOrigin = CGPoint(x: bounds.origin.x, y: bounds.origin.y + menuBarOffset)
        let targetSize = CGSize(width: bounds.width, height: max(200, bounds.height - menuBarOffset - dockOffset))
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.bundleIdentifier != Bundle.main.bundleIdentifier else { return existing }
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        var focusedRef: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &focusedRef)
        guard status == .success, let focused = focusedRef else { return existing }
        let win = focused as! AXUIElement

        var saved = existing
        if saved == nil {
            var posRef: CFTypeRef?
            var sizeRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(win, kAXPositionAttribute as CFString, &posRef) == .success,
               AXUIElementCopyAttributeValue(win, kAXSizeAttribute as CFString, &sizeRef) == .success,
               let pVal = posRef, let sVal = sizeRef,
               CFGetTypeID(pVal) == AXValueGetTypeID(),
               CFGetTypeID(sVal) == AXValueGetTypeID() {
                var origPos = CGPoint.zero
                var origSize = CGSize.zero
                AXValueGetValue(pVal as! AXValue, .cgPoint, &origPos)
                AXValueGetValue(sVal as! AXValue, .cgSize, &origSize)
                saved = (pid: app.processIdentifier, origin: origPos, size: origSize)
            }
        }

        var pos = targetOrigin
        var size = targetSize
        if let posVal = AXValueCreate(.cgPoint, &pos) {
            AXUIElementSetAttributeValue(win, kAXPositionAttribute as CFString, posVal)
        }
        // Let macOS settle the window onto the portrait display before resizing to full height,
        // otherwise WindowServer clamps the height to the physical MacBook screen (900pt).
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
            if let sizeVal = AXValueCreate(.cgSize, &size) {
                AXUIElementSetAttributeValue(win, kAXSizeAttribute as CFString, sizeVal)
            }
            if let posVal = AXValueCreate(.cgPoint, &pos) {
                AXUIElementSetAttributeValue(win, kAXPositionAttribute as CFString, posVal)
            }
        }
        return saved
    }

    private func stopInternal(sendSignal: Bool) async {
        portraitGeneration += 1
        let cap = capturer
        capturer = nil
        await cap?.stop()
        MacInputInjector.activeDisplayID = nil
        portraitDisplay.destroy()
        restoreSavedWindowFrame()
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
        localVideoSender = nil
        localVideoCapturer = nil
        localVideoSource = nil
        latestRemoteVideoTrack = nil
        statsLoggedForSession = nil
        hasRemoteDescription = false
        pendingRemoteIce.removeAll()
        onRemoteVideoTrack?(nil)
        role = .idle
        activeSessionId = nil
        onStateChanged?(.idle, "Stopped")
    }

    private func applyHighQualitySenderParameters() {
        guard let sender = localVideoSender else { return }
        let params = sender.parameters
        params.degradationPreference = NSNumber(value: RTCDegradationPreference.maintainResolution.rawValue)
        if let encoding = params.encodings.first {
            encoding.maxBitrateBps = NSNumber(value: Self.maxBitrateKbps * 1000)
            encoding.minBitrateBps = NSNumber(value: Self.minBitrateKbps * 1000)
            encoding.maxFramerate = NSNumber(value: 60)
            encoding.scaleResolutionDownBy = NSNumber(value: 1.0)
        }
        sender.parameters = params
    }

    private func scheduleStatsLog(sessionId: String) {
        guard statsLoggedForSession != sessionId else { return }
        statsLoggedForSession = sessionId
        queue.asyncAfter(deadline: .now() + 3.0) { [weak self] in
            guard let self, self.activeSessionId == sessionId, let pc = self.peerConnection else { return }
            pc.statistics { report in
                var codecById: [String: String] = [:]
                var pairInfo = "unknown"
                var videoSummaries: [String] = []
                for (_, stat) in report.statistics {
                    if stat.type == "codec", let mime = stat.values["mimeType"] as? String {
                        codecById[stat.id] = mime
                    } else if stat.type == "candidate-pair", (stat.values["nominated"] as? Bool) == true {
                        let rtt = stat.values["currentRoundTripTime"].map { "\($0)" } ?? "?"
                        pairInfo = "nominated rtt=\(rtt)"
                    }
                }
                for (_, stat) in report.statistics where stat.type == "inbound-rtp" || stat.type == "outbound-rtp" {
                    let kind = (stat.values["kind"] as? String) ?? (stat.values["mediaType"] as? String) ?? ""
                    guard kind == "video" else { continue }
                    let codecId = (stat.values["codecId"] as? String) ?? ""
                    let codec = codecById[codecId] ?? "?"
                    let w = stat.values["frameWidth"].map { "\($0)" } ?? "?"
                    let h = stat.values["frameHeight"].map { "\($0)" } ?? "?"
                    let fps = stat.values["framesPerSecond"].map { "\($0)" } ?? "?"
                    let bytes = (stat.values["bytesReceived"] ?? stat.values["bytesSent"]).map { "\($0)" } ?? "?"
                    videoSummaries.append("\(stat.type) codec=\(codec) \(w)x\(h)@\(fps)fps bytes=\(bytes)")
                }
                let summary = videoSummaries.isEmpty ? "no-video-rtp" : videoSummaries.joined(separator: " | ")
                Self.logger.info("WebRTC stats [\(sessionId, privacy: .public)] pair=\(pairInfo, privacy: .public) \(summary, privacy: .public)")
            }
        }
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
            latestRemoteVideoTrack = track
            onRemoteVideoTrack?(track)
        }
    }

    public func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    public func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}

    public func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
        Self.logger.info("ICE state -> \(newState.rawValue, privacy: .public)")
        switch newState {
        case .connected, .completed:
            disconnectWorkItem?.cancel()
            disconnectWorkItem = nil
            applyHighQualitySenderParameters()
            if let sid = activeSessionId {
                scheduleStatsLog(sessionId: sid)
            }
            onStateChanged?(role, role == .sharing ? "Sharing screen (P2P live)" : "Viewing screen (P2P live)")
        case .failed, .closed:
            disconnectWorkItem?.cancel()
            disconnectWorkItem = nil
            guard peerConnection === self.peerConnection, role != .idle else { return }
            let sid = activeSessionId
            Task { @MainActor [weak self] in
                guard let self, self.activeSessionId == sid, self.role != .idle else { return }
                await self.stopInternal(sendSignal: false)
                self.onSessionStopped?("Screen share ended (peer disconnected).")
            }
        case .disconnected:
            onStateChanged?(role, "Reconnecting stream...")
            disconnectWorkItem?.cancel()
            let sid = activeSessionId
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.activeSessionId == sid, self.role != .idle else { return }
                Task { @MainActor [weak self] in
                    guard let self, self.activeSessionId == sid, self.role != .idle else { return }
                    await self.stopInternal(sendSignal: false)
                    self.onSessionStopped?("Screen share ended (peer disconnected).")
                }
            }
            disconnectWorkItem = work
            queue.asyncAfter(deadline: .now() + 3.0, execute: work)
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
            latestRemoteVideoTrack = videoTrack
            onRemoteVideoTrack?(videoTrack)
        }
    }
}

extension WebRTCScreenShareManager: RTCDataChannelDelegate {
    public func dataChannelDidChangeState(_ dataChannel: RTCDataChannel) {}

    public func dataChannel(_ dataChannel: RTCDataChannel, didReceiveMessageWith buffer: RTCDataBuffer) {
        if dataChannel.label == WebRTCScreenShareManager.controlChannelLabel && !buffer.isBinary {
            if let event = try? JSONDecoder().decode(RemoteControlEvent.self, from: buffer.data) {
                if event.kind == "stop" {
                    Task {
                        await self.stopInternal(sendSignal: false)
                        self.onSessionStopped?("Screen share stopped by Android.")
                    }
                    return
                }
                onControlEvent?(event)
            }
            return
        }
        guard buffer.isBinary, role == .viewing else { return }
        audioPlayer.enqueuePcm(buffer.data)
    }
}
