import Foundation
import Security

/// This iPad's lasting id: 64 random bits in the Keychain, readable after the first unlock and never moved to another
/// device or synced, so a reinstalled iPad is recognised and a restored backup never makes two iPads one device.
struct DeviceKey {
    static let appService = "com.ddidroid.davinci.device"
    static let account = "device-key"

    enum Failure: Error, Equatable {
        case keychain(OSStatus)
        case random(OSStatus)
    }

    let service: String

    init(service: String = DeviceKey.appService) {
        self.service = service
    }

    /// The stored key, made on first use.
    func load() throws -> UInt64 {
        if let key = try read() { return key }
        let key = try fresh()
        var item = query
        item[kSecValueData as String] = withUnsafeBytes(of: key.littleEndian) { Data($0) }
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        if status == errSecDuplicateItem, let stored = try read() { return stored }
        guard status == errSecSuccess else { throw Failure.keychain(status) }
        return key
    }

    func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure.keychain(status) }
    }

    /// The stored item's attributes, such as its accessibility.
    func attributes() throws -> [String: Any] {
        var match = query
        match[kSecReturnAttributes as String] = true
        match[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: CFTypeRef?
        let status = SecItemCopyMatching(match as CFDictionary, &found)
        guard status == errSecSuccess, let attributes = found as? [String: Any] else { throw Failure.keychain(status) }
        return attributes
    }

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: DeviceKey.account,
        ]
    }

    private func read() throws -> UInt64? {
        var match = query
        match[kSecReturnData as String] = true
        match[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: CFTypeRef?
        let status = SecItemCopyMatching(match as CFDictionary, &found)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = found as? Data, data.count == MemoryLayout<UInt64>.size else {
            throw Failure.keychain(status == errSecSuccess ? errSecDecode : status)
        }
        return UInt64(littleEndian: data.withUnsafeBytes { $0.loadUnaligned(as: UInt64.self) })
    }

    /// Nonzero, since the node refuses a key of 0.
    private func fresh() throws -> UInt64 {
        var key: UInt64 = 0
        while key == 0 {
            let status = withUnsafeMutableBytes(of: &key) { SecRandomCopyBytes(kSecRandomDefault, $0.count, $0.baseAddress!) }
            guard status == errSecSuccess else { throw Failure.random(status) }
        }
        return key
    }
}
