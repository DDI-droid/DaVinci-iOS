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
        var paired: [PairingLink] = []
        let controller = BoardViewController(opened: nil) { paired.append($0) }
        controller.loadViewIfNeeded()
        XCTAssertEqual(controller.statusText, BoardViewController.unpaired)
        let link = PairingLink(node: try HostedBoard.unanswered(), code: String(repeating: "1f", count: 16))
        controller.pair(withText: "davinci://join?address=\(link.node.address)&code=\(link.code ?? "")&key=\(link.node.key)")
        XCTAssertEqual(paired, [link])
        controller.pair(withText: "not a link")
        XCTAssertEqual(paired, [link])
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
