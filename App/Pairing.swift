import Foundation

/// Which main node this iPad is paired with, and the board open on it. A pairing link moves the open board when it names
/// the same main node at another address, and opens another board when it names another main node, which it shows its code.
@MainActor
final class Pairing {
    typealias Opened = Result<BoardHost, Error>

    private(set) var host: BoardHost?
    private let saved: SavedMainNode
    var knownClusters: [SavedCluster] { (try? saved.clusters()) ?? [] }
    func remember(_ cluster: SavedCluster) throws { try saved.remember(cluster) }
    private let open: @MainActor (PairingLink) -> Opened
    private let show: @MainActor (Opened?) -> Void

    /// `show` gets the opened board, why it could not open, or nil while this iPad is not paired.
    init(saved: SavedMainNode = SavedMainNode(), open: @escaping @MainActor (PairingLink) -> Opened = { BoardHost.open($0) },
         show: @escaping @MainActor (Opened?) -> Void) {
        self.saved = saved
        self.open = open
        self.show = show
    }

    /// At launch: the link that started the app, or the main node it was paired with, or the one its build names.
    func start(link: PairingLink?, bundled: MainNode? = SavedMainNode.fromBundle()) {
        if let link { join(link); return }
        do {
            guard let node = try saved.load() ?? bundled else { return show(nil) }
            present(open(PairingLink(node: node)))
        } catch {
            present(.failure(error))
        }
    }

    @discardableResult
    func join(_ link: PairingLink) -> Bool {
        if let host, host.node.key != link.node.key {
            host.board.leave()
            host.displayTick()
            guard host.board.readyToSwitchCluster() else { return false }
        }
        if let host, host.node.key == link.node.key {
            host.move(to: link.node.address)
            if let code = link.code { host.board.pair(code) }
        } else {
            do {
                let kept = try saved.load()
                let known = kept?.key == link.node.key ? kept?.linked(at: link.node.address) : nil
                let node = known ?? link.node
                try saved.save(node)
                present(open(PairingLink(node: node, code: link.code)))
            } catch {
                present(.failure(error))
            }
        }
        return true
    }

    private func present(_ opened: Opened) {
        host?.close()
        host = try? opened.get()
        show(opened)
    }
}
