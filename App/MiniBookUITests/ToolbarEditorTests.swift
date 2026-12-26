// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// Choosing what is pinned to the toolbar, and recording a combination, as a finger does it. What is
/// saved and which keys are sent are `PinnedCommandsTests`'.
final class ToolbarEditorTests: XCTestCase {
    private let recorded = "recorded.option+command.14"

    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    private func connect(scenario: String? = nil, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication.minibook(scenario: scenario, autoConnect: true, extra: extra)
        app.element("desktop-zone").waitToExist(30)
        return app
    }

    /// A pinned key, or the Keys button that has them all where there is no room.
    @MainActor
    private func pinnedZone(_ app: XCUIApplication) -> XCUIElement {
        let key = app.buttons["pinned-key.41"]
        return key.exists ? key : app.buttons["pinned-keys"].waitToExist()
    }

    @MainActor
    private func pinned(_ app: XCUIApplication) -> [String] {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'pinned-' AND identifier != 'pinned-keys'"))
            .allElementsBoundByIndex.map(\.identifier)
    }

    /// The system's own controls: the minus at the row's leading end, then its Delete.
    @MainActor
    private func remove(_ row: XCUIElement, _ app: XCUIApplication) {
        row.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).withOffset(CGVector(dx: 28, dy: 0)).tap()
        app.buttons["Delete"].waitToExist().tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 5))
    }

    @MainActor
    func testHoldingAPinnedKeyEditsTheToolbarAndPressesNothing() {
        let app = connect()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        pinnedZone(app).press(forDuration: 1.2)
        app.buttons["close-toolbar-editor"].waitToExist()

        app.scrollEditor(to: app.buttons["add-files"]).tap()
        app.scrollEditor(to: app.element("edit-key.43"), up: true)
        remove(app.element("edit-key.43"), app)
        XCTAssertTrue(app.element("edit-files").exists)
        app.buttons["close-toolbar-editor"].tap()

        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 0 key presses"), "\(app.remoteDisplay.value ?? "")")
        if app.buttons["pinned-keys"].exists { app.buttons["pinned-keys"].tap() }
        app.buttons["pinned-files"].waitToExist()
        XCTAssertFalse(pinned(app).contains("pinned-key.43"))
        XCTAssertTrue(pinned(app).contains("pinned-key.41"))
    }

    /// On Omarchy a keyboard has Super, Alt and Ctrl, and shortcuts are written with their names.
    @MainActor
    func testAnOmarchyShortcutHasTheNamesOfItsOwnKeys() {
        let app = XCUIApplication.minibook(scenario: "omarchy", autoConnect: true)
        app.element("desktop-zone").waitToExist(30)
        app.showControls()
        app.openToolbarEditor()
        app.scrollEditor(to: app.element("add-omarchy.clipboard"))
        keep("omarchy-buttons")
        app.scrollEditor(to: app.buttons["record-shortcut"], up: true).tap()
        for (key, name) in [("control", "Ctrl"), ("option", "Alt"), ("command", "Super")] {
            let button = app.element("record-\(key)").waitToExist()
            XCTAssertEqual(button.label, name)
            button.tap()
        }
        app.element("shortcut-recorder").waitToExist().typeText("k")
        XCTAssertTrue(app.element("shortcut-recorder").waitForValue(containing: "Ctrl-Alt-Super-K"))
        keep("omarchy-recorder")
    }

    @MainActor
    private func keep(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    func testACombinationIsPutTogetherOnScreenAndPressedFromTheToolbar() throws {
        let app = connect()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.openToolbarEditor()
        app.scrollEditor(to: app.buttons["record-shortcut"]).tap()
        XCTAssertFalse(app.buttons["add-shortcut"].waitToExist().isEnabled)
        app.element("record-option").tap()
        app.element("record-command").tap()
        app.element("shortcut-recorder").waitToExist().typeText("k")
        XCTAssertTrue(app.element("shortcut-recorder").waitForValue(containing: "Option-Command-K"))
        app.buttons["add-shortcut"].tap()
        app.element("edit-\(recorded)").waitToExist()
        app.buttons["close-toolbar-editor"].tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "has keyboard focus"))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 0 key presses"))
        app.tapPinnedKey(recorded)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 3 key presses, 0 clicks"), "\(app.remoteDisplay.value ?? "")")
        // The modifiers are up again: a key types.
        try app.requireHardwareKeys()
        app.typeFirstHardwareKey()
    }

    @MainActor
    func testACombinationIsRecordedFromAHardwareKeyboard() throws {
        let app = connect()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.openToolbarEditor()
        app.scrollEditor(to: app.buttons["record-shortcut"]).tap()
        let recorder = app.element("shortcut-recorder").waitToExist()
        try app.requireHardwareKeys()
        for _ in 0..<3 {
            app.typeKey("j", modifierFlags: [.control, .shift])
            if recorder.waitForValue(containing: "Control-Shift-J", timeout: 4) { break }
        }
        XCTAssertTrue(recorder.waitForValue(containing: "Control-Shift-J", timeout: 5), "\(recorder.value ?? "")")
        // The system names a key without the Shift that is held.
        for _ in 0..<3 {
            app.typeKey("5", modifierFlags: [.control, .shift])
            if recorder.waitForValue(containing: "Control-Shift-5", timeout: 4) { break }
        }
        XCTAssertTrue(recorder.waitForValue(containing: "Control-Shift-5", timeout: 5), "\(recorder.value ?? "")")
        app.buttons["add-shortcut"].tap()
        app.element("edit-recorded.control+shift.34").waitToExist()
        XCTAssertTrue(app.buttons["close-toolbar-editor"].exists)
    }

    @MainActor
    func testTheToolbarCanBeEmptiedAndReset() {
        let app = connect()
        app.openToolbarEditor()
        let rows = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'edit-'"))
        XCTAssertFalse(app.scrollEditor(to: app.buttons["reset-toolbar"]).isEnabled)
        app.scrollEditor(to: rows.firstMatch, up: true)
        for _ in 0..<12 where rows.firstMatch.exists {
            let row = app.element(rows.firstMatch.identifier)
            remove(row, app)
        }
        XCTAssertFalse(rows.firstMatch.exists)
        app.buttons["close-toolbar-editor"].tap()
        XCTAssertTrue(app.buttons["pinned-keys"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(pinned(app).isEmpty)
        // With nothing left to hold, More still has the way back.
        app.openToolbarEditor()
        app.scrollEditor(to: app.buttons["reset-toolbar"]).tap()
        app.buttons.matching(NSPredicate(format: "label == 'Reset to Defaults' AND identifier != 'reset-toolbar'")).firstMatch.waitToExist().tap()
        app.scrollEditor(to: app.element("edit-key.41"), up: true)
        app.buttons["close-toolbar-editor"].tap()
        pinnedZone(app).waitToExist()
    }

    @MainActor
    func testACommandMovedToTheFrontStaysThere() {
        let app = connect()
        app.openToolbarEditor()
        app.scrollEditor(to: app.buttons["add-files"]).tap()
        let first = app.scrollEditor(to: app.element("edit-key.41"), up: true)
        let added = app.element("edit-files").waitToExist()
        XCTAssertGreaterThan(added.frame.minY, first.frame.minY)
        func handle(_ name: String) -> XCUICoordinate {
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Reorder \(name)")).firstMatch.waitToExist()
                .coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        }
        handle("Files").press(forDuration: 0.6, thenDragTo: handle("Escape").withOffset(CGVector(dx: 0, dy: -12)),
                              withVelocity: .slow, thenHoldForDuration: 0.6)
        app.buttons["close-toolbar-editor"].tap()

        app.openToolbarEditor()
        XCTAssertLessThan(app.element("edit-files").waitToExist().frame.minY, app.element("edit-key.41").waitToExist().frame.minY)
        app.buttons["close-toolbar-editor"].tap()
        XCTAssertTrue(app.buttons["close-toolbar-editor"].waitForNonExistence(timeout: 5))
        if app.buttons["pinned-keys"].exists { app.buttons["pinned-keys"].tap() }
        app.buttons["pinned-files"].waitToExist()
        let shown = pinned(app)
        XCTAssertEqual(shown.firstIndex(of: "pinned-files").map { $0 + 1 }, shown.firstIndex(of: "pinned-key.41"), "\(shown)")
    }

    /// From the grid behind the Keys button too, which has to be gone before a sheet can open.
    @MainActor
    func testAPinnedSheetOpensAndGivesTheKeyboardBack() {
        let app = connect(extra: ["-toolbar.pinned.mac", "(\"key.41\", \"key.43\", \"key.40\", \"key.42\", \"key.44\", \"composeText\")"])
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "has keyboard focus"))
        app.tapPinnedKey("composeText")
        app.element("text-draft").waitToExist()
        app.buttons["cancel-text"].tap()
        XCTAssertTrue(app.element("text-draft").waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "has keyboard focus"))
        XCTAssertFalse(app.element("text-draft").exists, "once is enough")
    }

    /// Behind the Keys button a held key repeats, as above the keyboard, and a tapped one is pressed once.
    @MainActor
    func testAKeyBehindTheKeysButtonRepeatsWhileHeld() throws {
        // The last ones are behind the button, on the widest iPad too.
        let keys = ((0..<20).map { "recorded.option+command.\(4 + $0)" } + ["key.42"]).map { "\"\($0)\"" }.joined(separator: ", ")
        let app = connect(extra: ["-toolbar.pinned.mac", "(\(keys))"])
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 0 key presses"))
        app.buttons["pinned-keys"].waitToExist().tap()
        let delete = app.buttons["pinned-key.42"].waitToExist()
        delete.tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 1 key presses"), "\(app.remoteDisplay.value ?? "")")
        delete.press(forDuration: 2)
        func presses() -> Int {
            (app.remoteDisplay.value as? String)?.firstMatch(of: /(\d+) key presses/).flatMap { Int($0.1) } ?? 0
        }
        let held = presses()
        XCTAssertGreaterThan(held, 5, "it doesn't repeat")
        // It stops with the finger, and the keys stay open for the next one.
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(presses(), held)
        XCTAssertTrue(delete.isHittable)
    }

    /// In High Performance the computer's screen cannot be hidden, and that is all there is to hold.
    @MainActor
    func testAKeyThatCannotBeUsedCanStillBeHeld() {
        let app = connect(extra: ["-toolbar.pinned.mac", "(\"curtain\")"])
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        let curtain = app.buttons["pinned-curtain"].waitToExist()
        XCTAssertFalse(curtain.isEnabled, "VoiceOver says it is dimmed")
        curtain.press(forDuration: 1.2)
        app.buttons["close-toolbar-editor"].waitToExist()
    }

    /// At the largest text sizes iOS shows a held control's name large. Reading it must send nothing.
    @MainActor
    func testReadingAPinnedKeysNameAtTheLargestTextPressesNothing() {
        let app = connect(extra: ["-toolbar.pinned.mac", "(\"key.40\")",
                                  "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "has keyboard focus"))
        let key = app.buttons["pinned-key.40"].waitToExist()
        key.press(forDuration: 1.2)
        XCTAssertFalse(app.buttons["close-toolbar-editor"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 0 key presses"), "\(app.remoteDisplay.value ?? "")")
        // A key sent late by the hold would make it two.
        key.tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 1 key press"), "\(app.remoteDisplay.value ?? "")")
    }

    /// A finger that moves takes the toolbar with it.
    @MainActor
    func testDraggingByAPinnedKeyStillMovesTheToolbar() {
        let app = connect()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        let strip = app.element("control-strip")
        XCTAssertGreaterThan(strip.frame.width, strip.frame.height)
        pinnedZone(app).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.4)))
        XCTAssertFalse(app.buttons["close-toolbar-editor"].waitForExistence(timeout: 2))
        strip.waitForFrame("down a side") { $0.height > $0.width }
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 0 key presses"))
    }

    @MainActor
    func testVoiceOverHasANameForEverythingInTheEditor() throws {
        let app = connect()
        app.openToolbarEditor()
        try app.performAccessibilityAudit(for: [.sufficientElementDescription, .trait, .hitRegion])
        app.scrollEditor(to: app.buttons["record-shortcut"]).tap()
        app.element("shortcut-recorder").waitToExist()
        try app.performAccessibilityAudit(for: [.sufficientElementDescription, .trait]) { issue in
            // The system's keyboard is not this test's.
            issue.element.map { app.keyboards.firstMatch.frame.contains($0.frame) } ?? false
        }
    }
}
