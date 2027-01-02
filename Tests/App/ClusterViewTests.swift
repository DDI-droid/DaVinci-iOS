import UIKit
import XCTest

@testable import DaVinci

@MainActor
final class ClusterViewTests: XCTestCase {
    func testDeviceListKeepsMainNodeAndReachability() {
        let devices = [ClusterDevice(key: "main", name: "main", kind: "Node", isMain: true, reachable: true, since: 0, boards: []),
                       ClusterDevice(key: "worker", name: "worker", kind: "Node", isMain: false, reachable: false, since: 123, boards: [1])]
        let view = ClusterView(devices: devices)
        XCTAssertEqual(view.devices.map(\.name), ["main", "worker"])
        XCTAssertTrue(view.devices[0].isMain)
        XCTAssertFalse(view.devices[1].reachable)
        view.update(devices: [devices[0]])
        XCTAssertEqual(view.devices, [devices[0]])
    }
}
