import Foundation
import Security

/// One service's items in this iPad's Keychain: readable after the first unlock, never synced or moved to another
/// device, and kept when the app is deleted.
struct Keychain {
    struct Failure: Error, Equatable {
        let status: OSStatus
    }

    let service: String

    func read(_ account: String) throws -> Data? {
        try find(account, kSecReturnData) as? Data
    }

    /// The item's attributes, such as its accessibility.
    func attributes(_ account: String) throws -> [String: Any]? {
        try find(account, kSecReturnAttributes) as? [String: Any]
    }

    func write(_ data: Data, _ account: String) throws {
        var status = SecItemUpdate(query(account) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = query(account)
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    func removeAll() throws {
        let everything: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
        let status = SecItemDelete(everything as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure(status: status) }
    }

    private func query(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    private func find(_ account: String, _ wanted: CFString) throws -> CFTypeRef? {
        var match = query(account)
        match[wanted as String] = true
        match[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: CFTypeRef?
        let status = SecItemCopyMatching(match as CFDictionary, &found)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw Failure(status: status) }
        return found
    }
}
