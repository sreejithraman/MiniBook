// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// The toolbar as a finger uses it. What it shows at a given length is `ToolbarPlanTests`', and where it is `SessionLayoutTests`'.
final class ToolbarTests: XCTestCase {
    private let centre = CGVector(dx: 0.5, dy: 0.5)

    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    override func tearDown() { XCUIDevice.shared.orientation = .portrait }

    @MainActor
    private func connect(scenario: String? = nil, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication.minibook(scenario: scenario, autoConnect: true, extra: extra)
        app.buttons["more-menu"].waitToExist(30)
        return app
    }

    /// The islands' buttons, in order. A menu has a button of the system's inside it, which only the outer
    /// one speaks for.
    @MainActor
    private func controls(of strip: XCUIElement) -> [XCUIElement] {
        // Without the plain views inside them that take the touches.
        strip.descendants(matching: .button).matching(NSPredicate(format: "identifier != ''")).allElementsBoundByIndex
    }

    @MainActor
    func testEveryButtonHasItsFullSizeAtEveryEdge() {
        let app = connect()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        let strip = app.element("control-strip"), keys = app.element("toolbar-key-strip")
        for edge in [XCUIApplication.ScreenEdge.bottom, .left, .top, .right] {
            app.moveToolbar(to: edge)
            settle()
            let bar = strip.frame, isAcross = bar.width > bar.height, scrolling = keys.exists ? keys.frame : .null
            let fixed = controls(of: strip).filter { control in
                let id = control.identifier
                return !id.hasPrefix("toolbar-") && !id.hasPrefix("pinned-")
            }
            var last: CGFloat = -.infinity
            for control in fixed {
                let frame = control.frame, id = control.identifier
                XCTAssertTrue(bar.insetBy(dx: -0.5, dy: -0.5).contains(frame), "\(edge) \(id) \(frame)")
                // The handle is thinner, for all of the toolbar's thickness.
                XCTAssertGreaterThanOrEqual(isAcross ? frame.height : frame.width, 43.5, "\(edge) \(id) \(frame)")
                if id != "collapse-controls" { XCTAssertGreaterThanOrEqual(isAcross ? frame.width : frame.height, 43.5, "\(edge) \(id) \(frame)") }
                XCTAssertTrue(frame.intersection(scrolling).isEmpty, "\(edge) \(id) over the keys")
                XCTAssertGreaterThanOrEqual(isAcross ? frame.minX : frame.minY, last - 0.5, "\(edge) \(id) out of order")
                last = isAcross ? frame.maxX : frame.maxY
            }
            XCTAssertEqual(fixed.last?.identifier, "collapse-controls", "\(edge)")
            XCTAssertTrue(fixed.contains { $0.identifier == "more-menu" }, "\(edge)")
            // Three keys at least where they scroll, and otherwise the button for all of them.
            if keys.exists { XCTAssertGreaterThanOrEqual(max(scrolling.width, scrolling.height), 3 * 43.5, "\(edge)") } else { XCTAssertTrue(app.buttons["pinned-keys"].exists, "\(edge)") }
        }
        app.expectRemoteDisplay(staysAt: " 0 key presses, 0 clicks")
    }

    /// Whether the last key in view is cut about in half, at the start and wherever a swipe ends.
    @MainActor
    func testTheLastKeyIsCutWhereThereAreMore() {
        // More pins than the widest iPad has room for.
        let pins = (4..<24).map { "\"recorded.option+command.\($0)\"" }.joined(separator: ", ")
        let app = connect(extra: ["-toolbar.pinned.mac", "(\(pins))"])
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        let keys = app.element("toolbar-key-strip")
        var tried = 0
        for edge in [XCUIApplication.ScreenEdge.bottom, .left] {
            app.moveToolbar(to: edge)
            settle()
            guard keys.exists else { continue }
            tried += 1
            let area = keys.frame, isAcross = area.width > area.height
            /// How much of the key at the far edge is in view, from 0 to 1.
            func shownOfTheLast() -> CGFloat? {
                let far = isAcross ? area.maxX : area.maxY
                return controls(of: keys).map(\.frame).compactMap { frame -> CGFloat? in
                    let (start, end) = isAcross ? (frame.minX, frame.maxX) : (frame.minY, frame.maxY)
                    XCTAssertGreaterThanOrEqual(min(frame.width, frame.height), 43.5, "\(edge) \(frame)")
                    return start < far - 1 && end > far + 1 ? (far - start) / (end - start) : nil
                }.first
            }
            for swipes in 0...2 {
                if swipes > 0 {
                    let before = controls(of: keys).map(\.frame)
                    let middle = keys.coordinate(withNormalizedOffset: centre)
                    middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(isAcross ? CGVector(dx: -57, dy: 0) : CGVector(dx: 0, dy: -57)), withVelocity: .slow, thenHoldForDuration: 0.2)
                    settle()
                    XCTAssertNotEqual(controls(of: keys).map(\.frame), before, "\(edge), \(swipes) swipes: the keys did not move")
                }
                guard let part = shownOfTheLast() else { XCTFail("\(edge), \(swipes) swipes: no key is cut"); continue }
                XCTAssertEqual(part, 0.5, accuracy: 0.06, "\(edge), \(swipes) swipes")
            }
        }
        XCTAssertGreaterThan(tried, 0, "no toolbar here has a row of keys")
        app.expectRemoteDisplay(staysAt: " 0 key presses, 0 clicks")
    }

    // MARK: Nudge

    /// With the app's animations on. Out, back to where they were and no further, without a key, a click or another place for
    /// the keyboard's focus, and not again.
    @MainActor
    func testANudgeTakesTheKeysTowardsTheStartAndBackOnce() throws {
        for edge in ["bottom", "left"] {
            let app = XCUIApplication()
            let edges = ["upright", "sideways", "shutUpright", "shutSideways"].flatMap { ["-session.\($0).controlsEdge", edge, "-session.\($0).toolbarInColumn", "NO"] }
            app.launchArguments = ["-MiniBookScenario", "hp", "-MiniBookDiagnostics", "-toolbar.nudges", "0"] + edges
            app.launch()
            let keys = app.element("toolbar-key-strip"), shift = app.element("toolbar-shift")
            var isSeen = false
            // It takes less than a second, which a slow simulator can miss.
            for _ in 0..<3 where !isSeen {
                app.buttons["computer-Studio Mac"].waitToExist().tap()
                try XCTSkipUnless(keys.waitForExistence(timeout: 30), "This toolbar has one button for the keys")
                // Both in one look, as the toolbar itself can still be on its way.
                var looks: [(length: CGFloat, place: CGFloat)] = []
                let end = Date.now.addingTimeInterval(8)
                while Date.now < end {
                    guard let row = try? keys.snapshot(), let key = row.descendant("toolbar-shift") else { continue }
                    looks.append(edge == "bottom" ? (row.frame.width, key.frame.minX - row.frame.minX) : (row.frame.height, key.frame.minY - row.frame.minY))
                }
                // The toolbar of an iPhone Duo grows once the system has said what its camera covers, and then the keys rest a little
                // closer together. A nudge waits for that.
                let length = try XCTUnwrap(looks.last).length, way = looks.filter { abs($0.length - length) < 0.5 }.map(\.place)
                let area = keys.frame, screen = app.windowFrame
                XCTAssertTrue(edge == "bottom" ? area.width > area.height && area.midY > screen.midY : area.height > area.width && area.midX < screen.midX, "\(edge): \(area) in \(screen)")
                let rest = try XCTUnwrap(way.last), far = try XCTUnwrap(way.min()), turn = try XCTUnwrap(way.firstIndex(of: far))
                isSeen = far < rest - 8
                XCTAssertEqual(try XCTUnwrap(way.max()), rest, accuracy: 0.5, "\(edge): they went past where they rest")
                for (one, next) in zip(way[...turn], way[...turn].dropFirst()) { XCTAssertLessThanOrEqual(next, one + 0.5, "\(edge), out") }
                for (one, next) in zip(way[turn...], way[turn...].dropFirst()) { XCTAssertGreaterThanOrEqual(next, one - 0.5, "\(edge), back") }
                XCTAssertEqual(keys.value as? String, "1 nudges")
                XCTAssertEqual(shift.value as? String, "Off")
                XCTAssertTrue(app.waitForRemoteDisplay(containing: "has keyboard focus"))
                app.expectRemoteDisplay(staysAt: " 0 key presses, 0 clicks")
                app.disconnectSession()
            }
            XCTAssertTrue(isSeen, "\(edge): the keys did not move")
            app.terminate()
        }
    }

    /// Full View covers the toolbar, and a nudge under it would be used up unseen.
    @MainActor
    func testANudgeWaitsUntilFullViewHasClosed() throws {
        var app = XCUIApplication.minibook(nudgesToolbar: true, extra: ["-toolbar.nudges", "0"])
        let size = app.windowFrame.size
        try XCTSkipUnless(size.width < 492 && size.height > 800, "only on an iPhone held upright")
        app.terminate()
        // Only the workspaces have a Full View, in a panel too low for them.
        app = XCUIApplication.minibook(scenario: "omarchy", nudgesToolbar: true, extra: ["-toolbar.nudges", "0"] + .keyboardReach(160, in: size, bottom: 34))
        let computer = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'computer-'")).firstMatch, keys = app.element("toolbar-key-strip"), panels = app.buttons["panels"]
        let full = app.buttons["full-page"], done = app.buttons["full-page-done"]
        func place(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate { app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y)) }
        // The first session is to learn where things are. A look for them takes longer than a nudge waits.
        computer.waitToExist().tap()
        app.buttons["more-menu"].waitToExist(30)
        let button = place(panels.frame.midX, panels.frame.midY)
        let apps = place(max(panels.frame.midX, 95), app.element("control-strip").frame.minY - 135)
        app.press(.desktop)
        XCTAssertTrue(full.waitToExist().wait(for: \.isHittable, toEqual: true, timeout: 5))
        let fullView = place(full.frame.midX, full.frame.midY)
        // One can still come first, on a slow simulator. A session in which it did says nothing.
        for _ in 0..<4 {
            app.disconnectSession()
            computer.waitToExist().tap()
            XCTAssertTrue(app.wait(40) {
                button.press(forDuration: 0.6, thenDragTo: apps, withVelocity: .default, thenHoldForDuration: 0.2)
                fullView.tap()
                return done.exists
            })
            // Several times as long as a nudge waits.
            Thread.sleep(forTimeInterval: 5)
            done.tap()
            XCTAssertTrue(keys.waitForExistence(timeout: 5))
            guard keys.value as? String == "0 nudges" else { continue }
            return XCTAssertTrue(keys.waitForValue(containing: "1 nudges", timeout: 10), "\(keys.value ?? "")")
        }
        XCTFail("it came in each session before Full View had closed")
    }

    /// The question before Login Password dims the toolbar and takes its touches.
    @MainActor
    func testANudgeWaitsUntilTheLoginPasswordQuestionIsAnswered() throws {
        // A small toolbar has no keys to nudge. It grows under an open More, which no nudge comes under either, and the question
        // comes from More. So none can be early.
        let app = XCUIApplication.minibook(nudgesToolbar: true, extra: ["-toolbar.nudges", "0", "-session.controlsCollapsed", "YES", "-toolbar.kept.mac", "more"])
        let computer = app.buttons["computer-Studio Mac"], keys = app.element("toolbar-key-strip")
        let type = app.buttons["login-password-type"], cancel = app.buttons["login-password-cancel"]
        let sessions = 4
        for _ in 1...sessions {
            computer.waitToExist().tap()
            app.buttons["expand-controls"].waitToExist(30)
            XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
            app.openMoreRows()
            app.buttons["expand-controls"].tap()
            app.buttons["collapse-controls"].waitToExist()
            try XCTSkipUnless(keys.waitForExistence(timeout: 5), "This toolbar has one button for the keys")
            app.tapMoreRow(app.buttons["paste-password-menu"])
            let login = app.pasteItem(.login).waitToExist()
            XCTAssertEqual(keys.value as? String, "0 nudges", "under More")
            login.tap()
            type.waitToExist()
            // Several times as long as a nudge waits.
            Thread.sleep(forTimeInterval: 5)
            cancel.tap()
            // At once: one may come soon after.
            if keys.value as? String == "0 nudges" {
                return XCTAssertTrue(keys.waitForValue(containing: "1 nudges", timeout: 10), "\(keys.value ?? "")")
            }
            app.disconnectSession()
        }
        XCTFail("In all \(sessions) sessions a nudge had been counted by the first look after Cancel. It came under the question, which is a fault, or a slow simulator looked too late.")
    }

    /// A second session has a nudge of its own only if the keys were not swiped: one alone is no swipe. A quick one
    /// can be over within a frame, which iOS reports differently. About two in three are.
    @MainActor
    func testKeysThatWereSwipedAreNotNudgedInTheNextSession() throws {
        let quick = XCUIGestureVelocity(6_000)
        for swipe in [nil, .default, quick, quick, quick] as [XCUIGestureVelocity?] {
            let app = XCUIApplication.minibook(nudgesToolbar: true), name = swipe.map { "\($0.rawValue)" } ?? "no swipe"
            let computer = app.buttons["computer-Studio Mac"], keys = app.element("toolbar-key-strip"), first = app.element("toolbar-control")
            func connect() {
                computer.waitToExist().tap()
                app.buttons["more-menu"].waitToExist(30)
                XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
            }
            connect()
            try XCTSkipUnless(keys.exists, "This toolbar has one button for the keys")
            // The keys take no swipe while a nudge moves them. It counts from the moment that they do.
            XCTAssertTrue(keys.waitForValue(containing: "1 nudges", timeout: 15), "\(name): \(keys.value ?? "")")
            let area = keys.frame
            first.waitForFrame("back at the start of the row") { abs($0.minX - area.minX) < 0.4 && abs($0.minY - area.minY) < 0.4 }
            if let swipe {
                let start = first.frame
                // Along the toolbar. A finger that goes across it lifts from the key it came down on, and presses that.
                if area.width > area.height { keys.swipeLeft(velocity: swipe) } else { keys.swipeUp(velocity: swipe) }
                settle()
                let end = first.frame
                XCTAssertGreaterThan(hypot(end.minX - start.minX, end.minY - start.minY), 10, "\(name): the keys did not move")
                settle()
                XCTAssertEqual(first.frame, end, "\(name): the keys are not at rest")
            }
            app.expectRemoteDisplay(staysAt: " 0 key presses, 0 clicks")
            app.disconnectSession()
            connect()
            if swipe == nil {
                XCTAssertTrue(keys.waitForValue(containing: "1 nudges", timeout: 15), "\(name): \(keys.value ?? "")")
            } else {
                // Several times as long as a nudge waits.
                Thread.sleep(forTimeInterval: 5)
                XCTAssertEqual(keys.value as? String, "0 nudges", name)
            }
            app.expectRemoteDisplay(staysAt: " 0 key presses, 0 clicks")
            app.terminate()
        }
    }

    @MainActor
    func testTheDesktopsPageOpensFromTheToolbar() {
        for (scenario, panel) in [(nil, "mac-apps"), ("omarchy", "workspace-map"), ("vnc", "mac-apps")] {
            let app = XCUIApplication.minibook(scenario: scenario, autoConnect: true)
            app.press(.desktop)
            XCTAssertTrue(app.element(panel).waitForExistence(timeout: 5), panel)
            settle()
            app.showInputPanel("Hidden")
            XCTAssertTrue(app.element(panel).waitForNonExistence(timeout: 5), panel)
            app.terminate()
        }
    }

    /// The Mac's apps are on top of the apps page and the trackpad, and above the iOS keyboard. More has the computer there.
    @MainActor
    func testTheMacsAppsAreOnTopOfEveryPanel() throws {
        let app = connect(scenario: "mac-apps")
        app.press(.desktop)
        app.buttons["apps-show"].tapAtRest()
        app.buttons["Trust"].firstMatch.waitToExist().tap()
        try checkRow(app, first: app.element("row-app-com.apple.mail"), second: app.element("row-app-com.apple.Safari"))
    }

    @MainActor
    func testOmarchysWorkspacesAreOnTopOfEveryPanel() throws {
        let app = connect(scenario: "omarchy")
        app.press(.trackpad)
        app.buttons["strip-show-windows"].tapAtRest()
        app.buttons["Trust"].firstMatch.waitToExist().tap()
        XCTAssertTrue(app.buttons["strip-show-windows"].waitForNonExistence(timeout: 10))
        // The map of them has the row's place.
        app.press(.desktop)
        app.element("workspace-map").waitToExist()
        XCTAssertFalse(app.element("workspace-strip").exists)
        try checkRow(app, first: app.element("workspace-2"), second: app.element("workspace-3"))
    }

    /// Each panel's row switches from one to the other.
    @MainActor
    private func checkRow(_ app: XCUIApplication, first: XCUIElement, second: XCUIElement) throws {
        for (index, panel) in [XCUIApplication.Panel.desktop, .trackpad, .keyboard].enumerated() {
            if !app.isOpen(panel) { app.press(panel) }
            settle()
            // On its side a screen has it above the keyboard only where it takes nothing from the desktop.
            if panel == .keyboard, app.windowFrame.width > app.windowFrame.height, !first.exists { continue }
            let button = index % 2 == 0 ? first : second
            // On an iPad the toolbar goes up in a second step, once the row is over the keyboard.
            button.waitForFrame("clear of the toolbar, \(panel)") { !$0.isEmpty && !app.element("control-strip").frame.intersects($0) }
            let strip = app.element("control-strip").frame
            XCTAssertFalse(button.isSelected, "\(panel)")
            button.tap()
            XCTAssertTrue(button.wait(for: \.isSelected, toEqual: true, timeout: 10), "\(panel)")
            XCTAssertTrue(app.isOpen(panel) && app.element("control-strip").frame == strip, "\(panel)")
            app.openMoreRows()
            // Hidden from VoiceOver, it can still be found by its name.
            XCTAssertFalse(button.exists && button.isHittable, "\(panel)")
            app.closeMore()
        }
    }

    @MainActor
    func testHoldingThePanelsButtonListsThemAndSlidingAwayCancels() throws {
        let app = connect()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        try XCTSkipUnless(app.buttons["panels"].exists, "This toolbar has a button for each panel")
        app.press(.keyboard, isCancelled: true)
        settle()
        XCTAssertFalse(app.buttons["panels"].isSelected, "let go far from the list")
        app.slideOverPanels(to: .desktop)
        app.element("mac-apps").waitToExist()
        // The toolbar goes up with the panel, and the finger has to start on its button.
        settle()
        app.slideOverPanels(to: .trackpad)
        app.element("deck-trackpad").waitToExist()
        XCTAssertTrue(app.wait(5) { app.isOpen(.trackpad) })
        // Taking the open one leaves it open.
        app.slideOverPanels(to: .trackpad)
        settle()
        XCTAssertTrue(app.isOpen(.trackpad))
        // A tap closes it, and the next one opens the panel used last.
        app.buttons["panels"].tap()
        XCTAssertTrue(app.element("deck-trackpad").waitForNonExistence(timeout: 5))
        settle()
        app.buttons["panels"].tap()
        app.element("deck-trackpad").waitToExist()
        app.expectRemoteDisplay(staysAt: " 0 key presses, 0 clicks")
    }

    @MainActor
    func testDismissingShortcutsOnTheTrackpadLeavesTheNextTapToClick() {
        // Leave pins behind Shortcuts even on the widest iPad.
        let pins = (4..<24).map { "\"recorded.option+command.\($0)\"" }.joined(separator: ", ")
        let app = connect(extra: ["-toolbar.pinned.mac", "(\(pins))"])
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.press(.trackpad)
        let pad = app.element("deck-trackpad").waitToExist()
        app.toolbarKey("pinned-keys").tap()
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
        app.expectRemoteDisplay(staysAt: " 0 key presses, 0 clicks, 0 secondary clicks")
        outside.tap()
        app.expectRemoteDisplay(staysAt: " 0 key presses, 1 clicks, 0 secondary clicks")
    }

    /// Opening the grid and turning its pages sends nothing.
    @MainActor
    func testShortcutsHasTheOtherKeysAndTheEditor() throws {
        let app = connect(extra: ["-toolbar.kept.mac", "keys"])
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        let button = app.element("toolbar-key-strip").exists ? app.toolbarKey("pinned-keys") : app.buttons["pinned-keys"].waitToExist()
        XCTAssertEqual(button.label, "Shortcuts")
        closeKeys(app, opening: button) {
            app.buttons["F1–F12"].waitToExist().tap()
            app.buttons["pinned-key.58"].waitToExist()
            app.expectRemoteDisplay(staysAt: " 0 key presses")
            app.buttons["More Keys"].tap()
            let shortcuts = app.descendants(matching: .popover).containing(.button, identifier: "edit-from-shortcuts").firstMatch
            shortcuts.buttons["pinned-key.80"].waitToExist()
        }
        button.tap()
        app.buttons["edit-from-shortcuts"].waitToExist().tap()
        app.buttons["close-toolbar-editor"].waitToExist().tap()
        app.expectRemoteDisplay(staysAt: " 0 key presses, 0 clicks")
        // Beside the handle, Shortcuts has the modifiers too, and stays open to show each state of them.
        XCTAssertTrue(app.buttons["close-toolbar-editor"].waitForNonExistence(timeout: 5))
        app.buttons["collapse-controls"].waitToExist().tap()
        app.buttons["expand-controls"].waitToExist()
        app.buttons["pinned-keys"].waitToExist().tap()
        let command = app.buttons["pinned-modifier.command"].waitToExist()
        XCTAssertEqual(command.value as? String, "Off")
        for value in ["On for the next key", "Locked", "Off"] {
            command.tap()
            XCTAssertTrue(command.waitForValue(containing: value), "\(command.value ?? "")")
            XCTAssertEqual(command.isSelected, value != "Off")
        }
    }

    /// The popover can hide controls from the app snapshot while still passing a dismissal tap to them.
    @MainActor
    private func closeKeys(_ app: XCUIApplication, opening button: XCUIElement, edge: XCUIApplication.ScreenEdge? = nil,
                           file: StaticString = #filePath, line: UInt = #line, inspect: () -> Void = {}) {
        struct Surface: Equatable {
            let window, display, bar: CGRect
            let row, keys: CGRect?
            let keyboards: [CGRect]
            let panels: [String: Bool]
        }
        let context = edge.map { "\($0)" } ?? "Editor"
        let side = edge == .left || edge == .right
        let strip = app.element("control-strip"), row = app.element("toolbar-keys"), keys = app.element("toolbar-key-strip")
        func surface() -> Surface? {
            guard let bar = try? strip.snapshot(), !bar.frame.isEmpty,
                  let display = (try? app.remoteDisplay.snapshot())?.frame, !display.isEmpty else { return nil }
            let window = app.windowFrame.intersection(app.frame)
            guard !window.isEmpty, window.contains(bar.frame) else { return nil }
            let hasRow = row.exists, hasKeys = keys.exists
            let detached = hasRow ? (try? row.snapshot())?.frame : nil
            let scrolling = hasKeys ? (try? keys.snapshot())?.frame : nil
            guard !hasRow || detached?.isEmpty == false, !hasKeys || scrolling?.isEmpty == false else { return nil }
            if let scrolling, !(detached ?? bar.frame).insetBy(dx: -1, dy: -1).contains(scrolling) { return nil }
            var keyboards: [CGRect] = []
            for keyboard in app.keyboards.allElementsBoundByIndex {
                guard let frame = (try? keyboard.snapshot())?.frame, !frame.isEmpty else { return nil }
                keyboards.append(frame)
            }
            var panels: [String: Bool] = [:]
            if let folded = bar.descendant("panels") {
                guard !folded.label.isEmpty else { return nil }
                panels[folded.label] = folded.isSelected
            } else {
                for id in ["show-apps", "show-workspaces", "show-system-keyboard", "show-mac-keyboard", "show-trackpad", "expand-trackpad"] {
                    panels[id] = bar.descendant(id)?.isSelected
                }
                guard panels["show-system-keyboard"] != nil || panels["show-mac-keyboard"] != nil,
                      panels["show-trackpad"] != nil || panels["expand-trackpad"] != nil else { return nil }
            }
            return Surface(window: window, display: display, bar: bar.frame, row: detached, keys: scrolling,
                           keyboards: keyboards, panels: panels)
        }

        func frames(_ type: XCUIElement.ElementType, in part: any XCUIElementSnapshot) -> [CGRect] {
            (part.elementType == type ? [part.frame] : []) + part.children.flatMap { frames(type, in: $0) }
        }
        let idle = "typed “”, 0 key presses, 0 clicks, 0 secondary clicks, 0 scrolls, 0 touches, 0 passwords"
        let bar = strip.frameAtRest(file: file, line: line)
        guard let before = surface(), before.bar == bar, let underlying = try? app.snapshot(),
              (app.remoteDisplay.value as? String)?.contains(idle) == true, button.isHittable else {
            return XCTFail("\(context) Shortcuts are not ready on a settled toolbar", file: file, line: line)
        }
        let navigation = frames(.navigationBar, in: underlying)
        if side {
            guard let settled = try? app.snapshot(), frames(.navigationBar, in: settled) == navigation else {
                return XCTFail("\(context) navigation changed before opening", file: file, line: line)
            }
        }
        button.tap()
        inspect()
        let edit = app.buttons["edit-from-shortcuts"].waitToExist(file: file, line: line)
        let pages = app.element("shortcut-pages").waitToExist(file: file, line: line)

        if edge != nil { settle() }

        struct Grid: Equatable {
            let header, picker: CGRect
            let popovers, titles: [CGRect]
            var frame: CGRect { header.union(picker) }
        }
        let window = before.window, desktop = before.display.intersection(window)
        func exposed() -> (grid: Grid, places: [CGRect])? {
            guard surface() == before, let screen = try? app.snapshot(),
                  let header = screen.descendant("edit-from-shortcuts")?.frame, !header.isEmpty,
                  let picker = screen.descendant("shortcut-pages")?.frame, !picker.isEmpty,
                  desktop.width > 32, desktop.height > 32 else { return nil }
            let grid = Grid(header: header, picker: picker, popovers: frames(.popover, in: screen), titles: frames(.navigationBar, in: screen))
            var places = [desktop.insetBy(dx: 16, dy: 16)]
            func exclude(_ frame: CGRect) {
                guard !frame.isEmpty else { return }
                let blocked = frame.insetBy(dx: -16, dy: -16)
                places = places.flatMap { area -> [CGRect] in
                    let overlap = area.intersection(blocked)
                    guard !overlap.isEmpty else { return [area] }
                    return [
                        CGRect(x: area.minX, y: area.minY, width: area.width, height: overlap.minY - area.minY),
                        CGRect(x: area.minX, y: overlap.maxY, width: area.width, height: area.maxY - overlap.maxY),
                        CGRect(x: area.minX, y: overlap.minY, width: overlap.minX - area.minX, height: overlap.height),
                        CGRect(x: overlap.maxX, y: overlap.minY, width: area.maxX - overlap.maxX, height: overlap.height),
                    ].filter { !$0.isEmpty }
                }
            }
            exclude(CGRect(x: window.minX, y: window.minY, width: window.width, height: 64))
            exclude(CGRect(x: window.minX, y: window.maxY - 34, width: window.width, height: 34))
            exclude(bar)
            if let row = before.row { exclude(row) }
            if let keys = before.keys { exclude(keys) }
            before.keyboards.forEach(exclude)
            exclude(grid.frame.insetBy(dx: -16, dy: -16))
            let controls = ["control-strip", "toolbar-keys", "toolbar-key-strip", "laptop-controls", "deck-trackpad", "mac-keyboard", "more-panel"]
            func look(_ part: any XCUIElementSnapshot) {
                if [.button, .navigationBar, .popover, .segmentedControl, .keyboard, .key, .statusBar, .tabBar].contains(part.elementType)
                    || controls.contains(part.identifier) { exclude(part.frame) }
                part.children.forEach(look)
            }
            look(underlying)
            look(screen)
            return (grid, places)
        }

        // At large sizes a side strip and the popover can cover every tap below the title.
        // Check the actual frames across the full height, independently of the padding around the grid.
        func coversDesktop(_ grid: Grid) -> Bool {
            guard side, bar.height > bar.width, navigation.count == 1, let title = navigation.first,
                  grid.titles.isEmpty || grid.titles == navigation, window.contains(title), !title.isEmpty,
                  title.minY <= window.minY + 64, title.maxY >= window.minY + 64,
                  title.minX <= desktop.minX, title.maxX >= desktop.maxX,
                  grid.popovers.count == 1, let popover = grid.popovers.first, window.contains(popover),
                  popover.contains(grid.frame),
                  !popover.contains(bar) else { return false }
            let left = desktop.minX + 16, right = desktop.maxX - 16
            let top = max(desktop.minY, title.maxY) + 16, bottom = min(desktop.maxY, window.maxY - 34) - 16
            let (first, last) = edge == .left ? (bar, popover) : (popover, bar)
            return top < bottom && bar.minY <= top && bar.maxY >= bottom && popover.minY <= top && popover.maxY >= bottom
                && first.minX <= left && first.maxX >= last.minX && last.maxX >= right && first.midX < last.midX
        }

        guard let first = exposed() else { return XCTFail("\(context) missing or changed controls", file: file, line: line) }
        if edge != nil {
            guard desktop.contains(first.grid.frame), !before.bar.intersects(first.grid.frame) else {
                return XCTFail("\(context) grid \(first.grid.frame) outside \(desktop) or over \(before.bar)", file: file, line: line)
            }
        }
        if let area = first.places.max(by: { min($0.width, $0.height) < min($1.width, $1.height) }) {
            let origin = app.frame.origin
            let target = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: area.midX - origin.x, dy: area.midY - origin.y))
            let point = target.screenPoint
            guard let now = exposed(), now.grid == first.grid, target.screenPoint == point,
                  area.contains(point), now.places.contains(where: { $0.contains(point) }) else {
                return XCTFail("\(context) dismissal point changed", file: file, line: line)
            }
            target.tap()
        } else {
            guard coversDesktop(first.grid), let now = exposed(), now.grid == first.grid, now.places.isEmpty, edit.isHittable else {
                return XCTFail("\(context) cannot establish a safe tap or complete side coverage", file: file, line: line)
            }
            edit.tap()
            let done = app.buttons["close-toolbar-editor"].waitToExist(file: file, line: line)
            done.tap()
            XCTAssertTrue(done.waitForNonExistence(timeout: 5), "\(context) editor still open", file: file, line: line)
        }
        XCTAssertTrue(edit.waitForNonExistence(timeout: 5), "\(context) Edit still present", file: file, line: line)
        XCTAssertTrue(pages.waitForNonExistence(timeout: 5), "\(context) pages still present", file: file, line: line)
        let unchanged = app.stays { surface() == before && !edit.exists && !pages.exists }
        XCTAssertTrue(unchanged, "\(context) toolbar, panel or keyboard changed", file: file, line: line)
        app.expectRemoteDisplay(staysAt: idle, context, file: file, line: line)
    }

    /// A hardware keyboard is Shortcuts' while it is open, and the next key after it is the computer's again.
    /// Escape closes it too, but not when XCTest types it on every simulator.
    @MainActor
    func testKeysPressedInShortcutsStayThere() throws {
        let app = connect()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "has keyboard focus"))
        try app.requireHardwareKeys()
        let button = app.element("toolbar-key-strip").exists ? app.toolbarKey("pinned-keys") : app.buttons["pinned-keys"].waitToExist()
        button.tap()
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
        app.expectRemoteDisplay(staysAt: " 0 key presses, 0 clicks")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "has keyboard focus"))
        app.typeFirstHardwareKey()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 1 key presses"), "\(app.remoteDisplay.value ?? "")")
        // What the grid itself presses goes to the computer.
        button.tap()
        app.buttons["More Keys"].waitToExist().tap()
        // The toolbar has it too, behind the grid.
        let arrows = app.buttons.matching(identifier: "pinned-key.80")
        XCTAssertTrue(arrows.firstMatch.waitForExistence(timeout: 5))
        try XCTUnwrap(arrows.allElementsBoundByIndex.last { $0.isHittable }).tap()
        close()
        app.expectRemoteDisplay(staysAt: " 2 key presses")
    }

    @MainActor
    func testAllOfAPanelsButtonIsItsOwn() {
        let app = connect()
        app.showInputPanel("Trackpad")
        for across in [0.1, 0.9] {
            func tap(_ button: XCUIElement) { button.coordinate(withNormalizedOffset: CGVector(dx: across, dy: 0.5)).tap() }
            for shown in [false, true] {
                settle()
                tap(app.ownButton(of: .trackpad) ?? app.buttons["panels"])
                XCTAssertTrue(app.wait(5) { app.element("deck-trackpad").exists == shown }, "\(across) across, shown: \(shown)")
            }
            settle()
            tap(app.buttons["collapse-controls"])
            app.buttons["expand-controls"].waitToExist()
            settle()
            app.buttons["expand-controls"].tap()
            app.buttons["collapse-controls"].waitToExist()
        }
        app.expectRemoteDisplay(staysAt: " 0 key presses, 0 clicks")
    }

    /// With a panel open the bottom is in the middle of an upright screen, and a side can be nearer to the finger than the screen's own bottom.
    @MainActor
    func testTheToolbarLandsNearAPlaceAndGoesBackFromAnywhereElse() throws {
        let app = connect()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.press(.trackpad)
        let pad = app.element("deck-trackpad").waitToExist(), strip = app.element("control-strip")
        settle()
        try XCTSkipUnless(pad.frame.minY > app.remoteDisplay.frame.midY, "needs the trackpad below the desktop")
        app.moveToolbar(to: .right)
        settle()
        let place = strip.frame, outline = CGPoint(x: pad.frame.midX, y: pad.frame.minY - 34)
        holdToolbar(at: CGVector(dx: outline.x + 10, dy: outline.y + 140), in: app, for: 0.2)
        settle()
        XCTAssertEqual(strip.frame, place)
        holdToolbar(at: CGVector(dx: outline.x, dy: outline.y), in: app, for: 0.2)
        strip.waitForFrame("on the outline") { $0.width > $0.height && abs($0.midY - outline.y) < 20 }
        app.expectRemoteDisplay(staysAt: " 0 key presses, 0 clicks")
    }

    /// The finger is still, on the bottom outline, as the trackpad comes up under it.
    @MainActor
    func testAPanelThatOpensDuringADragTakesTheLandingPlaceAway() throws {
        let app = connect(extra: ["-MiniBookOpensDuringDrag", "trackpad"])
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        let strip = app.element("control-strip"), display = app.remoteDisplay.frame
        try XCTSkipUnless(display.height > display.width, "needs the trackpad below the desktop")
        app.moveToolbar(to: .top)
        // The trackpad has opened by now, in the first drag.
        app.element("deck-trackpad").waitToExist()
        app.press(.trackpad)
        XCTAssertTrue(app.element("deck-trackpad").waitForNonExistence(timeout: 5))
        settle()
        let place = strip.frame
        holdToolbar(at: CGVector(dx: display.midX, dy: display.maxY - 30), in: app)
        XCTAssertTrue(app.element("deck-trackpad").exists)
        strip.waitForFrame("back at the top") { $0.width > $0.height && abs($0.midY - place.midY) < 30 }
        app.press(.trackpad)
        settle()
        XCTAssertEqual(strip.frame, place)
    }

    /// Nor is a side kept for later that iOS's keyboard leaves no room for.
    @MainActor
    func testAKeyboardThatOpensDuringADragLeavesNoSideBehind() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = connect(extra: ["-MiniBookOpensDuringDrag", "keyboard", "-session.keyboard.pad", "system", "-session.keyboard.duo", "system"])
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        let strip = app.element("control-strip"), display = app.remoteDisplay.frame
        try XCTSkipUnless(app.windowFrame.width > app.windowFrame.height && app.windowFrame.height < 420, "needs an iPhone on its side")
        holdToolbar(at: CGVector(dx: app.windowFrame.midX, dy: 30), in: app)
        let keyboard = app.keyboards.firstMatch.waitToExist()
        let keyboardTop = keyboard.frame.minY
        app.press(.keyboard)
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        settle()
        XCTAssertGreaterThan(strip.frame.width, strip.frame.height)
        let top = strip.frame
        XCTAssertLessThan(top.midY, display.midY)
        // Inside the left slot, below even the bottom destination once the keyboard comes up.
        let point = CGVector(dx: top.minX + 22, dy: display.maxY - 104)
        XCTAssertGreaterThan(point.dy - top.maxY, 76)
        XCTAssertGreaterThan(point.dy - (keyboardTop - 8), 76)
        holdToolbar(at: point, in: app)
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        XCTAssertTrue(app.buttons["collapse-controls"].waitForValue(containing: "Left outline cleared during hold"))
        app.press(.keyboard)
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        settle()
        XCTAssertGreaterThan(strip.frame.width, strip.frame.height, "\(strip.frame)")
        XCTAssertEqual(strip.frame, top)
    }

    /// Until what opens during the drag is there.
    @MainActor
    private func holdToolbar(at point: CGVector, in app: XCUIApplication, for duration: TimeInterval = 7) {
        app.buttons["collapse-controls"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: XCUIApplication.toolbarHold, thenDragTo: app.coordinate(withNormalizedOffset: .zero).withOffset(point),
                   withVelocity: .default, thenHoldForDuration: duration)
    }

    /// A control that moves the toolbar takes the next touch where it was, for 400 milliseconds.
    private func settle() { Thread.sleep(forTimeInterval: 0.8) }

    @MainActor
    func testTheKeysOpenBesideTheToolbarAtEveryEdge() {
        let app = connect(extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"])
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        func check(_ edge: XCUIApplication.ScreenEdge, line: UInt = #line) {
            app.moveToolbar(to: edge, line: line)
            settle()
            let button = app.element("toolbar-key-strip").exists ? app.toolbarKey("pinned-keys", line: line) : app.buttons["pinned-keys"]
            closeKeys(app, opening: button, edge: edge, line: line)
        }
        check(.bottom)
        check(.left)
        check(.right)
        app.expectRemoteDisplay(staysAt: " 0 key presses, 0 clicks")
    }

    @MainActor
    func testVoiceOverHasANameForEveryControl() throws {
        let app = connect()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        let strip = app.element("control-strip")
        let controls = controls(of: strip)
        XCTAssertGreaterThan(controls.count, 5)
        XCTAssertTrue(controls.allSatisfy { !$0.label.isEmpty }, strip.debugDescription)
        XCTAssertEqual(app.buttons["collapse-controls"].label, "Toolbar")
        let frame = strip.frame
        try app.performAccessibilityAudit(for: [.sufficientElementDescription, .trait]) { issue in
            // Only the toolbar is this test's.
            guard let element = issue.element else { return true }
            return !frame.contains(element.frame)
        }
    }

    @MainActor
    func testTheLaptopRowStaysInPlaceAndMoreHasTheLowerPane() {
        let app = connect(scenario: "controls", extra: ["-MiniBookFoldOverride", "docked"])
        let row = app.element("laptop-controls").waitToExist().frameAtRest()
        for id in ["more-menu", "show-apps", "show-mac-keyboard", "expand-trackpad"] {
            XCTAssertTrue(row.insetBy(dx: -1, dy: -1).contains(app.element(id).frame), id)
        }
        // The lower pane always shows a panel.
        app.buttons["show-mac-keyboard"].tap()
        settle()
        app.element("mac-keyboard").waitToExist()
        app.press(.desktop)
        app.element("mac-apps").waitToExist()
        XCTAssertEqual(app.element("laptop-controls").frame, row)
        app.buttons["more-menu"].tap()
        let more = app.element("more-panel").waitToExist()
        XCTAssertGreaterThanOrEqual(more.frame.minY, row.maxY - 1, "the row stays in sight")
        XCTAssertEqual(app.element("laptop-controls").frame, row)
        // The title is hidden, so More has what it would.
        app.buttons["open-files"].waitToExist()
        XCTAssertTrue(app.buttons["connection-menu"].isHittable && app.buttons["disconnect"].isHittable)
        app.closeMore()
        app.element("mac-apps").waitToExist()
    }

    /// Every size that the toolbar's screen goes through as an iPhone turns: what is open stays, and the toolbar is in the
    /// room it is given.
    @MainActor
    func testTurningKeepsThePanelAndTheToolbarOnScreen() {
        let app = connect()
        defer { XCUIDevice.shared.orientation = .portrait }
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.showInputPanel("Trackpad")
        let command = app.toolbarKey("toolbar-command")
        command.tap()
        app.closeKeys()
        let strip = app.element("control-strip"), pad = app.element("deck-trackpad")
        for orientation in [UIDeviceOrientation.landscapeLeft, .portrait, .landscapeRight, .portrait] {
            XCUIDevice.shared.orientation = orientation
            app.remoteDisplay.waitForFrame("turned") { ($0.width > $0.height) == orientation.isLandscape }
            settle()
            if orientation.isLandscape {
                let picture = app.element("remote-picture").waitToExist().frame
                XCTAssertLessThanOrEqual(picture.maxX, pad.frame.minX, "the desktop is under the trackpad")
            }
            XCTAssertTrue(pad.exists && app.isOpen(.trackpad))
            XCTAssertTrue(app.windowFrame.contains(strip.frame), "\(strip.frame)")
            XCTAssertFalse(strip.frame.intersects(pad.frame), "\(strip.frame) over \(pad.frame)")
            XCTAssertTrue(app.buttons["more-menu"].isHittable && app.buttons["collapse-controls"].isHittable)
        }
        // Checked at the end, so that a failure leaves out nothing below.
        let turnedCommand = app.toolbarKey("toolbar-command").value as? String
        app.closeKeys()
        // More stays open too, with its way out in reach.
        app.openMoreRows()
        for orientation in [UIDeviceOrientation.landscapeLeft, .portrait] {
            XCUIDevice.shared.orientation = orientation
            app.remoteDisplay.waitForFrame("turned under More") { ($0.width > $0.height) == orientation.isLandscape }
            let screen = app.windowFrame, more = app.element("more-panel")
            more.waitForFrame("on the screen") { !$0.isEmpty && screen.contains($0) }
            app.buttons["disconnect"].waitForFrame("in More") { !$0.isEmpty && more.frame.contains($0) }
        }
        app.closeMore()
        XCTAssertTrue(app.isOpen(.trackpad))
        // The trackpad takes a tap on its side too. It uses up the modifier.
        XCTAssertTrue(app.turnToLandscape())
        settle()
        pad.tap()
        app.expectRemoteDisplay(staysAt: ", 1 clicks, 0 secondary clicks")
        XCTAssertEqual(turnedCommand, "On for the next key", "Command after turning")
    }

    /// Dragged to the top, whole or as its handle alone, the toolbar leaves a notice clear.
    @MainActor
    func testANoticeIsClearOfAToolbarAtTheTop() {
        let app = connect(scenario: "fallback")
        let notice = app.element("session-banner").waitToExist(), strip = app.element("control-strip")
        app.moveToolbar(to: .top)
        notice.waitForFrame("under the toolbar") { $0.minY >= strip.frame.maxY }
        app.buttons["collapse-controls"].tap()
        let handle = app.buttons["expand-controls"].waitToExist()
        notice.waitForFrame("under the handle") { $0.minY >= handle.frame.maxY }
        app.expectRemoteDisplay(staysAt: " 0 key presses, 0 clicks")
    }

    /// SwiftUI gives a button the touches just outside it: Escape beside Command took those on Command's last quarter,
    /// and under a wide fingertip those in its middle.
    @MainActor
    func testAModifierKeepsATapNearTheKeyBesideIt() {
        let app = connect()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.showInputPanel("Trackpad")
        // Both in sight, where the keys scroll.
        _ = app.toolbarKey("pinned-key.41")
        let command = app.toolbarKey("toolbar-command")
        for state in ["On for the next key", "Locked", "Off"] {
            command.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)).tap()
            XCTAssertTrue(app.wait(5) { command.value as? String == state }, "\(command.value ?? "") in place of \(state)")
        }
        // One press of Command, and no Escape.
        app.expectRemoteDisplay(staysAt: " 1 key presses")
    }

    /// The tip stays beside the panels' one button as the device turns. Over it, it would take the button's taps.
    @MainActor
    func testThePanelsButtonAndItsTipAfterATurn() throws {
        let app = connect()
        defer { XCUIDevice.shared.orientation = .portrait }
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        let button = app.buttons["panels"], strip = app.element("control-strip"), tip = app.element("TipView")
        try XCTSkipUnless(button.exists, "This toolbar has a button for each panel")
        func tap(_ place: String) {
            for count in 1...4 {
                let wasOpen = button.isSelected
                button.tap()
                XCTAssertTrue(app.wait(5) { button.isSelected != wasOpen }, "\(place), tap \(count) did nothing")
                settle()
                XCTAssertTrue(tip.exists, "\(place), tap \(count): no tip")
                XCTAssertFalse(tip.frame.intersects(strip.frame), "\(place), tap \(count): \(tip.frame) over \(strip.frame)")
            }
        }
        tap("before a turn")
        for orientation in [UIDeviceOrientation.landscapeLeft, .portrait] {
            XCUIDevice.shared.orientation = orientation
            app.remoteDisplay.waitForFrame("turned") { ($0.width > $0.height) == orientation.isLandscape }
            settle()
            tap(orientation.isLandscape ? "on its side" : "upright again")
        }
    }

    @MainActor
    func testTheZoomTipIsBesideTheToolbarAndCloses() {
        let app = connect(extra: ["-session.upright.controlsEdge", "left"])
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        let strip = app.element("control-strip"), tip = app.element("TipView")
        strip.waitForFrame("on the left") { $0.height > $0.width }
        app.closeHandleTip()
        app.element("zoom").waitToExist().tap()
        tip.waitToExist()
        XCTAssertTrue(app.windowFrame.contains(tip.frame), "\(tip.frame) in \(app.windowFrame)")
        XCTAssertFalse(tip.frame.intersects(strip.frame), "\(tip.frame) over \(strip.frame)")
        tip.buttons["Close"].tap()
        XCTAssertTrue(tip.waitForNonExistence(timeout: 5))
        app.expectRemoteDisplay(staysAt: " 0 clicks")
    }
}

private extension XCUIElementSnapshot {
    func descendant(_ identifier: String) -> (any XCUIElementSnapshot)? {
        self.identifier == identifier ? self : children.lazy.compactMap { $0.descendant(identifier) }.first
    }
}
