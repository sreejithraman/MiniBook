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
        app.buttons["apps-show"].tapAtRest()
        app.buttons["Trust"].firstMatch.waitToExist().tap()
        let mail = app.macApp("com.apple.mail").waitToExist()
        XCTAssertEqual(app.macApp("com.apple.Safari").value as? String, "In front")
        XCTAssertEqual(app.macApp("com.apple.Notes").value as? String, "Hidden")
        mail.tap()
        XCTAssertTrue(mail.waitForValue(containing: "In front", timeout: 10), "got “\(mail.value as? String ?? "")”")

        let music = app.macApp("com.apple.Music").waitToExist()
        music.press(forDuration: 1.2)
        app.buttons["Quit"].waitToExist().tap()
        XCTAssertTrue(music.waitForNonExistence(timeout: 10))
        // Nothing reached the Mac as keys.
        app.expectRemoteDisplay(staysAt: "0 key presses")
    }

    @MainActor
    func testTheMacIsPutToSleepOnlyOnceConfirmed() {
        let app = XCUIApplication.minibook(scenario: "mac-apps", autoConnect: true)
        app.press(.desktop)
        app.buttons["apps-show"].tapAtRest()
        app.buttons["Trust"].firstMatch.waitToExist().tap()
        XCTAssertFalse(app.buttons["mac-sleep"].exists)
        app.openMoreRows()
        // The Mac is still asked while More has the page's place.
        XCTAssertTrue(app.element("mac-battery").waitForExistence(timeout: 10))
        app.tapMoreRow(app.element("mac-sleep"))
        // The sheet's button may be listed twice, once for its popover form.
        let confirm = app.buttons["mac-sleep-confirm"].firstMatch.waitToExist()
        XCTAssertTrue(app.staticTexts["Put “Studio Mac” to Sleep?"].exists)
        // Asked, it is still awake.
        app.expectRemoteDisplay(staysAt: "High Performance")
        confirm.tap()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 5))
        // The session ends with it, and stays that way until the user connects.
        XCTAssertTrue(app.staticTexts["Disconnected"].waitForExistence(timeout: 20))
        app.buttons["Reconnect"].waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
    }

    /// In the row itself, for the app in front. Cancel is where the finger was.
    @MainActor
    func testQuitAsksFirst() {
        let app = XCUIApplication.minibook(scenario: "mac-apps", autoConnect: true, extra: ["-MiniBookQuestionStays"])
        app.press(.desktop)
        app.buttons["apps-show"].tapAtRest()
        app.buttons["Trust"].firstMatch.waitToExist().tap()
        let safari = app.macApp("com.apple.Safari").waitToExist(), mail = app.macApp("com.apple.mail")
        let quit = app.buttons["mac-apps-quit"].waitToExist(), question = app.staticTexts["quit-question"], cancel = app.buttons["quit-cancel"]
        XCTAssertTrue(quit.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        let place = quit.frame, others = ["deck-trackpad", "space-1", "remote-picture"].map { app.element($0).frame }
        func ask() {
            quit.tap()
            question.waitToExist()
        }
        ask()
        XCTAssertEqual(question.label, "Quit Safari?")
        let actions = [quit, app.buttons["mac-apps-spotlight"], app.buttons["mac-apps-missionControl"]]
        for button in actions { XCTAssertFalse(button.exists, "\(button)") }
        XCTAssertTrue(question.exists && cancel.exists && app.buttons["quit-confirm"].exists)
        XCTAssertEqual(["deck-trackpad", "space-1", "remote-picture"].map { app.element($0).frame }, others)
        XCTAssertTrue(cancel.frame.insetBy(dx: -1, dy: -1).contains(place), "\(cancel.frame) is not over \(place)")
        XCTAssertGreaterThanOrEqual(min(app.buttons["quit-confirm"].frame.width, cancel.frame.width), 43.9)
        let shot = XCTAttachment(screenshot: app.screenshot())
        (shot.name, shot.lifetime) = ("quit-question", .keepAlways)
        add(shot)
        cancel.tap()
        XCTAssertTrue(question.waitForNonExistence(timeout: 3))
        for button in actions {
            XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: 3) && button.isEnabled, "\(button)")
        }
        // The second of two quick taps is for Cancel, or for nothing while that is on its way.
        quit.doubleTap()
        XCTAssertTrue(safari.stays { safari.exists })
        if question.exists { cancel.tap() }
        XCTAssertTrue(question.waitForNonExistence(timeout: 3))
        // Another app in front is another question.
        ask()
        mail.tap()
        XCTAssertTrue(question.waitForNonExistence(timeout: 4))
        XCTAssertTrue(mail.waitForValue(containing: "In front", timeout: 10) && safari.exists)
        // The panel goes, and the question with it.
        ask()
        app.press(.trackpad)
        XCTAssertTrue(question.waitForNonExistence(timeout: 4))
        app.press(.desktop)
        XCTAssertTrue(quit.waitToExist().wait(for: \.isEnabled, toEqual: true, timeout: 10) && !question.exists)
        ask()
        XCTAssertEqual(question.label, "Quit Mail?")
        Thread.sleep(forTimeInterval: 0.5)
        app.buttons["quit-confirm"].tap()
        XCTAssertTrue(mail.waitForNonExistence(timeout: 10) && safari.exists)
        app.expectRemoteDisplay(staysAt: "0 key presses")
    }

    @MainActor
    func testTheQuitQuestionGoesByItselfAndIgnoresADoubleTap() {
        let app = XCUIApplication.minibook(scenario: "mac-apps", autoConnect: true)
        app.press(.desktop)
        let quit = app.buttons["mac-apps-quit"].waitToExist(), question = app.staticTexts["quit-question"]
        // The second of two quick taps sends nothing either.
        quit.waitForFrame("at rest") { !$0.isEmpty }
        let place = quit.frame
        quit.doubleTap()
        app.expectRemoteDisplay(staysAt: "0 key presses")
        XCTAssertTrue(question.waitForNonExistence(timeout: 9))
        quit.tapAtRest()
        question.waitToExist()
        XCTAssertFalse(question.waitForNonExistence(timeout: 2))
        XCTAssertTrue(question.waitForNonExistence(timeout: 7))
        XCTAssertTrue((app.remoteDisplay.value as? String)?.contains(" 0 key presses, 0 clicks") == true)
        let hittable = quit.wait(for: \.isHittable, toEqual: true, timeout: 3)
        // Keep the accessibility check even if a touch at the same spot works.
        defer { XCTAssertTrue(hittable) }
        let center = CGPoint(x: place.midX, y: place.midY)
        let cancel = app.buttons["quit-cancel"]
        guard !question.exists, !app.buttons["quit-confirm"].exists, !cancel.exists,
              quit.isEnabled, quit.frame.contains(center), app.frame.contains(center) else {
            return XCTFail("Quit did not return to its place")
        }
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: center.x - app.frame.minX, dy: center.y - app.frame.minY)).tap()
        question.waitToExist()
        cancel.waitToExist().tap()
        XCTAssertTrue(question.waitForNonExistence(timeout: 3))
        app.expectRemoteDisplay(staysAt: " 0 key presses, 0 clicks")
    }

    /// Hide App is in More, for the app in front.
    @MainActor
    func testTheAppInFrontIsHiddenFromMore() {
        let app = XCUIApplication.minibook(scenario: "mac-apps", autoConnect: true)
        app.press(.desktop)
        app.buttons["apps-show"].tapAtRest()
        app.buttons["Trust"].firstMatch.waitToExist().tap()
        let safari = app.macApp("com.apple.Safari").waitToExist()
        app.openMoreRows()
        let hide = app.element("mac-hide-app")
        _ = app.moreRow(hide)
        XCTAssertTrue(hide.waitForValue(containing: "Safari", timeout: 10), "\(hide.value ?? "")")
        app.tapMoreRow(hide)
        XCTAssertTrue(safari.waitToExist().waitForValue(containing: "Hidden", timeout: 10), "\(safari.value ?? "")")
        app.expectRemoteDisplay(staysAt: "0 key presses")
    }

    /// Folded like a laptop, an iPhone SE has room for the page's keys only. Larger devices have the apps too.
    @MainActor
    func testTheKeysAreInReachOnAShortDeck() {
        let app = XCUIApplication.minibook(scenario: "mac-apps", autoConnect: true, extra: ["-MiniBookFoldOverride", "docked"])
        app.press(.desktop)
        app.buttons["mac-apps-quit"].waitToExist()
        app.openMoreRows()
        app.tapMoreRow(app.element("show-windows"))
        app.buttons["Trust"].firstMatch.waitToExist().tap()
        app.openMoreRows()
        XCTAssertTrue(app.element("mac-battery").waitForExistence(timeout: 10))
        _ = app.moreRow(app.element("mac-sleep"))
        app.closeMore()
        let page = app.element("mac-apps").waitToExist().frame
        for id in ["mac-apps-spotlight", "mac-apps-missionControl", "mac-apps-quit"] {
            let frame = app.element(id).waitToExist().frame
            XCTAssertTrue(page.insetBy(dx: -1, dy: -1).contains(frame), id)
            XCTAssertTrue(frame.width >= 43.5 && frame.height >= 43.5, "\(id) is \(frame.size)")
        }
        // Hidden again from the same tile.
        app.openMoreRows()
        let tile = app.element("show-windows")
        XCTAssertTrue(app.moreRow(tile).isSelected)
        app.tapMoreRow(tile)
        XCTAssertTrue(app.element("mac-battery").waitForNonExistence(timeout: 10))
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
        // Nobody knows which app that is.
        let question = app.staticTexts["quit-question"]
        app.buttons["mac-apps-quit"].tap()
        XCTAssertEqual(question.waitToExist().label, "Quit the app in front?")
        app.buttons["quit-cancel"].tap()
        XCTAssertTrue(question.waitForNonExistence(timeout: 3))
        app.expectRemoteDisplay(staysAt: "2 key presses")
        app.buttons["mac-apps-quit"].tap()
        question.waitToExist()
        Thread.sleep(forTimeInterval: 0.5)
        app.buttons["quit-confirm"].tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "4 key presses"), "\(app.remoteDisplay.value ?? "")")
    }
}
