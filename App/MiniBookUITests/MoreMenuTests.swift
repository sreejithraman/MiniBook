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
        app.press(.desktop)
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
        let mail = app.macApp("com.apple.mail").waitToExist()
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
        let rows = ["paste-password-menu", "enter-full-screen", "more-remote.lockScreen", "disconnect"]
        XCTAssertEqual(dragRows(app, rows, by: -208, .slowDrag) + dragRows(app, ["paste-password-menu"], by: 208, .slowDrag), [])
    }

    /// A row can be tapped while the list still counts the finger that dragged it.
    @MainActor
    func testATapStraightAfterADragChooses() {
        let app = connect()
        let row = app.buttons["paste-password-menu"]
        for count in 1...2 {
            app.openMoreRows()
            app.moreRow(row)
            if count == 2 { drag(row, by: -120, .slowDrag) }
            row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            app.buttons["paste-login-password"].waitToExist()
        }
    }

    /// A finger that drags a switch leaves it as it is, and a tap still turns it.
    @MainActor
    func testADragThatStartsOnASwitchDoesNotTurnIt() {
        let app = connect(scenario: "mac-apps")
        app.press(.desktop)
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
            app.buttons["more-menu"].waitToExist()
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
