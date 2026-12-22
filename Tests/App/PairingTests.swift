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
        pairing.join(node)
        XCTAssertEqual(pairing.host?.node, node)
        XCTAssertEqual(try SavedMainNode(service: rig.service).load(), node)
    }

    func testTheLinkWinsOverTheSavedMainNodeAndThatOverTheBuilds() throws {
        let rig = try HostedBoard("pairing-order-tests")
        defer { rig.remove() }
        let bundled = try HostedBoard.unanswered(key: "11"), linked = try HostedBoard.unanswered(key: "22")
        for (link, expected) in [(nil, bundled), (linked, linked), (nil, linked)] {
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
        pairing.start(link: try HostedBoard.unanswered(), bundled: nil)
        let first = try XCTUnwrap(pairing.host)

        pairing.join(try HostedBoard.unanswered(port: 10))
        XCTAssertTrue(pairing.host === first)
        XCTAssertEqual(first.node.address, "127.0.0.1:10")
        XCTAssertEqual(try SavedMainNode(service: rig.service).load(), first.node)
        XCTAssertEqual(shown.count, 1)

        pairing.join(try HostedBoard.unanswered(key: "cd"))
        XCTAssertFalse(pairing.host === first)
        XCTAssertTrue(first.isSuspended)
        XCTAssertEqual(shown.count, 2)
    }
}
