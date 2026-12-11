import Security
import XCTest

@testable import DaVinci

final class DeviceKeyTests: XCTestCase {
    private let key = DeviceKey(service: "com.ddidroid.davinci.device.tests")

    override func setUpWithError() throws {
        try key.remove()
    }

    override func tearDownWithError() throws {
        try key.remove()
    }

    func testMadeOnceThenReadBackByAnyInstance() throws {
        let first = try key.load()
        XCTAssertNotEqual(first, 0)
        XCTAssertEqual(try key.load(), first)
        XCTAssertEqual(try DeviceKey(service: key.service).load(), first)
    }

    func testKeptOnThisDeviceOnlyAndNeverSynced() throws {
        _ = try key.load()
        let attributes = try key.attributes()
        XCTAssertEqual(attributes[kSecAttrAccessible as String] as? String, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
        XCTAssertNotEqual(attributes[kSecAttrSynchronizable as String] as? Bool, true)
    }

    func testEachLaunchHasTheNextNumberAndKeepsTheKey() throws {
        let stored = try key.load()
        let first = try key.nextLaunch()
        XCTAssertNotEqual(first, 0)
        XCTAssertEqual(try DeviceKey(service: key.service).nextLaunch(), first + 1)
        XCTAssertEqual(try key.load(), stored)
    }

    func testARemovedKeyIsReplacedByAnotherOne() throws {
        let first = try key.load()
        try key.remove()
        XCTAssertNotEqual(try key.load(), first)
    }

    /// CI runs this, uninstalls the app, then runs it again with the first run's key in DAVINCI_EXPECT_KEY.
    func testTheAppKeySurvivesAReinstall() throws {
        let appKey = String(try DeviceKey().load(), radix: 16)
        print("DAVINCI_DEVICE_KEY=\(appKey)")
        if let expected = ProcessInfo.processInfo.environment["DAVINCI_EXPECT_KEY"] {
            XCTAssertEqual(appKey, expected)
        }
    }
}
