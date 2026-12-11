import DaVinciBridge
import Foundation
import UIKit

/// The board this app shows: opened from this iPad's files, stepped by the display while in the foreground, and, before
/// the app may be suspended, stepped until the node has this iPad's changes on disk, then closed until it returns.
@MainActor
final class BoardHost {
    static let backgroundTaskName = "DaVinci: send the board's last changes to the node"

    let board: dvb.Board
    private(set) var foreground = true
    private var drainTimer: Timer?
    private var backgroundTask = UIBackgroundTaskIdentifier.invalid

    init(board: dvb.Board) {
        self.board = board
    }

    /// The board for this build's node, or why it cannot open.
    static func open(key: DeviceKey = DeviceKey(), node: NodeAddress? = NodeAddress.fromBundle(), files: BoardFiles? = nil) -> Result<BoardHost, Error> {
        Result {
            let deviceKey = try key.load()
            let launch = try key.nextLaunch()
            let folders = try files ?? BoardFiles()
            let board: dvb.Board = dvb.Board.open(deviceKey, launch, folders.folder(for: node).path)
            if let node { board.setNode(node.host, node.port) }
            board.setPencilOnlyDraws(UIPencilInteraction.prefersPencilOnlyDrawing)
            return BoardHost(board: board)
        }
    }

    var isSuspended: Bool { board.suspended() }

    func displayTick() {
        if foreground { board.step() }
    }

    func frameShown() {
        if foreground { board.frameShown() }
    }

    func enterBackground() {
        guard foreground else { return }
        foreground = false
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

    private func drainStep() {
        guard board.online() && !board.drained() else { return closeForSuspension() }
        board.step()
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
