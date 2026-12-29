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
        XCTAssertTrue(picture.label.contains("App Switcher") && picture.label.contains("Trackpad"), picture.label)
        keep("preview")
        for dx in [0.1, 0.3, 0.5, 0.7, 0.9] { picture.coordinate(withNormalizedOffset: CGVector(dx: dx, dy: 0.5)).tap() }
        picture.press(forDuration: 1)
        back(from: "Preview", app)
        app.buttons["close-toolbar-editor"].tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 0 key presses, 0 clicks"), "\(app.remoteDisplay.value ?? "")")
    }

    @MainActor
    func testPreviewUsesTheKeyboardRowThatOpenedTheEditor() {
        let app = connect(extra: ["-toolbar.pinned.mac", "(\"key.41\", \"key.43\")"])
        app.showInputPanel("System Keyboard")
        let row = app.element("keyboard-accessory").waitToExist()
        XCTAssertFalse(row.buttons["pinned-keys"].exists)
        openEditor(app)
        app.buttons["preview-toolbar"].tap()
        let picture = app.element("toolbar-picture").waitToExist()
        XCTAssertTrue(picture.label.contains("Hide Keyboard"), picture.label)
        XCTAssertFalse(picture.label.contains("Shortcuts"), picture.label)
        picture.tap()
        picture.press(forDuration: 1)
        back(from: "Preview", app)
        app.buttons["close-toolbar-editor"].tap()
        XCTAssertFalse(row.waitToExist().buttons["pinned-keys"].exists)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 0 key presses, 0 clicks"))
    }

    /// It would have to be recorded again, so taking it off is asked about.
    @MainActor
    func testRemovingARecordingAsksFirst() {
        let app = connect(extra: ["-toolbar.pinned.mac", "(\"key.41\", \"\(recorded)\", \"key.104\", \"key.14\")"])
        openEditor(app)
        for id in [recorded, "key.104", "key.14"] { // A chord, F13 and K.
            let row = app.element("edit-\(id)").waitToExist()
            func askToRemove() {
                row.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).withOffset(CGVector(dx: 28, dy: 0)).tap()
                app.buttons["Delete"].waitToExist().tap()
            }
            askToRemove()
            app.alerts["Remove Shortcut?"].waitToExist().buttons["Cancel"].tap()
            XCTAssertTrue(row.waitForExistence(timeout: 5))
            askToRemove()
            app.alerts["Remove Shortcut?"].waitToExist().buttons["Remove"].tap()
            XCTAssertTrue(row.waitForNonExistence(timeout: 5))
        }
    }

    /// Shown before it is added, under whichever name it has.
    @MainActor
    func testWhatIsPinnedIsMarkedAmongWhatCanBeAdded() {
        let app = connect()
        openEditor(app)
        app.buttons["add-to-toolbar"].waitToExist().tap()
        let escape = app.buttons["add-key.41"].waitToExist()
        XCTAssertFalse(escape.isEnabled)
        XCTAssertEqual(escape.value as? String, "Already pinned")
        XCTAssertTrue(app.buttons["add-key.44"].isEnabled)
        keep("add")
    }

    @MainActor
    func testHoldingAPinnedKeyEditsTheToolbarAndPressesNothing() {
        let app = connect()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        pinnedZone(app).press(forDuration: 1.2)
        app.buttons["close-toolbar-editor"].waitToExist()

        add("files", named: "Files", app)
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
        openEditor(app)
        keep("omarchy-editor")
        record(app)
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

    @MainActor
    func testChoosingNothingLeavesTheDesktopBesideExpandAndCanBeReset() {
        let app = connect()
        pinnedZone(app).press(forDuration: 1)
        keep(collapsed: "nothing", app)
        app.buttons["close-toolbar-editor"].tap()
        app.buttons["collapse-controls"].waitToExist().tap()
        let expand = app.buttons["expand-controls"].waitToExist()
        XCTAssertFalse(app.buttons["show-system-keyboard"].exists)
        let strip = app.element("control-strip")
        strip.waitForFrame("one button") { $0.width <= 45 && $0.height <= 45 }
        expand.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(CGVector(dx: -40, dy: 0)).tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 clicks"))
        expand.tap()
        pinnedZone(app).press(forDuration: 1)
        app.buttons["close-toolbar-editor"].waitToExist()
        reset(app)
        app.buttons["close-toolbar-editor"].tap()
        app.buttons["collapse-controls"].waitToExist().tap()
        expand.waitToExist()
        app.buttons["show-system-keyboard"].waitToExist()
    }

    @MainActor
    func testTheKeptTrackpadCanOpenAndCloseWithTheToolbarFolded() {
        let app = connect()
        pinnedZone(app).press(forDuration: 1)
        keep(collapsed: "panel.trackpad", app)
        app.buttons["close-toolbar-editor"].tap()
        app.buttons["collapse-controls"].waitToExist().tap()
        app.buttons["expand-controls"].waitToExist()
        let trackpad = app.buttons["show-trackpad"].waitToExist()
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
    func testAnOverflowedRecordingCanBePressedAndHeldBesideExpand() {
        let keys = ((4..<30).filter { $0 != 14 }.map { "recorded.option+command.\($0)" } + [recorded])
            .map { "\"\($0)\"" }.joined(separator: ", ")
        let app = connect(extra: ["-toolbar.pinned.mac", "(\(keys))", "-toolbar.kept.mac", "pinned.\(recorded)"])
        app.buttons["pinned-keys"].waitToExist()
        XCTAssertFalse(app.buttons["pinned-\(recorded)"].exists)
        app.buttons["collapse-controls"].tap()
        app.buttons["expand-controls"].waitToExist()
        let button = app.buttons["pinned-\(recorded)"].waitToExist()
        XCTAssertEqual(button.label, "Option-Command-K")
        button.tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 3 key presses, 0 clicks"))
        button.press(forDuration: 1)
        app.buttons["close-toolbar-editor"].waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 3 key presses, 0 clicks"))
    }

    @MainActor
    func testADisabledButtonCanStillBeHeldToChangeTheChoice() {
        let app = connect(extra: ["-toolbar.pinned.mac", "(\"curtain\")", "-toolbar.kept.mac", "pinned.curtain"])
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.buttons["collapse-controls"].tap()
        app.buttons["expand-controls"].waitToExist()
        let curtain = app.buttons["pinned-curtain"].waitToExist()
        XCTAssertFalse(curtain.isEnabled)
        curtain.press(forDuration: 1)
        app.element("keep-when-collapsed").waitToExist()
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
        XCTAssertEqual(expand.frame, original)
        zoom.tap()
        XCTAssertEqual(zoom.value as? String, value)
    }

    @MainActor
    func testAViewOnlySessionKeepsOnlyExpand() {
        let app = XCUIApplication.minibook(extra: ["-toolbar.kept.mac", "more"])
        app.makeViewOnly("Studio Mac")
        app.buttons["computer-Studio Mac"].tap()
        app.remoteDisplay.waitToExist(30)
        app.buttons["collapse-controls"].waitToExist().tap()
        app.buttons["expand-controls"].waitToExist()
        XCTAssertFalse(app.buttons["more-menu"].exists)
        app.element("control-strip").waitForFrame("one button") { $0.width <= 45 && $0.height <= 45 }
    }

    @MainActor
    func testTheToolbarCanBeEmptiedAndReset() {
        let app = connect()
        openEditor(app)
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
        openEditor(app)
        reset(app)
        app.scrollEditor(to: app.element("edit-key.41"), up: true)
        app.buttons["close-toolbar-editor"].tap()
        pinnedZone(app).waitToExist()
    }

    @MainActor
    func testACommandMovedToTheFrontStaysThere() {
        let app = connect()
        openEditor(app)
        add("files", named: "Files", app)
        let first = app.scrollEditor(to: app.element("edit-key.41"), up: true)
        let added = app.element("edit-files").waitToExist()
        XCTAssertGreaterThan(added.frame.minY, first.frame.minY)
        func handle(_ name: String) -> XCUICoordinate {
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Reorder \(name)")).firstMatch.waitToExist()
                .coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        }
        handle("Files").press(forDuration: 1, thenDragTo: handle("Escape").withOffset(CGVector(dx: 0, dy: -12)),
                              withVelocity: .slow, thenHoldForDuration: 0.6)
        // A drag that did not take is told apart from an order that was not kept.
        let deadline = Date().addingTimeInterval(5)
        var places = (files: added.frame.minY, escape: first.frame.minY)
        var isLast = false
        // One look can take longer than the wait, so there is always one more after it.
        while places.files >= places.escape, !isLast {
            isLast = Date() >= deadline
            Thread.sleep(forTimeInterval: 0.1)
            places = (added.frame.minY, first.frame.minY)
        }
        XCTAssertLessThan(places.files, places.escape, "the drag did not move Files above Escape")
        app.buttons["close-toolbar-editor"].tap()

        openEditor(app)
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

    /// Over the Mac keyboard a laptop row this wide has the switch for the preview of a pressed key.
    @MainActor
    func testThePreviewOfALaptopRowHasTheCharacterPreview() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "A phone that does not unfold has no laptop row this wide")
        let app = XCUIApplication.minibook(autoConnect: true, extra: ["-MiniBookFoldOverride", "docked"])
        app.remoteDisplay.waitToExist(30)
        app.element("laptop-controls").waitToExist()
        for (panel, isShown) in [("show-mac-keyboard", true), ("expand-trackpad", false)] {
            app.buttons[panel].waitToExist().tap()
            let toggle = app.switches["toggle-key-preview"]
            if isShown { toggle.waitToExist() } else { XCTAssertTrue(toggle.waitForNonExistence(timeout: 5)) }
            openEditor(app)
            app.buttons["preview-toolbar"].waitToExist().tap()
            let picture = app.element("toolbar-picture").waitToExist()
            XCTAssertEqual(picture.label.contains("Character Preview"), isShown, picture.label)
            keep("preview-laptop-\(isShown)")
            back(from: "Preview", app)
            app.buttons["close-toolbar-editor"].waitToExist().tap()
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
