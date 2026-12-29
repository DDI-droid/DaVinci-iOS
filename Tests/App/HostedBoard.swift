import UIKit
import XCTest

@testable import DaVinci

/// What a test opens boards with: its own Keychain service and folder, and a browser it answers for itself.
@MainActor
final class HostedBoard {
    let service: String
    let files: AppFiles
    let browser = StubBrowser()
    private let base: URL

    init(_ name: String) throws {
        service = "com.ddidroid.davinci.device.\(name)"
        base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        files = try AppFiles(base: base)
        try Keychain(service: service).removeAll()
    }

    func open(_ node: MainNode) -> Result<BoardHost, Error> { open(PairingLink(node: node)) }

    func open(_ link: PairingLink) -> Result<BoardHost, Error> {
        BoardHost.open(link, service: service, files: files, browser: browser)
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

extension XCTestCase {
    /// A window with this controller, until the test hides it.
    @MainActor
    func openWindow(showing controller: UIViewController?) throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        return window
    }

    @MainActor
    func wait(until done: () -> Bool) -> Bool {
        let latest = Date().addingTimeInterval(10)
        while !autoreleasepool(invoking: done), Date() < latest { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        return autoreleasepool(invoking: done)
    }
}

/// Advertises what the test says instead of Bonjour.
@MainActor
final class StubBrowser: NodeBrowser {
    private var changed: (@MainActor ([AdvertisedNode]) -> Void)?
    private var listed: [AdvertisedNode] = []
    var isRunning: Bool { changed != nil }

    func start(_ changed: @escaping @MainActor ([AdvertisedNode]) -> Void) {
        self.changed = changed
        if !listed.isEmpty { changed(listed) }
    }

    func stop() { changed = nil }

    /// A node that moves is listed as before, so Bonjour says nothing.
    func advertise(key: String, at address: String, moved: Bool = false) {
        listed = [AdvertisedNode(key: key) { found in found(address) }]
        if !moved { changed?(listed) }
    }
}
