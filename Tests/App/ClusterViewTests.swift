import UIKit
import XCTest

@testable import DaVinci

@MainActor
final class ClusterViewTests: XCTestCase {
    func testDeviceListKeepsMainNodeAndReachability() {
        let devices = [ClusterDevice(name: "main", architecture: "x64", isMain: true, reachable: true),
                       ClusterDevice(name: "worker", architecture: "ARM", isMain: false, reachable: false)]
        let view = ClusterView(devices: devices)
        XCTAssertEqual(view.devices.map(\.name), ["main", "worker"])
        XCTAssertTrue(view.devices[0].isMain)
        XCTAssertFalse(view.devices[1].reachable)
    }
}
