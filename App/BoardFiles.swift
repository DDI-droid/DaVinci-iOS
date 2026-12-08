import Foundation

/// Where the node listens for this iPad, from the build's `DaVinciNode` setting ("host:port", "[v6]:port").
struct NodeAddress: Equatable {
    let host: String
    let port: UInt16

    init(host: String, port: UInt16) {
        self.host = host
        self.port = port
    }

    init?(_ text: String) {
        guard let colon = text.lastIndex(of: ":"), let port = UInt16(text[text.index(after: colon)...]), port != 0 else { return nil }
        let host = text[..<colon].trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        guard !host.isEmpty else { return nil }
        self.init(host: host, port: port)
    }

    static func fromBundle(_ bundle: Bundle = .main) -> NodeAddress? {
        (bundle.object(forInfoDictionaryKey: "DaVinciNode") as? String).flatMap { NodeAddress($0) }
    }
}

/// The boards kept on this iPad: Application Support/DaVinci/Boards/<board>, out of backups, since a board's copy belongs
/// to this iPad's Keychain id, which a backup does not carry to another iPad.
struct BoardFiles {
    static let offlineBoard = "offline"

    let root: URL

    init(base: URL? = nil) throws {
        let support = try base ?? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        var root = support.appendingPathComponent("DaVinci/Boards", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try root.setResourceValues(values)
        self.root = root
    }

    /// The board a node serves is named by its address until the protocol names boards to the iPad.
    static func boardName(for node: NodeAddress?) -> String {
        guard let node else { return offlineBoard }
        let host = node.host.map { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" ? $0 : "_" }
        return "\(String(host))-\(node.port)"
    }

    func folder(for node: NodeAddress?) -> URL {
        root.appendingPathComponent(BoardFiles.boardName(for: node), isDirectory: true)
    }
}
