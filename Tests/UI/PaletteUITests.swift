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

    /// A main node in the test's process says which colour each stroke reached it with.
    func testTheNextStrokeHasTheChosenColourAndALaterStartKeepsIt() throws {
        let node = LiveMainNode(shaders: try XCTUnwrap(Bundle(for: PaletteUITests.self).resourcePath))
        defer { node.stop() }
        let app = try openPalette()
        try pair(app, with: node)

        try touch(app.buttons["Red"].firstMatch, "the red beside the tools")
        try keepPicture("palette-red")
        try drawAStroke(at: 0.3, in: app, for: node, red: 0.99, green: 0.19, blue: 0.26, picture: "stroke-red")

        try touch(status("joined", in: app), "the status")
        try touch(app.buttons["Pens and erasers"].firstMatch, "the menu's palette item")
        try pickABlueInApplesColourPicker(app)
        try drawAStroke(at: 0.4, in: app, for: node, red: 0, green: 0.38, blue: 0.99, picture: "stroke-blue")

        app.terminate()
        app.launch()
        try wait(for: status("joined", in: app), "exists == true", "the board after another start")
        try drawAStroke(at: 0.5, in: app, for: node, red: 0, green: 0.38, blue: 0.99, picture: "stroke-blue-after-another-start")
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
    private func pickABlueInApplesColourPicker(_ app: XCUIApplication) throws {
        let wheel = any("PKPalette-Multicolor-Swatch", in: app), grid = app.buttons["Grid"].firstMatch
        try touch(wheel, "the wheel")
        if !grid.waitForExistence(timeout: 5) { try touch(wheel, "the wheel, selected") }
        try wait(for: grid, "exists == true AND isHittable == true", "Apple's colour picker")
        let tab = grid.frame, cell = (app.buttons["Sliders"].firstMatch.frame.maxX - tab.minX) / 12
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: tab.minX + 1.5 * cell, dy: tab.maxY + 15 + 5.5 * cell)).tap()
        try keepPicture("palette-picker")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.7)).tap()
        try wait(for: grid, "exists == false", "the picker's end")
    }

    /// By finger, which draws unless iPadOS is set to draw with the Pencil only.
    private func drawAStroke(at height: CGFloat, in app: XCUIApplication, for node: LiveMainNode, red: CGFloat, green: CGFloat,
                             blue: CGFloat, picture: String) throws {
        let before = node.strokes.count
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: height))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: height + 0.05)))
        let came = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in node.strokes.count > before }, object: nil)
        let arrived = XCTWaiter.wait(for: [came], timeout: 30) == .completed
        try keepPicture(picture)
        XCTAssertTrue(arrived, "\(picture) never reached the main node")
        let colour = String(describing: node.strokes.last)
        var hadRed: CGFloat = -1, hadGreen: CGFloat = -1, hadBlue: CGFloat = -1
        node.strokes.last?.getRed(&hadRed, green: &hadGreen, blue: &hadBlue, alpha: nil)
        for (had, chosen) in [(hadRed, red), (hadGreen, green), (hadBlue, blue)] {
            XCTAssertEqual(had, chosen, accuracy: 0.1, "\(picture): \(colour)")
        }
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
