import Foundation

public enum ConnectionState: String, Sendable, Equatable {
    case unconfigured = "Not Configured"
    case unpaired = "Not Paired"
    case connecting = "Connecting..."
    case connected = "Connected"
    case local = "Connected (Local)"
    case reconnecting = "Reconnecting..."
    case error = "Error"
}

public struct PairedDevice: Identifiable, Sendable, Equatable {
    public let id: String
    public var name: String
    public var platform: String
    public var appVersion: String
    public var capabilities: [String]
    public var lastSeen: Date
    public var isOnline: Bool

    public init(
        id: String,
        name: String,
        platform: String,
        appVersion: String,
        capabilities: [String],
        lastSeen: Date = Date(),
        isOnline: Bool = true
    ) {
        self.id = id
        self.name = name
        self.platform = platform
        self.appVersion = appVersion
        self.capabilities = capabilities
        self.lastSeen = lastSeen
        self.isOnline = isOnline
    }
}

public enum TransferDirection: String, Sendable {
    case incoming
    case outgoing
}

public enum TransferStatus: Sendable, Equatable {
    case inProgress
    case completed
    case cancelled(String)
    case failed(String)
}

public struct TransferRecord: Identifiable, Sendable, Equatable {
    public let id: String
    public let direction: TransferDirection
    public let kind: TransferKind
    public let fileName: String
    public let mimeType: String
    public let totalBytes: Int64
    public var transferredBytes: Int64
    public var status: TransferStatus
    public var localFilePath: String?
    public var textPreview: String?
    public let createdAt: Date

    public init(
        id: String,
        direction: TransferDirection,
        kind: TransferKind,
        fileName: String,
        mimeType: String,
        totalBytes: Int64,
        transferredBytes: Int64 = 0,
        status: TransferStatus = .inProgress,
        localFilePath: String? = nil,
        textPreview: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.direction = direction
        self.kind = kind
        self.fileName = fileName
        self.mimeType = mimeType
        self.totalBytes = totalBytes
        self.transferredBytes = transferredBytes
        self.status = status
        self.localFilePath = localFilePath
        self.textPreview = textPreview
        self.createdAt = createdAt
    }

    public var progress: Double {
        guard totalBytes > 0 else { return status == .completed ? 1.0 : 0.0 }
        return min(1.0, max(0.0, Double(transferredBytes) / Double(totalBytes)))
    }
}

