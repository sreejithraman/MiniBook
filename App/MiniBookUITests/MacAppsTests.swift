// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// A Mac's Apps page beside the keyboard and trackpad: its running apps over SSH, or the keys that
/// act on the app in front without it.
final class MacAppsTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testAppsAreSwitchedToAndQuitOverSSH() {
        let app = XCUIApplication.minibook(scenario: "mac-apps", autoConnect: true)
        app.press(.desktop)
        app.buttons["apps-show"].waitToExist().tap()
        app.buttons["Trust"].firstMatch.waitToExist().tap()
        let mail = app.macApp("com.apple.mail").waitToExist()
        XCTAssertEqual(app.macApp("com.apple.Safari").value as? String, "In front")
        XCTAssertEqual(app.macApp("com.apple.Notes").value as? String, "Hidden")
        XCTAssertTrue(app.element("mac-battery").exists)
        mail.tap()
        XCTAssertTrue(mail.waitForValue(containing: "In front", timeout: 10), "got “\(mail.value as? String ?? "")”")

        let music = app.macApp("com.apple.Music").waitToExist()
        music.press(forDuration: 1.2)
        app.buttons["Quit"].waitToExist().tap()
        XCTAssertTrue(music.waitForNonExistence(timeout: 10))
        // Nothing reached the Mac as keys.
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "0 key presses"), "\(app.remoteDisplay.value ?? "")")
    }

    @MainActor
    func testTheMacIsPutToSleepOnlyOnceConfirmed() {
        let app = XCUIApplication.minibook(scenario: "mac-apps", autoConnect: true)
        app.press(.desktop)
        app.buttons["apps-show"].waitToExist().tap()
        app.buttons["Trust"].firstMatch.waitToExist().tap()
        app.buttons["mac-sleep"].waitToExist().tap()
        // The sheet's button may be listed twice, once for its popover form.
        let confirm = app.buttons["mac-sleep-confirm"].firstMatch.waitToExist()
        XCTAssertTrue(app.staticTexts["Put “Studio Mac” to Sleep?"].exists)
        // Asked, it is still awake.
        XCTAssertTrue(app.macApp("com.apple.Safari").exists)
        confirm.tap()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 5))
        // The session ends with it, and stays that way until the user connects.
        XCTAssertTrue(app.staticTexts["Disconnected"].waitForExistence(timeout: 20))
        app.buttons["Reconnect"].waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
    }

    /// Folded like a laptop, an iPhone SE has room for the page's keys only. Larger devices have the apps too.
    @MainActor
    func testTheBatteryAndSleepAreInReachOnAShortDeck() {
        let app = XCUIApplication.minibook(scenario: "mac-apps", autoConnect: true, extra: ["-MiniBookFoldOverride", "docked"])
        app.press(.desktop)
        app.buttons["mac-apps-hide"].waitToExist()
        app.openMoreRows()
        app.tapMoreRow(app.element("show-windows"))
        app.buttons["Trust"].firstMatch.waitToExist().tap()
        XCTAssertTrue(app.element("mac-battery").waitForExistence(timeout: 10))
        let page = app.element("mac-apps").frame
        for id in ["mac-battery", "mac-apps-hide", "mac-apps-quit", "mac-apps-spotlight", "mac-apps-missionControl", "mac-sleep"] {
            let frame = app.element(id).frame
            XCTAssertTrue(page.insetBy(dx: -1, dy: -1).contains(frame), id)
            if id != "mac-battery" { XCTAssertTrue(frame.width >= 43.5 && frame.height >= 43.5, "\(id) is \(frame.size)") }
        }
        // Hidden again from the same tile.
        app.openMoreRows()
        let tile = app.element("show-windows")
        XCTAssertTrue(app.moreRow(tile).isSelected)
        app.tapMoreRow(tile)
        app.closeMore()
        XCTAssertTrue(app.element("mac-battery").waitForNonExistence(timeout: 10))
        app.openMoreRows()
        XCTAssertFalse(app.moreRow(tile).isSelected)
        app.tapMoreRow(tile)
        app.closeMore()
        app.buttons["mac-sleep"].waitToExist().tap()
        app.buttons["mac-sleep-confirm"].firstMatch.waitToExist().tap()
        XCTAssertTrue(app.staticTexts["Disconnected"].waitForExistence(timeout: 20))
    }

    /// This Mac has no SSH server: the page says how to turn Remote Login on, and its keys work.
    @MainActor
    func testWithoutSSHThePageExplainsRemoteLoginAndPressesKeys() {
        let app = XCUIApplication.minibook(autoConnect: true)
        app.press(.desktop)
        app.element("mac-apps-without-ssh").waitToExist()
        XCTAssertFalse(app.buttons["apps-show"].exists)
        app.buttons["mac-apps-appSwitcher"].waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "2 key presses"), "\(app.remoteDisplay.value ?? "")")
    }
}
