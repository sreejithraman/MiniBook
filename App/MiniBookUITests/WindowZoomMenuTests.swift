// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// Whole Window and Window Width in More › Zoom, with the Mac's apps closed.
final class WindowZoomMenuTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    private func openZoomPresets(_ scenario: String) -> XCUIApplication {
        let app = XCUIApplication.minibook(scenario: scenario, autoConnect: true)
        app.press(.desktop)
        app.buttons["apps-show"].waitToExist().tap()
        app.buttons["Trust"].firstMatch.waitToExist().tap()
        app.macApp("com.apple.mail").waitToExist()
        app.showInputPanel("Trackpad")
        XCTAssertTrue(app.element("mac-apps").waitForNonExistence(timeout: 5))
        app.showControls()
        app.openMoreRows()
        app.tapMoreRow(app.buttons["zoom-presets"])
        return app
    }

    @MainActor
    func testTheWholeFrontWindowIsZoomedToWithTheAppsClosed() {
        let app = openZoomPresets("mac-spaces-displays")
        for title in ["Whole Window", "Window Width"] { expectZoom(title, app) }
    }

    @MainActor
    func testTheFrontWindowsWidthIsZoomedToWithTheAppsClosed() { expectZoom("Window Width", openZoomPresets("mac-spaces-displays")) }

    @MainActor
    private func expectZoom(_ title: String, _ app: XCUIApplication) {
        let item = app.buttons[title].waitToExist()
        XCTAssertTrue(item.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        let before = app.remoteDisplay.value as? String ?? ""
        item.tap()
        let changed = NSPredicate { _, _ in MainActor.assumeIsolated {
            func zoom(_ value: String) -> Substring? { value.firstMatch(of: /zoom [^,]+/)?.output }
            return zoom(app.remoteDisplay.value as? String ?? "") != zoom(before)
        } }
        wait(for: [expectation(for: changed, evaluatedWith: nil)], timeout: 5)
    }

    /// The scenario's picture is not the size of any of its Mac's displays.
    @MainActor
    func testItIsDimmedWhereTheDisplayIsNotKnown() {
        let app = openZoomPresets("mac-apps")
        let item = app.buttons["Whole Window"].waitToExist()
        // The Mac is asked for at most three seconds. The item is dimmed the whole time, and after.
        XCTAssertFalse(item.wait(for: \.isEnabled, toEqual: true, timeout: 4))
    }
}
