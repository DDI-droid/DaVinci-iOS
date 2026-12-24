import XCTest

/// The app as a person uses it, by touch, on a simulator where no main node answers.
@MainActor
final class PairingUITests: XCTestCase {
    private let patience: TimeInterval = 30

    func testTheLinkIsPastedWithOneButtonAndNoKeyboard() throws {
        continueAfterFailure = false
        UIPasteboard.general.string = "davinci://join?address=127.0.0.1:10&key=\(String(repeating: "ab", count: 32))"
        let app = XCUIApplication()
        app.launch()
        try touch(app.buttons.matching(NSPredicate(format: "label CONTAINS 'no board yet'")).firstMatch, "the status")
        try touch(app.buttons["Pair with link…"].firstMatch, "the menu's link item")

        let paste = app.descendants(matching: .any)["paste-link"].firstMatch
        try wait(for: paste, "exists == true AND isEnabled == true", "the paste button")
        try keepPicture("pair-with-link")
        XCTAssertEqual(app.textFields.count + app.textViews.count + app.keyboards.count, 0)

        paste.tap()
        let dialed = app.buttons.matching(NSPredicate(format: "label CONTAINS '127.0.0.1:10 '")).firstMatch
        try wait(for: dialed, "exists == true", "the pasted address in the status")
        XCTAssertFalse(paste.exists)
        try keepPicture("pair-with-link-pasted")
    }

    private func touch(_ element: XCUIElement, _ name: String) throws {
        try wait(for: element, "exists == true AND isHittable == true", name)
        element.tap()
    }

    private func wait(for element: XCUIElement, _ state: String, _ name: String) throws {
        let reached = XCTNSPredicateExpectation(predicate: NSPredicate(format: state), object: element)
        guard XCTWaiter.wait(for: [reached], timeout: patience) != .completed else { return }
        try keepPicture("failed-pairing")
        XCTFail("\(name) never came: \(XCUIApplication().debugDescription)")
    }

    private func keepPicture(_ name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["DAVINCI_PICTURES"] else { return }
        let pictures = URL(fileURLWithPath: folder, isDirectory: true)
        try FileManager.default.createDirectory(at: pictures, withIntermediateDirectories: true)
        try XCUIScreen.main.screenshot().pngRepresentation.write(to: pictures.appendingPathComponent("\(name).png"))
    }
}
