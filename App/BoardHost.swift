import CxxStdlib
import DaVinciBridge
import Foundation
import QuartzCore
import UIKit

/// The board this app shows: opened from this iPad's files, stepped by the display while in the foreground, and, before
/// the app may be suspended, stepped until the main node has saved this iPad's changes, then closed until it returns.
@MainActor
final class BoardHost {
    static let backgroundTaskName = "DaVinci: send the board's last changes to the main node"

    let board: dvb.Board
    private(set) var node: MainNode
    private(set) var foreground = true
    private let saved: SavedMainNode
    private var finder: NodeFinder?
    private var drainTimer: Timer?
    private var backgroundTask = UIBackgroundTaskIdentifier.invalid

    private init(board: dvb.Board, node: MainNode, saved: SavedMainNode, browser: NodeBrowser) {
        self.board = board
        self.node = node
        self.saved = saved
        finder = NodeFinder(key: node.key, browser: browser) { [weak self] address in self?.move(to: address) }
    }

    /// The board shared with this main node, or why it cannot open. Without a GPU it still runs, and `renderProblem` says so.
    static func open(_ node: MainNode, service: String = DeviceKey.appService, files: BoardFiles? = nil,
                     browser: NodeBrowser? = nil) -> Result<BoardHost, Error> {
        Result {
            let device = DeviceKey(service: service)
            let key = try device.load()
            let launch = try device.nextLaunch()
            let files = try files ?? BoardFiles()
            let boards = files.boards(of: node, keyHash: DeviceKey.hash(of: key))
            let board: dvb.Board = dvb.Board.open(key, launch, files.identity.path, boards.path, node.endpoint)
            board.setPencilOnlyDraws(UIPencilInteraction.prefersPencilOnlyDrawing)
            _ = board.openRenderer()
            return BoardHost(board: board, node: node, saved: SavedMainNode(service: service), browser: browser ?? BonjourBrowser())
        }
    }

    /// The GPU the board draws with (an id<MTLDevice>), once drawing opened.
    var gpu: UnsafeMutableRawPointer? { board.gpu() }
    var problem: String { String(board.problem()) }
    var renderProblem: String { String(board.renderProblem()) }
    var isSuspended: Bool { board.suspended() }
    var isLookingForNode: Bool { finder?.looking ?? false }

    /// The same main node at another address, kept for the next launch.
    func move(to address: String) {
        guard let moved = MainNode(address: address, key: node.key), moved != node else { return }
        node = moved
        board.setAddress(address)
        do { try saved.save(moved) } catch { NSLog("the main node's new address was not saved: %@", "\(error)") }
    }

    func displayTick() {
        guard foreground else { return }
        board.step()
        if board.joined() {
            finder?.stop()
        } else if !board.problem().empty() {
            finder?.start()
        }
    }

    /// Draws the board into the drawable and presents it; input from then on carries the board step it shows.
    func draw(_ drawable: CAMetalDrawable) {
        let texture = drawable.texture
        let drawn = board.draw(Unmanaged<AnyObject>.passUnretained(texture as AnyObject).toOpaque(), UInt32(texture.width), UInt32(texture.height))
        drawable.present()
        if drawn { board.frameShown() }
    }

    func enterBackground() {
        guard foreground else { return }
        foreground = false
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

    /// For good: another main node's board takes this one's place. Changes not sent yet wait in its session file.
    func close() {
        foreground = false
        finder?.stop()
        closeForSuspension()
    }

    private func drainStep() {
        board.step()
        if !board.joined() || board.drained() { closeForSuspension() }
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
