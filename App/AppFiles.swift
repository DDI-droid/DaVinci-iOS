import Foundation

/// What this iPad keeps in Application Support/DaVinci, out of backups: its key's own files, which the network stack reads.
/// Nothing of a board is kept.
struct AppFiles {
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
}
