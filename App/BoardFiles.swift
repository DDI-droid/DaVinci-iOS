import Foundation

/// What this iPad keeps in Application Support/DaVinci, out of backups, since all of it belongs to this iPad's key: the
/// key's own files, and the boards it has opened on each main node.
struct BoardFiles {
    let root: URL

    init(base: URL? = nil) throws {
        let support = try base ?? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        var root = support.appendingPathComponent("DaVinci", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try root.setResourceValues(values)
        self.root = root
    }

    var identity: URL { root.appendingPathComponent("Identity", isDirectory: true) }

    /// The boards of one main node under one iPad key, each in a folder named by its id; another address of the same main
    /// node has the same boards.
    func boards(of node: MainNode, keyHash: String) -> URL {
        root.appendingPathComponent("Boards", isDirectory: true).appendingPathComponent("\(node.key)-\(keyHash)", isDirectory: true)
    }
}
