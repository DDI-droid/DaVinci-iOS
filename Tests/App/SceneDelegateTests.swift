import UIKit
import XCTest

@testable import DaVinci

@MainActor
final class SceneDelegateTests: XCTestCase {
    func testALinkOpenedOverThePasteButtonTakesItAwayWithTheOldScreen() throws {
        let rig = try HostedBoard("scene-tests")
        defer { rig.remove() }
        let delegate = SceneDelegate()
        let window = try openWindow(showing: nil)
        defer { window.isHidden = true }
        delegate.window = window
        delegate.pairing = Pairing(saved: SavedMainNode(service: rig.service), open: rig.open, show: { [unowned delegate] in delegate.show($0) })
        autoreleasepool { delegate.pairing.start(link: nil, bundled: nil) }

        weak var first: UIViewController?
        autoreleasepool {
            first = window.rootViewController
            XCTAssertNotNil(first)
            delegate.show(nil)
        }
        XCTAssertTrue(wait { first == nil }, "a screen with nothing over it stayed")

        weak var unpaired: BoardViewController?
        weak var asking: UIViewController?
        autoreleasepool {
            unpaired = window.rootViewController as? BoardViewController
            unpaired?.askForLink()
            asking = unpaired?.presentedViewController
        }
        XCTAssertTrue(wait { asking is PasteLinkViewController && asking?.viewIfLoaded?.window != nil && asking?.isBeingPresented == false })

        try autoreleasepool { delegate.join(PairingLink(node: try HostedBoard.unanswered())) }
        XCTAssertTrue(wait { delegate.pairing.host != nil })
        XCTAssertTrue(wait { unpaired == nil }, "the old screen stayed; the paste button stayed: \(asking != nil)")
        XCTAssertTrue(wait { asking == nil })
        XCTAssertNotNil(window.rootViewController as? BoardViewController)
        XCTAssertNil(window.rootViewController?.presentedViewController)
    }

    func testALinkForTheSameMainNodeClosesThePasteButtonAndKeepsTheScreen() throws {
        let rig = try HostedBoard("scene-same-node-tests")
        defer { rig.remove() }
        let delegate = SceneDelegate()
        let window = try openWindow(showing: nil)
        defer { window.isHidden = true }
        delegate.window = window
        delegate.pairing = Pairing(saved: SavedMainNode(service: rig.service), open: rig.open, show: { [unowned delegate] in delegate.show($0) })
        delegate.pairing.start(link: PairingLink(node: try HostedBoard.unanswered()), bundled: nil)
        let screen = try XCTUnwrap(window.rootViewController as? BoardViewController)
        screen.askForLink()
        XCTAssertTrue(wait { screen.presentedViewController?.viewIfLoaded?.window != nil && screen.presentedViewController?.isBeingPresented == false })

        delegate.join(PairingLink(node: try HostedBoard.unanswered(port: 10)))
        XCTAssertTrue(wait { screen.presentedViewController == nil }, "the paste button stayed")
        XCTAssertTrue(wait { delegate.pairing.host?.node.address == "127.0.0.1:10" })
        XCTAssertTrue(window.rootViewController === screen)
    }
}
