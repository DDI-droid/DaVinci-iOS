import XCTest

/// Apple's palette in the app, touched as a person does.
@MainActor
final class PaletteUITests: XCTestCase {
    func testAPensPopoverHasNoWayToType() throws {
        let app = try openPalette()
        try keepPicture("palette")
        try touch(app.buttons["Pen"].firstMatch, "the pen")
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

    /// The palette's time is longer than the slowest step here, and each popover stays open for longer than that time.
    func testThePaletteStaysWhileSomethingIsOpenOverItAndHidesAfterwards() throws {
        let longer: TimeInterval = 45
        let app = try openPalette(leftAlone: 30)
        let picker = try openApplesColourPicker(app)
        XCTAssertFalse(picker.waitForNonExistence(timeout: longer), "Apple's colour picker went with the palette")
        try keepPicture("palette-picker-after-its-time")
        touchBeside(app)
        try wait(for: picker, "exists == false", "the picker's end")

        try touch(app.buttons["Pen"].firstMatch, "the pen")
        let thickness = popover(in: app)
        try wait(for: thickness, "exists == true", "the pen's popover")
        XCTAssertFalse(thickness.waitForNonExistence(timeout: longer), "the pen's popover went with the palette")
        touchBeside(app)
        try wait(for: thickness, "exists == false", "the popover's end")

        let eraser = app.buttons["Object Eraser"].firstMatch
        XCTAssertTrue(eraser.exists, "the palette hid with the popover")
        XCTAssertTrue(eraser.waitForNonExistence(timeout: longer), "the palette stayed")
    }

    /// A main node in the test's process says which pen it has from the app.
    func testAChosenColourBecomesTheCoresPenAndALaterStartKeepsIt() throws {
        let red = [0.99, 0.19, 0.26], blue = [0, 0.38, 0.99]
        let node = LiveMainNode()
        defer { node.stop() }
        let app = try openPalette(node: node)

        let deadline = Date().addingTimeInterval(30)
        try choose("Red", in: app, by: deadline)
        try wait(for: node, "the red", by: deadline) { isClose($0, to: red) }
        try keepPicture("palette-red")

        // It comes while the picker is open, so each choice starts the palette's wait over.
        try pickABlueInApplesColourPicker(app) {
            try wait(for: node, "the blue from Apple's picker") { isClose($0, to: blue) }
        }
        try keepPicture("palette-blue")

        app.terminate()
        app.launch()
        try openClusterBoard(app)
        try wait(for: status("joined", in: app), "exists == true", "the board after another start")
        try touch(app.buttons["Monoline"].firstMatch, "the monoline")
        try wait(for: node, "the monoline's own colour") { $0.count == 3 && !isClose($0, to: blue) }
        try touch(app.buttons["Pen"].firstMatch, "the pen")
        try wait(for: node, "the pen's blue after another start") { isClose($0, to: blue) }
        try keepPicture("palette-blue-after-another-start")
    }

    /// The simulator has no Pencil, and iPadOS lets a finger draw there.
    func testALineDrawnWithAFingerStaysOnTheMainNodeInTheChosenColour() throws {
        let node = LiveMainNode()
        defer { node.stop() }
        let app = try openPalette(node: node)
        try choose("Red", in: app)

        app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.3))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.35)))
        let came = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in !node.strokes.isEmpty }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [came], timeout: 30), .completed, "the line never reached the main node")
        XCTAssertEqual(node.strokes.count, 1)
        XCTAssertTrue(node.strokes.allSatisfy { isClose($0.map(\.doubleValue), to: [0.99, 0.19, 0.26]) }, "\(node.strokes)")
    }

    /// The simulator has no Pencil, and iPadOS lets a finger draw there.
    func testALineCircledWithTheLassoFollowsTheFingerAlsoOnTheMainNode() throws {
        let node = LiveMainNode()
        defer { node.stop() }
        let app = try openPalette(node: node)
        let board = app.frame.size
        let at = { (x: Double, y: Double) in app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)) }
        at(0.35, 0.3).press(forDuration: 0.05, thenDragTo: at(0.65, 0.3))
        try wait("the line on the main node") { node.places.count == 1 }
        let start = try XCTUnwrap(node.places.first).cgPointValue

        try showPalette(app)
        let lasso = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'lasso'")).firstMatch
        try touch(lasso, "the lasso") { node.pen.isEmpty }
        try keepPicture("palette-lasso")
        let loop = (0...48).map { step in
            let turn = 2 * Double.pi * Double(step) / 48
            return NSValue(cgPoint: CGPoint(x: board.width * (0.5 + 0.3 * cos(turn)), y: board.height * (0.3 + 0.08 * sin(turn))))
        }
        XCTAssertTrue(drawWithOneFinger(loop))
        try wait("what the loop goes around") { node.selected == 1 }

        at(0.5, 0.3).press(forDuration: 0.05, thenDragTo: at(0.6, 0.5))
        try wait("the line in its new place") {
            guard let now = node.places.first?.cgPointValue else { return false }
            return hypot(now.x - start.x - 0.1 * board.width, now.y - start.y - 0.2 * board.height) < 1
        }
        XCTAssertEqual(node.places.count, 1)

        try showPalette(app)
        try touch(app.buttons["Pen"].firstMatch, "the pen") { !node.pen.isEmpty }
        try wait("the end of the selection") { node.selected == 0 }
    }

    /// The board's background comes from the main node, so only the app's own drawing can bring it to the screen.
    func testTheAppDrawsTheBoardOnceItHasJoined() throws {
        let node = LiveMainNode()
        defer { node.stop() }
        let app = try openPalette(node: node)
        node.makeBoardsGreen()

        let deadline = Date().addingTimeInterval(30)
        var middle = middleOfTheScreen()
        while middle[1] < middle[0] + 0.4 || middle[1] < middle[2] + 0.4 {
            guard Date() < deadline else {
                try keepPicture("failed-\(type(of: self))")
                return XCTFail("the board never turned green: \(middle)")
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            middle = middleOfTheScreen()
        }
    }

    /// The red, green and blue of the pixel there.
    private func middleOfTheScreen() -> [Double] {
        guard let picture = XCUIScreen.main.screenshot().image.cgImage, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return [0, 0, 0] }
        let size = CGSize(width: picture.width, height: picture.height)
        var pixel = [UInt8](repeating: 0, count: 4)
        pixel.withUnsafeMutableBytes { bytes in
            CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                .draw(picture, in: CGRect(origin: CGPoint(x: -size.width / 2, y: -size.height / 2), size: size))
        }
        return pixel.prefix(3).map { Double($0) / 255 }
    }

    private func pair(_ app: XCUIApplication, with node: LiveMainNode) throws {
        UIPasteboard.general.string = node.link
        try touch(app.buttons["Pair a cluster"], "pair a cluster")
        let paste = any("paste-link", in: app)
        try wait(for: paste, "exists == true AND isEnabled == true", "the paste button")
        paste.tap()
        try wait(for: paste, "exists == false", "the end of pairing")
        try openClusterBoard(app)
        try wait(for: status("joined", in: app), "exists == true", "the main node's board")
    }

    private func openClusterBoard(_ app: XCUIApplication) throws {
        let skip = app.buttons["Skip"]
        if skip.waitForExistence(timeout: 2) { skip.tap() }
        let cluster = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Cluster'")).firstMatch
        try touch(cluster, "the cluster")
        let newBoard = app.buttons["+  New board"]
        try wait(for: newBoard, "exists == true AND isHittable == true", "the boards")
        let existing = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Untitled'")).firstMatch
        if existing.waitForExistence(timeout: 5) { existing.tap() } else { newBoard.tap() }
    }

    private func showPalette(_ app: XCUIApplication) throws {
        try touch(status("joined", in: app), "the status")
        try touch(app.buttons["Tools"].firstMatch, "the menu's tools")
        try wait(for: app.buttons["Object Eraser"].firstMatch, "exists == true", "the palette")
    }

    /// The first touch may choose nothing.
    private func touch(_ tool: XCUIElement, _ name: String, until isChosen: @escaping () -> Bool) throws {
        let deadline = Date().addingTimeInterval(30)
        repeat {
            try touch(tool, name)
            if comes(isChosen, within: 5) { return }
        } while Date() < deadline
        try keepPicture("failed-\(type(of: self))")
        XCTFail("\(name) was never chosen: \(XCUIApplication().debugDescription)")
    }

    private func wait(_ what: String, until isThere: @escaping () -> Bool) throws {
        if comes(isThere, within: 30) { return }
        try keepPicture("failed-\(type(of: self))")
        XCTFail("never came: \(what)")
    }

    private func comes(_ isThere: @escaping () -> Bool, within seconds: TimeInterval) -> Bool {
        let came = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in isThere() }, object: nil)
        return XCTWaiter.wait(for: [came], timeout: seconds) == .completed
    }

    /// The first touch may choose nothing. The cell of a chosen colour is selected.
    private func choose(_ colour: String, in app: XCUIApplication, by deadline: Date = Date().addingTimeInterval(30)) throws {
        let swatch = app.buttons[colour].firstMatch, cell = app.cells.containing(.button, identifier: colour).firstMatch
        repeat {
            try touch(swatch, "\(colour) beside the tools")
            let chosen = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND isSelected == true"), object: cell)
            if XCTWaiter.wait(for: [chosen], timeout: 5) == .completed { return }
        } while Date() < deadline
        try keepPicture("failed-\(type(of: self))")
        XCTFail("the palette never showed \(colour) as chosen: \(app.debugDescription)")
    }

    /// The wheel's first touch may only select it. The picker is known by the button of its grid.
    private func openApplesColourPicker(_ app: XCUIApplication) throws -> XCUIElement {
        let wheel = any("PKPalette-Multicolor-Swatch", in: app), grid = app.buttons["Grid"].firstMatch
        try touch(wheel, "the wheel")
        if !grid.waitForExistence(timeout: 5) { try touch(wheel, "the wheel, selected") }
        try wait(for: grid, "exists == true AND isHittable == true", "Apple's colour picker")
        return grid
    }

    /// Closes what is open over the palette.
    private func touchBeside(_ app: XCUIApplication) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.7)).tap()
    }

    /// The blue is the second colour of the grid's sixth row.
    private func pickABlueInApplesColourPicker(_ app: XCUIApplication, whileOpen check: () throws -> Void) throws {
        let grid = try openApplesColourPicker(app)
        let tab = grid.frame, cell = (app.buttons["Sliders"].firstMatch.frame.maxX - tab.minX) / 12
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: tab.minX + 1.5 * cell, dy: tab.maxY + 15 + 5.5 * cell)).tap()
        try check()
        try keepPicture("palette-picker")
        touchBeside(app)
        try wait(for: grid, "exists == false", "the picker's end")
    }

    private func wait(for node: LiveMainNode, _ what: String, by deadline: Date = Date().addingTimeInterval(30),
                      pen isRight: @escaping ([Double]) -> Bool) throws {
        let came = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in isRight(node.pen.map(\.doubleValue)) }, object: nil)
        guard XCTWaiter.wait(for: [came], timeout: deadline.timeIntervalSinceNow) != .completed else { return }
        try keepPicture("failed-\(type(of: self))")
        XCTFail("the core's pen never had \(what): \(node.pen)")
    }

    private func status(_ text: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func openPalette(leftAlone seconds: Int = 600, node supplied: LiveMainNode? = nil) throws -> XCUIApplication {
        continueAfterFailure = false
        let node = supplied ?? LiveMainNode()
        if supplied == nil { addTeardownBlock { node.stop() } }
        let app = XCUIApplication()
        app.launchEnvironment["DAVINCI_PALETTE_SECONDS"] = "\(seconds)"
        app.launch()
        let skip = app.buttons["Skip"]
        if skip.waitForExistence(timeout: 2) { skip.tap() }
        try pair(app, with: node)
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
