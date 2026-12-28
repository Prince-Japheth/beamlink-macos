import BeamCore
import Foundation

/// Stores BeamLink state in a user-private POSIX 0600 JSON file inside
/// ~/Library/Application Support/BeamLink/ (dir 0700).
///
/// Ad-hoc signed macOS builds change cdhash on every rebuild, causing the legacy
/// login Keychain to repeatedly prompt "Always Allow" for every stored item even
/// after approval. Keeping state in a 0600 user-only file eliminates those prompts
/// permanently while keeping data unreadable to other local users.
public final class KeychainStore: @unchecked Sendable {
    private let lock = NSLock()
    private let storeDir: URL
    private let storeFile: URL

    private struct StoreState: Codable {
        var deviceId: String?
        var masterSecretBase64: String?
        var supabaseConfig: SupabaseConfig?
        var preferences: SyncPreferences?
    }

    public init(service: String = "com.beamlink.macos") {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("BeamLink", isDirectory: true)
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".beamlink", isDirectory: true)
        self.storeDir = base
        self.storeFile = base.appendingPathComponent("store.json")
    }

    public func loadOrCreateDeviceId() -> String {
        var state = readState()
        if let existing = state.deviceId, !existing.isEmpty {
            return existing
        }
        let created = "mac-\(UUID().uuidString.lowercased())"
        state.deviceId = created
        writeState(state)
        return created
    }

    public func loadMasterSecret() -> Data? {
        guard let b64 = readState().masterSecretBase64,
              let data = Data(base64Encoded: b64),
              data.count == 32 else {
            return nil
        }
        return data
    }

    public func saveMasterSecret(_ data: Data) {
        var state = readState()
        state.masterSecretBase64 = data.base64EncodedString()
        writeState(state)
    }

    public func deleteMasterSecret() {
        var state = readState()
        state.masterSecretBase64 = nil
        writeState(state)
    }

    public func loadSupabaseConfig() -> SupabaseConfig? {
        readState().supabaseConfig
    }

    public func saveSupabaseConfig(_ config: SupabaseConfig) {
        var state = readState()
        state.supabaseConfig = config
        writeState(state)
    }

    public func loadPreferences() -> SyncPreferences {
        readState().preferences ?? SyncPreferences()
    }

    public func savePreferences(_ prefs: SyncPreferences) {
        var state = readState()
        state.preferences = prefs
        writeState(state)
    }

    private func readState() -> StoreState {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: storeFile),
              let decoded = try? JSONDecoder().decode(StoreState.self, from: data) else {
            return StoreState()
        }
        return decoded
    }

    private func writeState(_ state: StoreState) {
        lock.lock()
        defer { lock.unlock() }
        let fm = FileManager.default
        try? fm.createDirectory(
            at: storeDir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(state) else { return }
        try? data.write(to: storeFile, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: storeFile.path)
    }
}
