import XCTest

@testable import DaVinci

/// What a test opens boards with: its own Keychain service and folder, and a browser it answers for itself.
@MainActor
final class HostedBoard {
    let service: String
    let files: BoardFiles
    let browser = StubBrowser()
    private let base: URL

    init(_ name: String) throws {
        service = "com.ddidroid.davinci.device.\(name)"
        base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        files = try BoardFiles(base: base)
        try Keychain(service: service).removeAll()
    }

    func open(_ node: MainNode) -> Result<BoardHost, Error> {
        BoardHost.open(node, service: service, files: files, browser: browser)
    }

    func remove() {
        try? Keychain(service: service).removeAll()
        try? FileManager.default.removeItem(at: base)
    }

    /// Nothing answers at these ports.
    static func unanswered(port: Int = 9, key: String = "ab") throws -> MainNode {
        try XCTUnwrap(MainNode(address: "127.0.0.1:\(port)", key: String(repeating: key, count: 32)))
    }
}

/// Advertises what the test says instead of Bonjour.
@MainActor
final class StubBrowser: NodeBrowser {
    private var changed: (@MainActor ([AdvertisedNode]) -> Void)?
    private(set) var stops = 0

    func start(_ changed: @escaping @MainActor ([AdvertisedNode]) -> Void) { self.changed = changed }

    func stop() {
        changed = nil
        stops += 1
    }

    func advertise(key: String, at address: String) {
        changed?([AdvertisedNode(key: key) { found in found(address) }])
    }
}
