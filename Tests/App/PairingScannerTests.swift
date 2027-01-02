import XCTest

@testable import DaVinci

@MainActor
final class PairingScannerTests: XCTestCase {
    func testScannerAcceptsOnlyOnePairingLink() throws {
        let node = try HostedBoard.unanswered()
        let text = node.endpoint
        var found: [String] = []
        let scanner = PairingScannerViewController { found.append($0) }
        XCTAssertFalse(scanner.accept("https://example.com/"))
        XCTAssertTrue(scanner.accept(text))
        XCTAssertFalse(scanner.accept(text))
        XCTAssertEqual(found, [text])
    }
}
