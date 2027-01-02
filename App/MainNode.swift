import Foundation

/// The main node this iPad joins: where it answers, as "host:port" or several with commas between them, and the hash of the
/// key it must prove.
struct MainNode: Equatable {
    static let scheme = "davinci"
    static let keyLength = 64

    let address: String
    let key: String

    init?(address: String, key: String) {
        let key = key.lowercased()
        guard let colon = address.lastIndex(of: ":"), colon != address.startIndex,
              let port = UInt16(address[address.index(after: colon)...]), port != 0,
              key.isHex(digits: MainNode.keyLength)
        else { return nil }
        self.address = address
        self.key = key
    }

    /// The pairing link the main node prints: davinci://join?address=<host:port>&code=<hex>&key=<hex>, or one without a code.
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

    /// The same main node once a link has named it at this address. Several addresses are what it has named itself, and stay
    /// behind that one; a single one gives way.
    func linked(at address: String) -> MainNode? {
        let kept = self.address.split(separator: ",").map(String.init)
        let named = kept.count > 1 ? kept.filter { $0 != address } : []
        return MainNode(address: ([address] + named).joined(separator: ","), key: key)
    }
}

/// What a pairing link holds: the main node, and the code that lets one iPad in. The code goes to that main node and is kept nowhere.
struct PairingLink: Equatable {
    static let codeLength = 32

    let node: MainNode
    let code: String?

    init(node: MainNode, code: String? = nil) {
        self.node = node
        self.code = code
    }

    /// Any text that names a main node; one without a code opens it for an iPad that is paired already.
    init?(_ text: String) {
        let items = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines))?.queryItems
        let code = items?.first { $0.name == "code" }?.value
        guard let node = MainNode(text), code?.isHex(digits: PairingLink.codeLength) ?? true else { return nil }
        self.init(node: node, code: code)
    }
}

private extension String {
    func isHex(digits: Int) -> Bool { count == digits && allSatisfy { $0.isASCII && $0.isHexDigit } }
}

/// The main node this iPad is paired with, at every address it has named, kept beside its key: a reinstall keeps both.
struct SavedCluster: Codable, Equatable {
    var endpoint: String
    var name: String
    var boardNames: [String]
    var node: MainNode? { MainNode(endpoint) }
}

struct SavedMainNode {
    static let account = "main-node"
    private static let listAccount = "main-node-list"

    let keychain: Keychain

    init(service: String = DeviceKey.appService) {
        keychain = Keychain(service: service)
    }

    func load() throws -> MainNode? {
        try keychain.read(SavedMainNode.account).flatMap { MainNode(String(decoding: $0, as: UTF8.self)) }
    }

    func clusters() throws -> [SavedCluster] {
        let keys = try keychain.read(SavedMainNode.listAccount).map { try JSONDecoder().decode([String].self, from: $0) } ?? []
        var records = try keys.compactMap { key in
            try keychain.read("cluster-" + key).map { try JSONDecoder().decode(SavedCluster.self, from: $0) }
        }
        if let current = try load() {
            if let index = records.firstIndex(where: { $0.node?.key == current.key }) { records[index].endpoint = current.endpoint }
            else { records.append(SavedCluster(endpoint: current.endpoint, name: "", boardNames: [])) }
        }
        return records
    }

    func all() throws -> [MainNode] { try clusters().compactMap(\.node) }

    func remember(_ record: SavedCluster) throws {
        guard let node = record.node else { return }
        var keys = try keychain.read(SavedMainNode.listAccount).map { try JSONDecoder().decode([String].self, from: $0) } ?? []
        try keychain.write(try JSONEncoder().encode(record), "cluster-" + node.key)
        if !keys.contains(node.key) {
            keys.append(node.key)
            try keychain.write(try JSONEncoder().encode(keys), SavedMainNode.listAccount)
        }
    }

    func save(_ node: MainNode) throws {
        let existing = try clusters()
        for record in existing { try remember(record) }
        var record = existing.first(where: { $0.node?.key == node.key }) ?? SavedCluster(endpoint: node.endpoint, name: "", boardNames: [])
        record.endpoint = node.endpoint
        try remember(record)
        try keychain.write(Data(node.endpoint.utf8), SavedMainNode.account)
    }

    /// The main node baked into the build, for an iPad not paired yet.
    static func fromBundle(_ bundle: Bundle = .main) -> MainNode? {
        (bundle.object(forInfoDictionaryKey: "DaVinciNode") as? String).flatMap { MainNode($0) }
    }
}
