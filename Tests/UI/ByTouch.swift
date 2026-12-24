import XCTest

/// What the tests that use the app as a person does share.
@MainActor
extension XCTestCase {
    func touch(_ element: XCUIElement, _ name: String) throws {
        try wait(for: element, "exists == true AND isHittable == true", name)
        element.tap()
    }

    func wait(for element: XCUIElement, _ state: String, _ name: String) throws {
        let reached = XCTNSPredicateExpectation(predicate: NSPredicate(format: state), object: element)
        guard XCTWaiter.wait(for: [reached], timeout: 30) != .completed else { return }
        try keepPicture("failed-\(type(of: self))")
        XCTFail("\(name) never came: \(XCUIApplication().debugDescription)")
    }

    func keepPicture(_ name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["DAVINCI_PICTURES"] else { return }
        let pictures = URL(fileURLWithPath: folder, isDirectory: true)
        try FileManager.default.createDirectory(at: pictures, withIntermediateDirectories: true)
        try XCUIScreen.main.screenshot().pngRepresentation.write(to: pictures.appendingPathComponent("\(name).png"))
    }
}
