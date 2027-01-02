import Foundation

/// Which main node this iPad is paired with, and the board open on it. A pairing link moves the open board when it names
/// the same main node at another address, and opens another board when it names another main node, which it shows its code.
@MainActor
final class Pairing {
    typealias Opened = Result<BoardHost, Error>
    enum JoinResult { case joined, unsent, failed(Error) }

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
        if let link {
            if case .failed(let error) = join(link) { present(.failure(error)) }
            return
        }
        do {
            guard let node = try saved.load() ?? bundled else { return show(nil) }
            present(open(PairingLink(node: node)))
        } catch {
            present(.failure(error))
        }
    }

    @discardableResult
    func join(_ link: PairingLink) -> JoinResult {
        if let host, host.node.key != link.node.key {
            host.board.leave()
            host.displayTick()
            guard host.board.readyToSwitchCluster() else { return .unsent }
        }
        if let host, host.node.key == link.node.key {
            host.move(to: link.node.address)
            if let code = link.code { host.board.pair(code) }
        } else {
            do {
                let kept = try saved.load()
                let known = kept?.key == link.node.key ? kept?.linked(at: link.node.address) : nil
                let node = known ?? link.node
                let opened = try open(PairingLink(node: node, code: link.code)).get()
                do { try saved.save(node) } catch { opened.close(); throw error }
                present(.success(opened))
            } catch {
                return .failed(error)
            }
        }
        return .joined
    }

    private func present(_ opened: Opened) {
        host?.close()
        host = try? opened.get()
        show(opened)
    }
}
