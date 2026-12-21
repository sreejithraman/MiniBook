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
    func testDictationTypesEachSettledPhraseOnceWithoutReturn() {
        let app = XCUIApplication.minibook(autoConnect: true)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.tapSessionControl("dictate")
        app.element("dictation-bar").waitToExist()
        // The first phrase is typed while the second is still being heard.
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “Meet me at the café”"), "\(app.remoteDisplay.value ?? "")")
        attach(app, "dictation-first-phrase")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “Meet me at the café at noon tomorrow.”, 0 key presses"), "\(app.remoteDisplay.value ?? "")")
        // The run ends by itself once everything heard is typed.
        XCTAssertTrue(app.element("dictation-bar").waitForNonExistence(timeout: 5))
        attach(app, "dictation-typed")
    }

    @MainActor
    func testStopEndsDictationAndTypesNothingMore() {
        let app = XCUIApplication.minibook(autoConnect: true)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.tapSessionControl("dictate")
        app.element("dictation-heard").waitToExist()
        attach(app, "dictation-listening")
        app.buttons["dictation-stop"].tap()
        XCTAssertTrue(app.element("dictation-bar").waitForNonExistence(timeout: 5))
        // Long enough for the rest of the script to have been heard, had it not stopped.
        _ = XCTWaiter.wait(for: [expectation(description: "the script's remaining time")], timeout: 3)
        let value = app.remoteDisplay.value as? String ?? ""
        XCTAssertFalse(value.contains("tomorrow"), value)
        XCTAssertTrue(value.contains("0 key presses"), value)
    }

    @MainActor
    private func attach(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
