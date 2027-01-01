// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// Exercises system keyboard transitions at a controlled pace.
final class PanelMoveTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    override func tearDown() { XCUIDevice.shared.orientation = .portrait }

    @MainActor
    private func launch(_ keyboard: [String] = ["-session.keyboard.pad", "system", "-session.keyboard.duo", "system"], accessories: String = "none", isSlow: Bool = true) -> XCUIApplication {
        let app = XCUIApplication.minibook(autoConnect: true, extra: (isSlow ? ["-MiniBookKeyboardIsSlow"] : []) + ["-MiniBookAccessories", accessories, "-session.inputPanel", "hidden"] + keyboard)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        return app
    }

    /// A consistent point near the bottom of the display in either orientation.
    @MainActor
    private func place(_ app: XCUIApplication) -> XCUICoordinate { app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.88)) }

    @MainActor
    private func turnSideways(_ app: XCUIApplication) throws {
        for orientation in [UIDeviceOrientation.landscapeLeft, .portrait] where app.windowFrame.width < app.windowFrame.height {
            XCUIDevice.shared.orientation = orientation
            _ = app.wait(6) { app.windowFrame.width > app.windowFrame.height }
        }
        try XCTSkipUnless(app.windowFrame.width > app.windowFrame.height, "the interface did not rotate on this device")
        // iOS takes no touches until the turn is over.
        Thread.sleep(forTimeInterval: 2)
    }

    @MainActor
    private func tapDesktop(_ app: XCUIApplication) {
        place(app).tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "0 key presses, 1 clicks"), "\(app.remoteDisplay.value ?? "")")
    }

    /// Says what the button showed. Why it went off is for the log: iOS and the app can both close the keyboard.
    @MainActor
    private func waitForKey(_ app: XCUIApplication, line: UInt = #line) {
        let isThere = app.keyboards.keys["g"].firstMatch.waitForExistence(timeout: 15)
        XCTAssertTrue(isThere, "no keyboard, and its button is \(app.isOpen(.keyboard) ? "on" : "off")", line: line)
    }

    @MainActor
    private func check(_ app: XCUIApplication, line: UInt = #line, touch: () -> Void) {
        let key = app.keyboards.keys["g"].firstMatch
        XCTAssertFalse(key.exists, "the keyboard came before the touch", line: line)
        touch()
        waitForKey(app, line: line)
        app.expectRemoteDisplay(staysAt: "typed “”, 0 key presses, 0 clicks")
        XCTAssertTrue(app.isOpen(.keyboard), "the keyboard’s button went off before the key was tapped", line: line)
        key.tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “g”"), "\(app.remoteDisplay.value ?? "")")
        app.expectRemoteDisplay(staysAt: ", 0 clicks")
    }

    @MainActor
    func testKeyboardPresentationUpright() {
        let app = launch()
        app.press(.keyboard)
        check(app) { place(app).tap() }
    }

    @MainActor
    func testKeyboardPresentationSideways() throws {
        let app = launch()
        try turnSideways(app)
        app.press(.keyboard)
        check(app) { place(app).tap() }
    }

    @MainActor
    func testHeldTouchDuringPresentation() {
        let app = launch()
        app.press(.keyboard)
        check(app) { place(app).press(forDuration: 8) }
    }

    @MainActor
    func testKeyboardRestorationFromMore() {
        let app = launch()
        app.press(.keyboard)
        waitForKey(app)
        app.openMoreRows()
        // It stays in sight for the keyboard to cover.
        app.buttons["more-menu"].tap()
        check(app) { place(app).tap() }
    }

    @MainActor
    func testSwitchToSystemKeyboard() throws {
        let app = launch(["-session.keyboard.pad.switchTimes", "0", "-session.keyboard.duo.switchTimes", "0"])
        try XCTSkipUnless(app.buttons["show-mac-keyboard"].exists, "needs an iPad or an open iPhone Duo")
        app.press(.keyboard)
        app.element("mac-keyboard").waitToExist()
        app.buttons["keyboard-switch-ios"].waitToExist().tap()
        check(app) { place(app).tap() }
    }

    /// Whatever the panel is, the password field has iOS's.
    @MainActor
    func testPasswordFieldPresentation() {
        let app = launch()
        app.openPaste(.other).tap()
        let field = app.secureTextFields["password-entry-field"].waitToExist(), key = app.keyboards.keys["g"].firstMatch
        XCTAssertFalse(key.exists)
        place(app).tap()
        key.waitToExist(15)
        app.expectRemoteDisplay(staysAt: "0 key presses, 0 clicks")
        XCTAssertTrue(field.exists)
    }

    @MainActor
    func testInputAfterKeyboardDismissal() throws {
        let app = launch()
        try turnSideways(app)
        app.press(.keyboard)
        waitForKey(app)
        // With the keyboard closed already, the button would open it.
        XCTAssertTrue(app.isOpen(.keyboard), "the keyboard’s button went off before it was pressed again")
        app.press(.keyboard)
        XCTAssertTrue(app.keyboards.keys["g"].firstMatch.waitForNonExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 0.8)
        tapDesktop(app)
    }

    /// Sideways on an open iPhone Duo, the handle comes to where other buttons were.
    @MainActor
    func testTheHandleWaitsAfterTheToolbarMadeRoom() throws {
        let app = launch(["-session.keyboard.duo", "system", "-MiniBookHandleWaitIsLong"], isSlow: false)
        let side = min(app.windowFrame.width, app.windowFrame.height)
        try XCTSkipUnless((600..<700).contains(side), "needs an open iPhone Duo")
        try turnSideways(app)
        let strip = app.element("control-strip"), handle = app.buttons["collapse-controls"].waitToExist(), small = app.buttons["expand-controls"]
        handle.waitForFrame("at rest") { !$0.isEmpty }
        let before = strip.frame, old = handle.frame
        app.press(.keyboard)
        waitForKey(app)
        handle.waitForFrame("with the keyboard") { $0 != old }
        let place = handle.frame, centre = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        try XCTSkipUnless(before.contains(place) && !place.intersects(old), "nothing else was where the handle is now")
        centre.tap()
        XCTAssertFalse(small.waitForExistence(timeout: 2))
        Thread.sleep(forTimeInterval: 10)
        centre.tap()
        XCTAssertTrue(small.waitForExistence(timeout: 5))
    }

    /// Panels with a hardware keyboard attached.
    @MainActor
    func testPanelsWithAHardwareKeyboard() throws {
        let app = launch(accessories: "keyboard")
        try turnSideways(app)
        app.press(.keyboard)
        tapDesktop(app)
    }
}
