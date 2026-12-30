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
        // At its edge: the title's round buttons are drawn 44 points wide, more than their labels.
        displays.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(CGVector(dx: -19, dy: 0)).tap()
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
        // At its edge, as for the displays.
        app.buttons["title-files"].waitToExist().coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(CGVector(dx: 19, dy: 0)).tap()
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
        // Screen Sharing itself sends to Downloads, and shows no folders.
        let send = app.buttons["files-quick-send"].waitToExist()
        XCTAssertTrue(send.isEnabled && send.label.contains("To Downloads"), send.label)
        XCTAssertFalse(app.buttons["files-browse"].exists)
        app.buttons["files-sign-in"].waitToExist().tap()
        app.buttons["Cancel"].firstMatch.waitToExist().tap()
        let sheetSend = app.buttons["files-send"].waitToExist()
        XCTAssertTrue(sheetSend.isEnabled && sheetSend.label.contains("To Downloads"), sheetSend.label)
        app.buttons["Done"].tap()
        XCTAssertTrue(app.remoteDisplay.waitForExistence(timeout: 5))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
    }

    private static let largestText = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]

    /// On a phone the largest text needs a sheet: a popover shows two or three words.
    @MainActor
    func testTheLargestTextGetsASheet() throws {
        let app = session("two-displays", extra: Self.largestText)
        try XCTSkipIf(app.frame.width > 500, "a wide screen has room for the popover")
        app.buttons["title-displays"].waitToExist().tap()
        XCTAssertGreaterThan(app.buttons["display-1"].waitToExist().frame.width, app.frame.width * 0.9)
        let other = app.buttons["display-2"]
        if !other.isHittable { app.swipeUp() }
        other.tap()
        XCTAssertTrue(other.waitForNonExistence(timeout: 5))
        XCTAssertEqual(app.buttons["title-displays"].waitToExist().value as? String, "Display 2 selected")

        app.buttons["title-files"].tap()
        XCTAssertGreaterThan(app.buttons["files-quick-send"].waitToExist().frame.width, app.frame.width * 0.9)
        let browse = app.buttons["files-browse"]
        if !browse.isHittable { app.swipeUp() }
        browse.tap()
        app.element("file-Documents").waitToExist()
    }

    /// The title's round buttons are drawn 44 points wide, more than their labels.
    @MainActor
    func testTheTitleButtonsTakeTapsAtTheirEdges() {
        let app = session("two-displays")
        for (control, content) in [("title-displays", "display-1"), ("title-files", "files-quick-send")] {
            for x in [-19.0, 19.0] {
                let button = app.buttons[control].waitToExist()
                button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(CGVector(dx: x, dy: 0)).tap()
                app.element(content).waitToExist()
                app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8)).tap()
                XCTAssertTrue(app.element(content).waitForNonExistence(timeout: 5))
            }
        }
    }
}
