// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

import XCTest

/// What a connection asks or says on the way to the desktop, and when it is lost.
final class ConnectionQuestionTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    /// An SSH server's own question, such as for a code, is answered before the desktop comes.
    @MainActor
    func testATwoFactorCodeIsAskedForAndSent() {
        let app = XCUIApplication.minibook(scenario: "keyboard-interactive", autoConnect: true)
        let code = app.textFields["Verification code"].waitToExist()
        let send = app.buttons["Continue"].waitToExist()
        XCTAssertFalse(send.isEnabled, "nothing entered yet")
        code.tap()
        code.typeText("123456")
        XCTAssertTrue(send.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        send.tap()
        app.remoteDisplay.waitToExist(30)
        XCTAssertFalse(code.exists)
        app.expectRemoteDisplay(staysAt: "typed “”, 0 key presses, 0 clicks", "the code is not the desktop's")
    }

    /// As in the sign-in question, only an address in the largest text needs the whole height and no keyboard.
    @MainActor
    func testAnSSHQuestionInTheLargestTextShowsTheAddressBeforeTheKeyboard() {
        let address = "studio-mac.local"
        for scenario in ["keyboard-interactive", "key-passphrase"] {
            for (isLarge, hasAddress) in [(false, true), (true, false), (true, true)] {
                let note = "\(scenario), large text: \(isLarge), address: \(hasAddress)"
                // In half a sheet the largest text leaves the field below what is seen, where it can't have the focus.
                let size = "UICTContentSizeCategoryAccessibility" + (hasAddress ? "XXXL" : "M")
                let app = XCUIApplication.minibook(
                    scenario: scenario, autoConnect: true,
                    extra: (isLarge ? ["-UIPreferredContentSizeCategoryName", size] : [])
                        + (hasAddress ? ["-MiniBookSharedName"] : [])
                )
                let identity = app.element("prompt-identity").waitToExist(30).label
                // The SSH server is the computer itself.
                let shown = hasAddress || scenario == "keyboard-interactive" ? 1 : 0
                XCTAssertEqual(identity.components(separatedBy: address).count - 1, shown, "\(identity), \(note)")
                let field = scenario == "key-passphrase" ? app.secureTextFields["Passphrase"] : app.textFields["Verification code"]
                guard isLarge, hasAddress else {
                    XCTAssertTrue(app.buttons["Sheet Grabber"].waitForExistence(timeout: 5), note)
                    XCTAssertTrue(app.wait(10) { field.hasFocus }, note)
                    continue
                }
                XCTAssertFalse(app.wait(3) { field.hasFocus || app.keyboards.firstMatch.exists || app.buttons["Sheet Grabber"].exists }, note)
                for _ in 0..<8 where !app.wait(3, until: { field.isHittable }) { app.swipeUp(velocity: .slow) }
                field.tap()
                XCTAssertTrue(app.wait(10) { field.hasFocus }, note)
                field.typeText("123456")
                XCTAssertTrue(field.isHittable, "what is typed can be seen, \(note)")
                app.buttons["Continue"].tap()
                app.remoteDisplay.waitToExist(30)
            }
        }
    }

    @MainActor
    func testADeclinedRequestToShareTheDisplaySaysSo() {
        let app = XCUIApplication.minibook(scenario: "session-select-declined", autoConnect: true)
        let ask = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Ask to Share the Display")).firstMatch.waitToExist()
        let declined = app.staticTexts["Alex declined your request to share the display."]
        XCTAssertFalse(declined.exists)
        ask.tap()
        declined.waitToExist()
        XCTAssertFalse(app.remoteDisplay.exists)
    }

    @MainActor
    func testADroppedSessionSaysThatItIsReconnecting() {
        // It drops three seconds after it connects, which on a busy host can be before anyone sees it connected.
        let app = XCUIApplication.minibook(scenario: "drop", autoConnect: true)
        app.remoteDisplay.waitToExist(30)
        app.staticTexts["Reconnecting…"].waitToExist(30)
    }
}
