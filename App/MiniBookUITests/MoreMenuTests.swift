// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// More's rows: what is under them, what is dimmed, and that nothing done there reaches the computer but what is chosen.
final class MoreMenuTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    // A failed check leaves the test without its `defer`.
    override func tearDown() { XCUIDevice.shared.orientation = .portrait }

    @MainActor
    private func connect(scenario: String? = nil, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication.minibook(scenario: scenario, autoConnect: true, extra: extra)
        app.remoteDisplay.waitToExist(30)
        app.showControls()
        return app
    }

    /// The Mac's apps are shown, and hidden again, from More.
    @MainActor
    func testShowAppsShowsAndHidesTheMacsApps() {
        let app = connect(scenario: "mac-apps")
        app.element("desktop-zone").waitToExist().tap()
        app.buttons["apps-show"].waitToExist()
        app.openMoreRows()
        let item = app.switches["show-windows"]
        XCTAssertTrue(app.moreRow(item).label.contains("Uses SSH"), item.label)
        XCTAssertEqual(item.value as? String, "0")
        app.tapMoreRow(item, control: item.switches.firstMatch)
        let tapped = Date()
        // The switch is on from the tap until the sign-in ends, so its value says how far a failed run got.
        func note(_ moment: String) {
            let seconds = Date().timeIntervalSince(tapped)
            let value = (try? item.snapshot()).map { "\($0.value ?? "none")" } ?? "not on screen"
            XCTContext.runActivity(named: "Show Apps \(moment), \(seconds) s after the tap returned: switch \(value)") { _ in }
        }
        note("tapped")
        // The question about the server closes More, which it could not open over.
        let trust = app.buttons["Trust"].firstMatch
        let isAsked = trust.waitForExistence(timeout: 15)
        if !isAsked { note("without Trust") }
        XCTAssertTrue(isAsked, "\(trust) did not appear")
        trust.tap()
        let mail = app.buttons["app-com.apple.mail"].waitToExist()
        app.openMoreRows()
        XCTAssertEqual(app.moreRow(item).value as? String, "1")
        keep("show-apps")
        app.tapMoreRow(item, control: item.switches.firstMatch)
        app.buttons["close-more"].tap()
        XCTAssertTrue(mail.waitForNonExistence(timeout: 10))
        app.buttons["apps-show"].waitToExist()
    }

    /// A finger that drags the rows, or Disconnect, chooses nothing. Slowly: a fast drag never did.
    @MainActor
    func testADragThatStartsOnARowChoosesNothing() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad, "an iPad's popover has no such drags")
        let app = connect()
        let rows = ["more-paste", "paste-password-menu", "enter-full-screen", "more-remote.lockScreen", "disconnect"]
        XCTAssertEqual(dragRows(app, rows, by: -208, .slowDrag) + dragRows(app, ["more-paste"], by: 208, .slowDrag), [])
    }

    /// A tap chooses at both of More's sizes, also straight after a drag of the same row.
    @MainActor
    func testATapStraightAfterADragChooses() {
        UIPasteboard.general.string = "Copied on this device"
        let app = connect()
        // The iPad's toolbar has Paste.
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        let row = app.buttons[isPad ? "paste-password-menu" : "more-paste"]
        for count in 1...2 {
            app.openMoreRows()
            app.moreRow(row)
            if count == 2 { drag(row, by: -120, .slowDrag) }
            row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            if isPad {
                app.buttons["paste-login-password"].waitToExist()
            } else {
                app.allowPasteIfAsked()
                XCTAssertTrue(app.waitForRemoteDisplay(containing: " \(count) clipboard sends"))
            }
        }
    }

    /// A finger that drags a switch leaves it as it is, and a tap still turns it.
    @MainActor
    func testADragThatStartsOnASwitchDoesNotTurnIt() {
        let app = connect(scenario: "mac-apps")
        app.element("desktop-zone").waitToExist().tap()
        app.buttons["apps-show"].waitToExist()
        app.openMoreRows()
        let item = app.switches["show-windows"]
        for _ in 1...3 {
            app.moreRow(item)
            drag(item.switches.firstMatch, by: -120, .slowDrag)
            XCTAssertFalse(app.buttons["Trust"].firstMatch.waitForExistence(timeout: 2))
            XCTAssertEqual(item.value as? String, "0")
        }
        app.tapMoreRow(item, control: item.switches.firstMatch)
        app.buttons["Trust"].firstMatch.waitToExist()
        app.buttons["Cancel"].firstMatch.tap()
    }

    @MainActor
    private func drag(_ element: XCUIElement, by travel: CGFloat, _ velocity: XCUIGestureVelocity) {
        let start = element.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: travel)), withVelocity: velocity, thenHoldForDuration: 0)
    }

    /// Drags from each row in turn, from More's smaller size. Those that chose something.
    @MainActor
    private func dragRows(_ app: XCUIApplication, _ rows: [String], by travel: CGFloat, _ velocity: XCUIGestureVelocity) -> [String] {
        UIPasteboard.general.string = "Copied on this device"
        var chosen: [String] = []
        for (index, id) in rows.enumerated() {
            app.openMoreRows()
            let row = app.buttons[id].waitToExist()
            if id != "disconnect" { app.moreRow(row) }
            let (place, top) = (row.frame.minY, app.buttons["close-more"].frame.minY)
            drag(row, by: travel, velocity)
            // Pulled down, More can close. Pushed up, it stays, on its first page.
            let isOpen = app.buttons["disconnect"].waitForExistence(timeout: 2)
            if !isOpen, travel > 0 { app.allowPasteIfAsked() }
            let value = app.element("remote-display").exists ? app.remoteDisplay.value as? String ?? "" : "disconnected"
            let isUntouched = isOpen || travel > 0 && !app.element("more-sheet").exists && value.contains(" 0 key presses") && value.contains(" 0 clipboard sends")
            XCTContext.runActivity(named: "Drag \(index + 1) by \(travel) from \(id): \(isUntouched ? "nothing chosen" : "CHOSEN"), More \(isOpen ? "open" : "closed"), \(value)") { activity in
                if !isUntouched { activity.add(XCTAttachment(screenshot: XCUIScreen.main.screenshot())) }
            }
            if isUntouched {
                if isOpen, id == "more-paste" {
                    XCTAssertTrue(abs(row.frame.minY - place) > 40 || abs(app.buttons["close-more"].frame.minY - top) > 40, "nothing moved with the finger")
                }
                if isOpen { app.buttons["close-more"].tap() }
                XCTAssertTrue(app.element("more-sheet").waitForNonExistence(timeout: 5))
            } else {
                chosen.append(id)
                app.allowPasteIfAsked()
                app.launch()
                app.remoteDisplay.waitToExist(30)
                app.showControls()
            }
        }
        // Time for iOS to ask about the paste, and for what was sent to arrive.
        app.allowPasteIfAsked()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 0 key presses") && app.waitForRemoteDisplay(containing: " 0 clipboard sends"))
        return chosen
    }

    @MainActor
    func testCurtainModeSaysWhyItCannotBeUsed() {
        let app = connect(scenario: "hp")
        app.openMoreRows()
        let curtain = app.descendants(matching: .any)["curtain-mode"].firstMatch
        XCTAssertTrue(app.moreRow(curtain).label.contains("Only available in Standard mode."), curtain.label)
    }

    /// Nothing can be sent to a computer that is only watched. Its files can be had: from the title, or from More where
    /// the title is hidden or has no Files.
    @MainActor
    func testKeyboardShortcutsIsDimmedInAViewOnlySession() {
        for isTitleHidden in [false, true] {
            let app = XCUIApplication.minibook(extra: ["-session.fullScreen", isTitleHidden ? "YES" : "NO"])
            app.makeViewOnly("Studio Mac")
            app.buttons["computer-Studio Mac"].tap()
            app.remoteDisplay.waitToExist(30)
            app.showControls()
            XCTAssertFalse(app.element("toolbar-command").exists)
            let titleFiles = app.buttons["title-files"], isInTitle = titleFiles.exists
            if isTitleHidden { XCTAssertFalse(isInTitle) }
            if isInTitle { XCTAssertTrue(titleFiles.isEnabled) }
            app.openMoreRows()
            let files = app.element("more-sheet").buttons["open-files"]
            XCTAssertEqual(files.exists, !isInTitle, "Files is in one place")
            if !isInTitle { XCTAssertTrue(files.isEnabled) }
            XCTAssertFalse(app.buttons["compose-text"].exists || app.buttons["edit-toolbar"].exists || app.buttons["paste-password-menu"].exists)
            keep("view-only-files-in-\(isInTitle ? "title" : "more")")
            XCTAssertFalse(app.moreRow(app.buttons["keyboard-shortcuts"]).isEnabled)
            app.buttons["close-more"].tap()
            XCTAssertTrue(app.waitForRemoteDisplay(containing: " 0 key presses, 0 clicks"), "\(app.remoteDisplay.value ?? "")")
            app.terminate()
        }
    }

    /// A Mac's shortcuts do something else on Omarchy, which has its own.
    @MainActor
    func testKeyboardShortcutsAreTheDesktopsOwn() {
        for (scenario, own, others) in [(nil, ".+  .*⌘.+", ".+  .*Super-.+"), ("omarchy", ".+  .*Super-.+", ".+  .*(⌘|Control-|Option-|Print Screen).*")] {
            let app = connect(scenario: scenario)
            app.element("desktop-zone").waitToExist()
            app.openMoreRows()
            app.tapMoreRow(app.buttons["keyboard-shortcuts"])
            func shortcuts(_ keys: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label MATCHES %@", keys)).firstMatch }
            let isThere = shortcuts(own).waitForExistence(timeout: 10)
            keep("shortcuts-\(scenario ?? "mac")")
            XCTAssertTrue(isThere)
            XCTAssertFalse(shortcuts(others).exists)
            app.terminate()
        }
    }

    /// Opened, turned to its other pages, driven from a keyboard and closed, More sends nothing. A choice then sends
    /// just itself, once More has gone.
    @MainActor
    func testKeysPressedInMoreStayThere() throws {
        let app = connect()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "has keyboard focus"))
        try app.requireHardwareKeys()
        app.openMoreRows()
        for key in ["a", "1", " ", "\r"] { app.typeKey(key, modifierFlags: []) }
        for key in [XCUIKeyboardKey.downArrow, .upArrow, .tab, .delete] { app.typeKey(key, modifierFlags: []) }
        app.typeKey("c", modifierFlags: .command)
        app.buttons["zoom-presets"].firstMatch.waitToExist().tap()
        app.buttons["actual-size"].waitToExist().tap()
        app.typeKey("b", modifierFlags: [])
        app.buttons["BackButton"].firstMatch.tap()
        app.buttons["close-more"].waitToExist().tap()
        XCTAssertTrue(app.buttons["disconnect"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 0 key presses, 0 clicks"), "\(app.remoteDisplay.value ?? "")")
        // The desktop has the keyboard back.
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "has keyboard focus"))
        app.typeFirstHardwareKey()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 1 key presses"), "\(app.remoteDisplay.value ?? "")")
    }

    /// The way out stays in place while the rest scrolls, and where More was is kept across its second screens.
    @MainActor
    func testDisconnectStaysInPlaceAndMoreKeepsItsPlace() {
        let app = connect()
        app.openMoreRows()
        let exit = app.buttons["disconnect"]
        // The first drag opens a phone's sheet to its full height.
        let shortcuts = app.moreRow(app.buttons["keyboard-shortcuts"])
        let (frame, scrolled) = (exit.frame, shortcuts.frame)
        XCTAssertTrue(exit.isHittable)
        app.scrollMoreRows(back: true)
        XCTAssertGreaterThan(shortcuts.frame.minY, scrolled.minY + 20, "the rows did not scroll")
        XCTAssertEqual(exit.frame.minY, frame.minY, accuracy: 1)
        let place = app.moreRow(shortcuts).frame.minY
        app.tapMoreRow(shortcuts)
        app.navigationBars["All Keyboard Shortcuts"].waitToExist()
        app.buttons["BackButton"].firstMatch.waitToExist().tap()
        shortcuts.waitToExist()
        shortcuts.waitForFrame("where it was") { abs($0.minY - place) < 2 }
        exit.tap()
        XCTAssertTrue(app.remoteDisplay.waitForNonExistence(timeout: 10))
    }

    /// The rows that there can be above the iOS keyboard.
    private enum KeysRow {
        /// A phone's, with keys only: More has the pins that are not among them, and the other pages of keys.
        case narrow
        /// A phone's over the keys that its keyboard and trackpad share, with the toolbar's own controls.
        case shared
        /// Separate panel buttons, but only room for a page of keys at a time.
        case paged
        /// The keys include a button for F1–F12.
        case full
    }

    private static let defaults = [
        "mac": ["key.41", "key.43", "key.40", "system.spotlight", "system.missionControl", "screenshots.selection"],
        "omarchy": ["key.41", "key.40", "omarchy.apps", "omarchy.terminal", "omarchy.fullScreen", "omarchy.close"],
    ]

    @MainActor
    private func connect(on desktop: String, pinning pins: [String]) -> XCUIApplication {
        connect(scenario: desktop == "mac" ? nil : desktop, extra: ["-toolbar.pinned.\(desktop)", "(" + pins.map { "\"\($0)\"" }.joined(separator: ", ") + ")"])
    }

    /// The row on screen, which has to be the one for this device and how it is held.
    @MainActor
    private func keysRow(_ app: XCUIApplication, widePins: Int? = nil, file: StaticString = #filePath, line: UInt = #line) -> KeysRow {
        let row = app.element("keyboard-accessory").waitToExist(file: file, line: line)
        let hasControls = row.descendants(matching: .any)["toolbar-command"].exists
        let kind: KeysRow
        if let widePins {
            let keys = row.descendants(matching: .any)["keyboard-key-scroll"]
            keys.waitForFrame("a visible key strip", file: file, line: line) { !$0.isEmpty }
            let scroll = keys.frame
            let keyboard = row.buttons["show-system-keyboard"].waitToExist(file: file, line: line).frame
            let trackpad = row.buttons["show-trackpad"].waitToExist(file: file, line: line).frame
            XCTAssertNotEqual(keyboard.midX, trackpad.midX, file: file, line: line)
            let more = row.buttons["more-menu"].waitToExist(file: file, line: line).frame
            let shortcuts = row.buttons["pinned-keys"]
            let next = shortcuts.exists ? shortcuts.frame : keyboard
            // Bound the scroll frame by the two 44 pt slots and the 6 pt padding on each side.
            // On a mini, removing Shortcuts can give this same keyboard a full row.
            let usable = min(scroll.width, abs(next.midX - more.midX) - 44 - 2 * 6)
            XCTContext.runActivity(named: "Keys: pins \(widePins), scroll \(scroll), usable \(usable), More \(more), next \(next)") { _ in }
            XCTAssertGreaterThan(usable, 0, file: file, line: line)
            kind = usable >= 492 ? .full : .paged
            if UIDevice.current.userInterfaceIdiom == .pad, app.windowFrame.width > 900 {
                XCTAssertEqual(kind, .full, file: file, line: line)
            }
        } else {
            kind = app.element("shared-keys").exists ? .shared : .narrow
        }
        let turnsToFunctionKeys = row.descendants(matching: .any)["accessory-page-functionKeys"].exists
        XCTAssertEqual(turnsToFunctionKeys, kind == .full, "\(kind)", file: file, line: line)
        let foldedModifiers = kind == .shared && row.frame.width < 332 && row.buttons["pinned-keys"].exists
        XCTAssertEqual(hasControls, kind == .shared && !foldedModifiers, "\(kind)", file: file, line: line)
        XCTContext.runActivity(named: "Keys row: \(kind)") { _ in }
        return kind
    }

    /// Over `panel` with the page of Escape and Tab, More has `pins` in its Shortcuts and nothing that the row has.
    @MainActor
    private func checkMore(over panel: String, on row: KeysRow, hasOnly pins: [String], of all: [String], in app: XCUIApplication,
                           file: StaticString = #filePath, line: UInt = #line) {
        keep("\(panel)-row")
        app.openMoreRows()
        let more = app.element("more-sheet")
        app.moreRow(app.buttons["keyboard-shortcuts"], file: file, line: line)
        keep("\(panel)-more")
        XCTAssertEqual(more.buttons["pinned-keys"].exists, !pins.isEmpty, panel, file: file, line: line)
        XCTAssertEqual(more.buttons["Function Keys"].exists, row == .narrow || row == .paged, panel, file: file, line: line)
        XCTAssertEqual(more.buttons["More Keys"].exists, row != .shared, panel, file: file, line: line)
        if row != .narrow { for id in all { XCTAssertFalse(more.buttons["more-\(id)"].exists, "\(panel) \(id)", file: file, line: line) } }
        if !pins.isEmpty {
            app.tapMoreRow(more.buttons["pinned-keys"], file: file, line: line)
            app.navigationBars["Shortcuts"].waitToExist(file: file, line: line)
            for id in pins { more.buttons["pinned-\(id)"].waitToExist(file: file, line: line) }
            for id in all where !pins.contains(id) { XCTAssertFalse(more.buttons["pinned-\(id)"].exists, "\(panel) \(id)", file: file, line: line) }
            keep("\(panel)-more-shortcuts")
            app.navigationBars["Shortcuts"].buttons.firstMatch.tap()
        }
        app.buttons["close-more"].waitToExist(file: file, line: line).tap()
        XCTAssertTrue(app.buttons["disconnect"].waitForNonExistence(timeout: 5), file: file, line: line)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 0 key presses, 0 clicks"), "\(app.remoteDisplay.value ?? "")", file: file, line: line)
    }

    /// All of the pins on the row, some, or none.
    @MainActor
    private func checkMoreOverAPhonesKeyboard(on desktop: String) throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad, "An iPad's row is wide")
        XCUIDevice.shared.orientation = .portrait
        for pins in [["key.41", "key.43"], Self.defaults[desktop]!, []] {
            let app = connect(on: desktop, pinning: pins)
            app.showInputPanel("System Keyboard")
            let kind = keysRow(app), row = app.element("keyboard-accessory")
            let lacking = pins.filter { !["key.41", "key.43"].contains($0) }
            XCTAssertEqual(row.buttons["pinned-keys"].exists, kind == .shared && !lacking.isEmpty)
            func modifierFrames() -> [CGRect] {
                guard kind == .shared, row.frame.width >= 332 else { return [] }
                return ["control", "option", "command"].map { row.buttons["toolbar-\($0)"].waitToExist().frame }
            }
            let before = modifierFrames()
            let name = "\(desktop)-\(pins.count)-\(kind)"
            checkMore(over: "\(name)-keyboard", on: kind, hasOnly: kind == .shared ? [] : lacking, of: pins, in: app)
            row.waitToExist().buttons["show-trackpad"].tap()
            XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
            let after = modifierFrames()
            XCTAssertEqual(before.count, after.count, name)
            for (first, second) in zip(before, after) {
                XCTAssertEqual(first.midX, second.midX, accuracy: 1, name)
                XCTAssertEqual(first.width, second.width, accuracy: 1, name)
            }
            checkMore(over: "\(name)-trackpad", on: kind, hasOnly: kind == .shared ? [] : lacking, of: pins, in: app)
            app.terminate()
        }
    }

    @MainActor
    func testOnAMacMoreOverTheKeyboardHasOnlyThePinsThatItsRowLacks() throws { try checkMoreOverAPhonesKeyboard(on: "mac") }

    @MainActor
    func testOnOmarchyMoreOverTheKeyboardHasOnlyThePinsThatItsRowLacks() throws { try checkMoreOverAPhonesKeyboard(on: "omarchy") }

    /// A phone on its side has a wide row, as an iPad does: its Shortcuts has the pins that are not among its keys, and
    /// More has neither.
    @MainActor
    private func checkAWideRow(on desktop: String) {
        defer { XCUIDevice.shared.orientation = .portrait }
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        let all = Self.defaults[desktop]!, onKeys = ["key.41", "key.43"], modifiers = ["modifier.control", "modifier.option", "modifier.command"]
        for pins in [all, onKeys] {
            let app = connect(on: desktop, pinning: pins)
            if !isPad {
                XCUIDevice.shared.orientation = .landscapeLeft
                app.remoteDisplay.waitForFrame("on its side") { $0.width > $0.height }
            }
            app.showInputPanel("System Keyboard")
            let kind = keysRow(app, widePins: pins.count), row = app.element("keyboard-accessory"), shortcuts = row.buttons["pinned-keys"]
            let lacking = pins.filter { !onKeys.contains($0) }
            func checkGrid(has shown: [String], not others: [String]) {
                shortcuts.waitToExist().tap()
                app.buttons["edit-from-shortcuts"].waitToExist()
                keep("\(desktop)-\(pins.count)-\(kind)-grid-\(shown.count)")
                for id in shown { XCTAssertTrue(app.buttons["pinned-\(id)"].exists, id) }
                for id in others { XCTAssertFalse(app.buttons["pinned-\(id)"].exists, id) }
            }
            XCTAssertEqual(shortcuts.exists, !lacking.isEmpty)
            if kind == .paged {
                let scroll = app.element("keyboard-key-scroll").frame.insetBy(dx: -1, dy: -1)
                for id in ["modifier-control", "modifier-option", "modifier-command", "modifier-shift", "accessory-paste", "key-Right Arrow"] {
                    XCTAssertTrue(scroll.contains(app.element(id).waitToExist().frame), id)
                }
            }
            checkMore(over: "\(desktop)-\(pins.count)-\(kind)", on: kind, hasOnly: [], of: pins, in: app)
            // Only after verifying that opening and closing More sent nothing.
            if kind == .paged {
                let control = app.element("modifier-control")
                for value in ["On for the next key", "Locked", "Off"] {
                    control.tap()
                    XCTAssertTrue(control.waitForValue(containing: value))
                }
            }
            if !lacking.isEmpty {
                row.waitToExist()
                checkGrid(has: lacking, not: onKeys + modifiers)
                app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.2)).tap()
                XCTAssertTrue(app.buttons["edit-from-shortcuts"].waitForNonExistence(timeout: 5))
            }
            if kind == .full { app.revealAccessoryKey("accessory-page-functionKeys") }
            app.showAccessoryPage("Function Keys")
            row.descendants(matching: .any)["accessory-page-keys"].firstMatch.waitToExist()
            checkGrid(has: pins + modifiers, not: [])
            app.terminate()
        }
    }

    @MainActor
    func testOnAMacAWideRowHasEachPinOnce() { checkAWideRow(on: "mac") }

    @MainActor
    func testOnOmarchyAWideRowHasEachPinOnce() { checkAWideRow(on: "omarchy") }

    /// Turned while it is open, More goes by the row as it is then.
    @MainActor
    func testTurningThePhoneUnderMoreKeepsEveryPinInReachOnce() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad, "An iPad's row is wide either way")
        // A test that failed on its side leaves the device so.
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = connect(on: "mac", pinning: Self.defaults["mac"]!)
        app.showInputPanel("System Keyboard")
        let isNarrow = keysRow(app) == .narrow
        app.openMoreRows()
        let more = app.element("more-sheet"), shortcuts = more.buttons["pinned-keys"]
        func turn(_ orientation: UIDeviceOrientation) {
            XCUIDevice.shared.orientation = orientation
            app.windows.firstMatch.waitForFrame("\(orientation.rawValue)") { ($0.width > $0.height) == orientation.isLandscape }
        }
        /// Rows out of sight are not there for a test.
        func hasShortcuts() -> Bool {
            app.moreRow(app.buttons["keyboard-shortcuts"])
            keep("turned-\(XCUIDevice.shared.orientation.rawValue)")
            return shortcuts.exists
        }
        XCTAssertEqual(hasShortcuts(), isNarrow)
        turn(.landscapeLeft)
        XCTAssertFalse(hasShortcuts(), "the wide row has them")
        turn(.portrait)
        XCTAssertEqual(hasShortcuts(), isNarrow)
        if isNarrow {
            // Also from its own page of them, which has nothing left to show.
            app.tapMoreRow(shortcuts)
            app.navigationBars["Shortcuts"].waitToExist()
            turn(.landscapeLeft)
            XCTAssertTrue(app.navigationBars["Shortcuts"].waitForNonExistence(timeout: 5))
            turn(.portrait)
            app.tapMoreRow(shortcuts)
            for id in ["key.40", "system.spotlight", "system.missionControl", "screenshots.selection"] { more.buttons["pinned-\(id)"].waitToExist() }
            app.navigationBars["Shortcuts"].buttons.firstMatch.tap()
        }
        app.buttons["close-more"].waitToExist().tap()
        XCTAssertTrue(app.buttons["disconnect"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 0 key presses, 0 clicks"), "\(app.remoteDisplay.value ?? "")")
    }

    /// Without the title, More says how far a copy is, and for a moment how it ended.
    @MainActor
    func testMoreSaysHowTheTransfersGo() {
        // The simulated Mac picks two files up by itself a moment after connecting.
        let app = connect(scenario: "remote-drag", extra: ["-session.fullScreen", "YES"])
        let well = app.element("remote-drag-well").waitToExist()
        app.element("remote-picture").waitToExist().coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.6))
            .press(forDuration: 0.8, thenDragTo: well.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)), withVelocity: .slow, thenHoldForDuration: 1.5)
        let more = app.buttons["more-menu"].waitToExist()
        XCTAssertTrue(more.waitForValue(containing: "% done"), "\(more.value ?? "")")
        keep("more-transferring")
        XCTAssertTrue(more.waitForValue(containing: "transfers finished", timeout: 30), "\(more.value ?? "")")
        keep("more-finished")
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in !(more.value as? String ?? "").contains("transfer") }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: 15), .completed, "\(more.value ?? "")")
    }

    @MainActor
    func testVoiceOverHasANameForEverythingInMore() throws {
        let app = connect()
        app.openMoreRows()
        keep("more")
        try app.performAccessibilityAudit(for: [.sufficientElementDescription, .trait, .hitRegion])
    }

    @MainActor
    private func keep(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

private extension XCUIGestureVelocity {
    /// As a person does who reads along: the swipes' own slow speed is much faster.
    static let slowDrag = XCUIGestureVelocity(150)
}
