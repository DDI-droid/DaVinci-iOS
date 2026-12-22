import XCTest

@testable import DaVinci

@MainActor
final class NodeFinderTests: XCTestCase {
    func testItLooksAgainUntilStoppedSoANodeThatMovedIsFound() {
        let key = String(repeating: "ab", count: 32)
        let browser = StubBrowser()
        var found: [String] = []
        let finder = NodeFinder(key: key, browser: browser, again: 0.1) { found.append($0) }
        finder.start()
        browser.advertise(key: key, at: "10.0.0.1:7700")
        XCTAssertEqual(found, ["10.0.0.1:7700"])

        browser.advertise(key: key, at: "10.0.0.2:7700", moved: true)
        XCTAssertEqual(found.last, "10.0.0.1:7700")
        RunLoop.main.run(until: Date().addingTimeInterval(1))
        XCTAssertEqual(found.last, "10.0.0.2:7700")

        finder.stop()
        XCTAssertFalse(browser.isRunning)
        let count = found.count
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertEqual(found.count, count)
    }
}
