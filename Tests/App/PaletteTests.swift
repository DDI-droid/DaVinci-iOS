import PencilKit
import XCTest

@testable import DaVinci

@MainActor
final class PaletteTests: XCTestCase {
    func testInksBecomePensOfTheBoardsOwnInk() {
        let red = UIColor(red: 1, green: 0, blue: 0, alpha: 1)
        XCTAssertEqual(BoardTool(PKInkingTool(.pen, color: red, width: 5)),
                       .pen(.init(size: 5, thinning: BoardTool.penThinning, red: 1, green: 0, blue: 0, opacity: 1)))
        guard case .pen(let marker)? = BoardTool(PKInkingTool(.marker, color: red, width: 20)) else { return XCTFail("a marker is a pen") }
        XCTAssertEqual(marker.thinning, 0)
        XCTAssertEqual(marker.opacity, BoardTool.markerOpacity)
    }

    func testTheObjectEraserErasesElementsAndThePixelEraserCutsStrokes() {
        XCTAssertEqual(BoardTool(PKEraserTool(.vector)), .elementEraser)
        XCTAssertEqual(BoardTool(PKEraserTool(.bitmap, width: 20)), .strokeEraser(radius: 10))
        XCTAssertNil(BoardTool(PKLassoTool()))
    }

    func testThePaletteShowsOnRequestAndHidesWhenTheBoardIsTouchedOrItIsLeftAlone() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let controller = UIViewController()
        let view = BoardView(frame: .zero)
        controller.view = view
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        var used: [BoardTool] = []
        let palette = Palette(view: view, leftAlone: 0.3) { used.append($0) }
        // The picker may also announce the tool it restored.
        XCTAssertFalse(used.isEmpty)
        palette.show()
        XCTAssertTrue(palette.isShown)
        palette.hide()
        XCTAssertFalse(palette.isShown)
        palette.show()
        let latest = Date().addingTimeInterval(10)
        while palette.isShown, Date() < latest { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        XCTAssertFalse(palette.isShown)
    }
}
