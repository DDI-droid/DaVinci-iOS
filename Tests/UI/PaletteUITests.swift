import XCTest

/// Apple's palette in the app, touched as a person does.
@MainActor
final class PaletteUITests: XCTestCase {
    func testAPensPopoverHasNoWayToType() throws {
        let app = try openPalette()
        try keepPicture("palette")
        try touch(app.buttons["Pen"].firstMatch, "the black pen")
        try wait(for: popover(in: app), "exists == true", "the pen's popover")
        try keepPicture("palette-pen")
        assertNoWayToType(app)
    }

    func testThePalettesOwnMenuHasNoWayToType() throws {
        let app = try openPalette()
        try touch(any("More-Button", in: app), "the palette's menu")
        try wait(for: popover(in: app), "exists == true", "the menu's popover")
        try keepPicture("palette-menu")
        assertNoWayToType(app)
    }

    /// A main node in the test's process says which pen it has from the app.
    func testAChosenColourBecomesTheCoresPenAndALaterStartKeepsIt() throws {
        let red = [0.99, 0.19, 0.26], blue = [0, 0.38, 0.99]
        let node = LiveMainNode()
        defer { node.stop() }
        let app = try openPalette()
        try pair(app, with: node)

        try touch(app.buttons["Red"].firstMatch, "the red beside the tools")
        try wait(for: node, "the red") { isClose($0, to: red) }
        try keepPicture("palette-red")

        // It comes while the picker is open, so each choice starts the palette's wait over.
        try pickABlueInApplesColourPicker(app) {
            try wait(for: node, "the blue from Apple's picker") { isClose($0, to: blue) }
        }
        try keepPicture("palette-blue")

        app.terminate()
        app.launch()
        try wait(for: status("joined", in: app), "exists == true", "the board after another start")
        try touch(app.buttons["Monoline"].firstMatch, "the monoline")
        try wait(for: node, "the monoline's own colour") { $0.count == 3 && !isClose($0, to: blue) }
        try touch(app.buttons["Pen"].firstMatch, "the pen")
        try wait(for: node, "the pen's blue after another start") { isClose($0, to: blue) }
        try keepPicture("palette-blue-after-another-start")
    }

    private func pair(_ app: XCUIApplication, with node: LiveMainNode) throws {
        UIPasteboard.general.string = node.link
        try touch(status("no board yet", in: app), "the status")
        try touch(app.buttons["Pair with link…"].firstMatch, "the menu's link item")
        let paste = any("paste-link", in: app)
        try wait(for: paste, "exists == true AND isEnabled == true", "the paste button")
        paste.tap()
        try wait(for: status("joined", in: app), "exists == true", "the main node's board")
    }

    /// The wheel's first touch may only select it. The blue is the second colour of the grid's sixth row.
    private func pickABlueInApplesColourPicker(_ app: XCUIApplication, whileOpen check: () throws -> Void) throws {
        let wheel = any("PKPalette-Multicolor-Swatch", in: app), grid = app.buttons["Grid"].firstMatch
        try touch(wheel, "the wheel")
        if !grid.waitForExistence(timeout: 5) { try touch(wheel, "the wheel, selected") }
        try wait(for: grid, "exists == true AND isHittable == true", "Apple's colour picker")
        let tab = grid.frame, cell = (app.buttons["Sliders"].firstMatch.frame.maxX - tab.minX) / 12
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: tab.minX + 1.5 * cell, dy: tab.maxY + 15 + 5.5 * cell)).tap()
        try check()
        try keepPicture("palette-picker")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.7)).tap()
        try wait(for: grid, "exists == false", "the picker's end")
    }

    private func wait(for node: LiveMainNode, _ what: String, pen isRight: @escaping ([Double]) -> Bool) throws {
        let came = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in isRight(node.pen.map(\.doubleValue)) }, object: nil)
        guard XCTWaiter.wait(for: [came], timeout: 30) != .completed else { return }
        try keepPicture("failed-\(type(of: self))")
        XCTFail("the core's pen never had \(what): \(node.pen)")
    }

    private func status(_ text: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func openPalette() throws -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DAVINCI_PALETTE_SECONDS"] = "600"
        app.launch()
        try wait(for: app.buttons["Object Eraser"].firstMatch, "exists == true", "the palette")
        return app
    }

    private func any(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    /// Known by its kind or by PencilKit's names for what it holds.
    private func popover(in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "elementType == %lu OR identifier IN {'Thickness Picker', 'Auto-minimize-Switch'}",
                                                             XCUIElement.ElementType.popover.rawValue)).firstMatch
    }

    private func assertNoWayToType(_ app: XCUIApplication) {
        XCTAssertEqual(app.colorWells.count + app.textFields.count + app.textViews.count + app.searchFields.count + app.keyboards.count, 0)
    }
}

private func isClose(_ colour: [Double], to wanted: [Double]) -> Bool {
    colour.count == wanted.count && zip(colour, wanted).allSatisfy { abs($0 - $1) < 0.1 }
}
