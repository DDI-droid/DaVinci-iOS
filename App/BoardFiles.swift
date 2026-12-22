import Foundation

/// What this iPad keeps in Application Support/DaVinci, out of backups, since all of it belongs to this iPad's key: the
/// key's own files, and a folder for the tree it shares with each main node.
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

    /// One folder per main node and iPad key: another address of the same main node is the same board.
    func board(on node: MainNode, keyHash: String) -> URL {
        root.appendingPathComponent("Boards", isDirectory: true).appendingPathComponent("\(node.key)-\(keyHash)", isDirectory: true)
    }
}
