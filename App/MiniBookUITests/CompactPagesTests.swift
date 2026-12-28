// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// The Apps and Workspaces pages above a trackpad as short as an iPhone SE's keyboard: what they have at a glance, and
/// the whole page behind Full View. A taller iPhone is given that height.
final class CompactPagesTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    /// The page, with a panel 285 points tall.
    @MainActor
    private func open(_ scenario: String?, extra: [String] = []) throws -> XCUIApplication {
        var app = XCUIApplication.minibook(scenario: scenario, autoConnect: true, extra: extra)
        app.element("desktop-zone").waitToExist(30)
        let size = app.windowFrame.size
        try XCTSkipUnless(size.width < 492 && size.height > size.width, "only on an iPhone held upright")
        if size.height > 700 {
            app.terminate()
            app = XCUIApplication.minibook(scenario: scenario, autoConnect: true, extra: .keyboardReach(375, in: size, bottom: 34) + extra)
        }
        let zone = app.element("desktop-zone").waitToExist(30)
        zone.waitForFrame("at rest") { !$0.isEmpty }
        zone.tap()
        let button = app.buttons["full-page"].waitToExist()
        XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertGreaterThanOrEqual(min(button.frame.width, button.frame.height), 43.9)
        XCTAssertGreaterThanOrEqual(app.element("deck-trackpad").frame.height, 95.9)
        return app
    }

    @MainActor
    private func still(_ app: XCUIApplication) -> [CGRect] { ["remote-picture", "desktop-zone", "deck-trackpad"].map { app.element($0).frame } }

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

    /// Dragged, and chosen from the list of a held window.
    @MainActor
    func testWindowsAreMovedOnTheWholeMap() throws {
        let app = try open("omarchy")
        app.element("workspace-strip").waitToExist()
        XCTAssertFalse(app.element("workspace-map").exists)
        app.buttons["full-page"].tap()
        app.buttons["map-show-windows"].waitToExist().tap()
        // The question takes the page's place.
        app.buttons["Trust"].firstMatch.waitToExist().tap()
        XCTAssertFalse(app.buttons["full-page-done"].exists)
        XCTAssertTrue(app.buttons["full-page"].wait(for: \.isHittable, toEqual: true, timeout: 10))
        let before = still(app)
        capture("compact-workspaces", app)

        app.buttons["full-page"].tap()
        let page = app.element("full-page-content").waitToExist()
        let window = page.buttons["window-0xc1"].waitToExist(), destination = page.buttons["workspace-4"].waitToExist()
        for id in ["map-menu", "map-apps", "map-fullScreen", "map-float", "map-layout", "map-close"] {
            let button = page.buttons[id].waitToExist()
            XCTAssertTrue(button.isHittable && min(button.frame.width, button.frame.height) >= 43.9, "\(id) at \(button.frame)")
        }
        capture("full-workspaces", app)
        window.press(forDuration: 0.1, thenDragTo: destination)
        wait(for: [expectation(for: NSPredicate { _, _ in window.exists && destination.frame.contains(window.frame) }, evaluatedWith: nil)], timeout: 10)
        XCTAssertTrue(app.buttons["full-page-done"].isHittable, "the drag is the window's, not the page's")

        window.press(forDuration: 1.2)
        app.buttons["move-window-0xc1"].waitToExist().tap()
        app.buttons["Workspace 9"].waitToExist().tap()
        let card = page.buttons["workspace-9"].waitToExist()
        wait(for: [expectation(for: NSPredicate { _, _ in window.exists && card.frame.contains(window.frame) }, evaluatedWith: nil)], timeout: 10)
        close(app)
        XCTAssertEqual(still(app), before)
        app.element("workspace-strip").waitToExist()
    }

    @MainActor
    func testTheMacsWindowsAndAppNamesAreOnTheWholePage() throws {
        let app = try open("mac-spaces-displays")
        app.buttons["apps-show"].waitToExist().tap()
        app.buttons["Trust"].firstMatch.waitToExist().tap()
        app.buttons["space-1"].waitToExist()
        app.buttons["app-com.apple.mail"].waitToExist()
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
        XCTAssertTrue(app.element("desktop-zone").waitForValue(containing: "Finder", timeout: 10))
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
