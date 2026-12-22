import PencilKit
import UIKit

/// Apple's tool picker, the palette Freeform has. It only picks the Pencil's tool; the core's ink draws. It comes up when
/// the board opens, on a Pencil squeeze or double-tap, and from the menu; it goes away when the board is touched, and when
/// it is left alone.
@MainActor
final class Palette: NSObject, PKToolPickerObserver {
    nonisolated static let leftAlone: TimeInterval = 10
    static let autosave = "DaVinci"

    private let picker: PKToolPicker
    private unowned let view: BoardView
    private let use: @MainActor (BoardTool) -> Void
    private let leftAlone: TimeInterval
    private var hiding: Timer?

    init(view: BoardView, leftAlone: TimeInterval = Palette.leftAlone, use: @escaping @MainActor (BoardTool) -> Void) {
        self.view = view
        self.leftAlone = leftAlone
        self.use = use
        if #available(iOS 18, *) {
            picker = PKToolPicker(toolItems: [
                PKToolPickerInkingItem(type: .pen), PKToolPickerInkingItem(type: .monoline), PKToolPickerInkingItem(type: .marker),
                PKToolPickerEraserItem(type: .vector),
            ])
        } else {
            picker = PKToolPicker()
        }
        super.init()
        picker.stateAutosaveName = Palette.autosave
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

    func toolPickerSelectedToolDidChange(_ toolPicker: PKToolPicker) { picked() }

    @available(iOS 18, *)
    func toolPickerSelectedToolItemDidChange(_ toolPicker: PKToolPicker) { picked() }

    private func picked() {
        choose()
        if hiding != nil { waitToHide() }
    }

    private func choose() {
        if let tool = selected.flatMap(BoardTool.init) { use(tool) }
    }

    private var selected: PKTool? {
        guard #available(iOS 18, *) else { return picker.selectedTool }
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
