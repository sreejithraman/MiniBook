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

    /// The islands' buttons, in order. A menu has a button of the system's inside it, which only the outer
    /// one speaks for.
    @MainActor
    private func controls(of strip: XCUIElement) -> [XCUIElement] {
        strip.children(matching: .other).allElementsBoundByIndex.flatMap { $0.children(matching: .button).allElementsBoundByIndex }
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
    func testOnAMacTheDesktopZoneSwitchesApps() throws {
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
        let zone = app.element("desktop-zone")
        zone.tap()
        let apps = app.element("mac-apps").waitToExist()
        // The toolbar moves up with the panel, out from under the finger.
        Thread.sleep(forTimeInterval: 0.8)
        zone.tap()
        XCTAssertTrue(apps.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 8 key presses, 0 clicks"), "\(app.remoteDisplay.value ?? "")")
        // ⌘ is up again: a key types.
        try app.requireHardwareKeys()
        app.typeFirstHardwareKey()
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

    /// A phone held upright included.
    @MainActor
    func testTheToolbarIsThreeIslandsWithFullSizeButtons() {
        let app = connect()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        let strip = app.element("control-strip")
        let controls = controls(of: strip).map(\.frame)
        for frame in controls {
            XCTAssertTrue(strip.frame.insetBy(dx: -0.5, dy: -0.5).contains(frame), "\(frame)")
            XCTAssertTrue(frame.width >= 43.5 && frame.height >= 43.5, "\(frame)")
        }
        let isAcross = strip.frame.width > strip.frame.height
        let gaps = zip(controls, controls.dropFirst()).map { isAcross ? $1.minX - $0.maxX : $1.minY - $0.maxY }
        // At least 7 points between two islands, and the padding of each. Within an island, a divider is 9.
        // The narrowest phones have Keys at the end of the first island.
        XCTAssertEqual(gaps.count { $0 >= 14.5 }, max(strip.frame.width, strip.frame.height) >= 355 ? 2 : 1, "\(gaps)")
        XCTAssertTrue(gaps.allSatisfy { $0 >= -0.5 }, "\(gaps)")
    }

    /// A phone held upright has the desktop's page only on the Desktop zone, to have room for Paste.
    @MainActor
    func testPasteIsOnTheToolbarAndTheDesktopsPageIsOneTapAway() {
        for (scenario, page, panel) in [(nil, "show-apps", "mac-apps"), ("omarchy", "show-workspaces", "workspace-map"),
                                       ("vnc", "show-apps", "mac-apps")] {
            let app = XCUIApplication.minibook(scenario: scenario, autoConnect: true)
            defer { XCUIDevice.shared.orientation = .portrait }
            let strip = app.element("control-strip"), paste = app.buttons["paste-menu"].waitToExist(30)
            for isLandscape in [false, true] {
                if isLandscape, !app.turnToLandscape() { break }
                settle()
                let place = "\(scenario ?? "mac"), landscape: \(isLandscape)"
                XCTAssertTrue(paste.isHittable && strip.frame.insetBy(dx: -0.5, dy: -0.5).contains(paste.frame), place)
                // The Mac over plain VNC has no Desktop zone, so its page keeps its button.
                let hasZone = scenario != "vnc"
                XCTAssertEqual(app.element("desktop-zone").exists, hasZone, place)
                XCTAssertEqual(app.buttons[page].exists, max(strip.frame.width, strip.frame.height) >= (hasZone ? 417 : 346), place)
                guard hasZone || app.buttons[page].exists else { continue }
                app.element(hasZone ? "desktop-zone" : page).tap()
                XCTAssertTrue(app.element(panel).waitForExistence(timeout: 5), place)
                app.buttons["hide-panel"].waitToExist().tap()
                XCTAssertTrue(app.element(panel).waitForNonExistence(timeout: 5), place)
            }
            app.terminate()
        }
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

    /// From one end of a button to the other. SwiftUI gives a `Button`, which Collapse is, the touches just
    /// beside it.
    @MainActor
    func testAllOfAnInputButtonIsItsOwn() {
        for (scenario, page, panel) in [(nil, "show-apps", "mac-apps"), ("omarchy", "show-workspaces", "workspace-map")] {
            let app = connect(scenario: scenario)
            defer { XCUIDevice.shared.orientation = .portrait }
            for isLandscape in [false, true] {
                if isLandscape, !app.turnToLandscape() { break }
                for across in [0.2, 0.5, 0.8] {
                    func tap(_ id: String) {
                        app.buttons[id].waitToExist().coordinate(withNormalizedOffset: CGVector(dx: across, dy: 0.5)).tap()
                    }
                    let place = "\(across) across, landscape: \(isLandscape)"
                    // A phone has the desktop's page in More where the toolbar has no room for its button.
                    for (button, shown) in [("show-trackpad", "deck-trackpad"), (page, panel), ("desktop-zone", panel)] where app.buttons[button].exists {
                        tap(button)
                        XCTAssertTrue(app.element(shown).waitForExistence(timeout: 5), "\(button) at \(place)")
                        tap("hide-panel")
                        XCTAssertTrue(app.element(shown).waitForNonExistence(timeout: 5), "hide-panel at \(place)")
                        settle()
                    }
                    // The rest of the island is the same whatever the computer and the edge's length.
                    if scenario != nil || isLandscape { continue }
                    tap("show-system-keyboard")
                    XCTAssertTrue(app.buttons["accessory-dismiss"].waitForExistence(timeout: 5), "show-system-keyboard at \(place)")
                    app.buttons["accessory-dismiss"].tap()
                    let mode = app.buttons["toggle-input-mode"]
                    if app.buttons["collapse-controls"].waitToExist().isHittable, mode.exists {
                        settle()
                        let value = mode.value as? String
                        tap("toggle-input-mode")
                        XCTAssertNotEqual(mode.value as? String, value, "toggle-input-mode at \(place)")
                    }
                    settle()
                    tap("collapse-controls")
                    XCTAssertTrue(app.buttons["expand-controls"].waitForExistence(timeout: 5), "collapse-controls at \(place)")
                    settle()
                    app.buttons["expand-controls"].tap()
                    app.buttons["collapse-controls"].waitToExist()
                    settle()
                }
            }
            app.terminate()
        }
    }

    /// A control that moves the toolbar takes the next touch where it was, for 400 milliseconds.
    private func settle() { Thread.sleep(forTimeInterval: 0.8) }

    /// With the largest text short of the accessibility sizes the keys are at their widest. From any edge
    /// they open where the toolbar along the bottom may be: beyond it, folded, is an iPhone Duo's clock.
    @MainActor
    func testTheKeysOpenInsideTheSafeArea() throws {
        let app = connect(extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"])
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        let strip = app.element("control-strip"), button = app.buttons["pinned-keys"]
        func keys() -> [String: CGRect] {
            let keys = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'pinned-' AND identifier != 'pinned-keys'"))
            return Dictionary(keys.allElementsBoundByIndex.map { ($0.identifier, $0.frame) }) { first, _ in first }
        }
        let bottom = strip.frame
        var opened: [String] = []
        for edge in ["bottom", "left", "right"] {
            if edge != "bottom" {
                app.buttons["collapse-controls"].waitToExist().coordinate(withNormalizedOffset: centre)
                    .press(forDuration: 0.15, thenDragTo: app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: edge == "left" ? 0.06 : 0.94, dy: 0.5)))
                strip.waitForFrame("down the \(edge)") { $0.height > $0.width && ($0.midX < bottom.midX) == (edge == "left") }
                settle()
            }
            guard button.exists else { continue }
            // Down a side the toolbar has the whole safe height. Its edge and the panel's are 8 and 12 points
            // outside what they hold.
            let top = edge == "bottom" ? app.frame.minY : strip.frame.minY - 8
            let safe = CGRect(x: bottom.minX - 8, y: top, width: bottom.width + 16, height: bottom.maxY + 8 - top)
            let onToolbar = keys()
            button.tap()
            app.buttons["pinned-screenshots.selection"].waitToExist()
            settle()
            let folded = keys().filter { onToolbar[$0.key] == nil }
            XCTAssertEqual(folded.count + onToolbar.count, 6, "\(edge): \(folded.keys) \(onToolbar.keys)")
            for (key, frame) in folded {
                XCTAssertTrue(safe.contains(frame.insetBy(dx: -12, dy: -12)), "\(key) at the \(edge): \(frame) outside \(safe)")
                XCTAssertFalse(frame.intersects(strip.frame), "\(key) at the \(edge): \(frame) over \(strip.frame)")
            }
            opened.append(edge)
            app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
            for key in folded.keys { XCTAssertTrue(app.buttons[key].waitForNonExistence(timeout: 5), key) }
        }
        try XCTSkipIf(opened.isEmpty, "The toolbar has room for every key at every edge")
    }

    @MainActor
    func testFoldingAFloatOnTheShortAxisGivesThePictureItsSpaceBack() {
        let app = connect(extra: ["-session.controlsEdge", "left", "-session.toolbarInColumn", "NO"])
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        let picture = app.element("remote-picture").waitToExist()
        let before = picture.frame
        app.buttons["collapse-controls"].waitToExist().tap()
        let expand = app.buttons["expand-controls"].waitToExist()
        picture.waitForFrame("the left strip returned to the picture") { $0.minX < before.minX - 10 }
        XCTAssertGreaterThanOrEqual(picture.frame.width, before.width)
        if app.frame.height > app.frame.width { XCTAssertGreaterThan(picture.frame.width, before.width + 30) }
        expand.tap()
        picture.waitForFrame("the picture back inside the toolbar") {
            abs($0.minX - before.minX) < 1 && abs($0.width - before.width) < 1
        }
    }

    @MainActor
    func testEveryIslandFoldsIntoOneHandleAndMovesWithTheOthers() {
        let app = connect()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        let left = app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.5))
        app.buttons["collapse-controls"].coordinate(withNormalizedOffset: centre).press(forDuration: 0.15, thenDragTo: left)
        app.element("control-strip").waitForFrame("down a side") { $0.height > $0.width }
        // A phone's side edge has room for the keys themselves, unless the clock is in its way.
        app.element("show-trackpad").waitToExist()
        let keys = app.element("pinned-key.41").waitForExistence(timeout: 3) ? "pinned-key.41" : "pinned-keys"
        let zones = ["more-menu", "desktop-zone", keys, "paste-menu", "show-trackpad"].map { app.element($0).waitToExist() }
        for (above, below) in zip(zones, zones.dropFirst()) { XCTAssertLessThan(above.frame.maxY, below.frame.minY) }
        let collapse = app.buttons["collapse-controls"]
        XCTAssertEqual(collapse.label, "Hide Controls")
        XCTAssertGreaterThanOrEqual(min(collapse.frame.width, collapse.frame.height), 43.5)
        collapse.tap()
        let expand = app.buttons["expand-controls"].waitToExist()
        XCTAssertEqual(expand.label, "Show Controls")
        XCTAssertGreaterThanOrEqual(min(expand.frame.width, expand.frame.height), 43.5)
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
        let controls = controls(of: strip)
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

    /// Before the desktop has said which workspace is on screen, the zone has no number to tell it from the
    /// button of the Workspaces page.
    @MainActor
    func testTheWorkspaceSwitcherAndTheWorkspacesPageHaveNamesOfTheirOwn() throws {
        let app = connect(scenario: "omarchy")
        defer { XCUIDevice.shared.orientation = .portrait }
        let page = app.buttons["show-workspaces"]
        if !page.exists { _ = app.turnToLandscape() }
        settle()
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "omarchy-toolbar"
        shot.lifetime = .keepAlways
        add(shot)
        XCTAssertEqual(app.element("desktop-zone").label, "Workspace Switcher")
        try XCTSkipUnless(page.waitForExistence(timeout: 5), "This toolbar has no room for the page's button")
        XCTAssertEqual(page.label, "Workspaces")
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
        for id in ["connection-menu", "more-menu", "desktop-zone", "paste-menu", "show-mac-keyboard", "expand-trackpad"] {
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
        // On screen as the menu opens, although a phone has no room for all of it.
        XCTAssertTrue(app.buttons["Disconnect"].waitToExist().isHittable)
        app.menuItem("Connection").tap()
        let mode = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "High Performance"))
        XCTAssertTrue(mode.firstMatch.waitForExistence(timeout: 5))
    }

    /// The tip comes with the first tap on Zoom and follows the toolbar.
    @MainActor
    func testTheZoomTipIsBesideTheToolbarAtEveryEdgeAndCloses() throws {
        // Sideways, a phone has no room for the toolbar down a side.
        XCUIDevice.shared.orientation = .portrait
        let app = connect()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        let strip = app.element("control-strip"), zoom = app.element("zoom"), tip = app.element("TipView")
        func move(to edge: String, _ x: Double, _ y: Double) {
            let screen = app.remoteDisplay.frame
            let columnGrip = app.buttons["move-toolbar"]
            let grip = columnGrip.exists ? columnGrip : app.buttons["collapse-controls"].waitToExist()
            grip.coordinate(withNormalizedOffset: centre)
                .press(forDuration: 0.15, thenDragTo: app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)))
            strip.waitForFrame("at the \(edge)") { frame in
                if x == 0.5 {
                    return frame.width > frame.height && (y < 0.5 ? frame.maxY < screen.midY : frame.minY > screen.midY)
                }
                return frame.height > frame.width && (x < 0.5 ? frame.maxX < screen.midX : frame.minX > screen.midX)
            }
            settle()
        }
        func check(_ place: String) {
            // The top and bottom of a phone held upright have no room for Zoom, nor for its tip.
            guard zoom.exists else { return XCTAssertFalse(tip.exists, place) }
            XCTAssertTrue(app.windowFrame.contains(tip.frame), "\(place): \(tip.frame) in \(app.windowFrame)")
            XCTAssertFalse(tip.frame.intersects(strip.frame), "\(place): \(tip.frame) over \(strip.frame)")
        }
        move(to: "left", 0.03, 0.5)
        try XCTSkipUnless(zoom.exists, "This toolbar has no room for Zoom")
        zoom.tap()
        tip.waitToExist()
        check("left")
        app.enterFullScreen()
        settle()
        if app.buttons["move-toolbar"].exists {
            check("right column")
            move(to: "left", 0.03, 0.5)
        }
        check("left, full screen")
        for (edge, x, y) in [("top", 0.5, 0.03), ("bottom", 0.5, 0.95), ("right", 0.97, 0.5)] {
            move(to: edge, x, y)
            check("\(edge), full screen")
        }
        tip.buttons["Close"].tap()
        XCTAssertTrue(tip.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 0 clicks"), "\(app.remoteDisplay.value ?? "")")
    }
}
