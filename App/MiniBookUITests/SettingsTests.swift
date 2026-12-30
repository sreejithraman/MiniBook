// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// Resetting the settings and removing SSH keys both ask first, and say what they leave alone.
final class SettingsTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    override func tearDown() { XCUIDevice.shared.orientation = .portrait }

    @MainActor
    func testResetAsksAndPutsTheSettingsBack() {
        let app = XCUIApplication.minibook(extra: ["-MiniBookClipboardMode", "off"])
        // A toolbar of the person's own, which a reset leaves alone.
        openStudioMacsToolbarEditor(in: app)
        let escape = app.element("edit-key.41").waitToExist()
        escape.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).withOffset(CGVector(dx: 28, dy: 0)).tap()
        app.buttons["Delete"].waitToExist().tap()
        XCTAssertTrue(escape.waitForNonExistence(timeout: 5))
        app.buttons["close-toolbar-editor"].tap()
        app.disconnectSession()

        open("Settings", in: app)
        XCTAssertEqual(app.switches["natural-scrolling"].waitToExist().value as? String, "1", "natural scrolling is on by default")
        XCTAssertFalse(app.buttons["SSH Keys"].exists, "SSH keys have their own page")
        let clicks = app.switches["keyboard-clicks"]
        for _ in 0..<6 where !clicks.exists || !clicks.isHittable { app.swipeUp() }
        let before = clicks.waitToExist().value as? String
        clicks.switches.firstMatch.tap()
        XCTAssertNotEqual(clicks.value as? String, before)
        for _ in 0..<6 where !app.switches["natural-scrolling"].isHittable { app.swipeDown() }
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
        app.titleBarButton("Done").tap()

        open("Settings", in: app)
        app.staticTexts["Copies from the computer arrive automatically. This device sends only when you paste."].waitToExist()
        for _ in 0..<6 where !clicks.exists || !clicks.isHittable { app.swipeUp() }
        XCTAssertEqual(clicks.value as? String, before, "Mac Keyboard is back too")
        app.titleBarButton("Done").tap()
        // The computer is still there, with the toolbar as it was made.
        openStudioMacsToolbarEditor(in: app)
        app.element("edit-key.43").waitToExist()
        XCTAssertFalse(app.element("edit-key.41").exists)
    }

    @MainActor
    private func openStudioMacsToolbarEditor(in app: XCUIApplication) {
        app.buttons["computer-Studio Mac"].waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.openToolbarEditor()
    }

    /// Clipboard Sharing in Settings limits each computer's own choice, and gives it back.
    @MainActor
    func testClipboardSharingOffHoldsEachComputersChoice() {
        let app = XCUIApplication.minibook()
        let share = app.switches["share-clipboard"]
        func openAudioAndClipboard() {
            app.buttons["computer-Studio Mac"].waitToExist().press(forDuration: 1.5)
            app.buttons["Edit"].waitToExist().tap()
            app.textFields["address"].waitToExist()
            let group = app.buttons["Audio and Clipboard"]
            for _ in 0..<4 where !group.exists || !group.isHittable { app.swipeUp() }
            group.waitToExist().tap()
            for _ in 0..<3 where !share.exists || !share.isHittable { app.swipeUp() }
            share.waitToExist()
        }
        func choose(_ mode: String) {
            open("Settings", in: app)
            let choice = app.buttons[mode].waitToExist()
            for _ in 0..<4 where !choice.isHittable { app.swipeUp() }
            choice.tap()
            app.titleBarButton("Done").tap()
        }

        openAudioAndClipboard()
        XCTAssertEqual(share.value as? String, "1")
        XCTAssertTrue(share.isEnabled)
        app.titleBarButton("Cancel").tap()

        choose("Off")
        openAudioAndClipboard()
        XCTAssertEqual(share.value as? String, "0", "Settings shares with no computer")
        XCTAssertFalse(share.isEnabled)
        XCTAssertTrue(share.label.contains("Clipboard Sharing is off in MiniBook’s Settings."), share.label)
        // Saving something else must not save the switch as it looks now.
        for _ in 0..<4 where !app.textFields["name"].isHittable { app.swipeDown() }
        app.textFields["name"].tap()
        app.textFields["name"].typeText(" ")
        app.titleBarButton("Save").tap()

        choose("When You Paste")
        openAudioAndClipboard()
        XCTAssertEqual(share.value as? String, "1", "the computer’s own choice is back")
        XCTAssertTrue(share.isEnabled)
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

    /// A server trusted in a session is counted beside Known Hosts, and no longer once it is forgotten.
    @MainActor
    func testKnownHostsAreCountedAndForgotten() {
        let app = XCUIApplication.minibook(scenario: "mac-apps", autoConnect: true)
        app.press(.desktop)
        app.buttons["apps-show"].waitToExist().tap()
        app.buttons["Trust"].firstMatch.waitToExist().tap()
        app.macApp("com.apple.mail").waitToExist()
        app.disconnectSession()

        open("SSH Keys", in: app)
        let row = app.buttons["known-hosts"].waitToExist()
        XCTAssertTrue(app.staticTexts["No SSH Keys"].exists, "offered without a key")
        expectCount("1", in: row)
        row.tap()
        app.buttons["edit-list"].waitToExist().tap()
        let forget = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "remove-")).firstMatch
        forget.waitToExist().tap()
        let alert = app.alerts.firstMatch.waitToExist()
        XCTAssertTrue(alert.label.hasPrefix("Forget “"), alert.label)
        alert.buttons["Cancel"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
        XCTAssertTrue(forget.exists, "the server is still there")
        app.buttons["BackButton"].tap()
        expectCount("1", in: row)

        row.tap()
        app.buttons["edit-list"].waitToExist().tap()
        forget.waitToExist().tap()
        alert.waitToExist().buttons["Forget Host"].tap()
        app.staticTexts["No Known Hosts"].waitToExist()
        app.buttons["BackButton"].tap()
        expectCount("0", in: row)
    }

    @MainActor
    private func expectCount(_ count: String, in row: XCUIElement, line: UInt = #line) {
        let hasCount = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND value == %@", count), object: row)
        XCTAssertEqual(XCTWaiter.wait(for: [hasCount], timeout: 5), .completed, "\(row.value ?? "nothing")", line: line)
    }

    @MainActor
    private func open(_ title: String, in app: XCUIApplication) {
        app.buttons["computer-Studio Mac"].waitToExist()
        if !app.buttons[title].exists { app.buttons["More"].firstMatch.tap() }
        app.buttons[title].waitToExist().tap()
    }
}
