import UIKit
import XCTest

@testable import DaVinci

@MainActor
final class BoardViewControllerTests: XCTestCase {
    func testTheLeftEdgeIsKeptForTheEscapeGesture() {
        let controller = BoardViewController(opened: nil) { _ in }
        XCTAssertEqual(controller.preferredScreenEdgesDeferringSystemGestures, .left)
    }

    func testAnUnpairedIPadSaysHowToPairAndPairsWithAPastedLink() throws {
        var paired: [MainNode] = []
        let controller = BoardViewController(opened: nil) { paired.append($0) }
        controller.loadViewIfNeeded()
        XCTAssertEqual(controller.statusText, BoardViewController.unpaired)
        let node = try HostedBoard.unanswered()
        controller.pair(withText: "davinci://join?address=\(node.address)&key=\(node.key)")
        XCTAssertEqual(paired, [node])
        controller.pair(withText: "not a link")
        XCTAssertEqual(paired, [node])
    }
}
