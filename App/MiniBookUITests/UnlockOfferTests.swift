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
        unlock.tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 passwords"), "\(app.remoteDisplay.value ?? "")")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “”, 1 key presses"), "typed as a password, after Shift and with no Return: \(app.remoteDisplay.value ?? "")")
        XCTAssertTrue(unlock.waitForNonExistence(timeout: 5), "a password went for this request")
    }

    /// The Mac says over SSH that its lock screen is asking, so Return follows. Its password needs no Face ID yet.
    @MainActor
    private func unlockTheMacThatCanBeAsked() -> XCUIApplication {
        let app = XCUIApplication.minibook(scenario: "locked-apps", autoConnect: true)
        app.remoteDisplay.waitToExist()
        app.press(.desktop)
        app.buttons["apps-show"].waitToExist().tap()
        app.buttons["Trust"].firstMatch.waitToExist().tap()
        let unlock = app.buttons["unlock-offer"].waitToExist()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == 'unlock-offer' AND label == 'Unlock'")).firstMatch.waitForExistence(timeout: 10))
        unlock.tap()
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
        app.remoteDisplay.tap()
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
        app.buttons["unlock-offer"].tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 passwords"), "\(app.remoteDisplay.value ?? "")")
        app.element("password-typed").waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “”, 0 key presses"), "no Return: \(app.remoteDisplay.value ?? "")")
    }

    @MainActor
    func testAnotherPasswordIsEnteredAboveTheKeyboardAndCancelOffersBothAgain() {
        let app = openPasswordField()
        app.buttons["other-password"].tap()
        let field = app.secureTextFields["password-entry-field"].waitToExist()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.element("password-choices").exists)
        keep(app, "entry")
        app.buttons["password-entry-cancel"].tap()
        XCTAssertTrue(app.element("password-choices").waitForExistence(timeout: 5))
        app.buttons["other-password"].waitToExist().tap()
        field.waitToExist().typeText("hunter2\n")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 passwords"), "\(app.remoteDisplay.value ?? "")")
        app.element("password-typed").waitToExist()
        keep(app, "typed")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “”, 0 key presses"), "no Return: \(app.remoteDisplay.value ?? "")")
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
        enter.tap()
        app.secureTextFields["password-entry-field"].waitToExist()
    }

    @MainActor
    func testAMacWhoseDisplaysSleepIsWokenBeforeThePasswordIsTyped() {
        let app = connectToTheLockedMac(isAsleep: true)
        let unlock = app.buttons["unlock-offer"].waitToExist()
        unlock.tap()
        app.element("password-wait").waitToExist()
        XCTAssertFalse(unlock.exists, "a second tap can't start another")
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = "waking"
        picture.lifetime = .keepAlways
        add(picture)
        XCTAssertFalse(app.remoteDisplay.waitForValue(containing: "1 passwords", timeout: 3), "typed while the Mac wakes")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 passwords"), "\(app.remoteDisplay.value ?? "")")
        XCTAssertFalse(app.element("password-wait").exists)
    }

    @MainActor
    func testATapOnTheDesktopCallsThePasswordOff() {
        let app = connectToTheLockedMac(isAsleep: true)
        let unlock = app.buttons["unlock-offer"].waitToExist()
        unlock.tap()
        app.element("password-wait").waitToExist()
        app.remoteDisplay.tap()
        XCTAssertTrue(unlock.waitForExistence(timeout: 5), "offered again")
        XCTAssertFalse(app.remoteDisplay.waitForValue(containing: "1 passwords", timeout: 9))
    }

    @MainActor
    func testTheOfferGoesWhenTheMacUnlocks() {
        let app = connectToTheLockedMac()
        let unlock = app.buttons["unlock-offer"].waitToExist()
        app.showInputPanel("System Keyboard")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        app.typeText("demo")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “demo”"))
        XCTAssertTrue(unlock.exists, "still asking until Return")
        app.typeText("\n")
        XCTAssertTrue(unlock.waitForNonExistence(timeout: 5), "the Mac unlocked")
    }

    @MainActor
    private func openOmarchyUnlock() -> XCUIApplication {
        let app = XCUIApplication.minibook(scenario: "omarchy-locked", autoConnect: true, extra: ["-MiniBookFoldOverride", "docked"])
        app.buttons["strip-show-windows"].waitToExist().tap()
        app.buttons["Trust"].firstMatch.waitToExist().tap()
        app.buttons["unlock-offer"].waitToExist().tap()
        return app
    }

    @MainActor
    func testCancellingTheQuestionOffersUnlockAgain() {
        let app = openOmarchyUnlock()
        let password = app.secureTextFields["prompt-password"].waitToExist()
        app.buttons["Cancel"].tap()
        XCTAssertTrue(password.waitForNonExistence(timeout: 5))
        app.buttons["unlock-offer"].waitToExist().tap()
        password.waitToExist()
    }

    @MainActor
    func testAnOmarchyDesktopsPasswordIsAskedForOnce() {
        let app = openOmarchyUnlock()
        let unlock = app.buttons["unlock-offer"]
        let password = app.secureTextFields["prompt-password"].waitToExist()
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
