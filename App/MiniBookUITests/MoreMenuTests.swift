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
            XCTAssertTrue(app.buttons["title-connection"].exists && app.remoteDisplay.exists, id)
        }
        app.expectRemoteDisplay(staysAt: " 0 key presses, 0 clicks")
        // A tile can be tapped while the list still counts the finger that dragged it.
        let tile = app.buttons["paste-password-menu"]
        app.moreRow(tile)
        drag(tile, by: -30)
        app.moreRow(tile).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        app.buttons["paste-login-password"].waitToExist()
    }

    /// Small, the toolbar moves up as More opens, and Lock Screen comes where the button was. Where it stays, More does too.
    @MainActor
    func testARepeatedTapOnMoreChoosesNothingAndTheRestWorksAtOnce() {
        let app = XCUIApplication.minibook(autoConnect: true, extra: ["-MiniBookRepeatTapIsSlow", "-toolbar.kept.mac", "more", "-session.controlsCollapsed", "YES"])
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        let more = app.buttons["more-menu"].waitToExist()
        more.waitForFrame("at rest") { !$0.isEmpty }
        let first = more.frame
        more.tap()
        // The place and not the button, unless that has stayed: beside the camera of an iPhone Duo it does.
        if more.frame == first {
            more.tap()
        } else {
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: first.midX, dy: first.midY)).tap()
        }
        XCTAssertTrue(app.buttons["compose-text"].exists && !app.element("more-reason").exists)
        app.buttons["compose-text"].tap()
        app.element("text-draft").waitToExist()
        app.buttons["cancel-text"].tap()
        app.expectRemoteDisplay(staysAt: " 0 key presses, 0 clicks")
    }

    @MainActor
    private func drag(_ element: XCUIElement, by travel: CGFloat) {
        let start = element.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: travel)), withVelocity: .slowDrag, thenHoldForDuration: 0)
    }

    private func settle() { Thread.sleep(forTimeInterval: 0.8) }

    // MARK: In the panels' place

    /// Nothing can be sent to a computer that is only watched. Its files can be had, from More where the title is hidden.
    @MainActor
    func testKeyboardShortcutsIsDimmedInAViewOnlySession() {
        let app = XCUIApplication.minibook(extra: ["-session.fullScreen", "YES", "-toolbar.kept.mac", "more"])
        app.makeViewOnly("Studio Mac")
        app.buttons["computer-Studio Mac"].tap()
        app.remoteDisplay.waitToExist(30)
        app.showControls()
        XCTAssertFalse(app.element("toolbar-command").exists)
        XCTAssertFalse(app.buttons["title-files"].exists)
        app.openMoreRows()
        let files = app.element("more-panel").buttons["open-files"].waitToExist()
        XCTAssertTrue(files.isEnabled)
        XCTAssertFalse(app.buttons["compose-text"].exists || app.buttons["edit-toolbar"].exists || app.buttons["paste-password-menu"].exists)
        keep("view-only")
        XCTAssertTrue(app.whyUnavailable(app.buttons["keyboard-shortcuts"]).contains("Not available"))
        XCTAssertFalse(app.buttons["more-back"].exists)
        app.closeMore()
        app.expectRemoteDisplay(staysAt: " 0 key presses, 0 clicks")
        // Small, only the handle is left, whatever was chosen to stay beside it.
        app.buttons["collapse-controls"].waitToExist().tap()
        app.buttons["expand-controls"].waitToExist()
        XCTAssertTrue(app.buttons["more-menu"].waitForNonExistence(timeout: 5))
        app.element("control-strip").waitForFrame("the handle alone") { $0.width <= 60 && $0.height <= 60 }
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
        app.expectRemoteDisplay(staysAt: " 0 key presses, 0 clicks")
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
        let exit = app.buttons["disconnect"], shortcuts = app.buttons["keyboard-shortcuts"], frame = exit.frameAtRest()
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
        // The computer's name comes back on top after the reason, and leads to its connection.
        let name = app.buttons["connection-menu"].waitToExist()
        XCTAssertTrue((name.value as? String ?? "").contains("Studio Mac"), "\(name.value ?? "")")
        name.tap()
        let mode = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "High Performance"))
        mode.firstMatch.waitToExist()
        app.buttons["more-back"].tap()
        XCTAssertTrue(exit.waitToExist().isHittable)
        exit.tap()
        XCTAssertTrue(app.remoteDisplay.waitForNonExistence(timeout: 10))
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
