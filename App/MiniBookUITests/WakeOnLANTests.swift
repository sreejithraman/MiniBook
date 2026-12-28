// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// A computer's MAC address is entered in the editor, and its menu in the library then wakes it.
final class WakeOnLANTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testAMACAddressTypedInTheEditorAddsWake() {
        let app = XCUIApplication.minibook()
        let card = app.buttons["computer-Mac mini"].waitToExist()
        card.press(forDuration: 1.0)
        XCTAssertFalse(app.buttons["Wake"].waitForExistence(timeout: 1), "nothing to wake it with yet")
        app.buttons["Edit"].waitToExist().tap()

        let field = openWakeAddress(in: app)
        field.tap()
        field.typeText("3c:22:fb")
        XCTAssertTrue(field.waitForValue("3c:22:fb, Invalid"), "\(field.value ?? "")")
        XCTAssertTrue(app.staticTexts["Enter a MAC address, such as 3c:22:fb:5d:9a:10."].exists)
        XCTAssertFalse(app.titleBarButton("Save").isEnabled)
        // Finished in capitals, which are saved as macOS writes them.
        field.typeText(":5D:9A:10")
        XCTAssertTrue(field.waitForValue("3c:22:fb:5D:9A:10"), "\(field.value ?? "")")
        XCTAssertTrue(app.titleBarButton("Save").isEnabled)
        app.titleBarButton("Save").tap()
        XCTAssertTrue(app.buttons["Save"].waitForNonExistence(timeout: 5))

        // Saved as macOS writes it.
        card.press(forDuration: 1.0)
        app.buttons["Edit"].waitToExist().tap()
        XCTAssertEqual(openWakeAddress(in: app).value as? String, "3c:22:fb:5d:9a:10")
        app.titleBarButton("Cancel").tap()

        card.press(forDuration: 1.0)
        app.buttons["Wake"].waitToExist().tap()
        XCTAssertTrue(app.element("wake-sent").waitForExistence(timeout: 5))
    }

    @MainActor
    func testWakeFromTheMenuSaysItWasSent() {
        let app = XCUIApplication.minibook()
        app.buttons["computer-Studio Mac"].waitToExist().press(forDuration: 1.0)
        app.buttons["Wake"].waitToExist().tap()
        let note = app.element("wake-sent").waitToExist()
        XCTAssertEqual(note.label, "Wake Sent to “Studio Mac”")
        // Waking again while it is up puts up a new one, which stays its full time.
        app.buttons["computer-Studio Mac"].press(forDuration: 1.0)
        app.buttons["Wake"].waitToExist().tap()
        let woken = Date()
        XCTAssertTrue(note.waitForExistence(timeout: 2))
        XCTAssertTrue(note.waitForNonExistence(timeout: 8), "the note goes by itself")
        XCTAssertGreaterThan(Date().timeIntervalSince(woken), 2, "not as soon as the first one's time is up")
    }

    /// The field is under Wake on LAN, which starts closed.
    private func openWakeAddress(in app: XCUIApplication) -> XCUIElement {
        let field = app.textFields["wake-address"]
        if !field.waitForExistence(timeout: 2) {
            // Its label goes on with "Configured" once there is an address.
            let wake = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Wake on LAN")).firstMatch
            for _ in 0..<4 where !wake.exists || !wake.isHittable { app.swipeUp() }
            wake.waitToExist().tap()
        }
        // On an iPad's short sheet the form has not made it until it is near.
        for _ in 0..<4 where !field.waitForExistence(timeout: 1) || !field.isHittable { app.swipeUp() }
        return field.waitToExist()
    }
}
