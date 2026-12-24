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
        delegate.pairing.start(link: nil, bundled: nil)

        weak var unpaired: BoardViewController?
        autoreleasepool {
            unpaired = window.rootViewController as? BoardViewController
            unpaired?.askForLink()
        }
        XCTAssertTrue(wait { unpaired?.presentedViewController is PasteLinkViewController && unpaired?.presentedViewController?.isBeingPresented == false })

        try autoreleasepool { delegate.pairing.join(try HostedBoard.unanswered()) }
        XCTAssertNotNil(delegate.pairing.host)
        XCTAssertNil(window.rootViewController?.presentedViewController)
        XCTAssertTrue(wait { unpaired == nil })
    }
}
