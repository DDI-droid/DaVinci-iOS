import XCTest

@MainActor
final class ScreensUITests: XCTestCase {
    func testHubPairingBoardsAndCluster() throws {
        continueAfterFailure = false
        let node = LiveMainNode()
        defer { node.stop() }
        UIPasteboard.general.string = node.linkWithCode()
        let app = XCUIApplication()
        app.launch()
        let skip = app.buttons["Skip"]
        if skip.waitForExistence(timeout: 2) { skip.tap() }
        try wait(for: app.buttons["Pair a cluster"], "exists == true AND isHittable == true", "the Hub")
        try keepPicture("hub")
        try touch(app.buttons["Pair a cluster"], "pair a cluster")
        let paste = app.descendants(matching: .any)["paste-link"].firstMatch
        try wait(for: paste, "exists == true AND isEnabled == true", "the paste button")
        try keepPicture("pairing")
        XCTAssertEqual(app.textFields.count + app.textViews.count + app.keyboards.count, 0)
        paste.tap()
        let cluster = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Cluster'")).firstMatch
        try touch(cluster, "the paired cluster")
        try wait(for: app.buttons["+  New board"], "exists == true", "the cluster boards")
        try keepPicture("cluster-boards")
        try touch(app.buttons["View cluster devices"], "the cluster devices")
        try keepPicture("cluster")
        try touch(app.buttons["Add a node"], "add a node")
        try keepPicture("add-node")
        try touch(app.buttons["Back to boards"], "back to boards")
        try touch(app.buttons["+  New board"], "new board")
        try wait(for: app.buttons["Back to boards"], "exists == true", "the board")
        try keepPicture("board")
        try touch(app.buttons["Back to boards"], "back from board")
        try wait(for: app.buttons["+  New board"], "exists == true", "the cluster's boards again")
        try keepPicture("boards-after-create")
    }
}
