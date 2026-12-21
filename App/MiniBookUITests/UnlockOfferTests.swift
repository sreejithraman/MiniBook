// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// The offer to type the computer's password while the Mac asks for one. In the "locked" scenario
/// the simulated Mac locks a moment after connecting, and unlocks for its password and Return.
final class UnlockOfferTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    private func connectToTheLockedMac() -> XCUIApplication {
        let app = XCUIApplication.minibook(scenario: "locked", autoConnect: true)
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        return app
    }

    @MainActor
    func testTheOfferTypesThePasswordWithoutReturnAndGoes() {
        let app = connectToTheLockedMac()
        let unlock = app.buttons["unlock-offer"].waitToExist()
        XCTAssertTrue(unlock.label.hasPrefix("Unlock"), unlock.label)
        unlock.tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 passwords"), "\(app.remoteDisplay.value ?? "")")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “”, 0 key presses"), "typed as a password, with no Return: \(app.remoteDisplay.value ?? "")")
        XCTAssertTrue(unlock.waitForNonExistence(timeout: 5), "a password went for this request")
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
}
