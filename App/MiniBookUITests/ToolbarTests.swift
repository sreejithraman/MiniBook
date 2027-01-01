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
        button.tap()
        app.buttons["F1–F12"].waitToExist().tap()
        app.buttons["pinned-key.58"].waitToExist()
        app.expectRemoteDisplay(staysAt: " 0 key presses")
        app.buttons["More Keys"].tap()
        app.buttons["pinned-key.80"].waitToExist()
        // A tap on the desktop only closes it.
        closeKeys(app)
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

    /// A control that moves the toolbar takes the next touch where it was, for 400 milliseconds.
    private func settle() { Thread.sleep(forTimeInterval: 0.8) }

    @MainActor
    func testTheKeysOpenBesideTheToolbarAtEveryEdge() {
        let app = connect(extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"])
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        let strip = app.element("control-strip"), screen = app.remoteDisplay.frame
        for edge in [XCUIApplication.ScreenEdge.bottom, .left, .right] {
            app.moveToolbar(to: edge)
            settle()
            (app.element("toolbar-key-strip").exists ? app.toolbarKey("pinned-keys") : app.buttons["pinned-keys"]).tap()
            let grid = app.buttons["edit-from-shortcuts"].waitToExist().frame.union(app.element("shortcut-pages").waitToExist().frame)
            settle()
            XCTAssertTrue(screen.contains(grid), "\(edge): \(grid) outside \(screen)")
            XCTAssertFalse(grid.intersects(strip.frame), "\(edge): \(grid) over \(strip.frame)")
            closeKeys(app)
        }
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
