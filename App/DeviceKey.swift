import CxxStdlib
import DaVinciBridge
import Foundation

/// This iPad's lasting identity: the private key its connections prove, made on the first launch and kept in the
/// Keychain, so a reinstalled iPad gets its machine element back and a restored backup never makes two iPads one.
/// Beside it, the number of the last launch, which a reinstall keeps too.
struct DeviceKey {
    static let appService = "com.ddidroid.davinci.device"
    static let account = "network-key"
    static let launchAccount = "launch"

    enum Failure: Error, Equatable {
        case notMade
        case launchesUsedUp
    }

    let keychain: Keychain

    init(service: String = DeviceKey.appService) {
        keychain = Keychain(service: service)
    }

    /// The key as PEM text, made on first use.
    func load() throws -> String {
        if let stored = try keychain.read(DeviceKey.account) { return String(decoding: stored, as: UTF8.self) }
        let pem = String(dvb.makeKey())
        guard !pem.isEmpty else { throw Failure.notMade }
        try keychain.write(Data(pem.utf8), DeviceKey.account)
        return pem
    }

    /// The name the main node knows this iPad by.
    static func hash(of pem: String) -> String {
        String(dvb.keyHash(std.string(pem)))
    }

    /// One more than the last launch's number, never 0: a board's pointer numbers carry it above the launch's own count
    /// of contacts, so they are never reused on this iPad, even after a reinstall.
    func nextLaunch() throws -> UInt32 {
        let stored = try keychain.read(DeviceKey.launchAccount) ?? Data()
        let last = stored.reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        guard last < UInt64(UInt32.max) else { throw Failure.launchesUsedUp }
        try keychain.write(withUnsafeBytes(of: (last + 1).littleEndian) { Data($0) }, DeviceKey.launchAccount)
        return UInt32(last + 1)
    }
}
