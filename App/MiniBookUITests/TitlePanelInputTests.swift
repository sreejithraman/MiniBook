// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// Keys stay on this device while a panel of the title bar is open, and while the sheet or the picker it leads
/// to is, whether or not the iOS keyboard is up. Afterwards the desktop has them again.
final class TitlePanelInputTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    @MainActor
    func testPanelsKeepAHardwareKeyboardsKeys() throws {
        let app = try connect(showsKeyboard: false)
        try checkPanels(in: app, showsKeyboard: false)
    }

    @MainActor
    func testPanelsOverTheKeyboardKeepItsKeysAndLeaveItUp() throws {
        let app = try connect(showsKeyboard: true)
        try checkPanels(in: app, showsKeyboard: true)
    }

    @MainActor
    func testShortcutsOnTheKeyboardRowKeepsTheKeysAndLeavesTheKeyboardUp() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad, "The iPad's wide row has all the keys")
        let app = try connect(showsKeyboard: true)
        let row = app.element("keyboard-accessory").waitToExist()
        let keyboard = app.keyboards.firstMatch
        try XCTSkipUnless(keyboard.exists && keyboard.frame.intersects(app.windowFrame), "Needs the software keyboard on screen")
        let sent = tally(app)
        row.buttons["pinned-keys"].waitToExist().tap()
        let grid = app.buttons["edit-from-shortcuts"].waitToExist()
        pressKeys(in: app)
        XCTAssertTrue(grid.exists)
        app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.25)).tap()
        XCTAssertTrue(grid.waitForNonExistence(timeout: 5))
        XCTAssertEqual(tally(app), sent)
        XCTAssertTrue(keyboard.frame.intersects(app.windowFrame))
        expectKeysReachTheDesktop(app, showsKeyboard: true)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 2 key presses, 0 clicks"), "\(app.remoteDisplay.value ?? "")")
    }

    @MainActor
    func testTheFilesSheetAndPickerKeepTheKeys() throws {
        for showsKeyboard in [false, true] {
            let app = try connect(showsKeyboard: showsKeyboard)
            let sent = tally(app)
            app.buttons["title-files"].tap()
            app.buttons["files-browse"].waitToExist().tap()
            app.element("file-Documents").waitToExist()
            pressKeys(in: app)
            app.buttons["Done"].tap()
            XCTAssertTrue(app.buttons["Done"].waitForNonExistence(timeout: 5))
            XCTAssertEqual(tally(app), sent)
            expectKeysReachTheDesktop(app, showsKeyboard: showsKeyboard)

            let sentLater = tally(app)
            app.buttons["title-files"].tap()
            app.buttons["files-quick-send"].waitToExist().tap()
            let cancel = app.buttons["Cancel"].firstMatch.waitToExist()
            pressKeys(in: app)
            cancel.tap()
            XCTAssertTrue(cancel.waitForNonExistence(timeout: 5))
            XCTAssertEqual(tally(app), sentLater)
            expectKeysReachTheDesktop(app, showsKeyboard: showsKeyboard)
            app.terminate()
        }
    }

    /// A tap on another title closes the panel that is open and opens that title's own. The first
    /// one's late close does not let keys through under the second, nor does the moment between the two: a key right after
    /// the tap stays here, and the second still opens. On an iPhone the outer two cover the middle title.
    @MainActor
    func testGoingFromOnePanelToAnotherKeepsTheKeys() throws {
        for showsKeyboard in [false, true] {
            let app = try connect(showsKeyboard: showsKeyboard)
            let (connection, displays, files) = (Self.panels[0], Self.panels[1], Self.panels[2])
            let routes = [(connection, displays), (displays, files), (files, displays), (connection, files)]
            for (first, second, isQuick) in routes.map({ ($0, $1, false) }) + routes.map({ ($0, $1, true) }) {
                let sent = tally(app)
                let frame = app.buttons[second.button].waitToExist().frame
                let title = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY))
                app.buttons[first.button].tap()
                let old = app.element(first.content).waitToExist(), new = app.element(second.content)
                title.tap()
                if isQuick { app.typeKey("g", modifierFlags: []) }
                XCTAssertTrue(old.waitForNonExistence(timeout: 5), "\(first.button) closes")
                new.waitToExist()
                XCTAssertFalse(old.exists, "only \(second.button) is open")
                pressKeys(in: app)
                XCTAssertTrue(new.exists, "\(second.button) stays open")
                app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.45)).tap()
                XCTAssertTrue(new.waitForNonExistence(timeout: 5), "\(second.button) closes")
                XCTAssertEqual(tally(app), sent, "\(first.button) to \(second.button), a key at once: \(isQuick)")
                expectKeysReachTheDesktop(app, showsKeyboard: showsKeyboard)
            }
            app.terminate()
        }
    }

    /// Escape can come before the second panel is on screen. It closes all the same, stays closed, and the desktop has the keys.
    @MainActor
    func testAnEarlyEscapeAfterGoingToAnotherPanelGivesTheDesktopItsKeys() throws {
        for showsKeyboard in [false, true] {
            let app = try connect(showsKeyboard: showsKeyboard)
            let (displays, files) = (Self.panels[1], Self.panels[2])
            let frame = app.buttons[files.button].waitToExist().frame
            let title = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY))
            for delay in [0, 0.1, 0.2, 0.3] {
                let sent = tally(app)
                app.buttons[displays.button].waitToExist().tap()
                app.element(displays.content).waitToExist()
                title.tap()
                Thread.sleep(forTimeInterval: delay)
                app.typeKey(.escape, modifierFlags: [])
                XCTAssertTrue(app.element(displays.content).waitForNonExistence(timeout: 5))
                XCTAssertTrue(app.element(files.content).waitForNonExistence(timeout: 5))
                XCTAssertFalse(app.element(files.content).waitForExistence(timeout: 1.5), "it stays closed, Escape after \(delay) s")
                XCTAssertEqual(tally(app), sent)
                expectKeysReachTheDesktop(app, showsKeyboard: showsKeyboard)
                title.tap()
                app.element(files.content).waitToExist()
                app.typeKey(.escape, modifierFlags: [])
                XCTAssertTrue(app.element(files.content).waitForNonExistence(timeout: 5))
            }
            app.terminate()
        }
    }

    // MARK: Steps

    private static let panels = [
        (button: "title-connection", content: "connection-details-view"), (button: "title-displays", content: "display-1"),
        (button: "title-files", content: "files-menu"),
    ]

    @MainActor
    private func connect(showsKeyboard: Bool) throws -> XCUIApplication {
        let app = XCUIApplication.minibook(scenario: "two-displays", autoConnect: true)
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        try app.requireHardwareKeys()
        if showsKeyboard {
            app.showInputPanel("System Keyboard")
            app.buttons["accessory-dismiss"].waitToExist()
        }
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "has keyboard focus"))
        // The simulators can lose the first one.
        for _ in 0..<3 where typed(app).isEmpty {
            app.typeKey("b", modifierFlags: [])
            _ = app.waitForRemoteDisplay(containing: "typed “b", timeout: 10)
        }
        XCTAssertFalse(typed(app).isEmpty, "no hardware key reached the remote display")
        return app
    }

    @MainActor
    private func checkPanels(in app: XCUIApplication, showsKeyboard: Bool) throws {
        for (button, content) in Self.panels {
            let sent = tally(app)
            app.buttons[button].waitToExist().tap()
            let panel = app.element(content).waitToExist()
            if showsKeyboard {
                XCTAssertTrue(app.buttons["accessory-dismiss"].exists, "the keyboard stays")
                let key = app.keyboards.keys["a"].firstMatch
                if key.exists, key.isHittable { key.tap() }
                // The bar over the keyboard is part of it.
                let escape = app.buttons["Escape"].firstMatch
                if escape.exists, escape.isHittable { escape.tap() }
            }
            pressKeys(in: app)
            XCTAssertTrue(panel.exists, "\(button) stays open")
            app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.45)).tap()
            XCTAssertTrue(panel.waitForNonExistence(timeout: 5), "\(button) closes")
            XCTAssertEqual(tally(app), sent, button)
            expectKeysReachTheDesktop(app, showsKeyboard: showsKeyboard)
        }
    }

    /// Characters, a chord, a paste and the keys that move through controls. Return and Space first: with nothing
    /// focused they choose nothing.
    @MainActor
    private func pressKeys(in app: XCUIApplication) {
        for key in ["a", " ", "\r"] { app.typeKey(key, modifierFlags: []) }
        app.typeKey("c", modifierFlags: .command)
        app.typeKey("v", modifierFlags: .command)
        app.typeKey("q", modifierFlags: [.control, .shift])
        for key in [XCUIKeyboardKey.delete, .downArrow, .upArrow] { app.typeKey(key, modifierFlags: []) }
    }

    /// Without the status and zoom, which are not input.
    @MainActor
    private func tally(_ app: XCUIApplication) -> String {
        let value = app.remoteDisplay.value as? String ?? ""
        return value.range(of: "typed ").map { String(value[$0.lowerBound...]) }?.replacing(/, (has|no) keyboard focus.*/, with: "") ?? value
    }

    @MainActor
    private func typed(_ app: XCUIApplication) -> String {
        (app.remoteDisplay.value as? String)?.firstMatch(of: /typed “([^”]*)”/).map { String($0.1) } ?? ""
    }

    /// A plain key arrives as itself: no modifier is still down there.
    @MainActor
    private func expectKeysReachTheDesktop(_ app: XCUIApplication, showsKeyboard: Bool, line: UInt = #line) {
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "has keyboard focus"), "\(app.remoteDisplay.value ?? "")", line: line)
        if showsKeyboard { XCTAssertTrue(app.buttons["accessory-dismiss"].waitForExistence(timeout: 5), "the keyboard is back", line: line) }
        let before = typed(app)
        app.typeKey("z", modifierFlags: [])
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “\(before)z”"), "\(app.remoteDisplay.value ?? "")", line: line)
    }
}
