// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit
import XCTest

/// A monitor attached to the simulator. XCUITest cannot attach one, so the monitor tests run only
/// from `Scripts/external-display.sh` (`MINIBOOK_EXTERNAL_DISPLAY=1`), which powers display 2 on
/// about 20 s after the test starts: the simulator does not reliably report a monitor already on
/// at launch.
final class ExternalDisplayTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testViewMenuSwitchesBetweenExternalOnlyAndMirror() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["MINIBOOK_EXTERNAL_DISPLAY"] == "1", "run through Scripts/external-display.sh")
        let app = XCUIApplication.minibook(autoConnect: true, extra: ["-MiniBookScenario", "two-displays"])
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        // On a phone, External Only is where a session starts when a monitor is there.
        XCTAssertTrue(app.element("external-only-trackpad").waitForExistence(timeout: 45), "the monitor did not reach the app")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "trackpad mode"))
        XCTAssertFalse(touchModeIsEnabled(app), "the picture is on the monitor: trackpad only")

        app.openDisplays()
        app.displayRow("Both Displays").waitToExist().tap()
        XCTAssertTrue(app.element("external-only-trackpad").waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "touch mode"), "the user's own input mode comes back")
        XCTAssertTrue(touchModeIsEnabled(app))

        app.openDisplays()
        app.displayRow("Mirror This Device").waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "touch mode"))

        app.openDisplays()
        app.displayRow("External Display Only").waitToExist().tap()
        app.element("external-only-trackpad").waitToExist()
    }

    /// On the toolbar, or in More on a phone.
    @MainActor
    private func touchModeIsEnabled(_ app: XCUIApplication) -> Bool {
        app.showControls()
        let mode = app.buttons["toggle-input-mode"]
        if mode.exists { return mode.isEnabled }
        app.openMoreRows()
        app.tapMoreRow(mode)
        let isEnabled = !app.element("more-reason").waitForExistence(timeout: 1)
        app.closeMore()
        // The tap changed it, so back.
        if isEnabled { app.tapSessionControl("toggle-input-mode") }
        return isEnabled
    }

    /// iPad: another display of the session in a window of its own (with Stage Manager on an
    /// extended display, windows are the way onto the monitor).
    @MainActor
    func testOtherDisplayInANewWindowOnIPad() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "windows of their own are an iPad feature")
        let app = XCUIApplication.minibook(autoConnect: true, extra: ["-MiniBookScenario", "two-displays"])
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.openDisplayWindow()
        app.element("display-window").waitToExist(20)
    }

    /// iPad: the system can bring back only the other display's window, which shows no new session.
    @MainActor
    func testASessionOpensPastARestoredDisplayWindowOnIPad() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "windows of their own are an iPad feature")
        let app = XCUIApplication.minibook(autoConnect: true, extra: ["-MiniBookScenario", "two-displays"])
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.openDisplayWindow()
        app.element("display-window").waitToExist(20)
        app.terminate()
        // Not in UI-test mode, which gives way to the library by itself.
        app.launchArguments = ["-MiniBookScenario", "two-displays", "-MiniBookAutoConnect", "-MiniBookDiagnostics"]
        app.launch()
        app.remoteDisplay.waitToExist(30)
        XCTAssertTrue(app.remoteDisplay.isHittable, "the session is on screen")
    }
}
