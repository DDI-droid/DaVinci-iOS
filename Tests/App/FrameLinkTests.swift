import UIKit
import XCTest

@testable import DaVinci

@MainActor
final class FrameLinkTests: XCTestCase {
    /// With no pause between frames UIKit delivers a finger's lift late, and its tap becomes a long press.
    func testAFrameLongerThanItsDisplayUpdateLeavesTheNextUpdateToTouches() throws {
        let updates = try count(eachFrameTaking: 0.04)
        XCTAssertGreaterThan(updates.withFrame, 5)
        XCTAssertGreaterThanOrEqual(updates.without, updates.withFrame - 1)
    }

    /// A busy machine can stop the test in the middle of a frame, so one update in ten may lack its frame.
    func testAShorterFrameComesWithEachDisplayUpdate() throws {
        let updates = try count(eachFrameTaking: 0)
        XCTAssertGreaterThan(updates.withFrame, 5)
        XCTAssertLessThan(updates.without, updates.withFrame / 10 + 1)
    }

    private func count(eachFrameTaking seconds: TimeInterval) throws -> (withFrame: Int, without: Int) {
        let controller = UIViewController()
        let window = try openWindow(showing: controller)
        defer { window.isHidden = true }
        var updates = 0, frames = 0
        let everyUpdate = UIUpdateLink(view: controller.view)
        everyUpdate.addAction(to: .afterUpdateScheduled) { _, _ in updates += 1 }
        everyUpdate.isEnabled = true
        let link = FrameLink(view: controller.view, screen: try XCTUnwrap(window.windowScene).screen) {
            frames += 1
            Thread.sleep(forTimeInterval: seconds)
        }
        RunLoop.main.run(until: Date().addingTimeInterval(2))
        link.stop()
        everyUpdate.isEnabled = false
        return (frames, updates - frames)
    }
}
