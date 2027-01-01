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
        app.buttons["more-menu"].waitToExist(30)
        return app
    }

    /// One of the keys that can be chosen, scrolled into view.
    @MainActor
    private func pinnedKey(_ app: XCUIApplication, _ id: String = "system.spotlight") -> XCUIElement { app.toolbarKey("pinned-\(id)") }

    @MainActor
    private func pinned(_ app: XCUIApplication) -> [String] {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'pinned-' AND identifier != 'pinned-keys'"))
            .allElementsBoundByIndex.map(\.identifier)
    }

    @MainActor
    private func openEditor(_ app: XCUIApplication) {
        app.showControls()
        app.openMoreRows()
        app.tapMoreRow(app.buttons["edit-toolbar"])
        app.buttons["close-toolbar-editor"].waitToExist()
    }

    /// The system's own controls: the minus at the row's leading end, then its Delete.
    @MainActor
    private func remove(_ row: XCUIElement, _ app: XCUIApplication) {
        row.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).withOffset(CGVector(dx: 28, dy: 0)).tap()
        app.buttons["Delete"].waitToExist().tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 5))
    }

    /// Finds a command by its name on the page of those that can be added, and adds it.
    @MainActor
    private func add(_ id: String, named name: String, _ app: XCUIApplication) {
        app.buttons["add-to-toolbar"].waitToExist().tap()
        let search = app.searchFields.firstMatch.waitToExist()
        search.tap()
        search.typeText(name)
        app.buttons["add-\(id)"].waitToExist().tap()
        leaveSearch(app)
        app.element("edit-\(id)").waitToExist()
    }

    /// On a phone the field has the title bar while searching, and its Close gives back the way out. On an iPad the bar
    /// keeps Back above the field.
    @MainActor
    private func leaveSearch(_ app: XCUIApplication) {
        let bar = app.navigationBars["Add to Toolbar"]
        let (back, close) = (bar.buttons["BackButton"], app.buttons["Close"].firstMatch)
        let isEither = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in close.exists || back.exists }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [isEither], timeout: 10), .completed, "no way out of the search")
        if close.exists {
            close.tap()
            XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        }
        self.back(from: "Add to Toolbar", app)
    }

    @MainActor
    private func record(_ app: XCUIApplication) {
        app.buttons["add-to-toolbar"].waitToExist().tap()
        app.buttons["record-shortcut"].waitToExist().tap()
    }

    @MainActor
    private func keep(collapsed id: String, _ app: XCUIApplication) {
        app.element("keep-when-collapsed").waitToExist().tap()
        app.buttons["keep-\(id)"].waitToExist().tap()
        XCTAssertTrue(app.buttons["keep-\(id)"].isSelected)
        back(from: "When Collapsed", app)
    }

    @MainActor
    private func back(from title: String, _ app: XCUIApplication) {
        app.navigationBars[title].buttons.firstMatch.tap()
        app.buttons["close-toolbar-editor"].waitToExist()
    }

    /// A tap while the page before still slides away can miss.
    @MainActor
    private func closeEditor(_ app: XCUIApplication) {
        let close = app.buttons["close-toolbar-editor"]
        close.waitForFrame("at rest") { !$0.isEmpty }
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 10))
    }

    @MainActor
    private func reset(_ app: XCUIApplication) {
        let button = app.scrollEditor(to: app.buttons["reset-toolbar"])
        XCTAssertTrue(button.isEnabled)
        button.tap()
        let alert = app.alerts["Reset Toolbar for All Macs?"].waitToExist()
        alert.buttons["Reset Toolbar"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
        // The pins are back above it, and can have moved it out of an iPad's sheet.
        XCTAssertFalse(app.scrollEditor(to: button).isEnabled)
    }

    /// The eye shows what a change comes to, and nothing there or under it reaches the computer.
    @MainActor
    func testThePreviewSendsNothing() {
        let app = connect()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        openEditor(app)
        app.buttons["preview-toolbar"].tap()
        let picture = app.element("toolbar-picture").waitToExist()
        XCTAssertTrue((picture.label.contains("Trackpad") || picture.label.contains("Last Panel")) && picture.label.contains("More"), picture.label)
        keep("preview")
        for dx in [0.1, 0.3, 0.5, 0.7, 0.9] { picture.coordinate(withNormalizedOffset: CGVector(dx: dx, dy: 0.5)).tap() }
        picture.press(forDuration: 1)
        back(from: "Preview", app)
        app.buttons["close-toolbar-editor"].tap()
        app.expectRemoteDisplay(staysAt: " 0 key presses, 0 clicks")
    }

    /// It would have to be recorded again, so taking it off is asked about.
    @MainActor
    func testRemovingARecordingAsksFirst() {
        let app = connect(extra: ["-toolbar.pinned.mac", "(\"key.41\", \"\(recorded)\")"])
        openEditor(app)
        let row = app.element("edit-\(recorded)").waitToExist(), question = app.alerts["Remove Shortcut?"]
        for (answer, isKept) in [("Cancel", true), ("Remove", false)] {
            row.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).withOffset(CGVector(dx: 28, dy: 0)).tap()
            app.buttons["Delete"].waitToExist().tap()
            question.waitToExist().buttons[answer].tap()
            XCTAssertTrue(question.waitForNonExistence(timeout: 5))
            XCTAssertTrue(isKept ? row.waitForExistence(timeout: 5) : row.waitForNonExistence(timeout: 5), answer)
        }
    }

    @MainActor
    func testHoldingAPinnedKeyEditsTheToolbarAndPressesNothing() {
        let app = connect()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        // Under the editor its Close would still be found.
        app.closeHandleTip()
        pinnedKey(app).press(forDuration: 1.2)
        app.buttons["close-toolbar-editor"].waitToExist()

        // What is pinned is marked among what can be added.
        app.buttons["add-to-toolbar"].waitToExist().tap()
        let isPinned = app.buttons["add-key.40"].waitToExist()
        XCTAssertFalse(isPinned.isEnabled)
        XCTAssertEqual(isPinned.value as? String, "Already pinned")
        XCTAssertTrue(app.buttons["add-key.44"].isEnabled)
        back(from: "Add to Toolbar", app)
        add("files", named: "Files", app)
        // Escape and Tab always are on the toolbar, and not in the list.
        XCTAssertFalse(app.element("edit-key.41").exists || app.element("edit-key.43").exists)
        remove(app.element("edit-system.missionControl"), app)
        XCTAssertTrue(app.element("edit-files").exists)
        app.buttons["close-toolbar-editor"].tap()

        app.expectRemoteDisplay(staysAt: " 0 key presses")
        app.toolbarKey("pinned-files")
        XCTAssertFalse(pinned(app).contains("pinned-system.missionControl"))
        XCTAssertTrue(pinned(app).contains("pinned-key.41"))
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
        openEditor(app)
        record(app)
        XCTAssertFalse(app.buttons["add-shortcut"].waitToExist().isEnabled)
        app.element("record-option").tap()
        app.element("record-command").tap()
        app.element("shortcut-recorder").waitToExist().typeText("k")
        XCTAssertTrue(app.element("shortcut-recorder").waitForValue(containing: "Option-Command-K"))
        app.buttons["add-shortcut"].tap()
        app.element("edit-\(recorded)").waitToExist()
        app.buttons["close-toolbar-editor"].tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "has keyboard focus"))
        app.expectRemoteDisplay(staysAt: " 0 key presses")
        app.tapPinnedKey(recorded)
        app.expectRemoteDisplay(staysAt: " 3 key presses, 0 clicks")
        // The modifiers are up again: a key types.
        try app.requireHardwareKeys()
        app.typeFirstHardwareKey()
    }

    @MainActor
    func testACombinationIsRecordedFromAHardwareKeyboard() throws {
        let app = connect()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        openEditor(app)
        record(app)
        let recorder = app.element("shortcut-recorder").waitToExist()
        try app.requireHardwareKeys()
        // One look at a busy simulated iPad can take four seconds.
        for _ in 0..<3 {
            app.typeKey("j", modifierFlags: [.control, .shift])
            if recorder.waitForValue(containing: "Control-Shift-J", timeout: 15) { break }
        }
        XCTAssertTrue(recorder.waitForValue(containing: "Control-Shift-J"), "\(recorder.value ?? "")")
        // The system names a key without the Shift that is held.
        for _ in 0..<3 {
            app.typeKey("5", modifierFlags: [.control, .shift])
            if recorder.waitForValue(containing: "Control-Shift-5", timeout: 15) { break }
        }
        XCTAssertTrue(recorder.waitForValue(containing: "Control-Shift-5"), "\(recorder.value ?? "")")
        app.buttons["add-shortcut"].tap()
        app.element("edit-recorded.control+shift.34").waitToExist()
        XCTAssertTrue(app.buttons["close-toolbar-editor"].exists)
    }

    /// The menu of keys gives the keyboard back to the recorder. Leaving without adding gives it back to the session.
    @MainActor
    func testTheRecorderHasTheKeyboardAfterTheMenuAndTheSessionAfterTheRecorder() throws {
        let app = connect()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "has keyboard focus"))
        openEditor(app)
        record(app)
        let recorder = app.element("shortcut-recorder").waitToExist()
        // Its name, which is what opens it.
        app.buttons["choose-key"].waitToExist().coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).withOffset(CGVector(dx: 60, dy: 0)).tap()
        app.collectionViews.buttons["Escape"].firstMatch.waitToExist().tap()
        XCTAssertTrue(recorder.waitForValue(containing: "Escape"), "\(recorder.value ?? "")")
        try app.requireHardwareKeys()
        // Not tapped first, which would take the keyboard again.
        app.pressHardwareKey(0x0D)
        XCTAssertTrue(recorder.waitForValue("J"), "\(recorder.value ?? "")")

        app.navigationBars["Record Shortcut"].buttons.firstMatch.tap()
        app.buttons["record-shortcut"].waitToExist()
        XCTAssertTrue(recorder.waitForNonExistence(timeout: 5))
        app.navigationBars["Add to Toolbar"].buttons.firstMatch.tap()
        app.buttons["close-toolbar-editor"].waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "has keyboard focus"))
        app.typeFirstHardwareKey()
        app.expectRemoteDisplay(staysAt: "typed “b”, 1 key presses, 0 clicks")
    }

    /// Without the keyboard, by the iPad's own Hide key or by iOS itself, a hardware one goes on, and a tap brings it back.
    @MainActor
    func testHidingTheKeyboardLeavesTheRecorderTheHardwareKeys() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Only an iPad's keyboard has the key")
        let app = connect(), hide = app.keyboards.buttons["Hide keyboard"]
        openEditor(app)
        record(app)
        let recorder = app.element("shortcut-recorder").waitToExist()
        // With a hardware keyboard iOS may show only the bar, whose key does something else.
        XCTAssertTrue(app.wait(10) { app.keyboards.firstMatch.exists && app.keyboards.firstMatch.frame.height > 200 && hide.isHittable }, "no whole keyboard")
        // While it is still coming up a simulator does not say when the app is at rest, and XCTest waits a minute for that.
        Thread.sleep(forTimeInterval: 3)
        hide.tap()
        XCTAssertTrue(hide.waitForNonExistence(timeout: 5))
        // The recorder is not tapped: that would take the keyboard again.
        app.pressHardwareKey(0x0D)
        XCTAssertTrue(recorder.waitForValue("J"), "\(recorder.value ?? "")")
        XCTAssertFalse(hide.exists, "the keyboard came back by itself")
        recorder.tap()
        hide.waitToExist()
        recorder.typeText("k")
        XCTAssertTrue(recorder.waitForValue("K"), "\(recorder.value ?? "")")
    }

    @MainActor
    func testChoosingNothingLeavesTheDesktopBesideExpandAndCanBeReset() {
        let app = connect()
        pinnedKey(app).press(forDuration: 1)
        keep(collapsed: "nothing", app)
        closeEditor(app)
        app.buttons["collapse-controls"].waitToExist().tap()
        let expand = app.buttons["expand-controls"].waitToExist()
        let strip = app.element("control-strip")
        strip.waitForFrame("the handle alone") { $0.width <= 60 && $0.height <= 60 }
        XCTAssertFalse(app.buttons["panels"].exists)
        expand.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(CGVector(dx: -40, dy: 0)).tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 clicks"))
        expand.tap()
        pinnedKey(app).press(forDuration: 1)
        app.buttons["close-toolbar-editor"].waitToExist()
        reset(app)
        closeEditor(app)
        app.buttons["collapse-controls"].waitToExist().tap()
        expand.waitToExist()
        app.buttons["panels"].waitToExist()
    }

    @MainActor
    func testTheKeptTrackpadCanOpenAndCloseWithTheToolbarFolded() {
        let app = connect()
        pinnedKey(app).press(forDuration: 1)
        keep(collapsed: "panel.trackpad", app)
        closeEditor(app)
        app.buttons["collapse-controls"].waitToExist().tap()
        app.buttons["expand-controls"].waitToExist()
        let trackpad = app.buttons["show-trackpad"].waitToExist()
        // The whole toolbar has one of its own until it has gone.
        XCTAssertTrue(app.wait(5) { app.buttons.matching(identifier: "show-trackpad").count == 1 })
        XCTAssertEqual(trackpad.label, "Trackpad")
        trackpad.tap()
        app.element("deck-trackpad").waitToExist()
        XCTAssertTrue(trackpad.isSelected)
        trackpad.tap()
        XCTAssertTrue(app.element("deck-trackpad").waitForNonExistence(timeout: 5))
        app.buttons["expand-controls"].waitToExist().tap()
        app.buttons["collapse-controls"].waitToExist()
    }

    @MainActor
    func testKeptZoomStillSlidesWithoutMovingTheHandle() {
        let app = connect(extra: ["-toolbar.kept.mac", "zoom"])
        app.buttons["collapse-controls"].tap()
        let expand = app.buttons["expand-controls"].waitToExist()
        let zoom = app.element("zoom").waitToExist()
        let original = expand.frame
        let value = zoom.value as? String
        let start = zoom.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.5, thenDragTo: start.withOffset(CGVector(dx: 100, dy: 0)))
        XCTAssertNotEqual(zoom.value as? String, value)
        let now = expand.frame
        XCTAssertTrue(now.insetBy(dx: -0.5, dy: -0.5).contains(original) && original.insetBy(dx: -0.5, dy: -0.5).contains(now), "\(now) \(original)")
        zoom.tap()
        XCTAssertEqual(zoom.value as? String, value)
    }

    @MainActor
    func testTheToolbarCanBeEmptiedAndReset() {
        let app = connect(extra: ["-toolbar.pinned.mac", "(\"system.missionControl\")"])
        openEditor(app)
        let rows = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'edit-'"))
        remove(app.element("edit-system.missionControl").waitToExist(), app)
        XCTAssertFalse(rows.firstMatch.exists)
        closeEditor(app)
        app.toolbarKey("pinned-key.41")
        XCTAssertFalse(app.buttons["pinned-system.missionControl"].exists)
        app.closeKeys()
        // With nothing left to hold, More still has the way back.
        openEditor(app)
        reset(app)
        app.scrollEditor(to: app.element("edit-system.spotlight"), up: true)
        closeEditor(app)
        pinnedKey(app).waitToExist()
    }

    @MainActor
    func testACommandMovedToTheFrontStaysThere() {
        let app = connect()
        app.closeHandleTip()
        openEditor(app)
        add("files", named: "Files", app)
        let first = app.scrollEditor(to: app.element("edit-key.40"), up: true)
        let added = app.element("edit-files").waitToExist()
        XCTAssertGreaterThan(added.frame.minY, first.frame.minY)
        func handle(_ name: String) -> XCUICoordinate {
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Reorder \(name)")).firstMatch.waitToExist()
                .coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        }
        handle("Files").press(forDuration: 1, thenDragTo: handle("Return").withOffset(CGVector(dx: 0, dy: -12)),
                              withVelocity: .slow, thenHoldForDuration: 0.6)
        // A drag that did not take is told apart from an order that was not kept.
        let deadline = Date().addingTimeInterval(5)
        var places = (files: added.frame.minY, first: first.frame.minY)
        var isLast = false
        // One look can take longer than the wait, so there is always one more after it.
        while places.files >= places.first, !isLast {
            isLast = Date() >= deadline
            Thread.sleep(forTimeInterval: 0.1)
            places = (added.frame.minY, first.frame.minY)
        }
        XCTAssertLessThan(places.files, places.first, "the drag did not move Files above Return")
        app.buttons["close-toolbar-editor"].tap()

        openEditor(app)
        XCTAssertLessThan(app.element("edit-files").waitToExist().frame.minY, app.element("edit-key.40").waitToExist().frame.minY)
        closeEditor(app)
        app.toolbarKey("pinned-files")
        let shown = pinned(app)
        XCTAssertEqual(shown.firstIndex(of: "pinned-files").map { $0 + 1 }, shown.firstIndex(of: "pinned-key.40"), "\(shown)")
    }

    /// Behind the Keys button a held key repeats, as above the keyboard, and a tapped one is pressed once.
    @MainActor
    func testAKeyOfTheToolbarRepeatsWhileHeld() throws {
        let app = connect(extra: ["-toolbar.pinned.mac", "(\"key.42\")"])
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 0 key presses"))
        let delete = app.toolbarKey("pinned-key.42")
        delete.tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 1 key presses"), "\(app.remoteDisplay.value ?? "")")
        delete.press(forDuration: 2)
        func presses() -> Int {
            (app.remoteDisplay.value as? String)?.firstMatch(of: /(\d+) key presses/).flatMap { Int($0.1) } ?? 0
        }
        let held = presses()
        XCTAssertGreaterThan(held, 5, "it doesn't repeat")
        // It stops with the finger, and the key is there for the next one.
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(presses(), held)
        XCTAssertTrue(delete.isHittable)
    }

    /// In High Performance the computer's screen cannot be hidden, and that is all there is to hold.
    @MainActor
    func testAKeyThatCannotBeUsedCanStillBeHeld() {
        let app = connect(extra: ["-toolbar.pinned.mac", "(\"curtain\")", "-toolbar.kept.mac", "pinned.curtain"])
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        let curtain = app.buttons["pinned-curtain"].waitToExist()
        XCTAssertFalse(curtain.isEnabled, "VoiceOver says it is dimmed")
        curtain.press(forDuration: 1.2)
        app.buttons["close-toolbar-editor"].waitToExist()
        closeEditor(app)
        // Beside the handle of a small toolbar as well, where that changes what is kept there.
        app.buttons["collapse-controls"].waitToExist().tap()
        app.buttons["expand-controls"].waitToExist()
        XCTAssertFalse(curtain.waitToExist().isEnabled)
        curtain.press(forDuration: 1.2)
        app.element("keep-when-collapsed").waitToExist()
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
        app.expectRemoteDisplay(staysAt: " 0 key presses")
        // A key sent late by the hold would make it two.
        key.tap()
        app.expectRemoteDisplay(staysAt: " 1 key presses")
        // The buttons keep their size and stay inside the toolbar.
        let bar = app.element("control-strip").frame.insetBy(dx: -0.5, dy: -0.5)
        for id in ["pinned-key.40", "more-menu", "paste-menu", "collapse-controls"] {
            let frame = app.buttons[id].waitToExist().frame
            XCTAssertTrue(bar.contains(frame) && max(frame.width, frame.height) >= 43.5, "\(id) \(frame) in \(bar)")
        }
    }

    @MainActor
    func testVoiceOverHasANameForEverythingInTheEditor() throws {
        let app = connect()
        openEditor(app)
        try app.performAccessibilityAudit(for: [.sufficientElementDescription, .trait, .hitRegion])
        record(app)
        app.element("shortcut-recorder").waitToExist()
        try app.performAccessibilityAudit(for: [.sufficientElementDescription, .trait]) { issue in
            // The system's keyboard is not this test's.
            issue.element.map { app.keyboards.firstMatch.frame.contains($0.frame) } ?? false
        }
    }
}
