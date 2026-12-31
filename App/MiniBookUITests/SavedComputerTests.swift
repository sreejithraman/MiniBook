// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// What opens from the library: a session out of its computer's card, and the editor out of a setup guide.
final class SavedComputerTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// The zoom out of a card brings system gestures that close what it opened. On the desktop they are the
    /// computer's, and only Disconnect goes back.
    @MainActor
    func testGesturesOnTheDesktopLeaveASessionOpenedFromItsCardUp() {
        let app = XCUIApplication()
        // Not in UI-test mode, which turns off animations and with them the zoom.
        app.launchArguments = ["-MiniBookScenario", "hp", "-MiniBookDiagnostics"]
        app.launch()
        let card = app.buttons["computer-Studio Mac"].waitToExist()
        card.tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        let display = app.remoteDisplay
        var clicks = 0
        func checkSession(after gesture: String) {
            clicks += 1
            // A session on its way out is still there for a moment.
            Thread.sleep(forTimeInterval: 1)
            XCTAssertTrue(display.exists && display.isHittable, "\(gesture) closed the session")
            display.tap()
            XCTAssertTrue(app.waitForRemoteDisplay(containing: " \(clicks) clicks", timeout: 10), "no click after \(gesture): \(display.value ?? "")")
        }
        func drag(from start: CGVector, to end: CGVector) {
            display.coordinate(withNormalizedOffset: start).press(forDuration: 0.05, thenDragTo: display.coordinate(withNormalizedOffset: end))
        }

        checkSession(after: "opening")
        let fitted = zoom(of: display)
        display.pinch(withScale: 2.5, velocity: 2)
        XCTAssertNotEqual(zoom(of: display), fitted, "the desktop should have the pinch")
        checkSession(after: "a pinch out")
        display.pinch(withScale: 0.3, velocity: -2)
        checkSession(after: "a pinch in")
        display.pinch(withScale: 0.3, velocity: -2)
        checkSession(after: "a pinch in at the smallest size")
        drag(from: CGVector(dx: 0.5, dy: 0.2), to: CGVector(dx: 0.5, dy: 0.8))
        checkSession(after: "a drag down")
        drag(from: CGVector(dx: 0.003, dy: 0.5), to: CGVector(dx: 0.8, dy: 0.5))
        checkSession(after: "a drag from the leading edge")

        app.disconnectSession()
        XCTAssertTrue(display.waitForNonExistence(timeout: 10))
        XCTAssertTrue(card.waitToExist().isHittable)
    }

    @MainActor
    func testAGuideLeadsToAddingTheComputer() {
        let app = XCUIApplication.minibook(scenario: "empty")
        for kind in ["mac", "omarchy"] {
            app.buttons["setup-guide-\(kind)"].waitToExist().tap()
            app.navigationBars["Setup Guide"].waitToExist()
            if kind == "omarchy" {
                let wayShare = app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'omarchy pkg add wayshare'")).firstMatch
                wayShare.waitToExist()
                app.buttons["TailRemote"].waitToExist().tap()
                let address = app.staticTexts.containing(NSPredicate(format: "label CONTAINS '.ts.net:7443'")).firstMatch
                address.waitToExist()
                XCTAssertTrue(wayShare.waitForNonExistence(timeout: 5))
                app.buttons["WayShare"].tap()
                wayShare.waitToExist()
            }
            app.buttons["help-add-computer"].waitToExist().tap()
            app.textFields["address"].waitToExist()
            XCTAssertFalse(app.navigationBars["Setup Guide"].exists)
            app.titleBarButton("Cancel").tap()
            XCTAssertTrue(app.textFields["address"].waitForNonExistence(timeout: 5))
        }
    }

    @MainActor
    private func zoom(of display: XCUIElement) -> String? {
        (display.value as? String)?.components(separatedBy: ", ").first { $0.hasPrefix("zoom ") }
    }
}
