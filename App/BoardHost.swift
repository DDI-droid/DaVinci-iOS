import CxxStdlib
import DaVinciBridge
import Foundation
import QuartzCore
import UIKit

/// The board this app shows: the one opened last on its main node, or a new one if that has none, stepped by the display while
/// in the foreground, and, before the app may be suspended, stepped until the main node has saved what was changed before it
/// was left, then disconnected until it returns.
/// It lives in memory only.
@MainActor
final class BoardHost {
    static let backgroundTaskName = "DaVinci: send the board's last changes to the main node"
    /// How long the iPad dials before it also looks for the main node on the local network. An iPad that reaches it sooner,
    /// as over Tailscale, doesn't look, so iPadOS doesn't ask about that network. That holds for the first join only: from
    /// then on the iPad knows the main node's home address too and tries it when it reconnects.
    static let looksAfter: TimeInterval = 1

    let board: dvb.Board
    /// The main node as it was paired, and then at the addresses it names; Bonjour may have found it at another one.
    private(set) var node: MainNode
    private(set) var foreground = true
    private let saved: SavedMainNode
    private var finder: NodeFinder?
    private var dialingSince: TimeInterval?
    private var drainTimer: Timer?
    private var backgroundTask = UIBackgroundTaskIdentifier.invalid
    private var voice: Voice?
    private var voiceConnected = false

    private init(board: dvb.Board, node: MainNode, saved: SavedMainNode, browser: NodeBrowser) {
        self.board = board
        self.node = node
        self.saved = saved
        finder = NodeFinder(key: node.key, browser: browser) { [weak self] address in self?.board.setAddress(address) }
        voice = Voice(words: { [weak self] text, final, talking in
            self?.board.voiceWords(text, final, talking)
        }, spoken: { [weak self] number, text in
            self?.board.voiceSpoken(number, text)
        }, problem: { message in
            if !message.isEmpty { NSLog("Voice: %@", message) }
        })
    }

    /// The board of the main node this link names, or why it cannot open. Without a GPU it still runs, and `renderProblem` says so.
    static func open(_ link: PairingLink, service: String = DeviceKey.appService, files: AppFiles? = nil,
                     browser: NodeBrowser? = nil) -> Result<BoardHost, Error> {
        Result {
            let device = DeviceKey(service: service)
            let key = try device.load()
            let launch = try device.nextLaunch()
            let files = try files ?? AppFiles()
            let board: dvb.Board = dvb.Board.open(key, launch, files.identity.path, link.node.endpoint, link.code ?? "")
            board.setPencilOnlyDraws(UIPencilInteraction.prefersPencilOnlyDrawing)
            _ = board.openRenderer()
            return BoardHost(board: board, node: link.node, saved: SavedMainNode(service: service), browser: browser ?? BonjourBrowser())
        }
    }

    /// The GPU the board draws with (an id<MTLDevice>), once drawing opened.
    var gpu: UnsafeMutableRawPointer? { board.gpu() }
    /// Where the main node is dialed first.
    var address: String { String(board.address()) }
    var problem: String { String(board.problem()) }
    var renderProblem: String { String(board.renderProblem()) }
    /// The pen in use as the core has it; none while an eraser is.
    var pen: BoardTool.Pen? {
        let pen = board.pen()
        guard pen.size > 0 else { return nil }
        return BoardTool.Pen(size: pen.size, thinning: pen.thinning, red: pen.red, green: pen.green, blue: pen.blue, opacity: pen.opacity)
    }
    var isSuspended: Bool { board.suspended() }
    var isLookingForNode: Bool { finder?.looking ?? false }
    var muted: Bool {
        get { voice?.muted ?? false }
        set { voice?.muted = newValue }
    }
    var level: Float { voice?.level ?? 0 }

    /// A pairing link named the same main node, at this address: dialed now, and kept for the next launch.
    func move(to address: String) {
        guard let moved = node.linked(at: address) else { return }
        board.setAddress(address)
        keep(moved)
    }

    private func keep(_ moved: MainNode) {
        guard moved != node else { return }
        node = moved
        do { try saved.save(moved) } catch { NSLog("the main node's new address was not saved: %@", "\(error)") }
    }

    /// One step, which ends by drawing into the display's next frame: true when that frame was drawn and shown.
    @discardableResult
    func displayTick(nextFrame: () -> CAMetalDrawable? = { nil }) -> Bool {
        guard foreground else { return false }
        var drawable: CAMetalDrawable?
        let shown = board.step {
            drawable = nextFrame()
            return BoardHost.frame(of: drawable)
        }
        drawable?.present()
        if shown { board.frameShown() }
        stepVoice()
        let named = String(board.cluster())
        if !named.isEmpty, named != node.endpoint, let node = MainNode(named) { keep(node) }
        guard !board.reached() else {
            dialingSince = nil
            finder?.stop()
            return shown
        }
        let now = CACurrentMediaTime()
        let since = dialingSince ?? now
        dialingSince = since
        if now - since >= BoardHost.looksAfter { finder?.start() }
        return shown
    }

    private func stepVoice() {
        let joined = board.joined()
        if joined != voiceConnected {
            voiceConnected = joined
            if joined { Task { [weak voice] in await voice?.start() } }
            else { voice?.stop() }
        }
        guard joined else { return }
        while true {
            if board.voiceHush() { voice?.hush(); continue }
            let sentence = board.voiceSpeak()
            guard sentence.number != 0 else { break }
            voice?.speak(number: sentence.number, text: String(sentence.text))
        }
    }

    private static func frame(of drawable: CAMetalDrawable?) -> dvb.Frame {
        var frame = dvb.Frame()
        guard let texture = drawable?.texture else { return frame }
        frame.texture = Unmanaged<AnyObject>.passUnretained(texture as AnyObject).toOpaque()
        frame.width = UInt32(texture.width)
        frame.height = UInt32(texture.height)
        return frame
    }

    func enterBackground() {
        guard foreground else { return }
        foreground = false
        voiceConnected = false
        voice?.stop()
        board.leave()
        dialingSince = nil
        finder?.stop()
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: BoardHost.backgroundTaskName) { [weak self] in
            MainActor.assumeIsolated { self?.closeForSuspension() }
        }
        let interval = 1 / Double(max(board.stepsPerSecond(), 1))
        drainTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.drainStep() }
        }
        drainStep()
    }

    /// The person may have changed "Only Draw with Apple Pencil" while away; iPadOS sends no notice of it.
    func enterForeground() {
        if !foreground { closeForSuspension() }
        board.setPencilOnlyDraws(UIPencilInteraction.prefersPencilOnlyDrawing)
        board.resume()
        foreground = true
    }

    /// For good: another main node's board takes this one's place. Changes not sent yet go with it.
    func close() {
        foreground = false
        voiceConnected = false
        voice?.stop()
        finder?.stop()
        closeForSuspension()
    }

    private func drainStep() {
        board.step()
        if board.readyToSuspend() { closeForSuspension() }
    }

    private func closeForSuspension() {
        drainTimer?.invalidate()
        drainTimer = nil
        board.suspend()
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }
}
