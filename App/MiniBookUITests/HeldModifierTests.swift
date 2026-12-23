// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// A modifier on the laptop keyboard under one finger. XCUITest has no gesture that keeps a finger down
/// while another taps, so what a held modifier does to other keys is the package's `HeldModifierTests`'.
final class HeldModifierTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testATapLatchesAModifierAndAHoldDoesNot() {
        let app = XCUIApplication.minibook(scenario: "controls", autoConnect: true, extra: ["-MiniBookFoldOverride", "docked"])
        app.element("desktop-zone").waitToExist(30)
        app.element("mac-keyboard").waitToExist()
        let shift = app.element("modifier-shift")
        shift.tap()
        XCTAssertTrue(shift.waitForValue(containing: "On for the next key"))
        app.element("mac-key-a").tap()
        app.element("mac-key-b").tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “Ab”, 3 key presses"), "\(app.remoteDisplay.value ?? "")")
        shift.press(forDuration: 0.8)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “Ab”, 4 key presses"), "\(app.remoteDisplay.value ?? "")")
        XCTAssertEqual(shift.value as? String, "Off")
        app.element("mac-key-c").tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “Abc”, 5 key presses"), "\(app.remoteDisplay.value ?? "")")
    }
}
