import XCTest

@testable import DaVinci

final class BoardFilesTests: XCTestCase {
    func testBoardsLiveUnderApplicationSupportOutOfBackups() throws {
        let files = try BoardFiles()
        XCTAssertTrue(files.root.path.hasSuffix("Application Support/DaVinci/Boards"))
        XCTAssertEqual(try files.root.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
    }

    func testABoardIsNamedByItsNodeAddress() {
        XCTAssertEqual(BoardFiles.boardName(for: NodeAddress(host: "10.0.0.2", port: 7700)), "10.0.0.2-7700")
        XCTAssertEqual(BoardFiles.boardName(for: NodeAddress(host: "fe80::1", port: 7700)), "fe80__1-7700")
        XCTAssertEqual(BoardFiles.boardName(for: nil), BoardFiles.offlineBoard)
    }

    func testNodeAddressesParse() {
        XCTAssertEqual(NodeAddress("node.local:7700"), NodeAddress(host: "node.local", port: 7700))
        XCTAssertEqual(NodeAddress("[::1]:7700"), NodeAddress(host: "::1", port: 7700))
        XCTAssertNil(NodeAddress(""))
        XCTAssertNil(NodeAddress("node.local"))
        XCTAssertNil(NodeAddress("node.local:0"))
        XCTAssertNil(NodeAddress(":7700"))
    }
}
