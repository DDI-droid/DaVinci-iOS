import XCTest

@testable import DaVinci

final class AppFilesTests: XCTestCase {
    func testEverythingLivesUnderApplicationSupportOutOfBackups() throws {
        let files = try AppFiles()
        XCTAssertTrue(files.root.path.hasSuffix("Application Support/DaVinci"))
        XCTAssertEqual(try files.root.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        XCTAssertTrue(files.identity.path.hasPrefix(files.root.path))
    }
}
