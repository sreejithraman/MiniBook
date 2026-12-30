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
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “”, 0 key presses, 0 clicks"), "the code is not the desktop's")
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
