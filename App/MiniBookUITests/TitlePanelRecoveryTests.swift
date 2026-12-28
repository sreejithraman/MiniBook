// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// The title bar's panels and Files when the session drops.
final class TitlePanelRecoveryTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    private func session(_ scenario: String) -> XCUIApplication {
        let app = XCUIApplication.minibook(scenario: scenario, autoConnect: true)
        app.remoteDisplay.waitToExist()
        return app
    }

    /// Opens a panel, waits until reconnecting has failed, and gets the session back.
    @MainActor
    private func recover(from control: String, showing content: String) {
        let app = session("reconnect-fails")
        app.buttons[control].waitToExist().tap()
        app.element(content).waitToExist()
        app.element("connection-failure").waitToExist(60)
        XCTAssertTrue(app.element(content).waitForNonExistence(timeout: 5))
        app.buttons["Try Again"].waitToExist().tap()
        XCTAssertTrue(app.element("connection-failure").waitForNonExistence(timeout: 10), "the first tap has to count")
        app.buttons[control].waitToExist(30)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        XCTAssertFalse(app.element(content).waitForExistence(timeout: 2), "it must not come back by itself")
        app.buttons[control].tap()
        app.element(content).waitToExist()
    }

    @MainActor
    func testRecoveringWithTheConnectionOpen() { recover(from: "title-connection", showing: "connection-protection") }
    @MainActor
    func testRecoveringWithTheDisplaysOpen() { recover(from: "title-displays", showing: "display-1") }
    @MainActor
    func testRecoveringWithFilesOpen() { recover(from: "title-files", showing: "files-quick-send") }

    /// The displays go from the title while reconnecting, and their panel with them. The rest still works.
    @MainActor
    func testLosingTheDisplaysClosesTheirPanelAlone() {
        let app = session("drop-files")
        app.buttons["title-displays"].waitToExist().tap()
        app.element("display-1").waitToExist()
        // Out of reach until the panel has gone.
        app.buttons["Disconnect"].waitToExist(150)
        XCTAssertFalse(app.element("display-1").exists)
        app.buttons["Disconnect"].tap()
        XCTAssertTrue(app.buttons["title-connection"].waitForNonExistence(timeout: 10), "the first tap has to count")
    }

    @MainActor
    func testInterruptedTransfersStayWithinReach() {
        let app = session("drop-files")
        let files = app.buttons["title-files"].waitToExist()
        files.tap()
        app.buttons["files-browse"].waitToExist().tap()
        app.element("file-Documents").waitToExist().tap()
        app.element("file-Notes.txt").waitToExist().tap()
        // Enough that some are still to come when the session drops.
        for name in ["Readme", "Notes", "Readme", "Notes", "Readme"] { app.element("file-\(name).txt").tap() }
        app.element("transfer-Readme.txt").waitToExist()
        app.buttons["Done"].tap()
        // The session drops, and nobody is looking.
        let marked = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "A transfer failed"), object: files)
        XCTAssertEqual(XCTWaiter.wait(for: [marked], timeout: 150), .completed, "\(files.value ?? "")")

        files.tap()
        app.element("files-transfers").waitToExist().tap()
        app.staticTexts["Files Aren’t Available"].waitToExist()
        app.element("transfer-Notes.txt").waitToExist()
        app.element("transfer-Readme.txt").waitToExist()
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["Done"].waitForNonExistence(timeout: 5))
        XCTAssertNotEqual(files.value as? String, "A transfer failed", "they have been seen")
    }

    @MainActor
    func testCancellingATransferUnderWay() {
        let app = session("drop-files")
        app.buttons["title-files"].waitToExist().tap()
        app.buttons["files-browse"].waitToExist().tap()
        app.element("file-Documents").waitToExist().tap()
        app.element("file-Readme.txt").waitToExist().tap()
        // Its button is part of the row for VoiceOver, and at the row's end for a finger.
        let row = app.element("transfer-Readme.txt").waitToExist()
        row.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: -14, dy: 0)).tap()
        let cancelled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "Cancelled"), object: row)
        XCTAssertEqual(XCTWaiter.wait(for: [cancelled], timeout: 60), .completed, row.label)
        XCTAssertTrue(app.element("file-Readme.txt").exists, "the connection goes on")
    }
}
