// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// The Apps and Workspaces pages above a trackpad as short as an iPhone's keyboard: what they have at a glance, and every
/// workspace behind Full View where even those don't fit.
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
        XCTAssertTrue(app.buttons["mac-apps-spotlight"].waitToExist().wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertFalse(app.buttons["full-page"].exists)
        XCTAssertGreaterThanOrEqual(app.element("deck-trackpad").frame.height, 63.9)
        return app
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
        app.buttons["map-show-windows"].tapAtRest()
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
        app.expectRemoteDisplay(staysAt: " 0 key presses, 0 clicks")
        // The trackpad under the map has nothing of a drag that began on the map.
        if pad.exists {
            let pointer = app.remoteDisplay.value as? String
            window.press(forDuration: 0.1, thenDragTo: pad)
            XCTAssertTrue(destination.frame.contains(window.waitToExist().frame))
            XCTAssertTrue(app.remoteDisplay.stays { app.remoteDisplay.value as? String == pointer }, "\(app.remoteDisplay.value ?? "")")
        }

        func places() -> [CGRect] { ["control-strip", "remote-picture"].map { app.element($0).frame } }
        let before = places()
        for (panel, hasRow) in [("Trackpad", true), ("System Keyboard", true), ("Desktop", false), ("Trackpad", true), ("Desktop", false)] as [(String, Bool)] {
            app.showInputPanel(panel)
            XCTAssertTrue(app.wait(5) { places() == before }, "\(panel): \(places()), not \(before)")
            // Above iOS's keyboard the row has another name.
            XCTAssertEqual(app.element(panel == "System Keyboard" ? "keyboard-apps" : "workspace-strip").waitForExistence(timeout: hasRow ? 5 : 0), hasRow, panel)
            capture("panel-\(panel)", app)
        }
    }

    /// One row of Spaces, three keys and a trackpad that takes taps right to its corners.
    @MainActor
    func testTheMacsSpacesAreInOneRow() throws {
        let app = try open("mac-spaces-displays")
        app.buttons["apps-show"].tapAtRest()
        app.buttons["Trust"].firstMatch.waitToExist().tap()
        let first = app.buttons["space-1"].waitToExist()
        app.macApp("com.apple.mail").waitToExist()
        for id in ["space-2", "space-3", "space-8"] { XCTAssertEqual(app.buttons[id].frame.minY, first.frame.minY, accuracy: 0.5, id) }
        let keys = ["spotlight", "missionControl", "quit"].map { app.buttons["mac-apps-\($0)"].frame }
        XCTAssertTrue(keys[0].maxX < keys[1].minX && keys[1].maxX < keys[2].minX, "\(keys)")
        for id in ["mac-apps-hide", "mac-sleep", "mac-battery", "full-page"] { XCTAssertFalse(app.element(id).exists, id) }
        capture("compact-apps", app)
        let corner = app.element("deck-trackpad").waitToExist()
        corner.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0)).withOffset(CGVector(dx: -12, dy: 12)).tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 1 clicks"), "\(app.remoteDisplay.value ?? "")")
    }

    /// A short keyboard leaves room for the Mac's actions and the pad. Trackpad still has the running apps.
    @MainActor
    func testTheMacsActionsKeepTheirPlaceOnAShortPanel() throws {
        var app = XCUIApplication.minibook(scenario: "mac-apps", autoConnect: true)
        app.buttons["more-menu"].waitToExist(30)
        let size = app.windowFrame.size
        try XCTSkipUnless(size.width < 492 && size.height > 800, "only on an iPhone held upright")
        app.terminate()
        app = XCUIApplication.minibook(scenario: "mac-apps", autoConnect: true, extra: .keyboardReach(150, in: size, bottom: 34) + ["-MiniBookQuestionStays"])
        app.buttons["more-menu"].waitToExist(30)
        if !app.isOpen(.trackpad) { app.press(.trackpad) }
        app.openMoreRows()
        app.tapMoreRow(app.element("show-windows"))
        app.buttons["Trust"].firstMatch.waitToExist().tap()
        let safari = app.macApp("com.apple.Safari")
        XCTAssertTrue(safari.waitToExist().waitForValue(containing: "In front"))
        app.press(.desktop)
        let quit = app.buttons["mac-apps-quit"]
        quit.waitToExist().waitForFrame("on the short panel") { !$0.isEmpty }
        XCTAssertFalse(app.element("app-row").exists)
        XCTAssertGreaterThanOrEqual(app.element("deck-trackpad").frame.height, 63.9)
        for action in ["spotlight", "missionControl", "quit"] {
            let key = app.buttons["mac-apps-\(action)"].waitToExist()
            XCTAssertTrue(key.isHittable && app.windowFrame.contains(key.frame))
        }
        capture("short-mac-actions", app)
        quit.tap()
        XCTAssertEqual(app.staticTexts["quit-question"].waitToExist().label, "Quit Safari?")
        app.buttons["quit-cancel"].tap()
        app.expectRemoteDisplay(staysAt: " 0 key presses, 0 clicks")
        try XCTSkipUnless(app.turnToLandscape(), "the interface did not rotate on this device")
        XCTAssertTrue(safari.waitToExist().waitForValue(containing: "In front"))
        app.element("app-row").waitToExist()
        if MacSpacesTests.hasSpaces { app.buttons["space-1"].waitToExist() }
        capture("mac-actions-after-turn", app)
    }

    /// A panel too low for the workspaces leads to all of them.
    @MainActor
    func testWorkspacesWithoutRoomAreBehindFullView() throws {
        var app = XCUIApplication.minibook(scenario: "omarchy", autoConnect: true)
        app.buttons["more-menu"].waitToExist(30)
        let size = app.windowFrame.size
        try XCTSkipUnless(size.width < 492 && size.height > 800, "only on an iPhone held upright")
        app.terminate()
        app = XCUIApplication.minibook(scenario: "omarchy", autoConnect: true, extra: .keyboardReach(160, in: size, bottom: 34))
        app.buttons["more-menu"].waitToExist(30).waitForFrame("at rest") { !$0.isEmpty }
        app.press(.desktop)
        let button = app.buttons["full-page"].waitToExist()
        XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: 5))
        capture("workspaces-without-room", app)
        // A stroke that begins on the button is the trackpad's.
        let middle = button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: -90, dy: 30)))
        XCTAssertFalse(app.buttons["full-page-done"].waitForExistence(timeout: 1))
        button.tap()
        app.element("full-page-content").waitToExist()
        capture("full-workspaces", app)
        app.buttons["full-page-done"].tap()
        XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: 5))
    }

    /// All of the text can be read at the largest size, on the short page.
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
        let whole = app.scrollViews.containing(.staticText, identifier: "apps-guidance").firstMatch.waitToExist()
        for _ in 0..<12 where text.frame.maxY > whole.frame.maxY { whole.swipeUp(velocity: .slow) }
        XCTAssertLessThanOrEqual(text.frame.maxY, whole.frame.maxY + 1, "the end of it can be scrolled to")
        capture("compact-guidance-largest-text-end", app)
        for _ in 0..<12 where !show.isHittable { whole.swipeDown(velocity: .slow) }
        show.tap()
        app.buttons["Trust"].firstMatch.waitToExist()
    }
}
