// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// More's rows: what is under them, what is dimmed, and that nothing done there reaches the computer but what is chosen.
final class MoreMenuTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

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
        // The question about the server closes More, which it could not open over.
        app.buttons["Trust"].firstMatch.waitToExist().tap()
        let mail = app.buttons["app-com.apple.mail"].waitToExist()
        app.openMoreRows()
        XCTAssertEqual(app.moreRow(item).value as? String, "1")
        keep("show-apps")
        app.tapMoreRow(item, control: item.switches.firstMatch)
        app.buttons["close-more"].tap()
        XCTAssertTrue(mail.waitForNonExistence(timeout: 10))
        app.buttons["apps-show"].waitToExist()
    }

    @MainActor
    func testCurtainModeSaysWhyItCannotBeUsed() {
        let app = connect(scenario: "hp")
        app.openMoreRows()
        let curtain = app.descendants(matching: .any)["curtain-mode"].firstMatch
        XCTAssertTrue(app.moreRow(curtain).label.contains("Only available in Standard mode."), curtain.label)
    }

    /// Nothing can be sent to a computer that is only watched.
    @MainActor
    func testKeyboardShortcutsIsDimmedInAViewOnlySession() {
        let app = XCUIApplication.minibook()
        app.makeViewOnly("Studio Mac")
        app.buttons["computer-Studio Mac"].tap()
        app.remoteDisplay.waitToExist(30)
        app.showControls()
        XCTAssertFalse(app.element("toolbar-command").exists)
        app.openMoreRows()
        XCTAssertTrue(app.buttons["open-files"].isEnabled)
        XCTAssertFalse(app.buttons["compose-text"].exists || app.buttons["edit-toolbar"].exists || app.buttons["paste-password-menu"].exists)
        keep("view-only")
        XCTAssertFalse(app.moreRow(app.buttons["keyboard-shortcuts"]).isEnabled)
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
        app.navigationBars["All Keyboard Shortcuts"].waitToExist().buttons.firstMatch.tap()
        shortcuts.waitToExist()
        shortcuts.waitForFrame("where it was") { abs($0.minY - place) < 2 }
        exit.tap()
        XCTAssertTrue(app.remoteDisplay.waitForNonExistence(timeout: 10))
    }

    /// Over the keyboard, and the trackpad in its place, More has Shortcuts only for pins that the row has no way to.
    @MainActor
    private func checkPinsAreInOnePlace(over panel: String, pinned: [String], file: StaticString = #filePath, line: UInt = #line, in app: XCUIApplication) {
        let row = app.element("keyboard-accessory").waitToExist(file: file, line: line)
        let hasShortcuts = row.buttons["pinned-keys"].exists
        let turnsToFunctionKeys = row.descendants(matching: .any)["accessory-page-functionKeys"].exists
        let onRow = pinned.filter { id in
            row.descendants(matching: .any)["pinned-\(id)"].exists || ["key.41": "key-Escape", "key.43": "key-Tab"][id].map { app.element($0).exists } ?? false
        }
        keep("\(panel)-row")
        app.openMoreRows()
        keep("\(panel)-more-top")
        app.moreRow(app.buttons["keyboard-shortcuts"], file: file, line: line)
        keep("\(panel)-more")
        let shortcuts = app.element("more-sheet").buttons["pinned-keys"]
        let missing = hasShortcuts ? [] : pinned.filter { !onRow.contains($0) }
        XCTAssertEqual(shortcuts.exists, !missing.isEmpty, "\(panel): Shortcuts on the row \(hasShortcuts), keys on it \(onRow)", file: file, line: line)
        if hasShortcuts {
            for id in pinned { XCTAssertFalse(app.element("more-sheet").buttons["more-\(id)"].exists, "\(panel) \(id)", file: file, line: line) }
        }
        if turnsToFunctionKeys {
            XCTAssertFalse(app.element("more-sheet").buttons["Function Keys"].exists, panel, file: file, line: line)
            XCTAssertTrue(app.element("more-sheet").buttons["More Keys"].exists, panel, file: file, line: line)
        }
        if !missing.isEmpty {
            app.tapMoreRow(shortcuts, file: file, line: line)
            app.navigationBars["Shortcuts"].waitToExist(file: file, line: line)
            for id in missing { app.element("more-sheet").buttons["pinned-\(id)"].waitToExist(file: file, line: line) }
            for id in onRow { XCTAssertFalse(app.element("more-sheet").buttons["pinned-\(id)"].exists, "\(panel) \(id)", file: file, line: line) }
            keep("\(panel)-more-shortcuts")
            app.navigationBars["Shortcuts"].buttons.firstMatch.tap()
        }
        app.buttons["close-more"].waitToExist(file: file, line: line).tap()
        XCTAssertTrue(app.buttons["disconnect"].waitForNonExistence(timeout: 5), file: file, line: line)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 0 key presses, 0 clicks"), "\(app.remoteDisplay.value ?? "")", file: file, line: line)
    }

    /// All of the pins on the row, some, or none.
    @MainActor
    private func checkMoreOverTheKeyboard(scenario: String?, desktop: String, defaults: [String]) {
        for pins in [["key.41", "key.43"], defaults, []] {
            let app = connect(scenario: scenario, extra: ["-toolbar.pinned.\(desktop)", "(" + pins.map { "\"\($0)\"" }.joined(separator: ", ") + ")"])
            app.showInputPanel("System Keyboard")
            checkPinsAreInOnePlace(over: "\(desktop)-\(pins.count)-\(pins.last ?? "")-keyboard", pinned: pins, in: app)
            app.element("keyboard-accessory").waitToExist().buttons["show-trackpad"].tap()
            XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
            checkPinsAreInOnePlace(over: "\(desktop)-\(pins.count)-\(pins.last ?? "")-trackpad", pinned: pins, in: app)
            app.terminate()
        }
    }

    @MainActor
    func testOnAMacMoreOverTheKeyboardHasOnlyThePinsThatItsRowLacks() {
        checkMoreOverTheKeyboard(scenario: nil, desktop: "mac", defaults: [
            "key.41", "key.43", "key.40", "system.spotlight", "system.missionControl", "screenshots.selection",
        ])
    }

    @MainActor
    func testOnOmarchyMoreOverTheKeyboardHasOnlyThePinsThatItsRowLacks() {
        checkMoreOverTheKeyboard(scenario: "omarchy", desktop: "omarchy", defaults: [
            "key.41", "key.40", "omarchy.apps", "omarchy.terminal", "omarchy.fullScreen", "omarchy.close",
        ])
    }

    /// A phone on its side has the wide row, as an iPad does, with Shortcuts and F1–F12 on it.
    @MainActor
    func testMoreOverAWideKeyboardLeavesShortcutsToItsRow() throws {
        defer { XCUIDevice.shared.orientation = .portrait }
        for (scenario, desktop) in [(nil, "mac"), ("omarchy", "omarchy")] as [(String?, String)] {
            let pins = ["key.41", "key.40"]
            let app = connect(scenario: scenario, extra: ["-toolbar.pinned.\(desktop)", "(\"key.41\", \"key.40\")"])
            XCUIDevice.shared.orientation = .landscapeLeft
            app.remoteDisplay.waitForFrame("on its side") { $0.width > $0.height }
            app.showInputPanel("System Keyboard")
            let row = app.element("keyboard-accessory").waitToExist()
            try XCTSkipUnless(row.buttons["pinned-keys"].waitForExistence(timeout: 3), "This screen has no wide row")
            checkPinsAreInOnePlace(over: "\(desktop)-wide-keyboard", pinned: pins, in: app)
            app.terminate()
        }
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
