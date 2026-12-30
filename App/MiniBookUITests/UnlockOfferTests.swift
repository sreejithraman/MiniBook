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
