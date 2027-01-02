import XCTest

@MainActor
final class OpeningUITests: XCTestCase {
    func testOpeningPlaysOnceAndLeavesTheHub() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-openingSeen", "NO"]
        app.launch()
        let opening = app.descendants(matching: .any)["opening-fluid"].firstMatch
        try wait(for: opening, "exists == true", "the opening animation")
        try keepPicture("opening-drop")
        Thread.sleep(forTimeInterval: 0.7)
        try keepPicture("opening-burst")
        Thread.sleep(forTimeInterval: 0.7)
        try keepPicture("opening-title")
        try wait(for: app.buttons["Pair a cluster"], "exists == true AND isHittable == true", "the Hub after the opening")
        XCTAssertFalse(app.buttons["Skip"].exists)
        app.terminate()
        app.launchArguments = []
        app.launch()
        try wait(for: app.buttons["Pair a cluster"], "exists == true AND isHittable == true", "the Hub on another launch")
        XCTAssertFalse(app.buttons["Skip"].exists)
    }

    func testOpeningCanBeSkipped() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-openingSeen", "NO"]
        app.launch()
        try touch(app.buttons["Skip"], "skip the opening")
        try wait(for: app.buttons["Pair a cluster"], "exists == true AND isHittable == true", "the Hub after skipping")
        app.terminate()
        app.launchArguments = []
        app.launch()
        try wait(for: app.buttons["Pair a cluster"], "exists == true AND isHittable == true", "the Hub after another launch")
        XCTAssertFalse(app.buttons["Skip"].exists)
    }
}
