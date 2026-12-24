import XCTest

/// Apple's palette in the app: nothing in it picks a colour or brings up the keyboard.
@MainActor
final class PaletteUITests: XCTestCase {
    func testAPensPopoverHasItsThicknessOnly() throws {
        let app = try openPalette()
        try keepPicture("palette")
        try touch(app.buttons["Pen"].firstMatch, "the black pen")
        try wait(for: any("Thickness Picker", in: app), "exists == true", "the pen's popover")
        try keepPicture("palette-pen")
        assertNoColourOrKeyboard(app)
    }

    func testThePalettesOwnMenuHasNoColourOrKeyboard() throws {
        let app = try openPalette()
        try touch(any("More-Button", in: app), "the palette's menu")
        try wait(for: any("Auto-minimize-Switch", in: app), "exists == true", "the menu's switch")
        try keepPicture("palette-menu")
        assertNoColourOrKeyboard(app)
    }

    private func openPalette() throws -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DAVINCI_PALETTE_SECONDS"] = "600"
        app.launch()
        try wait(for: app.buttons["Eraser"].firstMatch, "exists == true", "the palette")
        return app
    }

    private func any(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func assertNoColourOrKeyboard(_ app: XCUIApplication) {
        XCTAssertFalse(any("PKPalette-Multicolor-Swatch", in: app).exists)
        XCTAssertEqual(app.colorWells.count + app.textFields.count + app.textViews.count + app.searchFields.count + app.keyboards.count, 0)
    }
}
