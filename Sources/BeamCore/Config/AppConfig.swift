import Foundation

public struct SupabaseConfig: Codable, Sendable, Equatable {
    public var supabaseUrl: String
    public var publishableKey: String

    public init(supabaseUrl: String, publishableKey: String) {
        self.supabaseUrl = supabaseUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        self.publishableKey = publishableKey.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var isConfigured: Bool {
        !supabaseUrl.isEmpty &&
        !publishableKey.isEmpty &&
        !supabaseUrl.contains("YOUR_PROJECT_REF") &&
        !publishableKey.contains("YOUR_SUPABASE")
    }

    /// Strict WSS-only Realtime WebSocket endpoint for Phoenix v1.0.0.
    public var realtimeWebSocketURL: URL? {
        guard isConfigured,
              var components = URLComponents(string: supabaseUrl),
              let scheme = components.scheme?.lowercased(),
              scheme == "https",
              let host = components.host, !host.isEmpty else {
            return nil
        }
        components.scheme = "wss"
        components.path = "/realtime/v1/websocket"
        components.queryItems = [
            URLQueryItem(name: "apikey", value: publishableKey),
            URLQueryItem(name: "vsn", value: "1.0.0")
        ]
        return components.url
    }

    public static func loadLocalDefault() -> SupabaseConfig? {
        let candidates: [URL] = [
            Bundle.main.resourceURL?.appendingPathComponent("supabase.local.json"),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("Config/supabase.local.json"),
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
                .appendingPathComponent("BeamLink/config.json")
        ].compactMap { $0 }

        let decoder = JSONDecoder()
        for url in candidates where FileManager.default.fileExists(atPath: url.path) {
            guard let data = try? Data(contentsOf: url),
                  let config = try? decoder.decode(SupabaseConfig.self, from: data),
                  config.isConfigured else {
                continue
            }
            return config
        }
        return nil
    }
}

public enum LiquidGlassStyle: String, Codable, Sendable, CaseIterable {
    case clear = "clear"
    case regular = "regular"
    case off = "off"

    public var displayName: String {
        switch self {
        case .clear: return "Clear (Transparent)"
        case .regular: return "Regular (Auto Adaptive)"
        case .off: return "Off (Classic Solid)"
        }
    }
}

public struct SyncPreferences: Codable, Sendable, Equatable {
    public var autoSyncEnabled: Bool
    public var syncText: Bool
    public var syncImages: Bool
    public var syncFiles: Bool
    public var syncNotifications: Bool
    public var maxAutoSyncMB: Int
    public var maxTransferMB: Int
    public var downloadsFolderPath: String
    public var liquidGlassEnabled: Bool
    public var liquidGlassStyle: LiquidGlassStyle
    public var liquidGlassModularLayout: Bool
    public var liquidGlassTintOpacity: Double
    public var turnUrl: String
    public var turnUsername: String
    public var turnPassword: String

    public init(
        autoSyncEnabled: Bool = true,
        syncText: Bool = true,
        syncImages: Bool = false,
        syncFiles: Bool = true,
        syncNotifications: Bool = false,
        maxAutoSyncMB: Int = 25,
        maxTransferMB: Int = 250,
        downloadsFolderPath: String = SyncPreferences.defaultDownloadsPath,
        liquidGlassEnabled: Bool = true,
        liquidGlassStyle: LiquidGlassStyle = .regular,
        liquidGlassModularLayout: Bool = false,
        liquidGlassTintOpacity: Double = 0.0,
        turnUrl: String = "",
        turnUsername: String = "",
        turnPassword: String = ""
    ) {
        self.autoSyncEnabled = autoSyncEnabled
        self.syncText = syncText
        self.syncImages = syncImages
        self.syncFiles = syncFiles
        self.syncNotifications = syncNotifications
        self.maxAutoSyncMB = maxAutoSyncMB
        self.maxTransferMB = maxTransferMB
        self.downloadsFolderPath = downloadsFolderPath
        self.liquidGlassEnabled = liquidGlassEnabled
        self.liquidGlassStyle = liquidGlassStyle
        self.liquidGlassModularLayout = liquidGlassModularLayout
        self.liquidGlassTintOpacity = liquidGlassTintOpacity
        self.turnUrl = turnUrl
        self.turnUsername = turnUsername
        self.turnPassword = turnPassword
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        autoSyncEnabled = try c.decodeIfPresent(Bool.self, forKey: .autoSyncEnabled) ?? true
        syncText = try c.decodeIfPresent(Bool.self, forKey: .syncText) ?? true
        syncImages = try c.decodeIfPresent(Bool.self, forKey: .syncImages) ?? false
        syncFiles = try c.decodeIfPresent(Bool.self, forKey: .syncFiles) ?? true
        syncNotifications = try c.decodeIfPresent(Bool.self, forKey: .syncNotifications) ?? false
        maxAutoSyncMB = try c.decodeIfPresent(Int.self, forKey: .maxAutoSyncMB) ?? 25
        maxTransferMB = try c.decodeIfPresent(Int.self, forKey: .maxTransferMB) ?? 250
        downloadsFolderPath = try c.decodeIfPresent(String.self, forKey: .downloadsFolderPath) ?? Self.defaultDownloadsPath
        let decodedEnabled = try c.decodeIfPresent(Bool.self, forKey: .liquidGlassEnabled) ?? true
        if let decodedStyle = try c.decodeIfPresent(LiquidGlassStyle.self, forKey: .liquidGlassStyle) {
            liquidGlassStyle = decodedStyle
            liquidGlassEnabled = decodedStyle != .off
        } else {
            liquidGlassStyle = decodedEnabled ? .regular : .off
            liquidGlassEnabled = decodedEnabled
        }
        liquidGlassModularLayout = try c.decodeIfPresent(Bool.self, forKey: .liquidGlassModularLayout) ?? false
        let decodedTint = try c.decodeIfPresent(Double.self, forKey: .liquidGlassTintOpacity) ?? 0.0
        liquidGlassTintOpacity = min(0.35, max(0.0, decodedTint))
        turnUrl = try c.decodeIfPresent(String.self, forKey: .turnUrl) ?? ""
        turnUsername = try c.decodeIfPresent(String.self, forKey: .turnUsername) ?? ""
        turnPassword = try c.decodeIfPresent(String.self, forKey: .turnPassword) ?? ""
    }

    public var maxAutoSyncBytes: Int64 { Int64(max(1, maxAutoSyncMB)) * 1_048_576 }
    public var maxTransferBytes: Int64 { Int64(max(1, maxTransferMB)) * 1_048_576 }

    public static var defaultDownloadsPath: String {
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
        return downloads.appendingPathComponent("BeamLink", isDirectory: true).path
    }
}

public enum ProtocolConstants {
    public static let appVersion = "1.0.0"
    public static let protocolVersion = 1
    public static let pairingPrefix = "BL1-"
    public static let hkdfSalt = "beamlink-v1-salt"
    public static let topicInfo = "beamlink/v1/channel-topic"
    public static let aeadKeyInfo = "beamlink/v1/aead-key"
    public static let macKeyInfo = "beamlink/v1/mac-key"
    public static let eventMessage = "bl_msg"
    public static let eventChunk = "bl_chunk"
    public static let inlineTextLimitBytes = 110_000
    public static let chunkSizeBytes = 98_304 // 96 KB raw -> ~131 KB JSON frame
    public static let localOnlyThresholdBytes: Int64 = 20 * 1_048_576 // 20 MB+ must use local LAN only
    public static let chunkPaceMilliseconds: UInt64 = 45
    public static let replayWindowMs: Int64 = 300_000
    public static let replayCacheCapacity = 512
    public static let ackIntervalChunks = 8
    public static let maxRetransmitRounds = 4
    public static let heartbeatIntervalSeconds: UInt64 = 25
}

