import XCTest

/// Pairing as a person does it, by touch.
@MainActor
final class PairingUITests: XCTestCase {
    func testTheLinkIsPastedWithOneButtonAndNoKeyboard() throws {
        continueAfterFailure = false
        let node = LiveMainNode()
        defer { node.stop() }
        let app = XCUIApplication()
        start(app)
        UIPasteboard.general.string = node.linkWithCode()
        try touch(app.buttons["Pair a cluster"], "pair a cluster")
        let paste = app.descendants(matching: .any)["paste-link"].firstMatch
        try wait(for: paste, "exists == true AND isEnabled == true", "the paste button")
        try keepPicture("pair-with-link")
        XCTAssertEqual(app.textFields.count + app.textViews.count + app.keyboards.count, 0)
        paste.tap()
        try wait(for: paste, "exists == false", "the end of pairing")
        try openBoard(app)
        try wait(for: status("joined", in: app), "exists == true", "the explicitly selected board")
        try keepPicture("pair-with-link-pasted")
    }

    func testALinksCodePairsTheIPadAndAnotherOnePairsItAgainAfterItWasTakenOff() throws {
        continueAfterFailure = false
        let node = LiveMainNode(list: true)
        defer { node.stop() }
        let app = XCUIApplication()
        start(app)
        try pasteOnHub(node.link, app)
        let refused = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", turnedAway)).firstMatch
        try wait(for: refused, "exists == true", "what to do without a code")
        try keepPicture("not-paired")
        try pasteOnHub(node.linkWithCode(), app)
        node.loads = true
        try openBoard(app)
        try wait(for: status("opening the board", in: app), "exists == true", "that the board loads")
        try keepPicture("board-loads")
        node.loads = false
        try wait(for: status("joined", in: app), "exists == true", "the board, with the code")
        try keepPicture("paired")
        app.terminate()
        start(app)
        try openBoard(app)
        try wait(for: status("joined", in: app), "exists == true", "the selected board after another start")
        node.unpairAll()
        try wait(for: status(turnedAway, in: app), "exists == true", "what to do once it was taken off")
        try keepPicture("taken-off")
        try pasteOnBoard(node.linkWithCode(), from: turnedAway, in: app)
        try wait(for: status("joined", in: app), "exists == true", "the board, with another code")
        try keepPicture("paired-again")
    }

    func testOpenedAgainElsewhereTheAppFindsTheClusterItWasPairedWith() throws {
        continueAfterFailure = false
        let node = LiveMainNode()
        defer { node.stop() }
        let app = XCUIApplication()
        start(app)
        try pasteOnHub(node.link, app)
        try openBoard(app)
        try wait(for: status("joined", in: app), "exists == true", "the board at home")
        app.terminate()
        node.moveAway()
        start(app)
        try openBoard(app)
        try wait(for: status("joined", in: app), "exists == true", "the board from elsewhere")
        node.stop()
        try wait(for: status(outOfReach, in: app), "exists == true", "that the cluster is out of reach")
        XCTAssertFalse(status("Local Network", in: app).exists)
        try keepPicture("out-of-reach")
    }

    private let outOfReach = "The cluster can't be reached from here."
    private let turnedAway = "not paired · run davinci-node pair on the main node, then scan its QR code"

    private func start(_ app: XCUIApplication) {
        app.launch()
        let skip = app.buttons["Skip"]
        if skip.waitForExistence(timeout: 2) { skip.tap() }
    }

    private func status(_ text: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func pasteOnHub(_ link: String, _ app: XCUIApplication) throws {
        UIPasteboard.general.string = link
        try touch(app.buttons["Pair a cluster"], "pair a cluster")
        let paste = app.descendants(matching: .any)["paste-link"].firstMatch
        try wait(for: paste, "exists == true AND isEnabled == true", "the paste button")
        paste.tap()
        try wait(for: paste, "exists == false", "the end of pairing")
    }

    private func pasteOnBoard(_ link: String, from text: String, in app: XCUIApplication) throws {
        UIPasteboard.general.string = link
        try touch(status(text, in: app), "the status")
        try touch(app.buttons["Pair with link…"].firstMatch, "the menu's link item")
        let paste = app.descendants(matching: .any)["paste-link"].firstMatch
        try wait(for: paste, "exists == true AND isEnabled == true", "the paste button")
        paste.tap()
    }

    private func openBoard(_ app: XCUIApplication) throws {
        let cluster = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Cluster'")).firstMatch
        try touch(cluster, "the paired cluster")
        let make = app.buttons["+  New board"]
        try wait(for: make, "exists == true AND isHittable == true", "the cluster boards")
        let existing = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Untitled'")).firstMatch
        if existing.waitForExistence(timeout: 5) { existing.tap() } else { make.tap() }
    }
}
