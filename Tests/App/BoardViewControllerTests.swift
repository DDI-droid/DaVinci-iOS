import UIKit
import XCTest

@testable import DaVinci

final class BoardViewControllerTests: XCTestCase {
    private struct NotOpened: Error {}

    @MainActor
    func testTheLeftEdgeIsKeptForTheEscapeGesture() {
        let controller = BoardViewController(opened: .failure(NotOpened()))
        XCTAssertEqual(controller.preferredScreenEdgesDeferringSystemGestures, .left)
    }
}
