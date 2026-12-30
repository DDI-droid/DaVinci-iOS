import XCTest

/// Pairing as a person does it, by touch.
@MainActor
final class PairingUITests: XCTestCase {
    func testTheLinkIsPastedWithOneButtonAndNoKeyboard() throws {
        continueAfterFailure = false
        let node = LiveMainNode()
        defer { node.stop() }
        UIPasteboard.general.string = node.linkWithCode()
        let app = XCUIApplication()
        app.launch()
        let paste = try pasteButton(from: "no board yet", in: app)
        try keepPicture("pair-with-link")
        XCTAssertEqual(app.textFields.count + app.textViews.count + app.keyboards.count, 0)

        paste.tap()
        try wait(for: status("joined", in: app), "exists == true", "the board of the pasted link")
        XCTAssertFalse(paste.exists)
        try keepPicture("pair-with-link-pasted")
    }

    /// The main node runs in the test's process and lets in only the iPads on its list.
    func testALinksCodePairsTheIPadAndAnotherOnePairsItAgainAfterItWasTakenOff() throws {
        continueAfterFailure = false
        let node = LiveMainNode(list: true)
        defer { node.stop() }
        let app = XCUIApplication()
        app.launch()
        try paste(node.link, from: "no board yet", in: app)
        try wait(for: status(turnedAway, in: app), "exists == true", "what to do without a code")
        try keepPicture("not-paired")

        node.loads = true
        try paste(node.linkWithCode(), from: turnedAway, in: app)
        try wait(for: status("no board yet · the main node is opening the board", in: app), "exists == true", "that the board loads")
        try keepPicture("board-loads")
        node.loads = false
        try wait(for: status("joined", in: app), "exists == true", "the board, with the code")
        XCTAssertFalse(status(turnedAway, in: app).exists)
        try keepPicture("paired")
        app.terminate()
        app.launch()
        try wait(for: status("joined", in: app), "exists == true", "the board after another start")

        node.unpairAll()
        try wait(for: status(turnedAway, in: app), "exists == true", "what to do once it was taken off")
        try keepPicture("taken-off")
        try paste(node.linkWithCode(), from: turnedAway, in: app)
        try wait(for: status("joined", in: app), "exists == true", "the board, with another code")
        XCTAssertFalse(status(turnedAway, in: app).exists)
        try keepPicture("paired-again")
    }

    /// Paired at home and opened again outside, where another address leads to the cluster than the link's.
    func testOpenedAgainElsewhereTheAppFindsTheClusterItWasPairedWith() throws {
        continueAfterFailure = false
        let node = LiveMainNode()
        defer { node.stop() }
        let app = XCUIApplication()
        app.launch()
        try paste(node.link, from: "no board yet", in: app)
        try wait(for: status("joined", in: app), "exists == true", "the board at home")
        app.terminate()
        node.moveAway()
        app.launch()
        try wait(for: status("joined", in: app), "exists == true", "the board from elsewhere")

        node.stop()
        try wait(for: status(outOfReach, in: app), "exists == true", "that the cluster is out of reach")
        XCTAssertFalse(status("Local Network", in: app).exists)
        try keepPicture("out-of-reach")
    }

    private let outOfReach = "The cluster can't be reached from here."
    private let turnedAway = "not paired · run davinci-node pair on the main node, then scan its QR code"

    private func status(_ text: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func paste(_ link: String, from text: String, in app: XCUIApplication) throws {
        UIPasteboard.general.string = link
        try pasteButton(from: text, in: app).tap()
    }

    /// Behind the status that says this text.
    private func pasteButton(from text: String, in app: XCUIApplication) throws -> XCUIElement {
        try touch(status(text, in: app), "the status")
        try touch(app.buttons["Pair with link…"].firstMatch, "the menu's link item")
        let paste = app.descendants(matching: .any)["paste-link"].firstMatch
        try wait(for: paste, "exists == true AND isEnabled == true", "the paste button")
        return paste
    }
}
