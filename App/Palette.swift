import PencilKit
import UIKit

/// Apple's tool picker, the palette Freeform has. It only picks the Pencil's tool; the core's ink draws. It comes up when
/// the board opens, on a Pencil squeeze or double-tap, and from the menu; it goes away when the board is touched, and when
/// it is left alone. The inks have fixed colours; the colours and the wheel Apple shows beside them don't change them.
@MainActor
final class Palette: NSObject, PKToolPickerObserver {
    /// A UI test's steps are slower than a person's, so it gives its own.
    nonisolated static let leftAlone = ProcessInfo.processInfo.environment["DAVINCI_PALETTE_SECONDS"].flatMap { TimeInterval($0) } ?? 10
    /// Not "DaVinci", where builds with a choice of colour saved theirs.
    nonisolated static let autosave = "DaVinci.fixed-colours"

    let picker = PKToolPicker(toolItems: Palette.tools())
    private unowned let view: BoardView
    private let use: @MainActor (BoardTool) -> Void
    private let leftAlone: TimeInterval
    private var hiding: Timer?

    static func tools() -> [PKToolPickerItem] {
        [ink(.pen, "black-pen", 0x000000), ink(.pen, "blue-pen", 0x157EFB), ink(.pen, "red-pen", 0xFC3142),
         ink(.pen, "green-pen", 0x1E9E3E), ink(.monoline, "black-monoline", 0x000000),
         ink(.marker, "yellow-marker", 0xFED030), ink(.marker, "pink-marker", 0xFF4FA3),
         PKToolPickerEraserItem(type: .vector)]
    }

    /// Of several tools with one identifier the picker shows only the first.
    private static func ink(_ type: PKInkingTool.InkType, _ name: String, _ colour: UInt32) -> PKToolPickerItem {
        let part = { (shift: UInt32) in CGFloat(colour >> shift & 0xFF) / 255 }
        let item = PKToolPickerInkingItem(type: type, color: UIColor(red: part(16), green: part(8), blue: part(0), alpha: 1),
                                          identifier: name)
        item.allowsColorSelection = false
        return item
    }

    init(view: BoardView, leftAlone: TimeInterval = Palette.leftAlone, autosave: String = Palette.autosave,
         use: @escaping @MainActor (BoardTool) -> Void) {
        self.view = view
        self.leftAlone = leftAlone
        self.use = use
        super.init()
        picker.selectedToolItemIdentifier = picker.toolItems[0].identifier
        // From here on the tool used last is picked again, with its thickness.
        picker.stateAutosaveName = autosave
        picker.showsDrawingPolicyControls = false
        // The board's paper keeps its colour in dark mode, so its inks do too.
        picker.colorUserInterfaceStyle = .light
        picker.addObserver(self)
        choose()
    }

    var isShown: Bool { picker.isVisible }

    func show() {
        picker.setVisible(true, forFirstResponder: view)
        view.becomeFirstResponder()
        waitToHide()
    }

    func hide() {
        hiding?.invalidate()
        hiding = nil
        picker.setVisible(false, forFirstResponder: view)
    }

    func toolPickerSelectedToolItemDidChange(_ toolPicker: PKToolPicker) {
        choose()
        if hiding != nil { waitToHide() }
    }

    private func choose() {
        if let tool = selected.flatMap(BoardTool.init) { use(tool) }
    }

    private var selected: PKTool? {
        switch picker.selectedToolItem {
        case let ink as PKToolPickerInkingItem: return ink.inkingTool
        case let eraser as PKToolPickerEraserItem: return eraser.eraserTool
        default: return nil
        }
    }

    private func waitToHide() {
        hiding?.invalidate()
        hiding = Timer.scheduledTimer(withTimeInterval: leftAlone, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.hide() }
        }
    }
}
