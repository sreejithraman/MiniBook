// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// The title bar: the connection, the displays and where files go.
final class DestinationsTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    private func session(_ scenario: String, mode: String = "High Performance", extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication.minibook(scenario: scenario, autoConnect: true, extra: extra)
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: mode))
        return app
    }

    @MainActor
    func testTheTitleTellsHowTheSessionIsConnected() {
        let app = session("standard", mode: "Standard")
        let title = app.buttons["title-connection"].waitToExist()
        XCTAssertEqual(title.label, "Studio Mac")
        XCTAssertEqual(title.value as? String, "Connected")
        title.tap()
        let protection = app.element("connection-protection").waitToExist()
        XCTAssertTrue(protection.label.contains("Encrypted"), protection.label)
        XCTAssertFalse(app.buttons["Disconnect"].exists, "leaving is in More")
    }

    @MainActor
    func testAnUnencryptedSessionSaysSoInTheTitle() {
        let app = session("vnc", mode: "Standard")
        XCTAssertEqual(app.buttons["title-connection"].waitToExist().value as? String, "Not Secure")
    }

    @MainActor
    func testDisplaysAreChosenFromTheTitle() {
        let app = session("two-displays")
        let displays = app.buttons["title-displays"].waitToExist()
        XCTAssertEqual(displays.value as? String, "Display 1 selected")
        displays.tap()
        XCTAssertTrue(app.buttons["display-1"].waitToExist().isSelected)
        app.buttons["display-2"].tap()
        XCTAssertTrue(app.buttons["display-2"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        XCTAssertEqual(displays.value as? String, "Display 2 selected")
    }

    @MainActor
    func testOneDisplayLeavesNothingToChoose() {
        let app = session("hp")
        app.buttons["title-files"].waitToExist()
        XCTAssertFalse(app.buttons["title-displays"].exists)
    }

    @MainActor
    func testEachSendNamesItsOwnFolder() {
        let app = session("hp")
        app.buttons["title-files"].waitToExist().tap()
        XCTAssertTrue(app.buttons["files-quick-send"].waitToExist().label.contains("To Downloads"))
        app.buttons["files-browse"].tap()
        app.element("file-Documents").waitToExist().tap()
        XCTAssertTrue(app.buttons["files-send"].waitToExist().label.contains("Documents"))
        XCTAssertFalse(app.buttons["files-quick-send"].exists, "the title has it")
        app.buttons["Done"].tap()
        // Browsing leaves the title's destination alone.
        app.buttons["title-files"].waitToExist().tap()
        XCTAssertTrue(app.buttons["files-quick-send"].waitToExist().label.contains("To Downloads"))
    }

    @MainActor
    func testWithoutTheTitleFilesOffersBothFolders() {
        let app = session("hp")
        app.tapSessionControl("enter-full-screen")
        XCTAssertTrue(app.buttons["title-files"].waitForNonExistence(timeout: 5))
        app.tapSessionControl("open-files")
        XCTAssertTrue(app.buttons["files-quick-send"].waitToExist().label.contains("To Downloads"))
        XCTAssertTrue(app.buttons["files-send"].exists)
    }

    @MainActor
    func testTurningTheFileSignInDownKeepsTheDesktop() {
        let app = session("files-send-only")
        app.buttons["title-files"].waitToExist().tap()
        app.buttons["files-sign-in"].waitToExist().tap()
        app.buttons["Cancel"].firstMatch.waitToExist().tap()
        app.buttons["files-send"].waitToExist()
        app.buttons["Done"].tap()
        XCTAssertTrue(app.remoteDisplay.waitForExistence(timeout: 5))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
    }
}
