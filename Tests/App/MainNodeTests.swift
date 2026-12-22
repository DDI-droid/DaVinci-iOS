import XCTest

@testable import DaVinci

final class MainNodeTests: XCTestCase {
    private let key = String(repeating: "0a", count: 32)

    func testAPairingLinkNamesTheMainNodeAndItsKey() throws {
        let link = try XCTUnwrap(URL(string: "davinci://join?address=192.168.1.7:7700&key=\(key.uppercased())"))
        let node = try XCTUnwrap(MainNode(link: link))
        XCTAssertEqual(node.address, "192.168.1.7:7700")
        XCTAssertEqual(node.key, key)
        XCTAssertEqual(node.endpoint, "192.168.1.7:7700#\(key)")
        XCTAssertEqual(MainNode(" \(link.absoluteString)\n"), node)
        XCTAssertEqual(MainNode(node.endpoint), node)
        XCTAssertEqual(MainNode("davinci://join?address=192.168.1.7%3A7700&key=\(key)"), node)
    }

    func testAnythingElseIsNoMainNode() {
        for text in ["", "node.local:7700", "node.local#\(key)", "node.local:0#\(key)", ":7700#\(key)", "node.local:7700#\(key.dropLast())",
                     "davinci://join?address=node.local:7700", "davinci://leave?address=node.local:7700&key=\(key)",
                     "https://join?address=node.local:7700&key=\(key)"] {
            XCTAssertNil(MainNode(text), text)
        }
    }

    func testTheSavedMainNodeIsReadBack() throws {
        let saved = SavedMainNode(service: "com.ddidroid.davinci.device.node-tests")
        defer { try? saved.keychain.removeAll() }
        XCTAssertNil(try saved.load())
        let node = try XCTUnwrap(MainNode(address: "node.local:7700", key: key))
        try saved.save(node)
        XCTAssertEqual(try saved.load(), node)
    }
}
