import XCTest

/// What Apple's palette brings up in the app.
@MainActor
final class PaletteUITests: XCTestCase {
    func testAPensPopoverHasItsThicknessOnly() throws {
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

    /// Apple's palette keeps its colours and its wheel although no tool has a choice of colour.
    func testThePalettesColoursAndWheelDoNothing() throws {
        let app = try openPalette()
        let pen = app.buttons["Pen"].firstMatch, before = try XCTUnwrap(pen.value as? String)
        try touch(app.buttons["Red"].firstMatch, "the red swatch")
        let wheel = any("PKPalette-Multicolor-Swatch", in: app)
        for picture in ["palette-wheel", "palette-wheel-again"] {
            try touch(wheel, "the wheel")
            let came = popover(in: app).waitForExistence(timeout: 10)
            try keepPicture(picture)
            XCTAssertFalse(came || app.buttons["Sliders"].exists, picture)
            assertNoWayToType(app)
        }
        XCTAssertTrue(pen.isSelected)
        XCTAssertEqual(pen.value as? String, before)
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
