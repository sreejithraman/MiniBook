// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// The toolbar's zones as a finger uses them. What each shows at a given length is `ToolbarPlanTests`'.
final class ToolbarZoneTests: XCTestCase {
    private let centre = CGVector(dx: 0.5, dy: 0.5)

    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    override func tearDown() { XCUIDevice.shared.orientation = .portrait }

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
        // Without the plain views inside them that take the touches.
        strip.descendants(matching: .button).matching(NSPredicate(format: "identifier != ''")).allElementsBoundByIndex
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

    /// Three islands, or one bar on a phone held upright.
    @MainActor
    func testTheToolbarsButtonsHaveTheirFullSizeWhereThereIsRoom() {
        let app = connect()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        let strip = app.element("control-strip")
        let controls = controls(of: strip).map(\.frame)
        let isAcross = strip.frame.width > strip.frame.height
        let isBar = max(strip.frame.width, strip.frame.height) < 500
        for frame in controls {
            XCTAssertTrue(strip.frame.insetBy(dx: -0.5, dy: -0.5).contains(frame), "\(frame)")
            XCTAssertGreaterThanOrEqual(isAcross ? frame.height : frame.width, 43.5, "\(frame)")
            XCTAssertGreaterThanOrEqual(isAcross ? frame.width : frame.height, isBar ? 35.5 : 43.5, "\(frame)")
        }
        let gaps = zip(controls, controls.dropFirst()).map { isAcross ? $1.minX - $0.maxX : $1.minY - $0.maxY }
        // At least 12 points between two islands, and the padding of each. Within an island, a divider is 9.
        XCTAssertEqual(gaps.count { $0 >= 19.5 }, isBar ? 0 : 2, "\(gaps)")
        XCTAssertTrue(gaps.allSatisfy { $0 >= -0.5 }, "\(gaps)")
        for id in ["desktop-zone", "more-menu", "show-system-keyboard", "show-trackpad"] {
            XCTAssertTrue(app.element(id).exists, id)
        }
        // Desktop, More, three modifiers, Shortcuts, both panels and the end button, plus the ends.
        let direct = max(strip.frame.width, strip.frame.height) >= 9 * 36 + 8
        let modifiers = ["control", "option", "command"]
        for modifier in modifiers {
            XCTAssertEqual(strip.buttons["toolbar-\(modifier)"].exists, direct, modifier)
        }
        if !direct {
            strip.buttons["pinned-keys"].waitToExist().tap()
            for modifier in modifiers {
                app.buttons["pinned-modifier.\(modifier)"].waitToExist()
            }
        }
    }

    /// Also on a Mac over plain VNC, which has only the page.
    @MainActor
    func testTheDesktopsPageIsOneTapAway() {
        for (scenario, panel) in [(nil, "mac-apps"), ("omarchy", "workspace-map"), ("vnc", "mac-apps")] {
            let app = XCUIApplication.minibook(scenario: scenario, autoConnect: true)
            app.element("desktop-zone").waitToExist(30).tap()
            XCTAssertTrue(app.element(panel).waitForExistence(timeout: 5), panel)
            settle()
            app.buttons["hide-panel"].waitToExist().tap()
            XCTAssertTrue(app.element(panel).waitForNonExistence(timeout: 5), panel)
            app.terminate()
        }
    }

    /// Off, for the next key, and locked, each with a value of its own. A press of a key uses one up and leaves the other.
    @MainActor
    func testAModifierStaysOnTheToolbarAndGoesWithTheNextKey() {
        let app = connect()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        let command = app.element("toolbar-command").waitToExist()
        XCTAssertEqual(command.value as? String, "Off")
        command.tap()
        XCTAssertTrue(command.waitForValue(containing: "On for the next key"))
        app.tapPinnedKey("key.41")
        XCTAssertTrue(command.waitForValue(containing: "Off"))
        if app.buttons["shortcut-pages"].exists || app.segmentedControls.firstMatch.exists { closeKeys(app) }
        command.tap()
        command.tap()
        XCTAssertTrue(command.waitForValue(containing: "Locked"))
        command.tap()
        XCTAssertTrue(command.waitForValue(containing: "Off"))
    }

    /// A finger that drags the toolbar by a modifier presses nothing.
    @MainActor
    func testDraggingTheToolbarByAModifierLeavesItOff() {
        let app = connect()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        let option = app.element("toolbar-option").waitToExist()
        option.coordinate(withNormalizedOffset: centre).press(forDuration: 0.1, thenDragTo: option.coordinate(withNormalizedOffset: centre)
            .withOffset(CGVector(dx: 0, dy: -40)))
        settle()
        XCTAssertEqual(option.value as? String, "Off")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 0 key presses, 0 clicks"), "\(app.remoteDisplay.value ?? "")")
    }

    /// Held, the switch goes on to the desktop's page. Away from it the finger chooses nothing.
    @MainActor
    func testSlidingAlongThePanelsReachesTheAppsAndSlidingAwayCancels() {
        let app = connect()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        let keyboard = app.buttons["show-system-keyboard"].waitToExist()
        let start = keyboard.coordinate(withNormalizedOffset: centre)
        start.press(forDuration: 0.6, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -160)), withVelocity: .slow, thenHoldForDuration: 0.2)
        settle()
        XCTAssertFalse(app.buttons["hide-panel"].exists)
        start.press(forDuration: 0.6, thenDragTo: start.withOffset(CGVector(dx: -keyboard.frame.width, dy: 0)), withVelocity: .slow, thenHoldForDuration: 0.2)
        app.element("mac-apps").waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 0 key presses, 0 clicks"), "\(app.remoteDisplay.value ?? "")")
    }

    @MainActor
    func testDismissingShortcutsOnTheTrackpadLeavesTheNextTapToClick() {
        // Leave pins behind Shortcuts even on the widest iPad.
        let pins = (4..<24).map { "\"recorded.option+command.\($0)\"" }.joined(separator: ", ")
        let app = connect(extra: ["-toolbar.pinned.mac", "(\(pins))"])
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.buttons["show-trackpad"].waitToExist().tap()
        let pad = app.element("deck-trackpad").waitToExist()
        app.buttons["pinned-keys"].waitToExist().tap()
        let edit = app.buttons["edit-from-shortcuts"].waitToExist()
        let pages = app.element("shortcut-pages").waitToExist()
        let grid = edit.frame.union(pages.frame).insetBy(dx: -16, dy: -16)
        let side: CGFloat = grid.midX < pad.frame.midX ? 0.92 : 0.08
        let outside = pad.coordinate(withNormalizedOffset: CGVector(dx: side, dy: 0.75))
        XCTAssertFalse(grid.contains(outside.screenPoint))
        XCTAssertTrue((app.remoteDisplay.value as? String ?? "").contains(" 0 key presses, 0 clicks, 0 secondary clicks"))

        outside.tap()
        XCTAssertTrue(edit.waitForNonExistence(timeout: 5))
        XCTAssertFalse(pages.exists)
        XCTAssertTrue((app.remoteDisplay.value as? String ?? "").contains(" 0 key presses, 0 clicks, 0 secondary clicks"))
        outside.tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 0 key presses, 1 clicks, 0 secondary clicks"))
    }

    /// Opening the grid and turning its pages sends nothing.
    @MainActor
    func testShortcutsHasTheOtherKeysAndTheEditor() throws {
        let app = connect()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        try XCTSkipUnless(app.buttons["pinned-keys"].waitForExistence(timeout: 5), "This toolbar has room for every pin")
        XCTAssertEqual(app.buttons["pinned-keys"].label, "Shortcuts")
        app.buttons["pinned-keys"].tap()
        app.buttons["F1–F12"].waitToExist().tap()
        app.buttons["pinned-key.58"].waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 0 key presses"))
        app.buttons["More Keys"].tap()
        app.buttons["pinned-key.80"].waitToExist()
        // A tap on the desktop only closes it.
        closeKeys(app)
        app.buttons["pinned-keys"].tap()
        app.buttons["edit-from-shortcuts"].waitToExist().tap()
        app.buttons["close-toolbar-editor"].waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 0 key presses, 0 clicks"), "\(app.remoteDisplay.value ?? "")")
    }

    /// Closes Shortcuts with a tap on the desktop, as far as can be from the title bar, the toolbar, the grid and
    /// the edges of the screen. iOS gives a tap that closes a popover to this app's own controls under it too.
    @MainActor
    private func closeKeys(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let edit = app.buttons["edit-from-shortcuts"].waitToExist(file: file, line: line)
        var taken = [edit.frame.union(app.element("shortcut-pages").waitToExist(file: file, line: line).frame).insetBy(dx: -12, dy: -12)]
        func look(_ part: XCUIElementSnapshot) {
            if [.button, .navigationBar, .popover, .segmentedControl].contains(part.elementType)
                || ["control-strip", "laptop-controls"].contains(part.identifier) { taken.append(part.frame) }
            part.children.forEach(look)
        }
        guard let screen = try? app.snapshot() else { return XCTFail("nothing to look at", file: file, line: line) }
        look(screen)
        // The edges of the screen, and the status bar, are the system's: a tap there may never reach the popover.
        let window = screen.frame, display = app.remoteDisplay, desktop = display.frame
        taken.append(CGRect(x: window.minX, y: window.minY, width: window.width, height: 64))
        func room(_ point: CGPoint) -> CGFloat {
            taken.map { hypot(max($0.minX - point.x, 0, point.x - $0.maxX), max($0.minY - point.y, 0, point.y - $0.maxY)) }
                .reduce(min(point.x - window.minX, window.maxX - point.x, window.maxY - point.y), min)
        }
        let places = (1..<20).flatMap { x in (1..<20).map { y in CGVector(dx: Double(x) / 20, dy: Double(y) / 20) } }
        func at(_ place: CGVector) -> CGPoint {
            CGPoint(x: desktop.minX + place.dx * desktop.width, y: desktop.minY + place.dy * desktop.height)
        }
        guard let clear = places.max(by: { room(at($0)) < room(at($1)) }), room(at(clear)) >= 16 else {
            return XCTFail("no part of the desktop is clear of the controls", file: file, line: line)
        }
        display.coordinate(withNormalizedOffset: clear).tap()
        XCTAssertTrue(edit.waitForNonExistence(timeout: 5), file: file, line: line)
    }

    /// The tip for the way from the keyboard's row to the map goes once a finger has taken it, and not before. Upright
    /// a phone can have one button for the panels, and on its side it has both.
    @MainActor
    func testTheTipForTheMapStaysUntilTheRowIsSlidToIt() {
        defer { XCUIDevice.shared.orientation = .portrait }
        for isSideways in UIDevice.current.userInterfaceIdiom == .pad ? [false] : [false, true] {
            let app = connect(scenario: "omarchy")
            if isSideways {
                XCUIDevice.shared.orientation = .landscapeLeft
                app.remoteDisplay.waitForFrame("on its side") { $0.width > $0.height }
            }
            // Whoever used the map last is told.
            app.element("desktop-zone").waitToExist().tap()
            let map = app.buttons["workspace-2"].waitToExist()
            app.buttons["show-system-keyboard"].waitToExist().tap()
            let row = app.element("keyboard-accessory").waitToExist()
            let trackpad = row.buttons["show-trackpad"], keyboard = row.buttons["show-system-keyboard"]
            let tip = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", "Workspaces")).firstMatch
            func hold(movingBy offset: CGVector) {
                let start = keyboard.waitToExist().coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                start.press(forDuration: 0.6, thenDragTo: start.withOffset(offset), withVelocity: .slow, thenHoldForDuration: 0.3)
            }
            trackpad.waitToExist().tap()
            tip.waitToExist()
            hold(movingBy: CGVector(dx: 0, dy: -200))
            XCTAssertTrue(tip.waitForExistence(timeout: 3), "a hold that took none, sideways \(isSideways)")
            keyboard.tap()
            XCTAssertTrue(tip.waitForNonExistence(timeout: 5))
            trackpad.waitToExist().tap()
            XCTAssertTrue(tip.waitForExistence(timeout: 5), "the keyboard and back, sideways \(isSideways)")
            // The open switch ends where the button, or both of them, do.
            hold(movingBy: CGVector(dx: trackpad.exists ? -keyboard.frame.width : -88, dy: 0))
            map.waitToExist()
            app.buttons["show-system-keyboard"].waitToExist().tap()
            trackpad.waitToExist().tap()
            XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
            XCTAssertFalse(tip.waitForExistence(timeout: 3), "slid to the map, sideways \(isSideways)")
            app.terminate()
            XCUIDevice.shared.orientation = .portrait
        }
    }

    /// A hardware keyboard is Shortcuts' while it is open, and the next key after it is the computer's again.
    /// Escape closes it too, but not when XCTest types it on every simulator.
    @MainActor
    func testKeysPressedInShortcutsStayThere() throws {
        let app = connect()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "has keyboard focus"))
        try app.requireHardwareKeys()
        try XCTSkipUnless(app.buttons["pinned-keys"].waitForExistence(timeout: 5), "This toolbar has room for every pin")
        app.buttons["pinned-keys"].tap()
        let edit = app.buttons["edit-from-shortcuts"].waitToExist()
        for key in ["a", "1", " ", "\r"] { app.typeKey(key, modifierFlags: []) }
        for key in [XCUIKeyboardKey.tab, .upArrow, .downArrow, .leftArrow, .rightArrow, .delete] { app.typeKey(key, modifierFlags: []) }
        app.typeKey("c", modifierFlags: .command)
        XCTAssertTrue(edit.exists)
        /// A tap beside the grid is not the computer's.
        func close() {
            app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.3)).tap()
            XCTAssertTrue(edit.waitForNonExistence(timeout: 5))
        }
        close()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 0 key presses, 0 clicks"), "\(app.remoteDisplay.value ?? "")")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "has keyboard focus"))
        app.typeFirstHardwareKey()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 1 key presses"), "\(app.remoteDisplay.value ?? "")")
        // What the grid itself presses goes to the computer.
        app.buttons["pinned-keys"].tap()
        app.buttons["pinned-key.41"].waitToExist().tap()
        close()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 2 key presses"), "\(app.remoteDisplay.value ?? "")")
    }

    /// Beside the handle, Shortcuts has the modifiers too, and stays open to show each state of them.
    @MainActor
    func testShortcutsShowsWhetherAModifierIsForTheNextKeyOrLocked() {
        for (scenario, desktop) in [(nil, "mac"), ("omarchy", "omarchy")] as [(String?, String)] {
            let app = XCUIApplication.minibook(scenario: scenario, autoConnect: true,
                                               extra: ["-session.controlsCollapsed", "YES", "-toolbar.kept.\(desktop)", "keys"])
            app.remoteDisplay.waitToExist(30)
            app.buttons["pinned-keys"].waitToExist().tap()
            let command = app.buttons["pinned-modifier.command"].waitToExist()
            XCTAssertEqual(command.value as? String, "Off")
            for value in ["On for the next key", "Locked", "Off"] {
                command.tap()
                XCTAssertTrue(command.waitForValue(containing: value), "\(desktop) \(command.value ?? "")")
                XCTAssertEqual(command.isSelected, value != "Off")
                let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                attachment.name = "\(desktop)-\(value)"
                attachment.lifetime = .keepAlways
                add(attachment)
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

    /// Shortcuts is for pinned keys there is no room for. With none there is no button, whichever panel is up.
    @MainActor
    private func checkThereIsNoShortcutsButton(pinning pins: String, shows pin: String? = nil, scenario: String? = nil, desktop: String,
                                               edge: String = "bottom") {
        let app = connect(scenario: scenario, extra: ["-toolbar.pinned.\(desktop)", pins, "-session.controlsEdge", edge])
        func check(_ place: String) -> CGFloat {
            XCTAssertFalse(app.buttons["pinned-keys"].exists, place)
            let modifiers = ["toolbar-control", "toolbar-option", "toolbar-command"].map { app.element($0).waitToExist().frame }
            // A little under a whole point can be lost in rounding.
            for frame in modifiers {
                XCTAssertTrue(min(frame.width, frame.height) >= 35.5 && max(frame.width, frame.height) >= 43.5, "\(place) \(frame)")
            }
            if let pin { XCTAssertTrue(app.buttons[pin].isHittable, place) }
            return edge == "bottom" ? modifiers[0].minX : modifiers[0].midX
        }
        let alone = check("alone")
        app.buttons["show-trackpad"].tap()
        app.buttons["hide-panel"].waitToExist()
        XCTAssertEqual(check("with the trackpad"), alone, accuracy: 1)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 0 key presses, 0 clicks"))
    }

    @MainActor
    func testAMacWithNothingPinnedHasNoShortcutsButton() { checkThereIsNoShortcutsButton(pinning: "()", desktop: "mac") }

    @MainActor
    func testOmarchyWithNothingPinnedHasNoShortcutsButton() {
        checkThereIsNoShortcutsButton(pinning: "()", scenario: "omarchy", desktop: "omarchy")
    }

    /// One pin takes no more room than the button would.
    @MainActor
    func testOnePinnedKeyHasItsOwnButton() {
        checkThereIsNoShortcutsButton(pinning: "(\"key.41\")", shows: "pinned-key.41", desktop: "mac")
    }

    /// Down the side of a phone, over its trackpad, a full row has about 350 points.
    @MainActor
    func testOnePinnedKeyKeepsItsButtonBesideTheTrackpad() {
        checkThereIsNoShortcutsButton(pinning: "(\"key.41\")", shows: "pinned-key.41", desktop: "mac", edge: "right")
    }

    /// The keyboard below the laptop row has these keys itself, and leaves nothing for Shortcuts.
    @MainActor
    func testKeysOnTheKeyboardBelowLeaveNoShortcutsButton() {
        for (scenario, desktop) in [("controls", "mac"), ("omarchy", "omarchy")] {
            let app = connect(scenario: scenario, extra: ["-MiniBookFoldOverride", "docked", "-toolbar.pinned.\(desktop)", "(\"key.41\", \"key.43\")"])
            app.element("laptop-controls").waitToExist()
            app.buttons["show-mac-keyboard"].waitToExist().tap()
            app.element("mac-keyboard").waitToExist()
            XCTAssertTrue(app.buttons["pinned-key.41"].waitForNonExistence(timeout: 5), desktop)
            XCTAssertFalse(app.buttons["pinned-key.43"].exists || app.buttons["pinned-keys"].exists, desktop)
            for id in ["toolbar-control", "toolbar-option", "toolbar-command"] { XCTAssertTrue(app.element(id).isHittable, "\(desktop) \(id)") }
            app.terminate()
        }
    }

    /// From one end of a button to the other. SwiftUI gives a `Button`, which Collapse is, the touches just
    /// beside it.
    @MainActor
    func testAllOfAnInputButtonIsItsOwn() {
        for (scenario, panel) in [(nil, "mac-apps"), ("omarchy", "workspace-map")] {
            let app = connect(scenario: scenario)
            defer { XCUIDevice.shared.orientation = .portrait }
            for isLandscape in [false, true] {
                if isLandscape, !app.turnToLandscape() { break }
                for across in [0.2, 0.5, 0.8] {
                    func tap(_ id: String) {
                        app.buttons[id].waitToExist().coordinate(withNormalizedOffset: CGVector(dx: across, dy: 0.5)).tap()
                    }
                    let place = "\(across) across, landscape: \(isLandscape)"
                    for (button, shown) in [("show-trackpad", "deck-trackpad"), ("desktop-zone", panel)] {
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
            let folded = keys().filter { onToolbar[$0.key] == nil && !$0.key.hasPrefix("pinned-modifier") }
            XCTAssertEqual(folded.count + onToolbar.count, 6, "\(edge): \(folded.keys) \(onToolbar.keys)")
            for (key, frame) in folded {
                XCTAssertTrue(safe.contains(frame.insetBy(dx: -12, dy: -12)), "\(key) at the \(edge): \(frame) outside \(safe)")
                XCTAssertFalse(frame.intersects(strip.frame), "\(key) at the \(edge): \(frame) over \(strip.frame)")
            }
            opened.append(edge)
            closeKeys(app)
            for key in folded.keys { XCTAssertTrue(app.buttons[key].waitForNonExistence(timeout: 5), key) }
        }
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 0 key presses, 0 clicks"), "\(app.remoteDisplay.value ?? "")")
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
        let zones = ["desktop-zone", "more-menu", keys, "show-trackpad"].map { app.element($0).waitToExist() }
        for (above, below) in zip(zones, zones.dropFirst()) { XCTAssertLessThanOrEqual(above.frame.maxY, below.frame.minY) }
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

    /// Between the islands a touch is the desktop's.
    @MainActor
    func testATapBetweenIslandsReachesTheDesktop() throws {
        let app = connect(scenario: "fit-to-device")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.enterFullScreen()
        let (key, page) = (app.buttons["pinned-key.41"], app.buttons["show-system-keyboard"].waitToExist())
        try XCTSkipUnless(key.exists && app.frame.width > 900, "Only a wide screen has a gap wide enough to aim at")
        let last = app.buttons["toggle-input-mode"].frame.maxX
        let gap = (last + key.frame.minX) / 2
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: gap, dy: page.frame.midY)).tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 1 clicks"), "\(app.remoteDisplay.value ?? "")")
    }

    @MainActor
    func testTheLaptopRowStaysInPlaceAndMoreHasTheLowerPane() {
        let app = connect(scenario: "controls", extra: ["-MiniBookFoldOverride", "docked"])
        let row = app.element("laptop-controls").waitToExist().frame
        for id in ["more-menu", "desktop-zone", "show-mac-keyboard", "expand-trackpad"] {
            XCTAssertTrue(row.insetBy(dx: -1, dy: -1).contains(app.element(id).frame), id)
        }
        XCTAssertFalse(app.buttons["hide-panel"].exists, "the lower pane always shows a panel")
        // The row does not move, so the second of two quick taps counts.
        app.element("desktop-zone").doubleTap()
        app.element("mac-keyboard").waitToExist()
        XCTAssertTrue(app.element("mac-apps").waitForNonExistence(timeout: 5))
        app.buttons["more-menu"].tap()
        let close = app.buttons["close-more"].waitToExist()
        XCTAssertGreaterThanOrEqual(close.frame.minY, row.minY - 1, "the desktop stays in sight")
        // The title is hidden, so More has what it would.
        app.buttons["connection-details"].waitToExist()
        app.buttons["open-files"].waitToExist()
        XCTAssertTrue(app.buttons["disconnect"].isHittable)
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
    }

    /// While the title is hidden, More says how the session is connected.
    @MainActor
    func testMoreHasTheConnectionWhileTheTitleIsHidden() {
        let app = connect()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.buttons["more-menu"].tap()
        app.buttons["disconnect"].waitToExist()
        let connection = app.buttons["connection-details"]
        if app.sessionTitle.exists { XCTAssertFalse(connection.exists) }
        app.closeMore()
        app.enterFullScreen()
        app.buttons["more-menu"].tap()
        // On screen as More opens, although a phone has no room for all of it.
        XCTAssertTrue(app.buttons["disconnect"].waitToExist().isHittable)
        connection.waitToExist().tap()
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
