import Foundation
import Network

/// A main node advertised on the local network: the key hash it says it has, and where it answers once looked up.
struct AdvertisedNode {
    let key: String?
    let address: @MainActor (_ found: @escaping @MainActor (String) -> Void) -> Void
}

/// Looks for advertised main nodes; the tests put their own in place of Bonjour.
@MainActor
protocol NodeBrowser: AnyObject {
    func start(_ changed: @escaping @MainActor ([AdvertisedNode]) -> Void)
    func stop()
}

/// Finds the paired main node by its key while it does not answer at the address this iPad knows. Bonjour says nothing when
/// a node it lists moves to another address, so this looks afresh every few seconds until the node is reached. The address it
/// finds holds on this network only, so it is dialed while the app runs and never kept.
@MainActor
final class NodeFinder {
    nonisolated static let again: TimeInterval = 10

    private let key: String
    private let browser: NodeBrowser
    private let found: @MainActor (String) -> Void
    private let again: TimeInterval
    private var retry: Timer?

    init(key: String, browser: NodeBrowser, again: TimeInterval = NodeFinder.again, found: @escaping @MainActor (String) -> Void) {
        self.key = key
        self.browser = browser
        self.again = again
        self.found = found
    }

    var looking: Bool { retry != nil }

    func start() {
        guard !looking else { return }
        retry = Timer.scheduledTimer(withTimeInterval: again, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.browser.stop()
                self?.look()
            }
        }
        look()
    }

    func stop() {
        guard looking else { return }
        retry?.invalidate()
        retry = nil
        browser.stop()
    }

    private func look() {
        browser.start { [weak self] nodes in
            guard let self, self.looking, let node = nodes.first(where: { $0.key?.lowercased() == self.key }) else { return }
            node.address { [weak self] address in
                if let self, self.looking { self.found(address) }
            }
        }
    }
}

/// Main nodes advertised over Bonjour as _davinci._udp, each with its key hash in the TXT record.
@MainActor
final class BonjourBrowser: NodeBrowser {
    static let service = "_davinci._udp"
    static let keyEntry = "key"

    private var browser: NWBrowser?
    private var lookup: NWConnection?

    func start(_ changed: @escaping @MainActor ([AdvertisedNode]) -> Void) {
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: BonjourBrowser.service, domain: nil), using: .udp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            MainActor.assumeIsolated {
                if let self { changed(results.map(self.node)) }
            }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    func stop() {
        browser?.cancel()
        browser = nil
        lookup?.cancel()
        lookup = nil
    }

    private func node(of result: NWBrowser.Result) -> AdvertisedNode {
        var key: String?
        if case .bonjour(let record) = result.metadata { key = record[BonjourBrowser.keyEntry] }
        return AdvertisedNode(key: key) { [weak self] found in self?.resolve(result.endpoint, found) }
    }

    /// A UDP connection to a service resolves it without sending anything.
    private func resolve(_ service: NWEndpoint, _ found: @escaping @MainActor (String) -> Void) {
        let udp = NWParameters.udp
        (udp.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
        lookup?.cancel()
        let connection = NWConnection(to: service, using: udp)
        connection.stateUpdateHandler = { [weak connection] state in
            guard case .ready = state, let connection else { return }
            let remote = connection.currentPath?.remoteEndpoint
            connection.cancel()
            guard case .hostPort(.ipv4(let host), let port)? = remote else { return }
            // Without the interface it was found on, which "%" names.
            let address = "\(host)".split(separator: "%")[0]
            MainActor.assumeIsolated { found("\(address):\(port.rawValue)") }
        }
        connection.start(queue: .main)
        lookup = connection
    }
}
