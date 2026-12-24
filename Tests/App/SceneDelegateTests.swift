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

        try autoreleasepool { delegate.pairing.join(try HostedBoard.unanswered()) }
        XCTAssertNotNil(delegate.pairing.host)
        XCTAssertTrue(wait { unpaired == nil }, "the old screen stayed; the paste button stayed: \(asking != nil)")
        XCTAssertTrue(wait { asking == nil })
        XCTAssertNotNil(window.rootViewController as? BoardViewController)
        XCTAssertNil(window.rootViewController?.presentedViewController)
    }
}
