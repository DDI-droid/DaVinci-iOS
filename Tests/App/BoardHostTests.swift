import XCTest

@testable import DaVinci

final class BoardHostTests: XCTestCase {
    @MainActor
    func testWithoutANodeTheBoardClosesAtOnceInTheBackgroundAndReopensInTheForeground() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let key = DeviceKey(service: "com.ddidroid.davinci.device.host-tests")
        defer {
            try? key.remove()
            try? FileManager.default.removeItem(at: base)
        }
        let host = try BoardHost.open(key: key, node: nil, files: BoardFiles(base: base)).get()
        host.displayTick()
        XCTAssertFalse(host.isSuspended)

        host.enterBackground()
        XCTAssertFalse(host.foreground)
        XCTAssertTrue(host.isSuspended)

        host.enterForeground()
        XCTAssertTrue(host.foreground)
        XCTAssertFalse(host.isSuspended)
    }
}
