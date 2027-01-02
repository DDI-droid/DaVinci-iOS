import UIKit
import XCTest

@testable import DaVinci

@MainActor
final class HubLayoutTests: XCTestCase {
    func testSavedClustersAreSelectablePilesWithTheirLastBoardNames() throws {
        let nodes = try ["11", "22", "33"].map { try HostedBoard.unanswered(key: $0) }
        let clusters = nodes.enumerated().map { index, node in
            SavedCluster(endpoint: node.endpoint, name: "Room \(index + 1)", boardNames: ["Sketch", "Plan"])
        }
        var selected: MainNode?
        let hub = HubViewController(opened: nil, clusters: clusters, remember: { _ in }, select: { selected = $0 }, pair: { _ in })
        hub.loadViewIfNeeded()
        hub.view.frame = CGRect(x: 0, y: 0, width: 1024, height: 768)
        hub.view.layoutIfNeeded()
        func buttons(in view: UIView) -> [UIButton] {
            (view as? UIButton).map { [$0] } ?? view.subviews.flatMap { buttons(in: $0) }
        }
        let piles = buttons(in: hub.view).filter { $0.accessibilityLabel?.hasPrefix("Room ") == true }
        XCTAssertEqual(piles.count, 3)
        guard piles.count == 3 else { return }
        XCTAssertTrue(piles.allSatisfy { $0.accessibilityLabel?.contains("Sketch, Plan") == true })
        XCTAssertTrue(piles.allSatisfy { $0.bounds.width > 0 && $0.bounds.height > 0 })
        XCTAssertEqual(piles[0].frame.minY, piles[1].frame.minY, accuracy: 0.5)
        piles[1].sendActions(for: .touchUpInside)
        XCTAssertEqual(selected, nodes[1])
    }
}
