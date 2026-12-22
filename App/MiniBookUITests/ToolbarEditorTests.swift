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

    @MainActor
    func testHoldingAPinnedKeyEditsTheToolbarAndPressesNothing() {
        let app = connect()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        pinnedZone(app).press(forDuration: 1.2)
        app.buttons["close-toolbar-editor"].waitToExist()

        app.scrollEditor(to: app.buttons["add-mute"]).tap()
        app.scrollEditor(to: app.element("edit-key.43"), up: true)
        // The system's own controls: a minus and its Delete, and a handle.
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Remove' AND label CONTAINS 'Tab'")).firstMatch.waitToExist().tap()
        app.buttons["Delete"].waitToExist().tap()
        XCTAssertTrue(app.element("edit-key.43").waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.element("edit-mute").exists)
        app.buttons["close-toolbar-editor"].tap()

        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 0 key presses"), "\(app.remoteDisplay.value ?? "")")
        if app.buttons["pinned-keys"].exists { app.buttons["pinned-keys"].tap() }
        app.buttons["pinned-mute"].waitToExist()
        XCTAssertFalse(pinned(app).contains("pinned-key.43"))
        XCTAssertTrue(pinned(app).contains("pinned-key.41"))
    }

    @MainActor
    func testACombinationIsPutTogetherOnScreenAndPressedFromTheToolbar() {
        let app = connect()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.openToolbarEditor()
        app.scrollEditor(to: app.buttons["record-shortcut"]).tap()
        XCTAssertFalse(app.buttons["add-shortcut"].waitToExist().isEnabled)
        app.buttons["record-option"].tap()
        app.buttons["record-command"].tap()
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
        app.typeFirstHardwareKey()
    }

    @MainActor
    func testACombinationIsRecordedFromAHardwareKeyboard() {
        let app = connect()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.openToolbarEditor()
        app.scrollEditor(to: app.buttons["record-shortcut"]).tap()
        let recorder = app.element("shortcut-recorder").waitToExist()
        for _ in 0..<3 {
            app.typeKey("j", modifierFlags: [.control, .shift])
            if recorder.waitForValue(containing: "Control-Shift-J", timeout: 4) { break }
        }
        XCTAssertTrue(recorder.waitForValue(containing: "Control-Shift-J", timeout: 1), "\(recorder.value ?? "")")
        // The system names a key without the Shift that is held.
        for _ in 0..<3 {
            app.typeKey("5", modifierFlags: [.control, .shift])
            if recorder.waitForValue(containing: "Control-Shift-5", timeout: 4) { break }
        }
        XCTAssertTrue(recorder.waitForValue(containing: "Control-Shift-5", timeout: 1), "\(recorder.value ?? "")")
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
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Remove'")).firstMatch.tap()
            app.buttons["Delete"].waitToExist().tap()
            XCTAssertTrue(row.waitForNonExistence(timeout: 5))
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
        app.scrollEditor(to: app.buttons["add-mute"]).tap()
        let first = app.scrollEditor(to: app.element("edit-key.41"), up: true)
        let added = app.element("edit-mute").waitToExist()
        XCTAssertGreaterThan(added.frame.minY, first.frame.minY)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Reorder' AND label CONTAINS 'Mute Sound'")).firstMatch.waitToExist()
            .press(forDuration: 0.6, thenDragTo: first)
        app.buttons["close-toolbar-editor"].tap()

        app.openToolbarEditor()
        XCTAssertLessThan(app.element("edit-mute").waitToExist().frame.minY, app.element("edit-key.41").waitToExist().frame.minY)
        app.buttons["close-toolbar-editor"].tap()
        XCTAssertTrue(app.buttons["close-toolbar-editor"].waitForNonExistence(timeout: 5))
        if app.buttons["pinned-keys"].exists { app.buttons["pinned-keys"].tap() }
        app.buttons["pinned-mute"].waitToExist()
        let shown = pinned(app)
        XCTAssertEqual(shown.firstIndex(of: "pinned-mute").map { $0 + 1 }, shown.firstIndex(of: "pinned-key.41"), "\(shown)")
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
        XCTAssertGreaterThan(strip.frame.height, strip.frame.width)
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
