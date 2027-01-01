import Foundation
import BeamCore

public enum TransferRoute: Sendable, Equatable {
    case auto
    case localOnly
    case cloudOnly
}

public enum SyncEvent: Sendable {
    case connectionState(ConnectionState, detail: String?)
    case peerUpdated(PairedDevice)
    case peersOffline
    /// The phone is on this network but its Wi-Fi replies aren't arriving.
    case localLinkStuck(Bool)
    case pingReceived(from: String, message: String)
    case pongReceived(from: String, message: String)
    case clipboardTextReceived(from: String, text: String, hash: String, forceNotify: Bool)
    case clipboardRequested(from: String)
    case notificationMirrorReceived(from: String, payload: NotificationMirrorPayload)
    case fileListRequested(from: String, payload: FileListRequestPayload)
    case fileListReceived(from: String, payload: FileListResponsePayload)
    case fileDownloadRequested(from: String, payload: FileDownloadRequestPayload)
    case callStateReceived(from: String, payload: CallStatePayload)
    case callActionReceived(from: String, payload: CallActionPayload)
    case smsReceived(from: String, payload: SmsReceivedPayload)
    case smsSendRequested(from: String, payload: SmsSendPayload)
    case smsSendResultReceived(from: String, payload: SmsSendResultPayload)
    case mediaStreamRequested(from: String, payload: MediaStreamRequestPayload)
    case mediaStreamStopped(from: String, payload: MediaStreamStopPayload)
    case mediaOfferReceived(from: String, payload: MediaOfferPayload)
    case mediaAnswerReceived(from: String, payload: MediaAnswerPayload)
    case mediaIceReceived(from: String, payload: MediaIcePayload)
    case transferStarted(TransferRecord)
    case transferProgress(id: String, bytes: Int64, total: Int64)
    case transferCompleted(CompletedIncomingTransfer, from: String)
    case outgoingCompleted(id: String)
    case transferCancelled(id: String, reason: String)
    case transferFailed(id: String, reason: String)
    case rtcOfferReceived(from: String, payload: RtcOfferPayload)
    case rtcAnswerReceived(from: String, payload: RtcAnswerPayload)
    case rtcIceReceived(from: String, payload: RtcIcePayload)
    case screenShareStopped(from: String, payload: ScreenShareStopPayload)
    case screenShareRequested(from: String, payload: ScreenShareRequestPayload)
    case remoteControlReceived(from: String, event: RemoteControlEvent)
    case statusError(String)
}

public actor SyncEngine {
    private let client = SupabaseRealtimeClient()
    private let localLan: LocalLanTransport
    private let replayGuard = ReplayGuard()
    private let sender = ChunkStreamSender()
    private let receiver = ChunkStreamReceiver()

    private let deviceId: String
    private var deviceName: String
    private var derivedKeys: DerivedKeys?
    private var preferences = SyncPreferences()
    private var peers: [String: PairedDevice] = [:]
    private var eventLoopTask: Task<Void, Never>?
    private var lanEventLoopTask: Task<Void, Never>?
    private var watchdogTask: Task<Void, Never>?
    private var sendWaiters: [CheckedContinuation<Void, Never>] = []
    private var isSendingFile = false
    private var isCloudJoined = false
    private var isLanConnected = false
    private var lastHeardFromPeer: Date?
    private var isLocalLinkStuck = false
    private var helloWaiters: [UUID: CheckedContinuation<Bool, Never>] = [:]
    private var lastCloudState: ConnectionState = .unconfigured

    private nonisolated let continuation: AsyncStream<SyncEvent>.Continuation
    public nonisolated let events: AsyncStream<SyncEvent>

    public init(deviceId: String, deviceName: String) {
        self.deviceId = deviceId
        self.deviceName = deviceName
        self.localLan = LocalLanTransport(deviceId: deviceId)
        let (stream, cont) = AsyncStream.makeStream(of: SyncEvent.self)
        self.events = stream
        self.continuation = cont
    }

    public func updatePreferences(_ prefs: SyncPreferences) {
        self.preferences = prefs
    }

    public func updateDeviceName(_ name: String) {
        self.deviceName = name
    }

    public func start(config: SupabaseConfig, masterSecret: Data) async {
        guard config.isConfigured else {
            continuation.yield(.connectionState(.unconfigured, detail: "Configure Supabase URL & publishable key."))
            return
        }
        guard let keys = try? KeyDerivation.derive(from: masterSecret) else {
            continuation.yield(.connectionState(.unpaired, detail: "Invalid pairing secret."))
            return
        }

        self.derivedKeys = keys
        await replayGuard.reset()
        peers.removeAll()
        lastHeardFromPeer = nil
        isCloudJoined = false
        lastCloudState = .connecting
        emitEffectiveConnectionState(detail: nil)

        if eventLoopTask == nil {
            eventLoopTask = Task { [weak self] in
                guard let self else { return }
                for await rtEvent in self.client.events {
                    await self.handleRealtimeEvent(rtEvent)
                }
            }
        }
        if lanEventLoopTask == nil {
            lanEventLoopTask = Task { [weak self] in
                guard let self else { return }
                for await lanEvent in self.localLan.events {
                    await self.handleLanEvent(lanEvent)
                }
            }
        }
        if watchdogTask == nil {
            watchdogTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    guard !Task.isCancelled, let self else { return }
                    await self.runWatchdogTick()
                }
            }
        }

        localLan.start(channelTopic: keys.channelTopic)
        let pKey = keys.presenceKey(for: deviceId)
        await client.start(config: config, channelTopic: keys.channelTopic, presenceKey: pKey)
    }

    public func stop() async {
        watchdogTask?.cancel()
        watchdogTask = nil
        localLan.stop()
        isLanConnected = false
        isCloudJoined = false
        lastCloudState = .unpaired
        await client.stop()
        derivedKeys = nil
        peers.removeAll()
        lastHeardFromPeer = nil
        continuation.yield(.connectionState(.unpaired, detail: nil))
    }

    // MARK: - Peer reachability

    public var isCloudAvailable: Bool { isCloudJoined }

    /// Internal: lets tests connect a simulated phone.
    var lanPort: UInt16 { localLan.listeningPort }

    public func heardFromPeer(within seconds: TimeInterval) -> Bool {
        lastHeardFromPeer.map { Date().timeIntervalSince($0) < seconds } ?? false
    }

    /// Finds out whether the other device is really there by asking it to answer a
    /// `hello`. An open socket or relay channel only proves this side is connected.
    /// Reports `.peersOffline` when nothing answers.
    public func checkPeerReachable(maxAge: TimeInterval = 5, timeout: TimeInterval = 3) async -> Bool {
        if heardFromPeer(within: maxAge) { return true }
        if localLan.isConnected {
            if await probePeer(route: .localOnly, timeout: timeout) { return true }
            localLan.dropConnection()
        }
        if await probePeer(route: .cloudOnly, timeout: timeout) { return true }
        // Something else may have arrived while the last probe was timing out.
        if heardFromPeer(within: timeout) { return true }
        lastHeardFromPeer = nil
        for id in peers.keys { peers[id]?.isOnline = false }
        continuation.yield(.peersOffline)
        return false
    }

    /// Sends a `hello` over one specific route and waits for the answer.
    public func probePeer(route: TransferRoute, timeout: TimeInterval = 3) async -> Bool {
        let id = UUID()
        return await withCheckedContinuation { waiter in
            helloWaiters[id] = waiter
            Task {
                do {
                    try await sendControl(.hello(HelloPayload(
                        deviceName: deviceName,
                        platform: "macos",
                        replyExpected: true
                    )), route: route)
                    try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                } catch {}
                helloWaiters.removeValue(forKey: id)?.resume(returning: false)
            }
        }
    }

    /// Re-checks known peers after a link change. Runs in its own task because the
    /// answer arrives through the same event loops that call this.
    private func verifyPeersAfterLinkChange() {
        lastHeardFromPeer = nil
        guard peers.values.contains(where: \.isOnline) else { return }
        Task { _ = await checkPeerReachable() }
    }

    private func notePeerActivity(senderId: String) {
        lastHeardFromPeer = Date()
        if var peer = peers[senderId], !peer.isOnline {
            peer.isOnline = true
            peers[senderId] = peer
            continuation.yield(.peerUpdated(peer))
        }
    }

    private func runWatchdogTick() async {
        // With the relay up the phone is still usable, so only report it when nothing works.
        let stuck = !isCloudJoined && localLan.isPeerStuck(for: 12)
        if stuck != isLocalLinkStuck {
            isLocalLinkStuck = stuck
            continuation.yield(.localLinkStuck(stuck))
        }
        let (acks, timedOut) = await receiver.pollStalledSessions()
        for ack in acks {
            try? await sendControl(.transferAck(ack))
        }
        for id in timedOut {
            continuation.yield(.transferFailed(id: id, reason: "Transfer timed out (connection interrupted)."))
            try? await sendControl(.transferCancel(TransferCancelPayload(transferId: id, reason: "Timed out")))
        }
    }

    public func sendPing(message: String = "Ping from \(Host.current().localizedName ?? "Mac")") async {
        try? await sendControl(.ping(PingPayload(message: message)))
    }

    public func sendRtcOffer(_ payload: RtcOfferPayload) async {
        try? await sendControl(.rtcOffer(payload))
    }

    public func sendRtcAnswer(_ payload: RtcAnswerPayload) async {
        try? await sendControl(.rtcAnswer(payload))
    }

    public func sendRtcIce(_ payload: RtcIcePayload) async {
        try? await sendControl(.rtcIce(payload))
    }

    public func sendScreenShareStop(_ payload: ScreenShareStopPayload) async {
        try? await sendControl(.screenShareStop(payload))
    }

    public func sendScreenShareRequest(_ payload: ScreenShareRequestPayload = ScreenShareRequestPayload()) async {
        try? await sendControl(.screenShareRequest(payload))
    }

    public func sendRemoteControl(_ event: RemoteControlEvent) async {
        try? await sendControl(.remoteControl(RemoteControlPayload(event: event)))
    }

    public func sendClipboardRequest() async {
        try? await sendControl(.clipRequest(ClipRequestPayload()))
    }

    public func sendFileListRequest(path: String) async {
        try? await sendControl(.fileListReq(FileListRequestPayload(path: path)))
    }

    public func sendFileListResponse(_ payload: FileListResponsePayload) async {
        try? await sendControl(.fileListRes(payload))
    }

    public func sendFileDownloadRequest(path: String) async {
        try? await sendControl(.fileDownloadReq(FileDownloadRequestPayload(path: path)))
    }

    public func sendCallAction(_ action: String, number: String? = nil) async {
        try? await sendControl(.callAction(CallActionPayload(action: action, number: number)))
    }

    public func sendSms(to: String, body: String, requestId: String = UUID().uuidString.lowercased()) async {
        try? await sendControl(.smsSend(SmsSendPayload(to: to, body: body, requestId: requestId)))
    }

    public func sendMediaStreamRequest(mode: String = "both", facing: String = "back") async {
        try? await sendControl(.mediaStreamRequest(MediaStreamRequestPayload(mode: mode, facing: facing)))
    }

    public func sendMediaStreamStop(_ payload: MediaStreamStopPayload) async {
        try? await sendControl(.mediaStreamStop(payload))
    }

    public func sendMediaOffer(_ payload: MediaOfferPayload) async {
        try? await sendControl(.mediaOffer(payload))
    }

    public func sendMediaAnswer(_ payload: MediaAnswerPayload) async {
        try? await sendControl(.mediaAnswer(payload))
    }

    public func sendMediaIce(_ payload: MediaIcePayload) async {
        try? await sendControl(.mediaIce(payload))
    }

    public func sendClipboardText(_ text: String, forceNotify: Bool = false) async {
        let data = Data(text.utf8)
        if data.count <= ProtocolConstants.inlineTextLimitBytes {
            let hash = data.sha256Hex
            let ts = Int64(Date().timeIntervalSince1970 * 1000)
            do {
                try await sendControl(.clipText(ClipTextPayload(
                    text: text,
                    hash: hash,
                    originTs: ts,
                    forceNotify: forceNotify
                )))
            } catch {
                continuation.yield(.statusError("Failed to send clipboard text: \(error.localizedDescription)"))
            }
        } else {
            let tmp = FileManager.default.temporaryDirectory
                .appendingPathComponent("beamlink-text-\(UUID().uuidString).txt")
            do {
                try data.write(to: tmp, options: .atomic)
                try await sendFile(
                    fileURL: tmp,
                    kind: .clipboardTextLarge,
                    fileName: "clipboard.txt",
                    mimeType: "text/plain; charset=utf-8",
                    putInClipboard: true,
                    deleteWhenFinished: true
                )
            } catch {
                try? FileManager.default.removeItem(at: tmp)
                continuation.yield(.statusError("Failed to send large text: \(error.localizedDescription)"))
            }
        }
    }

    public var isLanAvailable: Bool {
        localLan.isConnected
    }

    public func sendFile(
        fileURL: URL,
        kind: TransferKind,
        fileName: String? = nil,
        mimeType: String,
        putInClipboard: Bool,
        deleteWhenFinished: Bool = false,
        route: TransferRoute = .auto
    ) async throws {
        guard let keys = derivedKeys else {
            throw NSError(domain: "SyncEngine", code: -1, userInfo: [NSLocalizedDescriptionKey: "Not paired."])
        }
        let spec = try ChunkStreamSender.prepareFile(
            fileURL: fileURL,
            kind: kind,
            fileName: fileName,
            mimeType: mimeType,
            putInClipboard: putInClipboard,
            deleteFileWhenFinished: deleteWhenFinished,
            maxBytes: preferences.maxTransferBytes
        )

        let overOnlineLimit = spec.totalBytes >= ProtocolConstants.localOnlyThresholdBytes
        let effectiveRoute: TransferRoute
        if overOnlineLimit {
            if route == .cloudOnly {
                if deleteWhenFinished { try? FileManager.default.removeItem(at: fileURL) }
                let msg = "Files 20 MB or larger must be sent Offline (Local LAN)."
                continuation.yield(.transferFailed(id: spec.transferId, reason: msg))
                throw NSError(domain: "SyncEngine", code: -2, userInfo: [NSLocalizedDescriptionKey: msg])
            }
            effectiveRoute = .localOnly
        } else {
            effectiveRoute = route
        }
        if effectiveRoute == .localOnly && !localLan.isConnected {
            if deleteWhenFinished {
                try? FileManager.default.removeItem(at: fileURL)
            }
            let msg = "Offline (Local LAN) is not connected. Connect both devices to the same Wi-Fi or hotspot."
            continuation.yield(.transferFailed(id: spec.transferId, reason: msg))
            throw NSError(domain: "SyncEngine", code: -2, userInfo: [NSLocalizedDescriptionKey: msg])
        }
        if effectiveRoute == .cloudOnly && !isCloudJoined {
            if deleteWhenFinished {
                try? FileManager.default.removeItem(at: fileURL)
            }
            let msg = "Online relay is not connected. Try sending Offline (Local LAN)."
            continuation.yield(.transferFailed(id: spec.transferId, reason: msg))
            throw NSError(domain: "SyncEngine", code: -3, userInfo: [NSLocalizedDescriptionKey: msg])
        }

        continuation.yield(.transferStarted(TransferRecord(
            id: spec.transferId,
            direction: .outgoing,
            kind: spec.kind,
            fileName: spec.fileName,
            mimeType: spec.mimeType,
            totalBytes: spec.totalBytes
        )))

        do {
            await acquireSendLock()
            defer { releaseSendLock() }
            try await sender.send(
                spec: spec,
                keys: keys,
                senderId: deviceId,
                sendMessage: { [weak self] msg in
                    guard let self else { return }
                    try await self.sendControl(msg, route: effectiveRoute)
                },
                sendChunk: { [weak self] chunk in
                    guard let self else { return }
                    try await self.sendChunkFrame(chunk, route: effectiveRoute)
                },
                onProgress: { [weak self] id, bytes, total in
                    self?.continuation.yield(.transferProgress(id: id, bytes: bytes, total: total))
                }
            )
            continuation.yield(.outgoingCompleted(id: spec.transferId))
        } catch is CancellationError {
            continuation.yield(.transferCancelled(id: spec.transferId, reason: "Cancelled"))
        } catch {
            continuation.yield(.transferFailed(id: spec.transferId, reason: error.localizedDescription))
            throw error
        }
    }

    public func cancelTransfer(id: String, direction: TransferDirection) async {
        switch direction {
        case .outgoing:
            await sender.cancelLocal(transferId: id)
        case .incoming:
            await receiver.cancel(transferId: id)
        }
        try? await sendControl(.transferCancel(TransferCancelPayload(transferId: id, reason: "Cancelled by user")))
    }

    private func acquireSendLock() async {
        if !isSendingFile {
            isSendingFile = true
            return
        }
        await withCheckedContinuation { continuation in
            sendWaiters.append(continuation)
        }
    }

    private func releaseSendLock() {
        if !sendWaiters.isEmpty {
            let next = sendWaiters.removeFirst()
            next.resume()
        } else {
            isSendingFile = false
        }
    }

    private func sendControl(_ message: ControlMessage, route: TransferRoute = .auto) async throws {
        guard let keys = derivedKeys else {
            throw NSError(domain: "SyncEngine", code: -1, userInfo: [NSLocalizedDescriptionKey: "Not paired."])
        }
        let plaintext = try message.encode()
        let envelope = try EnvelopeCipher.sealEnvelope(plaintext: plaintext, keys: keys, senderId: deviceId)
        let data = try JSONEncoder().encode(envelope)
        if route != .cloudOnly {
            // Prefer direct E2EE local LAN whenever available (sub-2ms, immune to half-open cloud sockets).
            if localLan.send(event: ProtocolConstants.eventMessage, payloadJSON: data) {
                return
            }
            if route == .localOnly {
                throw NSError(
                    domain: "SyncEngine",
                    code: -2,
                    userInfo: [NSLocalizedDescriptionKey: "Local LAN connection lost while sending offline."]
                )
            }
        }
        try await client.sendEncodableBroadcast(event: ProtocolConstants.eventMessage, value: envelope)
    }

    private func sendChunkFrame(_ chunk: EncryptedChunkFrame, route: TransferRoute = .auto) async throws {
        let data = try JSONEncoder().encode(chunk)
        if route != .cloudOnly {
            if localLan.send(event: ProtocolConstants.eventChunk, payloadJSON: data) {
                return
            }
            if route == .localOnly {
                throw NSError(
                    domain: "SyncEngine",
                    code: -2,
                    userInfo: [NSLocalizedDescriptionKey: "Local LAN connection lost while sending offline."]
                )
            }
        }
        try await client.sendEncodableBroadcast(event: ProtocolConstants.eventChunk, value: chunk)
    }

    private func emitEffectiveConnectionState(detail: String?) {
        if isLanConnected && !isCloudJoined {
            continuation.yield(.connectionState(.local, detail: "Using direct local Wi-Fi/LAN"))
        } else if isCloudJoined {
            continuation.yield(.connectionState(.connected, detail: detail))
        } else if isLanConnected {
            continuation.yield(.connectionState(.local, detail: "Using direct local Wi-Fi/LAN"))
        } else {
            continuation.yield(.connectionState(lastCloudState, detail: detail))
        }
    }

    private func handleLanEvent(_ event: LocalLanEvent) async {
        switch event {
        case .peerConnected:
            isLanConnected = true
            emitEffectiveConnectionState(detail: nil)
            try? await sendControl(.hello(HelloPayload(
                deviceName: deviceName,
                platform: "macos",
                replyExpected: true
            )))
        case .peerDisconnected:
            isLanConnected = localLan.isConnected
            emitEffectiveConnectionState(detail: nil)
            verifyPeersAfterLinkChange()
        case .frame(let eventName, let payloadJSON):
            if eventName == ProtocolConstants.eventMessage {
                await handleEnvelopeData(payloadJSON)
            } else if eventName == ProtocolConstants.eventChunk {
                await handleChunkData(payloadJSON)
            }
        }
    }

    private func handleRealtimeEvent(_ event: RealtimeEvent) async {
        switch event {
        case .connected:
            lastCloudState = .connecting
            emitEffectiveConnectionState(detail: nil)
        case .joined:
            isCloudJoined = true
            lastCloudState = .connected
            emitEffectiveConnectionState(detail: nil)
            try? await sendControl(.hello(HelloPayload(
                deviceName: deviceName,
                platform: "macos",
                replyExpected: true
            )))
        case .disconnected(let reason):
            isCloudJoined = false
            lastCloudState = .reconnecting
            emitEffectiveConnectionState(detail: reason)
            verifyPeersAfterLinkChange()
        case .error(let msg):
            continuation.yield(.statusError(msg))
        case .presenceChanged(let onlineKeys):
            guard let keys = derivedKeys else { return }
            let ownKey = keys.presenceKey(for: deviceId)
            let remoteCount = onlineKeys.filter { $0 != ownKey }.count
            if remoteCount > 0 && peers.isEmpty {
                try? await sendControl(.hello(HelloPayload(
                    deviceName: deviceName,
                    platform: "macos",
                    replyExpected: true
                )))
            }
        case .broadcast(let eventName, let payloadJSON):
            if eventName == ProtocolConstants.eventMessage {
                await handleEnvelopeData(payloadJSON)
            } else if eventName == ProtocolConstants.eventChunk {
                await handleChunkData(payloadJSON)
            }
        }
    }

    private func handleEnvelopeData(_ data: Data) async {
        guard let keys = derivedKeys,
              let envelope = try? JSONDecoder().decode(EncryptedEnvelope.self, from: data),
              envelope.sid != deviceId else {
            return
        }
        guard await replayGuard.validateAndRecord(messageId: envelope.id, timestampMs: envelope.ts) else {
            return
        }
        guard let plaintext = try? EnvelopeCipher.openEnvelope(envelope, keys: keys),
              let message = try? ControlMessage.decode(from: plaintext) else {
            return
        }
        notePeerActivity(senderId: envelope.sid)
        let senderName = peers[envelope.sid]?.name ?? "Android Device"

        switch message {
        case .hello(let hello):
            let peer = PairedDevice(
                id: envelope.sid,
                name: hello.deviceName,
                platform: hello.platform,
                appVersion: hello.appVersion,
                capabilities: hello.capabilities,
                lastSeen: Date(),
                isOnline: true
            )
            peers[envelope.sid] = peer
            continuation.yield(.peerUpdated(peer))
            let waiters = helloWaiters
            helloWaiters.removeAll()
            waiters.values.forEach { $0.resume(returning: true) }
            if hello.replyExpected {
                try? await sendControl(.hello(HelloPayload(
                    deviceName: deviceName,
                    platform: "macos",
                    replyExpected: false
                )))
            }
        case .ping(let ping):
            continuation.yield(.pingReceived(from: senderName, message: ping.message))
            try? await sendControl(.pong(PongPayload(message: "Pong from \(deviceName)")))
        case .pong(let pong):
            continuation.yield(.pongReceived(from: senderName, message: pong.message))
        case .clipText(let clip):
            continuation.yield(.clipboardTextReceived(
                from: senderName,
                text: clip.text,
                hash: clip.hash,
                forceNotify: clip.forceNotify
            ))
        case .clipRequest:
            continuation.yield(.clipboardRequested(from: senderName))
        case .notificationMirror(let payload):
            continuation.yield(.notificationMirrorReceived(from: senderName, payload: payload))
        case .fileListReq(let payload):
            continuation.yield(.fileListRequested(from: senderName, payload: payload))
        case .fileListRes(let payload):
            continuation.yield(.fileListReceived(from: senderName, payload: payload))
        case .fileDownloadReq(let payload):
            continuation.yield(.fileDownloadRequested(from: senderName, payload: payload))
        case .callState(let payload):
            continuation.yield(.callStateReceived(from: senderName, payload: payload))
        case .callAction(let payload):
            continuation.yield(.callActionReceived(from: senderName, payload: payload))
        case .smsReceived(let payload):
            continuation.yield(.smsReceived(from: senderName, payload: payload))
        case .smsSend(let payload):
            continuation.yield(.smsSendRequested(from: senderName, payload: payload))
        case .smsSendResult(let payload):
            continuation.yield(.smsSendResultReceived(from: senderName, payload: payload))
        case .mediaStreamRequest(let payload):
            continuation.yield(.mediaStreamRequested(from: senderName, payload: payload))
        case .mediaStreamStop(let payload):
            continuation.yield(.mediaStreamStopped(from: senderName, payload: payload))
        case .mediaOffer(let payload):
            continuation.yield(.mediaOfferReceived(from: senderName, payload: payload))
        case .mediaAnswer(let payload):
            continuation.yield(.mediaAnswerReceived(from: senderName, payload: payload))
        case .mediaIce(let payload):
            continuation.yield(.mediaIceReceived(from: senderName, payload: payload))
        case .transferInit(let initPayload):
            do {
                _ = try await receiver.beginTransfer(initPayload, maxBytes: preferences.maxTransferBytes)
                continuation.yield(.transferStarted(TransferRecord(
                    id: initPayload.transferId,
                    direction: .incoming,
                    kind: initPayload.kind,
                    fileName: PathSanitizer.sanitizeFileName(initPayload.fileName),
                    mimeType: initPayload.mimeType,
                    totalBytes: initPayload.totalBytes
                )))
            } catch {
                continuation.yield(.transferFailed(id: initPayload.transferId, reason: error.localizedDescription))
                try? await sendControl(.transferCancel(TransferCancelPayload(
                    transferId: initPayload.transferId,
                    reason: error.localizedDescription
                )))
            }
        case .transferAck(let ack):
            await sender.handleAck(ack)
        case .transferComplete(let complete):
            let destDir = URL(fileURLWithPath: preferences.downloadsFolderPath, isDirectory: true)
            do {
                let result = try await receiver.handleCompleteSignal(
                    transferId: complete.transferId,
                    destinationDirectory: destDir
                )
                if let ack = result.ack {
                    try? await sendControl(.transferAck(ack))
                }
                if let completed = result.completed {
                    continuation.yield(.transferCompleted(completed, from: senderName))
                }
            } catch {
                continuation.yield(.transferFailed(id: complete.transferId, reason: error.localizedDescription))
            }
        case .transferCancel(let cancel):
            await sender.handleCancel(cancel)
            await receiver.cancel(transferId: cancel.transferId)
            continuation.yield(.transferCancelled(id: cancel.transferId, reason: cancel.reason))
        case .rtcOffer(let offer):
            continuation.yield(.rtcOfferReceived(from: senderName, payload: offer))
        case .rtcAnswer(let answer):
            continuation.yield(.rtcAnswerReceived(from: senderName, payload: answer))
        case .rtcIce(let ice):
            continuation.yield(.rtcIceReceived(from: senderName, payload: ice))
        case .screenShareStop(let stop):
            continuation.yield(.screenShareStopped(from: senderName, payload: stop))
        case .screenShareRequest(let req):
            continuation.yield(.screenShareRequested(from: senderName, payload: req))
        case .remoteControl(let rc):
            continuation.yield(.remoteControlReceived(from: senderName, event: rc.event))
        }
    }

    private func handleChunkData(_ data: Data) async {
        guard let keys = derivedKeys,
              let frame = try? JSONDecoder().decode(EncryptedChunkFrame.self, from: data),
              frame.sid != deviceId else {
            return
        }
        guard await replayGuard.isTimestampFresh(timestampMs: frame.ts) else {
            return
        }
        guard let rawBytes = try? EnvelopeCipher.openChunk(frame, keys: keys) else {
            return
        }
        notePeerActivity(senderId: frame.sid)
        let senderName = peers[frame.sid]?.name ?? "Android Device"
        let destDir = URL(fileURLWithPath: preferences.downloadsFolderPath, isDirectory: true)
        do {
            let result = try await receiver.appendChunk(
                transferId: frame.tid,
                index: frame.i,
                total: frame.t,
                bytes: rawBytes,
                destinationDirectory: destDir
            )
            switch result {
            case .progress(let id, let bytes, let total, let ack):
                continuation.yield(.transferProgress(id: id, bytes: bytes, total: total))
                if let ack {
                    try? await sendControl(.transferAck(ack))
                }
            case .completed(let completed, let ack):
                try? await sendControl(.transferAck(ack))
                continuation.yield(.transferCompleted(completed, from: senderName))
            case .ignored:
                break
            }
        } catch {
            continuation.yield(.transferFailed(id: frame.tid, reason: error.localizedDescription))
        }
    }
}
