import PencilKit
import XCTest

@testable import DaVinci

@MainActor
final class PaletteTests: XCTestCase {
    func testThePaletteOffersThreeInksWithAChoiceOfColourTheEraserAndTheLasso() throws {
        let items = Palette(view: BoardView(frame: .zero)) { _ in }.picker.toolItems
        let inks = items.compactMap { $0 as? PKToolPickerInkingItem }
        XCTAssertEqual(inks.map { $0.inkingTool.inkType }, [.pen, .monoline, .marker])
        XCTAssertTrue(inks.allSatisfy { $0.allowsColorSelection })
        XCTAssertEqual(items.count, 5)
        XCTAssertEqual(items.compactMap { ($0 as? PKToolPickerEraserItem)?.eraserTool.eraserType }, [.vector])
        XCTAssertTrue(items.last is PKToolPickerLassoItem)
    }

    func testEachToolReachesTheCoreAsItsBrush() throws {
        let rig = try HostedBoard("palette-brush-tests")
        defer { rig.remove() }
        let host = try rig.open(HostedBoard.unanswered()).get()
        let controller = BoardViewController(opened: .success(host)) { _ in }
        controller.loadViewIfNeeded()
        let picker = try XCTUnwrap(controller.palette).picker
        defer { picker.selectedToolItemIdentifier = picker.toolItems[0].identifier }
        for item in picker.toolItems {
            picker.selectedToolItemIdentifier = item.identifier
            guard let ink = (item as? PKToolPickerInkingItem)?.inkingTool else {
                XCTAssertNil(host.pen, item.identifier)
                continue
            }
            XCTAssertEqual(host.pen.map(BoardTool.pen), BoardTool(ink), item.identifier)
        }
    }

    func testEachChoiceStartsTheWaitToHideOver() throws {
        let controller = UIViewController()
        let view = BoardView(frame: .zero)
        controller.view = view
        let window = try openWindow(showing: controller)
        defer { window.isHidden = true }

        let palette = Palette(view: view, leftAlone: 2) { _ in }
        let tools = palette.picker.toolItems.map { $0.identifier }
        defer { palette.picker.selectedToolItemIdentifier = tools[0] }
        palette.show()
        for tool in [tools[1], tools[2], tools[1]] {
            RunLoop.main.run(until: Date().addingTimeInterval(1))
            palette.picker.selectedToolItemIdentifier = tool
        }
        XCTAssertTrue(palette.isShown)
        XCTAssertTrue(wait { !palette.isShown })
    }

    func testInksBecomePensOfTheBoardsOwnInk() {
        let red = UIColor(red: 1, green: 0, blue: 0, alpha: 1)
        XCTAssertEqual(BoardTool(PKInkingTool(.pen, color: red, width: 5)),
                       .pen(.init(size: 5, thinning: BoardTool.penThinning, red: 1, green: 0, blue: 0, opacity: 1)))
        guard case .pen(let marker)? = BoardTool(PKInkingTool(.marker, color: red, width: 20)) else { return XCTFail("a marker is a pen") }
        XCTAssertEqual(marker.thinning, 0)
        XCTAssertEqual(marker.opacity, BoardTool.markerOpacity)
    }

    /// Colours that sRGB lacks have values below 0 and above 1 there.
    func testAVividColourReachesTheCoreAsPicked() {
        let red = UIColor(displayP3Red: 1, green: 0, blue: 0, alpha: 1)
        guard case .pen(let pen)? = BoardTool(PKInkingTool(.pen, color: red, width: 5)) else { return XCTFail("a pen is a pen") }
        XCTAssertEqual(pen.red, 1.0931, accuracy: 0.001)
        XCTAssertEqual(pen.green, -0.2267, accuracy: 0.001)
        XCTAssertEqual(pen.blue, -0.1501, accuracy: 0.001)
    }

    func testTheObjectEraserErasesEntitiesThePixelEraserCutsStrokesAndTheLassoCircles() {
        XCTAssertEqual(BoardTool(PKEraserTool(.vector)), .entityEraser)
        XCTAssertEqual(BoardTool(PKEraserTool(.bitmap, width: 20)), .strokeEraser(radius: 10))
        XCTAssertEqual(BoardTool(PKLassoTool()), .lasso)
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
