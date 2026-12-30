// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// The Apps and Workspaces pages above a trackpad as short as an iPhone's keyboard: what they have at a glance, and the
/// whole Apps page behind Full View.
final class CompactPagesTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    /// The page, with a panel 285 points tall.
    @MainActor
    private func open(_ scenario: String?, extra: [String] = []) throws -> XCUIApplication {
        var app = XCUIApplication.minibook(scenario: scenario, autoConnect: true, extra: extra)
        app.buttons["more-menu"].waitToExist(30)
        let size = app.windowFrame.size
        try XCTSkipUnless(size.width < 492 && size.height > size.width, "only on an iPhone held upright")
        if size.height > 700 {
            app.terminate()
            app = XCUIApplication.minibook(scenario: scenario, autoConnect: true, extra: .keyboardReach(319, in: size, bottom: 34) + extra)
        }
        app.buttons["more-menu"].waitToExist(30).waitForFrame("at rest") { !$0.isEmpty }
        app.press(.desktop)
        let button = app.buttons["full-page"].waitToExist()
        XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertGreaterThanOrEqual(min(button.frame.width, button.frame.height), 43.9)
        XCTAssertGreaterThanOrEqual(app.element("deck-trackpad").frame.height, 95.9)
        return app
    }

    @MainActor
    private func still(_ app: XCUIApplication) -> [CGRect] { ["remote-picture", "control-strip", "deck-trackpad"].map { app.element($0).frame } }

    @MainActor
    private func close(_ app: XCUIApplication) {
        app.buttons["full-page-done"].tap()
        XCTAssertTrue(app.buttons["full-page-done"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["full-page"].wait(for: \.isHittable, toEqual: true, timeout: 5))
    }

    @MainActor
    private func capture(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// An Omarchy desktop's workspaces are all in the panel, without the row of them that the other panels have. The toolbar
    /// and the desktop stay where they are from one panel to the next.
    @MainActor
    func testWindowsAreMovedOnTheMapInThePanel() throws {
        let app = XCUIApplication.minibook(scenario: "omarchy", autoConnect: true)
        app.buttons["more-menu"].waitToExist(30)
        let size = app.windowFrame.size
        try XCTSkipUnless(size.width < 492 && size.height > size.width, "only on an iPhone held upright")
        // From here on the panels are as tall as this keyboard.
        app.showInputPanel("System Keyboard")
        app.keyboards.firstMatch.waitToExist()
        app.showInputPanel("Desktop")
        let map = app.element("workspace-map").waitToExist()
        XCTAssertFalse(app.buttons["full-page"].exists)
        app.buttons["map-show-windows"].waitToExist().tap()
        app.buttons["Trust"].firstMatch.waitToExist().tap()
        let window = map.buttons["window-0xc1"].waitToExist(), destination = map.buttons["workspace-4"].waitToExist()
        for id in ["map-menu", "map-apps", "map-fullScreen", "map-float", "map-layout", "map-close"] {
            let button = map.buttons[id].waitToExist()
            XCTAssertTrue(button.isHittable && min(button.frame.width, button.frame.height) >= 43.9, "\(id) at \(button.frame)")
        }
        XCTAssertGreaterThanOrEqual(min(window.frame.width, window.frame.height), 43.9)
        let pad = app.element("deck-trackpad")
        if pad.exists { XCTAssertGreaterThanOrEqual(pad.frame.height, 63.9) }
        capture("workspaces-in-the-panel", app)

        window.press(forDuration: 0.1, thenDragTo: destination)
        wait(for: [expectation(for: NSPredicate { _, _ in window.exists && destination.frame.contains(window.frame) }, evaluatedWith: nil)], timeout: 10)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 0 key presses, 0 clicks"), "\(app.remoteDisplay.value ?? "")")
        // The trackpad under the map has nothing of a drag that began on the map.
        if pad.exists {
            let pointer = app.remoteDisplay.value as? String
            window.press(forDuration: 0.1, thenDragTo: pad)
            XCTAssertTrue(destination.frame.contains(window.waitToExist().frame))
            XCTAssertEqual(app.remoteDisplay.value as? String, pointer)
        }

        func places() -> [CGRect] { ["control-strip", "remote-picture"].map { app.element($0).frame } }
        let before = places()
        for (panel, hasRow) in [("Trackpad", true), ("System Keyboard", nil), ("Desktop", false), ("Trackpad", true), ("Desktop", false)] as [(String, Bool?)] {
            app.showInputPanel(panel)
            XCTAssertTrue(app.wait(5) { places() == before }, "\(panel): \(places()), not \(before)")
            // Above the keyboard only where it takes nothing from the desktop.
            if let hasRow { XCTAssertEqual(app.element("workspace-strip").exists, hasRow, panel) }
            capture("panel-\(panel)", app)
        }
    }

    @MainActor
    func testTheMacsWindowsAndAppNamesAreOnTheWholePage() throws {
        let app = try open("mac-spaces-displays")
        app.buttons["apps-show"].waitToExist().tap()
        app.buttons["Trust"].firstMatch.waitToExist().tap()
        app.buttons["space-1"].waitToExist()
        app.macApp("com.apple.mail").waitToExist()
        let before = still(app)
        capture("compact-apps", app)

        // A stroke that begins on the button is the trackpad's.
        let button = app.buttons["full-page"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        button.press(forDuration: 0.05, thenDragTo: button.withOffset(CGVector(dx: -90, dy: 30)))
        XCTAssertFalse(app.buttons["full-page-done"].waitForExistence(timeout: 1))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "0 key presses, 0 clicks"), "\(app.remoteDisplay.value ?? "")")
        capture("compact-apps-after-stroke", app)

        app.buttons["full-page"].tap()
        let page = app.element("full-page-content").waitToExist()
        let name = page.buttons["app-com.apple.mail"].waitToExist()
        XCTAssertGreaterThan(name.frame.height, 55, "its name is under the icon")
        let windows = page.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'window-'"))
        XCTAssertTrue(windows.firstMatch.waitToExist().wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertGreaterThanOrEqual(min(windows.firstMatch.frame.width, windows.firstMatch.frame.height), 43.9)
        capture("full-apps", app)
        // Finder's window, on the third Space.
        let window = page.buttons["window-32"].waitToExist()
        window.tap()
        XCTAssertTrue(page.buttons["space-3"].wait(for: \.isSelected, toEqual: true, timeout: 10))
        close(app)
        XCTAssertEqual(still(app), before)
    }

    /// All of the text can be read at the largest size, on the short page and on the whole one.
    @MainActor
    func testTheGuidanceGrowsWithTheText() throws {
        let plain = try open("mac-spaces-displays")
        let small = plain.staticTexts["apps-guidance"].waitToExist().frame
        capture("compact-guidance", plain)
        plain.terminate()

        let app = try open("mac-spaces-displays", extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        let text = app.staticTexts["apps-guidance"].waitToExist(), show = app.buttons["apps-show"].waitToExist()
        XCTAssertTrue(show.isHittable)
        XCTAssertGreaterThan(text.frame.height, small.height * 4)
        XCTAssertTrue(app.windowFrame.insetBy(dx: 8, dy: 0).minX <= text.frame.minX && text.frame.maxX <= app.windowFrame.maxX - 8)
        capture("compact-guidance-largest-text", app)
        app.buttons["full-page"].tap()
        let page = app.element("full-page-content").waitToExist(), end = page.staticTexts["apps-guidance"].waitToExist()
        let whole = page.scrollViews.containing(.staticText, identifier: "apps-guidance").firstMatch.waitToExist()
        capture("full-guidance-largest-text", app)
        for _ in 0..<8 where end.frame.maxY > whole.frame.maxY { whole.swipeUp(velocity: .slow) }
        XCTAssertLessThanOrEqual(end.frame.maxY, whole.frame.maxY + 1, "the end of it can be scrolled to")
        capture("full-guidance-largest-text-end", app)
        // Signing in from here still gets its question.
        let signIn = page.buttons["apps-show"].waitToExist()
        // With nothing scrolled away, a swipe down would close the page.
        if !signIn.isHittable { whole.swipeDown(velocity: .slow) }
        signIn.tap()
        app.buttons["Trust"].firstMatch.waitToExist()
    }
}
