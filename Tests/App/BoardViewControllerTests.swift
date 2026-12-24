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

    func testWhatIsPastedArrivesAsTextWhetherItWasCopiedAsTextOrAsALink() throws {
        let link = "davinci://join?address=127.0.0.1:9&key=\(String(repeating: "ab", count: 32))"
        for copied in [NSItemProvider(object: link as NSString), NSItemProvider(object: try XCTUnwrap(NSURL(string: link)))] {
            let arrived = expectation(description: "pasted")
            var pasted = ""
            let asking = PasteLinkViewController { text in
                pasted = text
                arrived.fulfill()
            }
            asking.paste(itemProviders: [copied])
            wait(for: [arrived], timeout: 10)
            XCTAssertEqual(pasted, link)
        }
    }
}
