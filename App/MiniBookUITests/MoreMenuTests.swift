// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// More's tiles: what is behind them, what is dimmed, and that nothing done there reaches the computer but what is chosen.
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
        let item = app.element("show-windows")
        XCTAssertFalse(app.moreRow(item).isSelected)
        app.tapMoreRow(item)
        let tapped = Date()
        // The switch is on from the tap until the sign-in ends, so its value says how far a failed run got.
        func note(_ moment: String) {
            let seconds = Date().timeIntervalSince(tapped)
            let value = (try? item.snapshot()).map { $0.isSelected ? "on" : "off" } ?? "not on screen"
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
        XCTAssertTrue(app.moreRow(item).isSelected)
        keep("show-apps")
        app.tapMoreRow(item)
        app.closeMore()
        XCTAssertTrue(mail.waitForNonExistence(timeout: 10))
        app.buttons["apps-show"].waitToExist()
    }

    /// A finger that drags the tiles, or Disconnect, chooses nothing. Slowly: a fast drag never did.
    @MainActor
    func testADragThatStartsOnATileChoosesNothing() {
        let app = connect()
        app.showInputPanel("Trackpad")
        app.openMoreRows()
        for (id, travel) in [("paste-password-menu", -60), ("enter-full-screen", -120), ("curtain-mode", 60), ("keyboard-shortcuts", 90), ("connection-menu", 60), ("disconnect", 60)] {
            let tile = app.element(id)
            if !["connection-menu", "disconnect"].contains(id) { app.moreRow(tile) }
            drag(tile, by: CGFloat(travel))
            settle()
            XCTAssertTrue(app.element("more-panel").exists && !app.buttons["more-back"].exists && !app.element("more-reason").exists, id)
            XCTAssertTrue(app.sessionTitle.exists && app.remoteDisplay.exists, id)
        }
        XCTAssertTrue((app.remoteDisplay.value as? String ?? "").contains(" 0 key presses, 0 clicks"), "\(app.remoteDisplay.value ?? "")")
        // A tile can be tapped while the list still counts the finger that dragged it.
        let tile = app.buttons["paste-password-menu"]
        app.moreRow(tile)
        drag(tile, by: -30)
        app.moreRow(tile).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        app.buttons["paste-login-password"].waitToExist()
    }

    /// A tile can be tapped while the list still counts the finger that dragged it.
    @MainActor
    func testATapStraightAfterADragChooses() {
        let app = connect()
        let tile = app.buttons["paste-password-menu"]
        for count in 1...2 {
            app.openMoreRows()
            app.moreRow(tile)
            if count == 2 { drag(tile, by: -30) }
            app.moreRow(tile).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            app.buttons["paste-login-password"].waitToExist()
        }
    }

    @MainActor
    private func drag(_ element: XCUIElement, by travel: CGFloat) {
        let start = element.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: travel)), withVelocity: .slowDrag, thenHoldForDuration: 0)
    }

    private func settle() { Thread.sleep(forTimeInterval: 0.8) }

    // MARK: In the panels' place

    /// More is where the trackpad and the keyboard are, the toolbar stays, and what was open is open again.
    @MainActor
    func testMoreHasThePlaceOfThePanelItCameFrom() {
        let app = connect()
        app.showInputPanel("Trackpad")
        settle()
        let strip = app.element("control-strip"), more = app.element("more-panel"), pad = app.element("deck-trackpad")
        let place = strip.frame, panel = app.element("input-deck").frame
        for (title, page) in [("Trackpad", XCUIApplication.Panel.trackpad), ("System Keyboard", .keyboard)] {
            app.showInputPanel(title)
            settle()
            let before = strip.frame
            app.openMoreRows()
            XCTAssertTrue(panel.insetBy(dx: -1, dy: -1).contains(more.frame), "\(more.frame) is not in \(panel), \(title)")
            XCTAssertGreaterThan(more.frame.height, panel.height * 0.8)
            XCTAssertEqual(strip.frame, place, title)
            XCTAssertFalse(app.isOpen(page) || app.keyboards.firstMatch.exists, title)
            XCTAssertTrue(app.buttons["more-menu"].isSelected)
            keep("more-from-\(page)")
            app.closeMore()
            settle()
            XCTAssertTrue(app.isOpen(page), title)
            XCTAssertEqual(strip.frame, before, title)
            XCTAssertEqual(app.keyboards.firstMatch.exists, page == .keyboard)
        }
        // Another panel goes straight to its place, and with none open nothing comes back.
        app.openMoreRows()
        app.press(.trackpad)
        XCTAssertTrue(more.waitForNonExistence(timeout: 5) && app.isOpen(.trackpad) && pad.exists)
        app.showInputPanel("Hidden")
        app.openMoreRows()
        app.closeMore()
        XCTAssertFalse(app.isOpen(.trackpad) || app.isOpen(.keyboard) || pad.exists)
        XCTAssertTrue((app.remoteDisplay.value as? String ?? "").contains(" 0 key presses, 0 clicks"), "\(app.remoteDisplay.value ?? "")")
    }

    @MainActor
    func testCurtainModeSaysWhyItCannotBeUsed() {
        let app = connect(scenario: "hp")
        app.openMoreRows()
        let curtain = app.descendants(matching: .any)["curtain-mode"].firstMatch
        XCTAssertTrue(app.whyUnavailable(curtain).contains("Only available in Standard mode."))
        XCTAssertTrue(app.element("more-panel").exists)
    }

    /// Nothing can be sent to a computer that is only watched. Its files can be had: from the title, or from More where
    /// the title is hidden or has no Files.
    @MainActor
    func testKeyboardShortcutsIsDimmedInAViewOnlySession() {
        for isTitleHidden in [false, true] {
            let app = XCUIApplication.minibook(extra: ["-session.fullScreen", isTitleHidden ? "YES" : "NO", "-toolbar.kept.mac", "more"])
            app.makeViewOnly("Studio Mac")
            app.buttons["computer-Studio Mac"].tap()
            app.remoteDisplay.waitToExist(30)
            app.showControls()
            XCTAssertFalse(app.element("toolbar-command").exists)
            let titleFiles = app.buttons["title-files"], isInTitle = titleFiles.exists
            if isTitleHidden { XCTAssertFalse(isInTitle) }
            if isInTitle { XCTAssertTrue(titleFiles.isEnabled) }
            app.openMoreRows()
            let files = app.element("more-panel").buttons["open-files"]
            XCTAssertEqual(files.exists, !isInTitle, "Files is in one place")
            if !isInTitle { XCTAssertTrue(files.isEnabled) }
            XCTAssertFalse(app.buttons["compose-text"].exists || app.buttons["edit-toolbar"].exists || app.buttons["paste-password-menu"].exists)
            keep("view-only-files-in-\(isInTitle ? "title" : "more")")
            XCTAssertTrue(app.whyUnavailable(app.buttons["keyboard-shortcuts"]).contains("Not available"))
            XCTAssertFalse(app.buttons["more-back"].exists)
            app.closeMore()
            XCTAssertTrue(app.waitForRemoteDisplay(containing: " 0 key presses, 0 clicks"), "\(app.remoteDisplay.value ?? "")")
            // Small, only the handle is left, whatever was chosen to stay beside it.
            app.buttons["collapse-controls"].waitToExist().tap()
            app.buttons["expand-controls"].waitToExist()
            XCTAssertTrue(app.buttons["more-menu"].waitForNonExistence(timeout: 5))
            app.element("control-strip").waitForFrame("the handle alone") { $0.width <= 60 && $0.height <= 60 }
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
        // Escape closes it too, but the simulators often lose the one a test presses.
        app.closeMore()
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
        let exit = app.buttons["disconnect"], shortcuts = app.buttons["keyboard-shortcuts"], frame = exit.frame
        app.scrollMoreRows(back: false)
        let place = app.moreRow(shortcuts).frame.minY
        XCTAssertTrue(exit.isHittable && abs(exit.frame.minY - frame.minY) < 1)
        app.tapMoreRow(shortcuts)
        XCTAssertEqual(app.buttons["more-back"].waitToExist().label, "All Keyboard Shortcuts")
        app.buttons["more-back"].tap()
        shortcuts.waitToExist()
        shortcuts.waitForFrame("where it was") { abs($0.minY - place) < 2 }
        // Why a tile cannot be used, on the same page.
        XCTAssertTrue(app.whyUnavailable(app.element("curtain-mode")).contains("Only available in Standard mode."))
        XCTAssertTrue(app.element("more-panel").exists)
        // The computer's name on top leads to its connection.
        let name = app.buttons["connection-menu"]
        XCTAssertTrue((name.value as? String ?? "").contains("Studio Mac"), "\(name.value ?? "")")
        name.tap()
        let mode = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "High Performance"))
        mode.firstMatch.waitToExist()
        app.buttons["more-back"].tap()
        XCTAssertTrue(exit.waitToExist().isHittable)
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
        let more = app.element("more-panel").frame.insetBy(dx: -1, dy: -1)
        try app.performAccessibilityAudit(for: [.sufficientElementDescription, .trait, .hitRegion]) { issue in
            // The desktop and the toolbar beside it are not this test's.
            guard let element = issue.element, more.contains(element.frame) else { return true }
            XCTContext.runActivity(named: "\(issue.compactDescription): \(element)") { _ in }
            return false
        }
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
