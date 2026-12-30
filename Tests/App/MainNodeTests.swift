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

    func testAPairingLinkHoldsTheCodeThatLetsAnIPadInAndMayLackIt() throws {
        let code = String(repeating: "1F", count: 16)
        let node = try XCTUnwrap(MainNode(address: "192.168.1.7:7700", key: key))
        XCTAssertEqual(PairingLink(" davinci://join?address=\(node.address)&code=\(code)&key=\(key)\n"), PairingLink(node: node, code: code))
        for without in ["davinci://join?address=\(node.address)&key=\(key)", node.endpoint] {
            XCTAssertEqual(PairingLink(without), PairingLink(node: node), without)
        }
        for wrong in ["", String(code.dropLast()), "\(code)0", String(repeating: "x", count: 32)] {
            XCTAssertNil(PairingLink("davinci://join?address=\(node.address)&code=\(wrong)&key=\(key)"), wrong)
        }
        XCTAssertNil(PairingLink("davinci://join?address=\(node.address)&code=\(code)"))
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
        for addresses in ["node.local:7700", "192.168.1.7:7700,[2001:db8::7]:7700,203.0.113.7:7702"] {
            let node = try XCTUnwrap(MainNode(address: addresses, key: key))
            try saved.save(node)
            XCTAssertEqual(try saved.load(), node)
        }
    }
}
