import XCTest

@testable import DaVinci

final class BoardFilesTests: XCTestCase {
    func testEverythingLivesUnderApplicationSupportOutOfBackups() throws {
        let files = try BoardFiles()
        XCTAssertTrue(files.root.path.hasSuffix("Application Support/DaVinci"))
        XCTAssertEqual(try files.root.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        XCTAssertTrue(files.identity.path.hasPrefix(files.root.path))
    }

    func testABoardFolderBelongsToOneMainNodeAndOneIPadKey() throws {
        let files = try BoardFiles()
        let key = String(repeating: "ab", count: 32), other = String(repeating: "cd", count: 32)
        let node = try XCTUnwrap(MainNode(address: "10.0.0.2:7700", key: key))
        let moved = try XCTUnwrap(MainNode(address: "10.0.0.3:7700", key: key))
        let another = try XCTUnwrap(MainNode(address: "10.0.0.2:7700", key: other))
        XCTAssertEqual(files.board(on: node, keyHash: "me"), files.board(on: moved, keyHash: "me"))
        XCTAssertNotEqual(files.board(on: node, keyHash: "me"), files.board(on: another, keyHash: "me"))
        XCTAssertNotEqual(files.board(on: node, keyHash: "me"), files.board(on: node, keyHash: "someone"))
    }
}
