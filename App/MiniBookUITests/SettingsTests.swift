// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// Resetting the settings and removing SSH keys both ask first, and say what they leave alone.
final class SettingsTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testResetAsksAndPutsTheSettingsBack() {
        let app = XCUIApplication.minibook(extra: ["-MiniBookClipboardMode", "off"])
        open("Settings", in: app)
        app.staticTexts["Nothing is shared in either direction, even for computers with Share Clipboard turned on."].waitToExist()
        let reset = app.buttons["reset-settings"]
        for _ in 0..<6 where !reset.exists || !reset.isHittable { app.swipeUp() }
        XCTAssertTrue(reset.isEnabled)

        reset.tap()
        let alert = app.alerts["Reset MiniBook’s Settings?"].waitToExist()
        XCTAssertTrue(alert.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Clipboard sharing will resume")).firstMatch.exists)
        alert.buttons["Cancel"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
        XCTAssertTrue(reset.isEnabled, "nothing was reset")

        reset.tap()
        alert.waitToExist().buttons["Reset"].tap()
        XCTAssertTrue(reset.wait(for: \.isEnabled, toEqual: false, timeout: 5))
    }

    @MainActor
    func testDeletingAKeyNamesItAndCanBeCancelled() {
        let app = XCUIApplication.minibook()
        open("SSH Keys", in: app)
        app.buttons["New Key"].firstMatch.waitToExist().tap()
        app.textFields["ssh-key-name"].waitToExist().tap()
        app.textFields["ssh-key-name"].typeText("Studio")
        app.buttons["Create"].tap()

        let remove = app.buttons["remove-Studio"]
        app.buttons["edit-list"].waitToExist().tap()
        remove.waitToExist().tap()
        let alert = app.alerts["Delete “Studio”?"].waitToExist()
        alert.buttons["Cancel"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
        XCTAssertTrue(remove.exists, "the key is still there")

        remove.tap()
        alert.waitToExist().buttons["Delete Key"].tap()
        app.staticTexts["No SSH Keys"].waitToExist()
    }

    @MainActor
    private func open(_ title: String, in app: XCUIApplication) {
        app.buttons["computer-Studio Mac"].waitToExist()
        if !app.buttons[title].exists { app.buttons["More"].firstMatch.tap() }
        app.buttons[title].waitToExist().tap()
    }
}
