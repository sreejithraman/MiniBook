// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// The offer to type the computer's password while the Mac asks for one. In the "locked" scenario
/// the simulated Mac locks a moment after connecting, and unlocks for its password and Return. In
/// "omarchy-locked" an Omarchy desktop does, for a password MiniBook has to ask for first.
final class UnlockOfferTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    private func connectToTheLockedMac(isAsleep: Bool = false) -> XCUIApplication {
        let app = XCUIApplication.minibook(scenario: isAsleep ? "locked-asleep" : "locked", autoConnect: true)
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        return app
    }

    @MainActor
    func testTheOfferTypesThePasswordWithoutReturnAndGoes() {
        let app = connectToTheLockedMac()
        let unlock = app.buttons["unlock-offer"].waitToExist()
        XCTAssertEqual(unlock.label, "Unlock with Face ID")
        XCTAssertFalse(app.buttons["other-password"].exists, "only Unlock at a lock screen")
        unlock.tapAtRest()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 passwords"), "\(app.remoteDisplay.value ?? "")")
        app.expectRemoteDisplay(staysAt: "typed “”, 1 key presses", "typed as a password, after Shift and with no Return")
        XCTAssertTrue(unlock.waitForNonExistence(timeout: 5), "a password went for this request")
    }

    /// Without VoiceOver's hints too. Voice Control goes by the words shown, which come first.
    @MainActor
    func testTheButtonsSayWhichOfTwoComputersWithOneName() {
        for (scenario, label) in [("locked", "Unlock with Face ID"), ("password-field", "Mac Password with Face ID")] {
            let app = XCUIApplication.minibook(scenario: scenario, autoConnect: true, extra: ["-MiniBookSharedName"])
            XCTAssertEqual(app.buttons["unlock-offer"].waitToExist(30).label, "\(label), Studio Mac (studio-mac.local)")
        }
    }

    /// The Mac says over SSH that its lock screen is asking, so Return follows. Its password needs no Face ID yet.
    @MainActor
    private func unlockTheMacThatCanBeAsked() -> XCUIApplication {
        let app = XCUIApplication.minibook(scenario: "locked-apps", autoConnect: true)
        app.remoteDisplay.waitToExist()
        app.press(.desktop)
        app.buttons["apps-show"].tapAtRest()
        app.buttons["Trust"].firstMatch.waitToExist().tap()
        let unlock = app.buttons["unlock-offer"].waitToExist()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == 'unlock-offer' AND label == 'Unlock'")).firstMatch.waitForExistence(timeout: 10))
        unlock.tapAtRest()
        app.element("owner-check-offer").waitToExist()
        let value = app.remoteDisplay.value as? String ?? ""
        XCTAssertTrue(value.contains("1 passwords") && value.contains("typed “”"), value)
        XCTAssertFalse(app.element("password-typed").exists, "Return was pressed")
        XCTAssertFalse(unlock.exists, "it is unlocked")
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = "owner-check-offer"
        picture.lifetime = .keepAlways
        add(picture)
        return app
    }

    @MainActor
    func testUnlockSendsThePasswordAndOffersToRequireFaceID() {
        let app = unlockTheMacThatCanBeAsked()
        XCTAssertEqual(app.buttons["owner-check-accept"].label, "Require Face ID")
        app.buttons["owner-check-accept"].tap()
        XCTAssertTrue(app.element("owner-check-offer").waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Require Face ID Is On'")).firstMatch.waitForExistence(timeout: 5))
    }

    @MainActor
    func testTheOwnerCheckCanBeDeclinedAndTheDesktopUsedMeanwhile() {
        let app = unlockTheMacThatCanBeAsked()
        // The display is the whole window, where XCTest may choose a point under the offer.
        app.element("remote-picture").waitToExist().coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 clicks"), "\(app.remoteDisplay.value ?? "")")
        app.buttons["owner-check-decline"].tap()
        XCTAssertTrue(app.element("owner-check-offer").waitForNonExistence(timeout: 5))
    }

    @MainActor
    private func openPasswordField(_ scenario: String = "password-field", extra: [String] = [], picture: String? = nil) -> XCUIApplication {
        let app = XCUIApplication.minibook(scenario: scenario, autoConnect: true, extra: extra)
        app.element("password-choices").waitToExist()
        if let picture { keep(app, picture) }
        return app
    }

    @MainActor
    private func keep(_ app: XCUIApplication, _ name: String) {
        // Let it arrive.
        Thread.sleep(forTimeInterval: 1)
        // The keyboard is in no window of the app.
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    /// Both can be hit, clear of the toolbar and of each other.
    @MainActor
    private func checkChoices(_ app: XCUIApplication, _ note: String) {
        let own = app.buttons["unlock-offer"], other = app.buttons["other-password"]
        XCTAssertEqual(own.label, "Mac Password with Face ID", note)
        XCTAssertEqual(other.label, "Other Password…", note)
        let toolbar = app.element("control-strip").frame
        for button in [own, other] {
            XCTAssertTrue(button.isHittable && button.frame.height >= 43.9, "\(button) \(note)")
            XCTAssertFalse(button.frame.intersects(toolbar), "\(button.frame) over \(toolbar) \(note)")
            XCTAssertTrue(app.windowFrame.contains(button.frame), "\(button.frame) \(note)")
        }
        XCTAssertFalse(own.frame.insetBy(dx: 1, dy: 1).intersects(other.frame), note)
    }

    @MainActor
    func testAnAppsFieldGetsTheMacsPasswordWithoutReturn() {
        let app = openPasswordField(picture: "choices")
        checkChoices(app, "")
        app.buttons["unlock-offer"].tapAtRest()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 passwords"), "\(app.remoteDisplay.value ?? "")")
        app.element("password-typed").waitToExist()
        app.expectRemoteDisplay(staysAt: "typed “”, 0 key presses", "no Return")
    }

    @MainActor
    func testAnotherPasswordIsEnteredAboveTheKeyboardAndCancelOffersBothAgain() {
        let app = openPasswordField()
        app.buttons["other-password"].tapAtRest()
        let field = app.secureTextFields["password-entry-field"].waitToExist()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.element("password-choices").exists)
        keep(app, "entry")
        app.buttons["password-entry-cancel"].tap()
        XCTAssertTrue(app.element("password-choices").waitForExistence(timeout: 5))
        app.buttons["other-password"].tapAtRest()
        field.waitToExist().typeText("hunter2\n")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 passwords"), "\(app.remoteDisplay.value ?? "")")
        app.element("password-typed").waitToExist()
        keep(app, "typed")
        app.expectRemoteDisplay(staysAt: "typed “”, 0 key presses", "no Return")
    }

    /// Whoever is typing goes on for a while. None of it is for the desktop, nor what comes just after OK.
    @MainActor
    private func typeAsTheFieldCloses(_ app: XCUIApplication, saying message: String, _ press: (String) -> Void) {
        let field = app.secureTextFields["password-entry-field"]
        // On a slow device the field may close before the box is there. It opens again.
        for _ in 0..<3 where !field.exists {
            app.buttons["other-password"].waitToExist().tapAtRest()
            _ = field.waitForExistence(timeout: 5)
        }
        XCTAssertTrue(app.wait(10) { field.hasFocus })
        let stopped = app.staticTexts["password-entry-stopped"], end = Date.now + 40
        press("c")
        XCTAssertNotEqual(field.value as? String, "Password", "the key arrived")
        var isOpen = true
        while isOpen, .now < end {
            press("o")
            isOpen = field.exists
        }
        for key in ["r", "s", "e", "\r"] { press(key) }
        app.expectRemoteDisplay(staysAt: "typed “”, 0 key presses, 0 clicks", "nothing for the desktop")
        XCTAssertTrue(stopped.exists && stopped.label.contains(message), stopped.exists ? stopped.label : "the box went by itself")
        keep(app, "stopped")
        let close = app.buttons["password-entry-close"]
        XCTAssertTrue(close.isHittable && close.frame.height >= 43.9 && app.windowFrame.contains(close.frame), "\(close.frame)")
        close.tap()
        XCTAssertTrue(stopped.waitForNonExistence(timeout: 5))
        app.expectRemoteDisplay(staysAt: "typed “”, 0 key presses, 0 clicks", "nor after OK")
    }

    @MainActor
    func testTypingOnWithAHardwareKeyboardAsTheFieldClosesReachesNothing() throws {
        let app = openPasswordField("password-field-closes")
        try app.requireHardwareKeys()
        typeAsTheFieldCloses(app, saying: "closed. Nothing was typed.", hardwareKeys(app))
        app.typeFirstHardwareKey()
    }

    @MainActor
    private func hardwareKeys(_ app: XCUIApplication) -> (String) -> Void {
        { key in
            if key == "\r" { app.pressHardwareKey(0x28) } else { app.typeKey(key, modifierFlags: []) }
        }
    }

    @MainActor
    private func tapKeys(_ app: XCUIApplication) -> (String) -> Void {
        { key in
            if key == "\r" {
                app.keyboards.buttons.matching(NSPredicate(format: "identifier IN[c] {'send', 'return', 'Return'} OR label IN[c] {'send', 'return'}")).firstMatch.tap()
            } else {
                app.keyboards.keys[key].firstMatch.tap()
            }
        }
    }

    /// The desktop's own keyboard is up before, and comes back.
    @MainActor
    func testTypingOnWithTheOnScreenKeyboardAsTheFieldClosesReachesNothing() {
        let app = XCUIApplication.minibook(scenario: "password-field-closes", autoConnect: true)
        app.showInputPanel("System Keyboard")
        XCTAssertTrue(app.keyboards.keys["c"].waitForExistence(timeout: 10))
        typeAsTheFieldCloses(app, saying: "closed. Nothing was typed.", tapKeys(app))
        app.keyboards.keys["b"].firstMatch.waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “b”"), "\(app.remoteDisplay.value ?? "")")
    }

    /// MiniBook's own keyboard makes way for iOS's, which the password box needs, and comes back.
    @MainActor
    func testMiniBooksKeyboardMakesWayForThePasswordFieldAndComesBack() throws {
        let app = XCUIApplication.minibook(scenario: "password-field-closes", autoConnect: true)
        let screen = app.windowFrame.size
        try XCTSkipUnless(min(screen.width, screen.height) >= 600, "needs an iPad or an open iPhone Duo")
        app.press(.keyboard)
        let key = app.element("mac-key-b")
        key.waitToExist()
        typeAsTheFieldCloses(app, saying: "closed. Nothing was typed.") { letter in
            XCTAssertFalse(key.exists, "iOS's keyboard is up instead")
            tapKeys(app)(letter)
        }
        key.waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “b”"), "\(app.remoteDisplay.value ?? "")")
    }

    /// The next connection is there at once. The keyboard is the one there is: a simulator with a hardware keyboard
    /// connected hides the one on screen.
    @MainActor
    func testTypingOnAsTheConnectionDropsReachesNothing() {
        let app = openPasswordField("password-field-drops")
        let tap = tapKeys(app), press = hardwareKeys(app), onScreen = app.keyboards.keys["c"].firstMatch
        // Asked once, before the first key: XCTest can't always tell while the box changes.
        var isOnScreen: Bool?
        typeAsTheFieldCloses(app, saying: "ended. Nothing was typed.") { key in
            let taps = isOnScreen ?? (onScreen.exists && onScreen.isHittable)
            isOnScreen = taps
            if taps { tap(key) } else { press(key) }
        }
    }

    @MainActor
    func testTheChoicesFitWithLargeText() {
        let size = "UICTContentSizeCategoryAccessibilityXXXL"
        let app = openPasswordField(extra: ["-UIPreferredContentSizeCategoryName", size], picture: "choices-large-text")
        checkChoices(app, size)
    }

    @MainActor
    func testWithoutAMacPasswordOneIsEntered() {
        let app = openPasswordField("password-field-only", picture: "enter-password")
        XCTAssertFalse(app.buttons["unlock-offer"].exists || app.buttons["other-password"].exists)
        let enter = app.buttons["enter-password"]
        XCTAssertEqual(enter.label, "Enter Password…")
        enter.tapAtRest()
        app.secureTextFields["password-entry-field"].waitToExist()
    }

    @MainActor
    func testATapOnTheDesktopCallsThePasswordOff() {
        let app = connectToTheLockedMac(isAsleep: true)
        let unlock = app.buttons["unlock-offer"].waitToExist()
        unlock.tapAtRest()
        app.element("password-wait").waitToExist()
        app.remoteDisplay.tap()
        XCTAssertTrue(unlock.waitForExistence(timeout: 5), "offered again")
        XCTAssertFalse(app.remoteDisplay.waitForValue(containing: "1 passwords", timeout: 9))
    }

    @MainActor
    private func openOmarchyUnlock() -> XCUIApplication {
        let app = XCUIApplication.minibook(scenario: "omarchy-locked", autoConnect: true, extra: ["-MiniBookFoldOverride", "docked"])
        app.buttons["strip-show-windows"].tapAtRest()
        app.buttons["Trust"].firstMatch.waitToExist().tap()
        app.buttons["unlock-offer"].tapAtRest()
        return app
    }

    @MainActor
    func testAnOmarchyDesktopsPasswordIsAskedForOnce() {
        let app = openOmarchyUnlock()
        let unlock = app.buttons["unlock-offer"]
        let password = app.secureTextFields["prompt-password"].waitToExist()
        // Cancelled, the question can be asked again.
        app.buttons["Cancel"].tap()
        XCTAssertTrue(password.waitForNonExistence(timeout: 5))
        unlock.tapAtRest()
        password.waitToExist()
        let identity = app.element("prompt-identity").label
        XCTAssertTrue(identity.contains("Studio Mac") && identity.contains("Unlock as “demo”"), identity)
        password.typeText("wrong\n")
        app.element("prompt-error").waitToExist()
        password.tap()
        password.typeText("linux\n")
        XCTAssertTrue(password.waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 passwords"), "\(app.remoteDisplay.value ?? "")")
        XCTAssertFalse(unlock.exists, "a password went for this request")
    }
}
