import Foundation
import KDECore
import Security

public final class KeychainStore: @unchecked Sendable {
    private let service: String
    private let lock = NSLock()
    private let fallbackDir: URL

    public init(service: String = "com.kdeonline.macos") {
        self.service = service
        self.fallbackDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("KDEOnline", isDirectory: true)
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".kdeonline", isDirectory: true)
    }

    public func loadOrCreateDeviceId() -> String {
        if let existing = loadString(account: "device_id"), !existing.isEmpty {
            return existing
        }
        let created = "mac-\(UUID().uuidString.lowercased())"
        saveString(created, account: "device_id")
        return created
    }

    public func loadMasterSecret() -> Data? {
        loadData(account: "master_secret")
    }

    public func saveMasterSecret(_ data: Data) {
        saveData(data, account: "master_secret")
    }

    public func deleteMasterSecret() {
        deleteData(account: "master_secret")
    }

    public func loadSupabaseConfig() -> SupabaseConfig? {
        guard let data = loadData(account: "supabase_config") else { return nil }
        return try? JSONDecoder().decode(SupabaseConfig.self, from: data)
    }

    public func saveSupabaseConfig(_ config: SupabaseConfig) {
        if let data = try? JSONEncoder().encode(config) {
            saveData(data, account: "supabase_config")
        }
    }

    public func loadPreferences() -> SyncPreferences {
        guard let data = loadData(account: "sync_preferences"),
              let prefs = try? JSONDecoder().decode(SyncPreferences.self, from: data) else {
            return SyncPreferences()
        }
        return prefs
    }

    public func savePreferences(_ prefs: SyncPreferences) {
        if let data = try? JSONEncoder().encode(prefs) {
            saveData(data, account: "sync_preferences")
        }
    }

    private func loadString(account: String) -> String? {
        guard let data = loadData(account: account) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func saveString(_ value: String, account: String) {
        saveData(Data(value.utf8), account: account)
    }

    private func loadData(account: String) -> Data? {
        lock.lock()
        defer { lock.unlock() }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data {
            return data
        }
        return nil
    }

    private func saveData(_ data: Data, account: String) {
        lock.lock()
        defer { lock.unlock() }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        var addQuery = query
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(addQuery as CFDictionary, nil)
    }

    private func deleteData(account: String) {
        lock.lock()
        defer { lock.unlock() }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}

