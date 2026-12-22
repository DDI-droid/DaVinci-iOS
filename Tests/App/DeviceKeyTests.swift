import Security
import XCTest

@testable import DaVinci

final class DeviceKeyTests: XCTestCase {
    private let key = DeviceKey(service: "com.ddidroid.davinci.device.tests")

    override func setUpWithError() throws {
        try key.keychain.removeAll()
    }

    override func tearDownWithError() throws {
        try key.keychain.removeAll()
    }

    func testMadeOnceThenReadBackByAnyInstance() throws {
        let first = try key.load()
        XCTAssertTrue(first.contains("PRIVATE KEY"))
        XCTAssertEqual(DeviceKey.hash(of: first).count, MainNode.keyLength)
        XCTAssertEqual(try key.load(), first)
        XCTAssertEqual(try DeviceKey(service: key.keychain.service).load(), first)
    }

    func testKeptOnThisDeviceOnlyAndNeverSynced() throws {
        _ = try key.load()
        let attributes = try XCTUnwrap(key.keychain.attributes(DeviceKey.account))
        XCTAssertEqual(attributes[kSecAttrAccessible as String] as? String, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
        XCTAssertNotEqual(attributes[kSecAttrSynchronizable as String] as? Bool, true)
    }

    func testEachLaunchHasTheNextNumberAndKeepsTheKey() throws {
        let stored = try key.load()
        let first = try key.nextLaunch()
        XCTAssertNotEqual(first, 0)
        XCTAssertEqual(try DeviceKey(service: key.keychain.service).nextLaunch(), first + 1)
        XCTAssertEqual(try key.load(), stored)
    }

    func testARemovedKeyIsReplacedByAnotherOne() throws {
        let first = try key.load()
        try key.keychain.removeAll()
        XCTAssertNotEqual(try key.load(), first)
    }

    /// CI runs this, uninstalls the app, then runs it again with the first run's key hash in DAVINCI_EXPECT_KEY.
    func testTheAppKeySurvivesAReinstall() throws {
        let appKey = DeviceKey.hash(of: try DeviceKey().load())
        print("DAVINCI_DEVICE_KEY=\(appKey)")
        if let expected = ProcessInfo.processInfo.environment["DAVINCI_EXPECT_KEY"] {
            XCTAssertEqual(appKey, expected)
        }
    }
}
