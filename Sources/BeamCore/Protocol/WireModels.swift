import Foundation

// MARK: - Outer Encrypted Envelopes (wire JSON)

public struct EncryptedEnvelope: Codable, Sendable, Equatable {
    public let v: Int
    public let id: String
    public let sid: String
    public let ts: Int64
    public let n: String
    public let ct: String

    public init(v: Int, id: String, sid: String, ts: Int64, n: String, ct: String) {
        self.v = v
        self.id = id
        self.sid = sid
        self.ts = ts
        self.n = n
        self.ct = ct
    }
}

public struct EncryptedChunkFrame: Codable, Sendable, Equatable {
    public let v: Int
    public let tid: String
    public let sid: String
    public let i: Int
    public let t: Int
    public let ts: Int64
    public let n: String
    public let ct: String

    public init(v: Int, tid: String, sid: String, i: Int, t: Int, ts: Int64, n: String, ct: String) {
        self.v = v
        self.tid = tid
        self.sid = sid
        self.i = i
        self.t = t
        self.ts = ts
        self.n = n
        self.ct = ct
    }
}

// MARK: - Inner Decrypted Control & Text Messages

public enum TransferKind: String, Codable, Sendable {
    case clipboardImage = "clipboard_image"
    case clipboardFile = "clipboard_file"
    case clipboardTextLarge = "clipboard_text_large"
    case shareMedia = "share_media"
    case shareFile = "share_file"
    case voiceNote = "voice_note"
}

public struct HelloPayload: Codable, Sendable, Equatable {
    public var type: String = "hello"
    public let deviceName: String
    public let platform: String
    public let appVersion: String
    public let capabilities: [String]
    public let replyExpected: Bool

    public init(
        deviceName: String,
        platform: String,
        appVersion: String = ProtocolConstants.appVersion,
        capabilities: [String] = ["clipboard", "media", "ping", "share"],
        replyExpected: Bool
    ) {
        self.deviceName = deviceName
        self.platform = platform
        self.appVersion = appVersion
        self.capabilities = capabilities
        self.replyExpected = replyExpected
    }
}

public struct PingPayload: Codable, Sendable, Equatable {
    public var type: String = "ping"
    public let message: String

    public init(message: String = "Ping!") {
        self.message = message
    }
}

public struct PongPayload: Codable, Sendable, Equatable {
    public var type: String = "pong"
    public let message: String

    public init(message: String = "Pong!") {
        self.message = message
    }
}

public struct ClipTextPayload: Codable, Sendable, Equatable {
    public var type: String = "clip_text"
    public let text: String
    public let hash: String
    public let originTs: Int64
    public let forceNotify: Bool

    public init(text: String, hash: String, originTs: Int64, forceNotify: Bool = false) {
        self.text = text
        self.hash = hash
        self.originTs = originTs
        self.forceNotify = forceNotify
    }
}

public struct ClipRequestPayload: Codable, Sendable, Equatable {
    public var type: String = "clip_request"
    public let requestId: String

    public init(requestId: String = UUID().uuidString.lowercased()) {
        self.requestId = requestId
    }
}

public struct NotificationMirrorPayload: Codable, Sendable, Equatable {
    public var type: String = "notification_mirror"
    public let id: String
    public let appName: String
    public let packageName: String
    public let title: String
    public let body: String
    public let postTs: Int64
    public let appIconBase64: String?

    public init(
        id: String = UUID().uuidString.lowercased(),
        appName: String,
        packageName: String,
        title: String,
        body: String,
        postTs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        appIconBase64: String? = nil
    ) {
        self.id = id
        self.appName = appName
        self.packageName = packageName
        self.title = title
        self.body = body
        self.postTs = postTs
        self.appIconBase64 = appIconBase64
    }
}

public struct RemoteFileEntry: Codable, Sendable, Equatable, Identifiable {
    public var id: String { path }
    public let name: String
    public let path: String
    public let isDir: Bool
    public let sizeBytes: Int64

    public init(name: String, path: String, isDir: Bool, sizeBytes: Int64 = 0) {
        self.name = name
        self.path = path
        self.isDir = isDir
        self.sizeBytes = sizeBytes
    }
}

public struct FileListRequestPayload: Codable, Sendable, Equatable {
    public var type: String = "file_list_req"
    public let requestId: String
    public let path: String

    public init(requestId: String = UUID().uuidString.lowercased(), path: String = "") {
        self.requestId = requestId
        self.path = path
    }
}

public struct FileListResponsePayload: Codable, Sendable, Equatable {
    public var type: String = "file_list_res"
    public let requestId: String
    public let path: String
    public let entries: [RemoteFileEntry]
    public let error: String?

    public init(requestId: String, path: String, entries: [RemoteFileEntry], error: String? = nil) {
        self.requestId = requestId
        self.path = path
        self.entries = entries
        self.error = error
    }
}

public struct FileDownloadRequestPayload: Codable, Sendable, Equatable {
    public var type: String = "file_download_req"
    public let path: String

    public init(path: String) {
        self.path = path
    }
}

public struct CallStatePayload: Codable, Sendable, Equatable {
    public var type: String = "call_state"
    public let state: String // "ringing", "offhook", "idle"
    public let number: String
    public let contactName: String?
    public let timestamp: Int64

    public init(
        state: String,
        number: String,
        contactName: String? = nil,
        timestamp: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.state = state
        self.number = number
        self.contactName = contactName
        self.timestamp = timestamp
    }
}

public struct CallActionPayload: Codable, Sendable, Equatable {
    public var type: String = "call_action"
    public let action: String // "answer", "reject", "hangup", "dial"
    public let number: String?

    public init(action: String, number: String? = nil) {
        self.action = action
        self.number = number
    }
}

public struct SmsReceivedPayload: Codable, Sendable, Equatable, Identifiable {
    public var type: String = "sms_received"
    public let id: String
    public let sender: String
    public let contactName: String?
    public let body: String
    public let timestamp: Int64

    public init(
        id: String = UUID().uuidString.lowercased(),
        sender: String,
        contactName: String? = nil,
        body: String,
        timestamp: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.id = id
        self.sender = sender
        self.contactName = contactName
        self.body = body
        self.timestamp = timestamp
    }
}

public struct SmsSendPayload: Codable, Sendable, Equatable {
    public var type: String = "sms_send"
    public let to: String
    public let body: String
    public let requestId: String

    public init(to: String, body: String, requestId: String = UUID().uuidString.lowercased()) {
        self.to = to
        self.body = body
        self.requestId = requestId
    }
}

public struct SmsSendResultPayload: Codable, Sendable, Equatable {
    public var type: String = "sms_send_result"
    public let requestId: String
    public let success: Bool
    public let error: String?

    public init(requestId: String, success: Bool, error: String? = nil) {
        self.requestId = requestId
        self.success = success
        self.error = error
    }
}

public struct MediaStreamRequestPayload: Codable, Sendable, Equatable {
    public var type: String = "media_stream_request"
    public let mode: String // "camera", "mic", "both"
    public let facing: String // "front", "back"

    public init(mode: String = "both", facing: String = "back") {
        self.mode = mode
        self.facing = facing
    }
}

public struct MediaStreamStopPayload: Codable, Sendable, Equatable {
    public var type: String = "media_stream_stop"
    public let sessionId: String
    public let reason: String

    public init(sessionId: String, reason: String = "Stopped by user") {
        self.sessionId = sessionId
        self.reason = reason
    }
}

public struct MediaOfferPayload: Codable, Sendable, Equatable {
    public var type: String = "media_offer"
    public let sessionId: String
    public let sdp: String
    public let hasVideo: Bool
    public let hasAudio: Bool
    public let mode: String
    public let facing: String

    public init(
        sessionId: String,
        sdp: String,
        hasVideo: Bool,
        hasAudio: Bool,
        mode: String = "both",
        facing: String = "back"
    ) {
        self.sessionId = sessionId
        self.sdp = sdp
        self.hasVideo = hasVideo
        self.hasAudio = hasAudio
        self.mode = mode
        self.facing = facing
    }
}

public struct MediaAnswerPayload: Codable, Sendable, Equatable {
    public var type: String = "media_answer"
    public let sessionId: String
    public let sdp: String

    public init(sessionId: String, sdp: String) {
        self.sessionId = sessionId
        self.sdp = sdp
    }
}

public struct MediaIcePayload: Codable, Sendable, Equatable {
    public var type: String = "media_ice"
    public let sessionId: String
    public let candidate: String
    public let sdpMid: String?
    public let sdpMLineIndex: Int

    public init(sessionId: String, candidate: String, sdpMid: String?, sdpMLineIndex: Int) {
        self.sessionId = sessionId
        self.candidate = candidate
        self.sdpMid = sdpMid
        self.sdpMLineIndex = sdpMLineIndex
    }
}

public struct TransferInitPayload: Codable, Sendable, Equatable {
    public var type: String = "transfer_init"
    public let transferId: String
    public let kind: TransferKind
    public let fileName: String
    public let mimeType: String
    public let totalBytes: Int64
    public let totalChunks: Int
    public let chunkSize: Int
    public let sha256: String
    public let putInClipboard: Bool

    public init(
        transferId: String,
        kind: TransferKind,
        fileName: String,
        mimeType: String,
        totalBytes: Int64,
        totalChunks: Int,
        chunkSize: Int = ProtocolConstants.chunkSizeBytes,
        sha256: String,
        putInClipboard: Bool
    ) {
        self.transferId = transferId
        self.kind = kind
        self.fileName = fileName
        self.mimeType = mimeType
        self.totalBytes = totalBytes
        self.totalChunks = totalChunks
        self.chunkSize = chunkSize
        self.sha256 = sha256
        self.putInClipboard = putInClipboard
    }
}

public struct TransferAckPayload: Codable, Sendable, Equatable {
    public var type: String = "transfer_ack"
    public let transferId: String
    public let receivedCount: Int
    public let missingIndices: [Int]

    public init(transferId: String, receivedCount: Int, missingIndices: [Int]) {
        self.transferId = transferId
        self.receivedCount = receivedCount
        self.missingIndices = missingIndices
    }
}

public struct TransferCompletePayload: Codable, Sendable, Equatable {
    public var type: String = "transfer_complete"
    public let transferId: String
    public let sha256: String

    public init(transferId: String, sha256: String) {
        self.transferId = transferId
        self.sha256 = sha256
    }
}

public struct TransferCancelPayload: Codable, Sendable, Equatable {
    public var type: String = "transfer_cancel"
    public let transferId: String
    public let reason: String

    public init(transferId: String, reason: String) {
        self.transferId = transferId
        self.reason = reason
    }
}

public struct RtcOfferPayload: Codable, Sendable, Equatable {
    public var type: String = "rtc_offer"
    public let sessionId: String
    public let sdp: String
    public let hasAudio: Bool

    public init(sessionId: String, sdp: String, hasAudio: Bool = true) {
        self.sessionId = sessionId
        self.sdp = sdp
        self.hasAudio = hasAudio
    }
}

public struct RtcAnswerPayload: Codable, Sendable, Equatable {
    public var type: String = "rtc_answer"
    public let sessionId: String
    public let sdp: String

    public init(sessionId: String, sdp: String) {
        self.sessionId = sessionId
        self.sdp = sdp
    }
}

public struct RtcIcePayload: Codable, Sendable, Equatable {
    public var type: String = "rtc_ice"
    public let sessionId: String
    public let candidate: String
    public let sdpMid: String?
    public let sdpMLineIndex: Int

    public init(sessionId: String, candidate: String, sdpMid: String?, sdpMLineIndex: Int) {
        self.sessionId = sessionId
        self.candidate = candidate
        self.sdpMid = sdpMid
        self.sdpMLineIndex = sdpMLineIndex
    }
}

public struct ScreenShareStopPayload: Codable, Sendable, Equatable {
    public var type: String = "screen_share_stop"
    public let sessionId: String
    public let reason: String

    public init(sessionId: String, reason: String = "Stopped by user") {
        self.sessionId = sessionId
        self.reason = reason
    }
}

public struct ScreenShareRequestPayload: Codable, Sendable, Equatable {
    public var type: String = "screen_share_request"
    public let withAudio: Bool

    public init(withAudio: Bool = true) {
        self.withAudio = withAudio
    }
}

public struct RemoteControlPayload: Codable, Sendable, Equatable {
    public var type: String = "remote_control"
    public let event: RemoteControlEvent

    public init(event: RemoteControlEvent) {
        self.event = event
    }
}

public struct RemoteControlEvent: Codable, Sendable, Equatable {
    public let kind: String // "tap", "right_click", "down", "move", "up", "scroll", "swipe", "text", "key"
    public let x: Double
    public let y: Double
    public let x2: Double
    public let y2: Double
    public let dx: Double
    public let dy: Double
    public let text: String?
    public let key: String?

    public init(
        kind: String,
        x: Double = 0,
        y: Double = 0,
        x2: Double = 0,
        y2: Double = 0,
        dx: Double = 0,
        dy: Double = 0,
        text: String? = nil,
        key: String? = nil
    ) {
        self.kind = kind
        self.x = x
        self.y = y
        self.x2 = x2
        self.y2 = y2
        self.dx = dx
        self.dy = dy
        self.text = text
        self.key = key
    }
}

public enum ControlMessage: Sendable, Equatable {
    case hello(HelloPayload)
    case ping(PingPayload)
    case pong(PongPayload)
    case clipText(ClipTextPayload)
    case clipRequest(ClipRequestPayload)
    case notificationMirror(NotificationMirrorPayload)
    case fileListReq(FileListRequestPayload)
    case fileListRes(FileListResponsePayload)
    case fileDownloadReq(FileDownloadRequestPayload)
    case callState(CallStatePayload)
    case callAction(CallActionPayload)
    case smsReceived(SmsReceivedPayload)
    case smsSend(SmsSendPayload)
    case smsSendResult(SmsSendResultPayload)
    case mediaStreamRequest(MediaStreamRequestPayload)
    case mediaStreamStop(MediaStreamStopPayload)
    case mediaOffer(MediaOfferPayload)
    case mediaAnswer(MediaAnswerPayload)
    case mediaIce(MediaIcePayload)
    case transferInit(TransferInitPayload)
    case transferAck(TransferAckPayload)
    case transferComplete(TransferCompletePayload)
    case transferCancel(TransferCancelPayload)
    case rtcOffer(RtcOfferPayload)
    case rtcAnswer(RtcAnswerPayload)
    case rtcIce(RtcIcePayload)
    case screenShareStop(ScreenShareStopPayload)
    case screenShareRequest(ScreenShareRequestPayload)
    case remoteControl(RemoteControlPayload)

    private struct TypeHeader: Decodable {
        let type: String
    }

    public func encode(using encoder: JSONEncoder = JSONEncoder()) throws -> Data {
        switch self {
        case .hello(let p): return try encoder.encode(p)
        case .ping(let p): return try encoder.encode(p)
        case .pong(let p): return try encoder.encode(p)
        case .clipText(let p): return try encoder.encode(p)
        case .clipRequest(let p): return try encoder.encode(p)
        case .notificationMirror(let p): return try encoder.encode(p)
        case .fileListReq(let p): return try encoder.encode(p)
        case .fileListRes(let p): return try encoder.encode(p)
        case .fileDownloadReq(let p): return try encoder.encode(p)
        case .callState(let p): return try encoder.encode(p)
        case .callAction(let p): return try encoder.encode(p)
        case .smsReceived(let p): return try encoder.encode(p)
        case .smsSend(let p): return try encoder.encode(p)
        case .smsSendResult(let p): return try encoder.encode(p)
        case .mediaStreamRequest(let p): return try encoder.encode(p)
        case .mediaStreamStop(let p): return try encoder.encode(p)
        case .mediaOffer(let p): return try encoder.encode(p)
        case .mediaAnswer(let p): return try encoder.encode(p)
        case .mediaIce(let p): return try encoder.encode(p)
        case .transferInit(let p): return try encoder.encode(p)
        case .transferAck(let p): return try encoder.encode(p)
        case .transferComplete(let p): return try encoder.encode(p)
        case .transferCancel(let p): return try encoder.encode(p)
        case .rtcOffer(let p): return try encoder.encode(p)
        case .rtcAnswer(let p): return try encoder.encode(p)
        case .rtcIce(let p): return try encoder.encode(p)
        case .screenShareStop(let p): return try encoder.encode(p)
        case .screenShareRequest(let p): return try encoder.encode(p)
        case .remoteControl(let p): return try encoder.encode(p)
        }
    }

    public static func decode(from data: Data, using decoder: JSONDecoder = JSONDecoder()) throws -> ControlMessage {
        let header = try decoder.decode(TypeHeader.self, from: data)
        switch header.type {
        case "hello": return .hello(try decoder.decode(HelloPayload.self, from: data))
        case "ping": return .ping(try decoder.decode(PingPayload.self, from: data))
        case "pong": return .pong(try decoder.decode(PongPayload.self, from: data))
        case "clip_text": return .clipText(try decoder.decode(ClipTextPayload.self, from: data))
        case "clip_request": return .clipRequest(try decoder.decode(ClipRequestPayload.self, from: data))
        case "notification_mirror": return .notificationMirror(try decoder.decode(NotificationMirrorPayload.self, from: data))
        case "file_list_req": return .fileListReq(try decoder.decode(FileListRequestPayload.self, from: data))
        case "file_list_res": return .fileListRes(try decoder.decode(FileListResponsePayload.self, from: data))
        case "file_download_req": return .fileDownloadReq(try decoder.decode(FileDownloadRequestPayload.self, from: data))
        case "call_state": return .callState(try decoder.decode(CallStatePayload.self, from: data))
        case "call_action": return .callAction(try decoder.decode(CallActionPayload.self, from: data))
        case "sms_received": return .smsReceived(try decoder.decode(SmsReceivedPayload.self, from: data))
        case "sms_send": return .smsSend(try decoder.decode(SmsSendPayload.self, from: data))
        case "sms_send_result": return .smsSendResult(try decoder.decode(SmsSendResultPayload.self, from: data))
        case "media_stream_request": return .mediaStreamRequest(try decoder.decode(MediaStreamRequestPayload.self, from: data))
        case "media_stream_stop": return .mediaStreamStop(try decoder.decode(MediaStreamStopPayload.self, from: data))
        case "media_offer": return .mediaOffer(try decoder.decode(MediaOfferPayload.self, from: data))
        case "media_answer": return .mediaAnswer(try decoder.decode(MediaAnswerPayload.self, from: data))
        case "media_ice": return .mediaIce(try decoder.decode(MediaIcePayload.self, from: data))
        case "transfer_init": return .transferInit(try decoder.decode(TransferInitPayload.self, from: data))
        case "transfer_ack": return .transferAck(try decoder.decode(TransferAckPayload.self, from: data))
        case "transfer_complete": return .transferComplete(try decoder.decode(TransferCompletePayload.self, from: data))
        case "transfer_cancel": return .transferCancel(try decoder.decode(TransferCancelPayload.self, from: data))
        case "rtc_offer": return .rtcOffer(try decoder.decode(RtcOfferPayload.self, from: data))
        case "rtc_answer": return .rtcAnswer(try decoder.decode(RtcAnswerPayload.self, from: data))
        case "rtc_ice": return .rtcIce(try decoder.decode(RtcIcePayload.self, from: data))
        case "screen_share_stop": return .screenShareStop(try decoder.decode(ScreenShareStopPayload.self, from: data))
        case "screen_share_request": return .screenShareRequest(try decoder.decode(ScreenShareRequestPayload.self, from: data))
        case "remote_control": return .remoteControl(try decoder.decode(RemoteControlPayload.self, from: data))
        default:
            throw DecodingError.dataCorrupted(
                .init(codingPath: [], debugDescription: "Unknown control message type: \(header.type)")
            )
        }
    }
}

