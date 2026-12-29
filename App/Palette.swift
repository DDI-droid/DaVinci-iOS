import PencilKit
import UIKit

/// Apple's tool picker, the palette Freeform has. It only picks the Pencil's tool; the core's ink draws. It comes up when
/// the board opens, on a Pencil squeeze or double-tap, and from the menu; it goes away when the board is touched, and when
/// it is left alone with nothing open over it.
@MainActor
final class Palette: NSObject, PKToolPickerObserver {
    /// A UI test's steps are slower than a person's, so it gives its own.
    nonisolated static let leftAlone = ProcessInfo.processInfo.environment["DAVINCI_PALETTE_SECONDS"].flatMap { TimeInterval($0) } ?? 10
    static let autosave = "DaVinci"

    let picker = PKToolPicker(toolItems: [
        PKToolPickerInkingItem(type: .pen), PKToolPickerInkingItem(type: .monoline), PKToolPickerInkingItem(type: .marker),
        PKToolPickerEraserItem(type: .vector), PKToolPickerLassoItem(),
    ])
    private unowned let view: BoardView
    private let use: @MainActor (BoardTool) -> Void
    private let leftAlone: TimeInterval
    private var hiding: Timer?
    private var looksAlone = 0

    init(view: BoardView, leftAlone: TimeInterval = Palette.leftAlone, use: @escaping @MainActor (BoardTool) -> Void) {
        self.view = view
        self.leftAlone = leftAlone
        self.use = use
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

    /// Another tool, or another colour or thickness of the same one. Each choice starts the wait over.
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
        case let lasso as PKToolPickerLassoItem: return lasso.lassoTool
        default: return nil
        }
    }

    /// The wait is ten looks in a row with nothing open, so it starts over when a popover closes.
    private func waitToHide() {
        hiding?.invalidate()
        looksAlone = 0
        hiding = Timer.scheduledTimer(withTimeInterval: leftAlone / 10, repeats: true) { [weak self] timer in
            guard let self else { return timer.invalidate() }
            MainActor.assumeIsolated { self.look() }
        }
    }

    private func look() {
        looksAlone = isSomethingOpen ? 0 : looksAlone + 1
        if looksAlone == 10 { hide() }
    }

    /// Hiding would close it. PencilKit presents its popovers and Apple's colour picker from another window of this scene.
    private var isSomethingOpen: Bool {
        let screens = view.window?.windowScene?.windows.compactMap(\.rootViewController) ?? []
        return screens.contains { screen in ([screen] + screen.children).contains { $0.presentedViewController != nil } }
    }
}
