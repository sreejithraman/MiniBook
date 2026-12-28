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
