// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// Live dictation in More, against the simulated computer, which hears a scripted sentence in two
/// phrases ("Meet me at the café", "at noon tomorrow.").
final class DictationTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testStopEndsDictationAndTypesNothingMore() {
        let app = XCUIApplication.minibook(autoConnect: true, extra: ["-MiniBookLongDictation"])
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.showControls()
        app.openMoreRows()
        let dictate = app.moreRow(app.buttons["dictate"])
        XCTAssertTrue(dictate.isEnabled)
        // ScriptedDictation.longDemo waits 300 ms, then plays 34 steps 600 ms apart. "tomorrow" is in the last.
        let scriptDuration = 20.7
        let start = ProcessInfo.processInfo.systemUptime
        dictate.tap()
        let heard = app.element("dictation-heard")
        if !heard.exists { heard.waitToExist() }
        // The first phrase is typed, without a Return, while the second is still being heard.
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “Meet me at the café”, 0 key presses", timeout: 15), "\(app.remoteDisplay.value ?? "")")
        app.buttons["dictation-stop"].tap()
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        XCTAssertLessThan(elapsed, scriptDuration,
                          "Stop returned after \(elapsed) s. Dictation can finish on its own at \(scriptDuration) s.")
        XCTAssertTrue(app.element("dictation-bar").waitForNonExistence(timeout: 5))
        // A few of the script's steps on, nothing more was typed. That late words never are is `DictationTests`' in the package.
        Thread.sleep(forTimeInterval: 3)
        let value = app.remoteDisplay.value as? String ?? ""
        XCTAssertFalse(value.contains("tomorrow"), value)
        XCTAssertTrue(value.contains("typed “Meet me at the café”, 0 key presses"), value)
    }
}
