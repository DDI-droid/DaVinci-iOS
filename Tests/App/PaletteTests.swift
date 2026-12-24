import PencilKit
import XCTest

@testable import DaVinci

@MainActor
final class PaletteTests: XCTestCase {
    /// A pen of the palette, and what the core draws with once it is picked.
    private struct Ink {
        let name: String
        let type: PKInkingTool.InkType
        let red, green, blue: Int
        var thinning: Float = 0
        var opacity: Float = 1

        var colour: [Float] { [red, green, blue].map { Float($0) / 255 } }
    }

    private static let inks = [
        Ink(name: "black-pen", type: .pen, red: 0, green: 0, blue: 0, thinning: BoardTool.penThinning),
        Ink(name: "blue-pen", type: .pen, red: 21, green: 126, blue: 251, thinning: BoardTool.penThinning),
        Ink(name: "red-pen", type: .pen, red: 252, green: 49, blue: 66, thinning: BoardTool.penThinning),
        Ink(name: "green-pen", type: .pen, red: 30, green: 158, blue: 62, thinning: BoardTool.penThinning),
        Ink(name: "black-monoline", type: .monoline, red: 0, green: 0, blue: 0),
        Ink(name: "yellow-marker", type: .marker, red: 254, green: 208, blue: 48, opacity: BoardTool.markerOpacity),
        Ink(name: "pink-marker", type: .marker, red: 255, green: 79, blue: 163, opacity: BoardTool.markerOpacity),
    ]

    private lazy var board = BoardView(frame: .zero)

    /// Saves under a name of its own, so the app's own choice stays.
    private func makePalette(saving name: String = UUID().uuidString) -> Palette {
        Palette(view: board, autosave: name) { _ in }
    }

    private func assertSame(_ found: [Float], _ expected: [Float], _ what: String, line: UInt = #line) {
        XCTAssertEqual(found.count, expected.count, what, line: line)
        for (a, b) in zip(found, expected) { XCTAssertEqual(a, b, accuracy: 0.004, what, line: line) }
    }

    private func colour(of item: PKToolPickerItem) throws -> [Float] {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
        let ink = try XCTUnwrap(item as? PKToolPickerInkingItem).inkingTool
        XCTAssertTrue(ink.color.getRed(&red, green: &green, blue: &blue, alpha: nil))
        return [red, green, blue].map { Float($0) }
    }

    func testThePaletteOffersTheseToolsAndNoChoiceOfColour() throws {
        let items = makePalette().picker.toolItems
        XCTAssertEqual(items.dropLast().map { $0.identifier }, PaletteTests.inks.map { $0.name })
        for (item, ink) in zip(items, PaletteTests.inks) {
            let offered = try XCTUnwrap(item as? PKToolPickerInkingItem)
            XCTAssertEqual(offered.inkingTool.inkType, ink.type, ink.name)
            XCTAssertFalse(offered.allowsColorSelection, ink.name)
            assertSame(try colour(of: item), ink.colour, ink.name)
        }
        XCTAssertEqual((items.last as? PKToolPickerEraserItem)?.eraserTool.eraserType, .vector)
    }

    func testEachToolReachesTheCoreAsItsBrush() throws {
        let rig = try HostedBoard("palette-brush-tests")
        defer { rig.remove() }
        let host = try rig.open(HostedBoard.unanswered()).get()
        let controller = BoardViewController(opened: .success(host)) { _ in }
        controller.loadViewIfNeeded()
        let palette = try XCTUnwrap(controller.palette)
        defer { palette.picker.selectedToolItemIdentifier = "black-pen" }
        for (item, ink) in zip(palette.picker.toolItems, PaletteTests.inks) {
            palette.picker.selectedToolItemIdentifier = item.identifier
            let pen = try XCTUnwrap(host.pen, ink.name)
            assertSame([pen.red, pen.green, pen.blue, pen.opacity, pen.thinning], ink.colour + [ink.opacity, ink.thinning], ink.name)
            XCTAssertEqual(pen.size, Float(try XCTUnwrap(item as? PKToolPickerInkingItem).inkingTool.width), ink.name)
        }
        palette.picker.selectedToolItemIdentifier = try XCTUnwrap(palette.picker.toolItems.last).identifier
        XCTAssertNil(host.pen)
    }

    func testTheFirstStartPicksTheBlackPenAndLaterOnesTheToolUsedLast() {
        let name = UUID().uuidString
        let first = makePalette(saving: name).picker
        XCTAssertEqual(first.selectedToolItemIdentifier, "black-pen")
        first.selectedToolItemIdentifier = "blue-pen"
        XCTAssertEqual(makePalette(saving: name).picker.selectedToolItemIdentifier, "blue-pen")
    }

    func testAColourSavedByAnEarlierBuildDoesNotComeBack() throws {
        let name = UUID().uuidString
        let purple: [Float] = [0.5, 0, 0.5]
        func earlierBuild(penColour: UIColor) -> PKToolPicker {
            let picker = PKToolPicker(toolItems: [
                PKToolPickerInkingItem(type: .pen, color: penColour), PKToolPickerInkingItem(type: .marker), PKToolPickerEraserItem(type: .vector),
            ])
            picker.stateAutosaveName = name
            return picker
        }
        let earlier = earlierBuild(penColour: .purple)
        earlier.selectedToolItemIdentifier = earlier.toolItems[1].identifier
        assertSame(try colour(of: earlierBuild(penColour: .black).toolItems[0]), purple, "the earlier build's own pen")

        for (item, ink) in zip(makePalette(saving: name).picker.toolItems, PaletteTests.inks) {
            assertSame(try colour(of: item), ink.colour, ink.name)
        }
    }

    func testInksBecomePensOfTheBoardsOwnInk() {
        let red = UIColor(red: 1, green: 0, blue: 0, alpha: 1)
        XCTAssertEqual(BoardTool(PKInkingTool(.pen, color: red, width: 5)),
                       .pen(.init(size: 5, thinning: BoardTool.penThinning, red: 1, green: 0, blue: 0, opacity: 1)))
        guard case .pen(let marker)? = BoardTool(PKInkingTool(.marker, color: red, width: 20)) else { return XCTFail("a marker is a pen") }
        XCTAssertEqual(marker.thinning, 0)
        XCTAssertEqual(marker.opacity, BoardTool.markerOpacity)
    }

    func testTheObjectEraserErasesEntitiesAndThePixelEraserCutsStrokes() {
        XCTAssertEqual(BoardTool(PKEraserTool(.vector)), .entityEraser)
        XCTAssertEqual(BoardTool(PKEraserTool(.bitmap, width: 20)), .strokeEraser(radius: 10))
        XCTAssertNil(BoardTool(PKLassoTool()))
    }

    func testThePaletteShowsWhenTheBoardOpensAndHidesWhenItIsTouched() throws {
        let rig = try HostedBoard("palette-tests")
        defer { rig.remove() }
        let host = try rig.open(HostedBoard.unanswered()).get()
        let controller = BoardViewController(opened: .success(host)) { _ in }
        let window = try openWindow(showing: controller)
        defer { window.isHidden = true }

        let palette = try XCTUnwrap(controller.palette)
        XCTAssertTrue(wait { palette.isShown })
        controller.view.touchesBegan([UITouch()], with: nil)
        XCTAssertFalse(palette.isShown)
        palette.show()
        XCTAssertTrue(palette.isShown)
    }

    func testThePaletteHidesWhenItIsLeftAlone() throws {
        let controller = UIViewController()
        let view = BoardView(frame: .zero)
        controller.view = view
        let window = try openWindow(showing: controller)
        defer { window.isHidden = true }

        var used: [BoardTool] = []
        let palette = Palette(view: view, leftAlone: 0.3) { used.append($0) }
        // The picker may also announce the tool it restored.
        XCTAssertFalse(used.isEmpty)
        palette.show()
        XCTAssertTrue(palette.isShown)
        XCTAssertTrue(wait { !palette.isShown })
    }
}
