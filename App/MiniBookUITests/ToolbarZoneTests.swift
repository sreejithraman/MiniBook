// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// The toolbar's zones as a finger uses them. What each shows at a given length is `ToolbarPlanTests`'.
final class ToolbarZoneTests: XCTestCase {
    private let centre = CGVector(dx: 0.5, dy: 0.5)

    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    private func connect(scenario: String? = nil, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication.minibook(scenario: scenario, autoConnect: true, extra: extra)
        app.element("desktop-zone").waitToExist(30)
        return app
    }

    /// Slides `distance` points along the toolbar from the middle of the Desktop zone.
    @MainActor
    private func slide(_ app: XCUIApplication, by distance: CGFloat, afterHolding hold: TimeInterval = 0.6) {
        let strip = app.element("control-strip").frame
        let offset = strip.width > strip.height ? CGVector(dx: distance, dy: 0) : CGVector(dx: 0, dy: distance)
        let start = app.element("desktop-zone").coordinate(withNormalizedOffset: centre)
        start.press(forDuration: hold, thenDragTo: start.withOffset(offset))
    }

    @MainActor
    func testOnAMacTheDesktopZoneSwitchesApps() {
        let app = connect()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        let strip = app.element("control-strip").frame
        // ⌘, a Tab as the zone opens and one for each of two steps.
        slide(app, by: 75)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 4 key presses, 0 clicks"), "\(app.remoteDisplay.value ?? "")")
        XCTAssertTrue(app.element("desktop-slide").waitForNonExistence(timeout: 5))
        XCTAssertEqual(app.element("control-strip").frame, strip, "the toolbar must not move with the finger")
        // At once, the slide counts from where the finger came down.
        slide(app, by: 63, afterHolding: 0.05)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 8 key presses, 0 clicks"), "\(app.remoteDisplay.value ?? "")")
        // ⌘ is up again: a key types.
        app.typeFirstHardwareKey()
        let zone = app.element("desktop-zone")
        zone.tap()
        let apps = app.element("mac-apps").waitToExist()
        // The toolbar moves up with the panel, out from under the finger.
        Thread.sleep(forTimeInterval: 0.8)
        zone.tap()
        XCTAssertTrue(apps.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 9 key presses, 0 clicks"), "\(app.remoteDisplay.value ?? "")")
    }

    @MainActor
    func testOnOmarchyTheDesktopZoneChangesWorkspaceAndATapShowsThem() {
        let app = connect(scenario: "omarchy")
        slide(app, by: 45)
        // Nobody is signed in to say which workspace is current, so the slide starts at the first.
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 2 key presses, 0 clicks"), "\(app.remoteDisplay.value ?? "")")
        let zone = app.element("desktop-zone")
        zone.tap()
        let map = app.element("workspace-map").waitToExist()
        // The toolbar moves up with the panel, out from under the finger.
        Thread.sleep(forTimeInterval: 0.8)
        zone.tap()
        XCTAssertTrue(map.waitForNonExistence(timeout: 5))
    }

    /// On every device, a phone held upright included.
    @MainActor
    func testTheToolbarIsThreeIslandsWithFullSizeButtons() {
        let app = connect()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        let strip = app.element("control-strip")
        let controls = strip.children(matching: .button).allElementsBoundByIndex.map(\.frame)
        for frame in controls {
            XCTAssertTrue(strip.frame.insetBy(dx: -0.5, dy: -0.5).contains(frame), "\(frame)")
            XCTAssertTrue(frame.width >= 43.5 && frame.height >= 43.5, "\(frame)")
        }
        let isAcross = strip.frame.width > strip.frame.height
        let gaps = zip(controls, controls.dropFirst()).map { isAcross ? $1.minX - $0.maxX : $1.minY - $0.maxY }
        // At least 12 points between two islands, and one's padding: an island of one button counts its own
        // in the button. Within an island, a divider is 9.
        XCTAssertEqual(gaps.count { $0 >= 15.5 }, 2, "\(gaps)")
    }

    @MainActor
    func testPinnedKeysAreOnTheToolbarOrBehindKeys() {
        let app = connect()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.tapPinnedKey("key.41")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 1 key presses"))
        // Behind Keys, a key can be pressed again. A shortcut closes them.
        app.tapPinnedKey("key.43")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 2 key presses"))
        app.tapPinnedKey("system.spotlight")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 4 key presses, 0 clicks"))
    }

    @MainActor
    func testEveryIslandFoldsIntoOneHandleAndMovesWithTheOthers() {
        let app = connect()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        let left = app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.5))
        app.buttons["collapse-controls"].coordinate(withNormalizedOffset: centre).press(forDuration: 0.15, thenDragTo: left)
        // A phone's side edge has room for the keys themselves, unless the clock is in its way.
        app.element("show-trackpad").waitToExist()
        let keys = app.element("pinned-key.41").waitForExistence(timeout: 3) ? "pinned-key.41" : "pinned-keys"
        let zones = ["more-menu", "desktop-zone", keys, "show-trackpad"].map { app.element($0).waitToExist() }
        for (above, below) in zip(zones, zones.dropFirst()) { XCTAssertLessThan(above.frame.maxY, below.frame.minY) }
        app.buttons["collapse-controls"].tap()
        app.buttons["expand-controls"].waitToExist()
        for zone in zones { XCTAssertTrue(zone.waitForNonExistence(timeout: 5)) }
        app.buttons["expand-controls"].tap()
        for zone in zones { zone.waitToExist() }
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 0 key presses, 0 clicks"))
    }

    @MainActor
    func testVoiceOverHasANameForEveryControl() throws {
        let app = connect()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        let strip = app.element("control-strip")
        // A menu has a button of the system's inside it, which only the outer one speaks for.
        let controls = strip.children(matching: .button).allElementsBoundByIndex
        XCTAssertGreaterThan(controls.count, 5)
        XCTAssertTrue(controls.allSatisfy { !$0.label.isEmpty }, strip.debugDescription)
        XCTAssertEqual(app.element("desktop-zone").label, "App Switcher")
        let frame = strip.frame
        try app.performAccessibilityAudit(for: [.sufficientElementDescription, .trait]) { issue in
            // Only the toolbar is this test's.
            guard let element = issue.element else { return true }
            return !frame.contains(element.frame)
        }
    }

    /// Between the islands a touch is the desktop's.
    @MainActor
    func testATapBetweenIslandsReachesTheDesktop() throws {
        let app = connect(scenario: "fit-to-device")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.enterFullScreen()
        let (key, page) = (app.buttons["pinned-key.41"], app.buttons["show-system-keyboard"].waitToExist())
        try XCTSkipUnless(key.exists && app.frame.width > 900, "Only a wide screen has a gap wide enough to aim at")
        let last = app.element("desktop-zone").frame.maxX
        let gap = (last + key.frame.minX) / 2
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: gap, dy: page.frame.midY)).tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 1 clicks"), "\(app.remoteDisplay.value ?? "")")
    }

    @MainActor
    func testTheLaptopRowKeepsTheComputerMenu() {
        let app = connect(scenario: "controls", extra: ["-MiniBookFoldOverride", "docked"])
        let menu = app.buttons["connection-menu"].waitToExist()
        let row = app.element("laptop-controls").frame
        for id in ["connection-menu", "more-menu", "desktop-zone", "show-mac-keyboard", "expand-trackpad"] {
            XCTAssertTrue(row.insetBy(dx: -1, dy: -1).contains(app.element(id).frame), id)
        }
        XCTAssertFalse(app.buttons["hide-panel"].exists, "the lower pane always shows a panel")
        // The row does not move, so the second of two quick taps counts.
        app.element("desktop-zone").doubleTap()
        app.element("mac-keyboard").waitToExist()
        XCTAssertTrue(app.element("mac-apps").waitForNonExistence(timeout: 5))
        menu.tap()
        app.buttons["Disconnect"].waitToExist()
    }

    /// Where the toolbar has no room for the computer, More says how the session is connected.
    @MainActor
    func testMoreSaysHowTheSessionIsConnectedWhereTheToolbarHasNoRoom() throws {
        let app = connect()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.enterFullScreen()
        try XCTSkipIf(app.element("control-strip").buttons["connection-menu"].exists, "This toolbar has room for the computer")
        app.buttons["more-menu"].tap()
        app.menuItem("Connection").tap()
        let mode = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "High Performance"))
        XCTAssertTrue(mode.firstMatch.waitForExistence(timeout: 5))
    }
}
