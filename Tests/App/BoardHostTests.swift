import QuartzCore
import UIKit
import XCTest

@testable import DaVinci

@MainActor
final class BoardHostTests: XCTestCase {
    private let patience: TimeInterval = 20

    private func tick(_ host: BoardHost, until done: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(patience)
        while !done() {
            if Date() > deadline { return false }
            host.displayTick()
            RunLoop.main.run(until: Date().addingTimeInterval(0.005))
        }
        return true
    }

    func testOutOfReachTheBoardClosesAtOnceInTheBackgroundAndReopensInTheForeground() throws {
        let rig = try HostedBoard("background-tests")
        defer { rig.remove() }
        let host = try rig.open(HostedBoard.unanswered()).get()
        host.displayTick()
        XCTAssertFalse(host.isSuspended)

        host.enterBackground()
        XCTAssertFalse(host.foreground)
        XCTAssertTrue(host.isSuspended)

        host.enterForeground()
        XCTAssertTrue(host.foreground)
        XCTAssertFalse(host.isSuspended)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: rig.files.root.path), ["Identity"])
    }

    func testItLooksForTheMainNodeASecondAfterItDialsAndNotOnlyOnceTheDialFails() throws {
        let rig = try HostedBoard("looking-tests")
        defer { rig.remove() }
        let host = try rig.open(HostedBoard.unanswered()).get()
        let dialed = Date()
        host.displayTick()
        XCTAssertFalse(host.isLookingForNode)
        XCTAssertTrue(tick(host) { host.isLookingForNode })
        XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(dialed), BoardHost.looksAfter)
        XCTAssertEqual(host.problem, "", "the dial had failed by then")

        // Back in the app it dials afresh, so it waits again.
        host.enterBackground()
        host.enterForeground()
        host.displayTick()
        XCTAssertFalse(host.isLookingForNode)
    }

    func testAMainNodeThatDoesNotAnswerIsDialedWhereItsKeyIsFoundAndThePairedAddressStays() throws {
        let rig = try HostedBoard("finder-tests")
        defer { rig.remove() }
        let node = try HostedBoard.unanswered()
        let saved = SavedMainNode(service: rig.service)
        try saved.save(node)
        let host = try rig.open(node).get()
        XCTAssertTrue(tick(host) { host.isLookingForNode && host.problem.contains(node.address) }, host.problem)
        let status = BoardViewController(opened: .success(host)) { _ in }.statusText
        XCTAssertTrue(status.hasPrefix("no board yet"), status)
        XCTAssertTrue(status.contains("Settings › Privacy & Security › Local Network"), status)

        rig.browser.advertise(key: String(repeating: "ef", count: 32), at: "127.0.0.1:11")
        XCTAssertTrue(host.problem.contains("\(node.address) "), host.problem)
        rig.browser.advertise(key: node.key, at: "127.0.0.1:10")
        XCTAssertTrue(tick(host) { host.problem.contains("127.0.0.1:10 ") }, host.problem)
        XCTAssertEqual(host.node, node)
        XCTAssertEqual(try saved.load(), node)

        // The pairing link again: its address is dialed, though it is the one already kept.
        host.move(to: node.address)
        XCTAssertTrue(tick(host) { host.problem.contains("\(node.address) ") }, host.problem)

        host.enterBackground()
        XCTAssertFalse(host.isLookingForNode)
        XCTAssertFalse(rig.browser.isRunning)
    }

    func testTheBoardOpensTheGPUItDrawsWith() throws {
        let rig = try HostedBoard("gpu-tests")
        defer { rig.remove() }
        let host = try rig.open(HostedBoard.unanswered()).get()
        XCTAssertNotNil(host.gpu, host.renderProblem)
    }

    func testAStepAsksForItsFrameInTheForegroundAndNotInTheBackground() throws {
        let rig = try HostedBoard("frame-tests")
        defer { rig.remove() }
        let host = try rig.open(HostedBoard.unanswered()).get()
        let screen = UIViewController(), view = BoardView(frame: .zero)
        view.use(gpu: host.gpu)
        screen.view = view
        let window = try openWindow(showing: screen)
        defer { window.isHidden = true }
        window.layoutIfNeeded()
        var asked = 0, given = 0
        let nextFrame: () -> CAMetalDrawable? = {
            asked += 1
            let drawable = view.metalLayer.nextDrawable()
            if drawable != nil { given += 1 }
            return drawable
        }
        XCTAssertTrue(host.displayTick(nextFrame: nextFrame))
        XCTAssertEqual(asked, 1)
        XCTAssertEqual(given, 1)

        // It steps there until its changes are saved.
        host.enterBackground()
        XCTAssertFalse(host.displayTick(nextFrame: nextFrame))
        XCTAssertEqual(asked, 1)

        // A step has no frame while the GPU is still at the last one.
        host.enterForeground()
        let deadline = Date().addingTimeInterval(10)
        while !host.displayTick(nextFrame: nextFrame), Date() < deadline {}
        XCTAssertEqual(asked, 2)
        XCTAssertEqual(given, 2)
        XCTAssertEqual(host.renderProblem, "")
    }
}
