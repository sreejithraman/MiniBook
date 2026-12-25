// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// More's items as iOS draws them: what is under them, and what is dimmed.
final class MoreMenuTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// The Mac's apps are shown, and hidden again, from More.
    @MainActor
    func testShowAppsShowsAndHidesTheMacsApps() {
        let app = XCUIApplication.minibook(scenario: "mac-apps", autoConnect: true)
        app.element("desktop-zone").waitToExist(30).tap()
        app.buttons["apps-show"].waitToExist()
        app.showControls()
        app.buttons["more-menu"].waitToExist().tap()
        app.menuItem("Show Apps").tap()
        app.buttons["Trust"].firstMatch.waitToExist().tap()
        let mail = app.buttons["app-com.apple.mail"].waitToExist()
        app.buttons["more-menu"].waitToExist().tap()
        let item = app.menuItem("Show Apps")
        XCTAssertTrue(item.isSelected, "checked while they are shown")
        keep("show-apps")
        item.tap()
        XCTAssertTrue(mail.waitForNonExistence(timeout: 10))
        app.buttons["apps-show"].waitToExist()
    }

    /// iOS leaves out a second line that a menu item doesn't have in the form it knows. One that is drawn
    /// makes the item taller than its neighbour.
    @MainActor
    func testExplanationsStandUnderTheirItems() {
        for (scenario, title, neighbour, explanation) in [
            ("mac-apps", "Show Apps", "Desktop Only", "Uses SSH"),
            ("hp", "Curtain Mode", "Lock Screen", "Only available in Standard mode."),
        ] {
            let app = XCUIApplication.minibook(scenario: scenario, autoConnect: true)
            app.remoteDisplay.waitToExist(30)
            // Its command is offered while the Mac's page is open.
            if scenario == "mac-apps" {
                app.element("desktop-zone").waitToExist().tap()
                app.buttons["apps-show"].waitToExist()
            }
            app.showControls()
            app.buttons["more-menu"].waitToExist().tap()
            let item = app.menuItem(title)
            keep(title)
            XCTAssertTrue(item.label.contains(explanation), item.label)
            XCTAssertGreaterThan(item.frame.height, app.buttons[neighbour].firstMatch.frame.height + 8, title)
            app.terminate()
        }
    }

    /// Nothing can be sent to a computer that is only watched. A menu in a menu passes for enabled, and
    /// looks it, whatever it was given.
    @MainActor
    func testKeyboardShortcutsIsDimmedInAViewOnlySession() {
        let app = XCUIApplication.minibook()
        app.makeViewOnly("Studio Mac")
        app.buttons["computer-Studio Mac"].tap()
        app.remoteDisplay.waitToExist(30)
        app.showControls()
        app.buttons["more-menu"].waitToExist().tap()
        let shortcuts = app.menuItem("Keyboard Shortcuts")
        keep("view-only")
        XCTAssertFalse(shortcuts.isEnabled)
        XCTAssertTrue(app.buttons["Files…"].firstMatch.isEnabled)
    }

    /// A Mac's shortcuts do something else on Omarchy, which has its own.
    @MainActor
    func testKeyboardShortcutsAreTheDesktopsOwn() {
        for (scenario, own, others) in [(nil, ".+  .*⌘.+", ".+  .*Super-.+"), ("omarchy", ".+  .*Super-.+", ".+  .*(⌘|Control-|Option-|Print Screen).*")] {
            let app = XCUIApplication.minibook(scenario: scenario, autoConnect: true)
            app.element("desktop-zone").waitToExist(30)
            app.showControls()
            app.buttons["more-menu"].waitToExist().tap()
            app.menuItem("Keyboard Shortcuts").tap()
            func shortcuts(_ keys: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label MATCHES %@", keys)).firstMatch }
            let isThere = shortcuts(own).waitForExistence(timeout: 10)
            keep("shortcuts-\(scenario ?? "mac")")
            XCTAssertTrue(isThere)
            XCTAssertFalse(shortcuts(others).exists)
            app.terminate()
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
