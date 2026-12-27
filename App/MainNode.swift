import Foundation

/// The main node this iPad joins: where it answers, as "host:port", and the hash of the key it must prove.
struct MainNode: Equatable {
    static let scheme = "davinci"
    static let keyLength = 64

    let address: String
    let key: String

    init?(address: String, key: String) {
        let key = key.lowercased()
        guard let colon = address.lastIndex(of: ":"), colon != address.startIndex,
              let port = UInt16(address[address.index(after: colon)...]), port != 0,
              key.count == MainNode.keyLength, key.allSatisfy({ $0.isASCII && $0.isHexDigit })
        else { return nil }
        self.address = address
        self.key = key
    }

    /// The pairing link the main node prints: davinci://join?address=<host:port>&key=<hex>.
    init?(link: URL) {
        guard link.scheme?.lowercased() == MainNode.scheme, link.host?.lowercased() == "join",
              let items = URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems,
              let address = items.first(where: { $0.name == "address" })?.value,
              let key = items.first(where: { $0.name == "key" })?.value
        else { return nil }
        self.init(address: address, key: key)
    }

    /// A pairing link or "host:port#key", as a person pastes it or a build bakes it in.
    init?(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let link = URL(string: text), let node = MainNode(link: link) {
            self = node
            return
        }
        let parts = text.split(separator: "#", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        self.init(address: String(parts[0]), key: String(parts[1]))
    }

    var endpoint: String { "\(address)#\(key)" }
}

/// What a pairing link holds: the main node, and the code that lets one iPad in.
struct PairingLink: Equatable {
    let node: MainNode
    let code: String?

    init(node: MainNode, code: String? = nil) {
        self.node = node
        self.code = code
    }

    init?(_ text: String) {
        guard let node = MainNode(text) else { return nil }
        self.init(node: node)
    }
}

/// The main node this iPad is paired with, kept beside its key: a reinstall keeps both.
struct SavedMainNode {
    static let account = "main-node"

    let keychain: Keychain

    init(service: String = DeviceKey.appService) {
        keychain = Keychain(service: service)
    }

    func load() throws -> MainNode? {
        try keychain.read(SavedMainNode.account).flatMap { MainNode(String(decoding: $0, as: UTF8.self)) }
    }

    func save(_ node: MainNode) throws {
        try keychain.write(Data(node.endpoint.utf8), SavedMainNode.account)
    }

    /// The main node baked into the build, for an iPad not paired yet.
    static func fromBundle(_ bundle: Bundle = .main) -> MainNode? {
        (bundle.object(forInfoDictionaryKey: "DaVinciNode") as? String).flatMap { MainNode($0) }
    }
}
