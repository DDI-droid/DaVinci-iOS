import Foundation
import Security

/// This iPad's lasting id: 64 random bits in the Keychain, readable after the first unlock and never moved to another
/// device or synced, so a reinstalled iPad is recognised and a restored backup never makes two iPads one device.
/// Beside it, the number of the last launch of a board, which a reinstall keeps too.
struct DeviceKey {
    static let appService = "com.ddidroid.davinci.device"
    static let account = "device-key"
    static let launchAccount = "launch"

    enum Failure: Error, Equatable {
        case keychain(OSStatus)
        case random(OSStatus)
        case launchesUsedUp
    }

    let service: String

    init(service: String = DeviceKey.appService) {
        self.service = service
    }

    /// The stored key, made on first use.
    func load() throws -> UInt64 {
        if let key = try read(DeviceKey.account) { return key }
        let key = try fresh()
        let status = add(key, DeviceKey.account)
        if status == errSecDuplicateItem, let stored = try read(DeviceKey.account) { return stored }
        guard status == errSecSuccess else { throw Failure.keychain(status) }
        return key
    }

    /// One more than the last launch's number, never 0: a board's pointer numbers carry it above the launch's own count
    /// of contacts, so they are never reused on this iPad, even after a reinstall.
    func nextLaunch() throws -> UInt32 {
        let last = try read(DeviceKey.launchAccount) ?? 0
        guard last < UInt64(UInt32.max) else { throw Failure.launchesUsedUp }
        let next = last + 1
        var status = SecItemUpdate(query(DeviceKey.launchAccount) as CFDictionary, [kSecValueData as String: data(next)] as CFDictionary)
        if status == errSecItemNotFound { status = add(next, DeviceKey.launchAccount) }
        guard status == errSecSuccess else { throw Failure.keychain(status) }
        return UInt32(next)
    }

    /// Deletes the key and the launch number.
    func remove() throws {
        let everything: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
        let status = SecItemDelete(everything as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure.keychain(status) }
    }

    /// The stored key's attributes, such as its accessibility.
    func attributes() throws -> [String: Any] {
        var match = query(DeviceKey.account)
        match[kSecReturnAttributes as String] = true
        match[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: CFTypeRef?
        let status = SecItemCopyMatching(match as CFDictionary, &found)
        guard status == errSecSuccess, let attributes = found as? [String: Any] else { throw Failure.keychain(status) }
        return attributes
    }

    private func query(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    private func data(_ value: UInt64) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }

    private func add(_ value: UInt64, _ account: String) -> OSStatus {
        var item = query(account)
        item[kSecValueData as String] = data(value)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil)
    }

    private func read(_ account: String) throws -> UInt64? {
        var match = query(account)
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
