import Foundation
import Security

/// Small wrapper over generic-password items, shared with the notification extension.
nonisolated enum Keychain {
    static let service = "foretop.servers"

    private static func query(_ account: String) -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecUseDataProtectionKeychain: true,
        ]
    }

    @discardableResult
    static func set(_ value: some Encodable, for account: String) -> Bool {
        guard let data = try? JSONEncoder().encode(value) else { return false }
        let attributes: [CFString: Any] = [
            kSecValueData: data,
            // Readable after first unlock so notifications can be decrypted on the lock screen,
            // and never copied to another device or an iCloud backup.
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let status = SecItemUpdate(query(account) as CFDictionary, attributes as CFDictionary)
        if status == errSecSuccess { return true }
        return SecItemAdd(query(account).merging(attributes) { $1 } as CFDictionary, nil) == errSecSuccess
    }

    static func get<T: Decodable>(_ type: T.Type, for account: String) -> T? {
        var request = query(account)
        request[kSecReturnData] = true
        request[kSecMatchLimit] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    static func remove(_ account: String) {
        SecItemDelete(query(account) as CFDictionary)
    }
}

/// Server list shared between the app and its extension.
nonisolated enum ProfileStore {
    static var groupID: String {
        "group." + (Bundle.main.object(forInfoDictionaryKey: "AppBundleID") as? String ?? "de.robinferch.foretop")
    }
    static var defaults: UserDefaults { UserDefaults(suiteName: groupID) ?? .standard }
    private static let key = "servers"

    static func load() -> [ServerProfile] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([ServerProfile].self, from: data)) ?? []
    }

    static func save(_ profiles: [ServerProfile]) {
        defaults.set(try? JSONEncoder().encode(profiles), forKey: key)
    }

    static func secrets(for id: UUID) -> ServerSecrets {
        Keychain.get(ServerSecrets.self, for: id.uuidString) ?? ServerSecrets()
    }

    @discardableResult
    static func setSecrets(_ secrets: ServerSecrets, for id: UUID) -> Bool {
        Keychain.set(secrets, for: id.uuidString)
    }

    static func removeSecrets(for id: UUID) {
        Keychain.remove(id.uuidString)
    }
}
