import XCTest

@testable import DaVinci

@MainActor
final class PairingTests: XCTestCase {
    private var shown: [Pairing.Opened?] = []

    private func makePairing(_ rig: HostedBoard) -> Pairing {
        Pairing(saved: SavedMainNode(service: rig.service), open: rig.open, show: { [unowned self] in self.shown.append($0) })
    }

    func testAnUnpairedIPadShowsNoBoardUntilALinkPairsIt() throws {
        let rig = try HostedBoard("pairing-tests")
        defer { rig.remove() }
        let pairing = makePairing(rig)
        pairing.start(link: nil, bundled: nil)
        XCTAssertEqual(shown.count, 1)
        XCTAssertNil(shown[0])
        XCTAssertNil(pairing.host)

        let node = try HostedBoard.unanswered()
        pairing.join(PairingLink(node: node))
        XCTAssertEqual(pairing.host?.node, node)
        XCTAssertEqual(try SavedMainNode(service: rig.service).load(), node)
    }

    func testTheLinkWinsOverTheSavedMainNodeAndThatOverTheBuilds() throws {
        let rig = try HostedBoard("pairing-order-tests")
        defer { rig.remove() }
        let bundled = try HostedBoard.unanswered(key: "11"), linked = try HostedBoard.unanswered(key: "22")
        for (link, expected) in [(nil, bundled), (PairingLink(node: linked), linked), (nil, linked)] {
            let launch = makePairing(rig)
            launch.start(link: link, bundled: bundled)
            XCTAssertEqual(launch.host?.node, expected)
            launch.host?.close()
        }
    }

    func testALinkToTheSameMainNodeMovesTheOpenBoardAndAnotherOneReplacesIt() throws {
        let rig = try HostedBoard("pairing-switch-tests")
        defer { rig.remove() }
        let pairing = makePairing(rig)
        pairing.start(link: PairingLink(node: try HostedBoard.unanswered()), bundled: nil)
        let first = try XCTUnwrap(pairing.host)

        pairing.join(PairingLink(node: try HostedBoard.unanswered(port: 10)))
        XCTAssertTrue(pairing.host === first)
        XCTAssertEqual(first.node.address, "127.0.0.1:10")
        XCTAssertEqual(try SavedMainNode(service: rig.service).load(), first.node)
        XCTAssertEqual(shown.count, 1)

        pairing.join(PairingLink(node: try HostedBoard.unanswered(key: "cd")))
        XCTAssertFalse(pairing.host === first)
        XCTAssertTrue(first.isSuspended)
        XCTAssertEqual(shown.count, 2)
    }

    func testOpeningAnotherClusterCanFailWithoutClosingTheCurrentOne() throws {
        let rig = try HostedBoard("pairing-open-failure-tests")
        defer { rig.remove() }
        let first = try HostedBoard.unanswered(), other = try HostedBoard.unanswered(key: "cd")
        let pairing = Pairing(saved: SavedMainNode(service: rig.service), open: { link in
            if link.node.key == other.key { return .failure(NSError(domain: "test", code: 1)) }
            return rig.open(link)
        }, show: { [unowned self] in self.shown.append($0) })
        pairing.start(link: PairingLink(node: first), bundled: nil)
        let original = try XCTUnwrap(pairing.host)
        guard case .failed = pairing.join(PairingLink(node: other)) else { return XCTFail("expected opening to fail") }
        XCTAssertTrue(pairing.host === original)
        XCTAssertFalse(original.isSuspended)
        XCTAssertEqual(try SavedMainNode(service: rig.service).load(), first)
        XCTAssertEqual(shown.count, 1)
    }

    /// As a person does who reads away from home that the cluster can't be reached.
    func testALinkAtTheStartGoesInFrontOfTheAddressesTheSameMainNodeHasNamed() throws {
        let rig = try HostedBoard("pairing-start-tests"), saved = SavedMainNode(service: rig.service)
        defer { rig.remove() }
        try saved.save(answering(at: 9, 11))
        let pairing = makePairing(rig)
        pairing.start(link: PairingLink(node: try answering(at: 10)), bundled: nil)
        XCTAssertEqual(pairing.host?.node, try answering(at: 10, 9, 11))
        XCTAssertEqual(try saved.load(), try answering(at: 10, 9, 11))
    }

    func testALinkWhileTheBoardIsOpenGoesInFrontOfTheAddressesTheSameMainNodeHasNamed() throws {
        let rig = try HostedBoard("pairing-open-tests"), saved = SavedMainNode(service: rig.service)
        defer { rig.remove() }
        try saved.save(answering(at: 9, 11))
        let pairing = makePairing(rig)
        pairing.start(link: nil, bundled: nil)
        // The second one names an address that it has already.
        for (link, all) in [(try answering(at: 10), try answering(at: 10, 9, 11)), (try answering(at: 9), try answering(at: 9, 10, 11))] {
            pairing.join(PairingLink(node: link))
            XCTAssertEqual(pairing.host?.node, all)
            XCTAssertEqual(pairing.host?.address, link.address)
            XCTAssertEqual(try saved.load(), all)
        }
    }

    private func answering(at ports: Int...) throws -> MainNode {
        let addresses = ports.map { "127.0.0.1:\($0)" }.joined(separator: ",")
        return try XCTUnwrap(MainNode(address: addresses, key: String(repeating: "ab", count: 32)))
    }

    /// The board opens with the first link's code, and gets the second's while it is open.
    func testALinksCodeIsNeitherSavedNorShown() throws {
        let rig = try HostedBoard("pairing-code-tests"), code = String(repeating: "1f", count: 16)
        defer { rig.remove() }
        let pairing = makePairing(rig)
        for port in [9, 10] {
            let node = try HostedBoard.unanswered(port: port)
            pairing.join(PairingLink(node: node, code: code))
            let host = try XCTUnwrap(pairing.host), screen = BoardViewController(opened: .success(host)) { _ in }
            XCTAssertTrue(wait {
                host.displayTick()
                return !host.problem.isEmpty && host.address == node.address
            }, host.problem)
            XCTAssertFalse(screen.statusText.contains(code), screen.statusText)
            let saved = try XCTUnwrap(Keychain(service: rig.service).read(SavedMainNode.account))
            XCTAssertEqual(String(decoding: saved, as: UTF8.self), node.endpoint)
        }
        let files = try XCTUnwrap(FileManager.default.enumerator(at: rig.files.root, includingPropertiesForKeys: nil)).compactMap { $0 as? URL }
        XCTAssertFalse(files.isEmpty)
        for file in files where !file.hasDirectoryPath { XCTAssertNil(try Data(contentsOf: file).range(of: Data(code.utf8)), file.path) }
    }
}
