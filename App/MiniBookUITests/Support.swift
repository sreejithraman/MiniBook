// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later
// Modified 2026-12-12. Test the laptop deck and session controls.

import UIKit
import XCTest

extension XCUIApplication {
    /// Launches MiniBook in UI-test mode (seeded in-memory library, simulated back end, no animations).
    static func minibook(scenario: String? = nil, autoConnect: Bool = false, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        var arguments = ["-MiniBookUITestMode"]
        if let scenario { arguments += ["-MiniBookScenario", scenario] }
        if autoConnect { arguments.append("-MiniBookAutoConnect") }
        if let appearance = ProcessInfo.processInfo.environment["MINIBOOK_SCREENSHOT_APPEARANCE"] {
            arguments += ["-MiniBookAppearance", appearance]
        }
        app.launchArguments = arguments + extra
        app.launch()
        return app
    }

    /// An element by accessibility identifier, whatever its type.
    func element(_ identifier: String) -> XCUIElement {
        descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    var remoteDisplay: XCUIElement { element("remote-display") }

    /// An iPad can have an empty window before the app's own.
    var windowFrame: CGRect {
        windows.allElementsBoundByIndex.map(\.frame).max { $0.width * $0.height < $1.width * $1.height } ?? .zero
    }

    /// The Mac can fit at the same zoom in both orientations. Check the app window itself.
    func turnToLandscape() -> Bool {
        XCUIDevice.shared.orientation = .landscapeLeft
        let deadline = Date().addingTimeInterval(20)
        repeat {
            let size = windowFrame.size
            if size.width > size.height { return true }
            Thread.sleep(forTimeInterval: 0.5)
        } while Date() < deadline
        return false
    }

    /// Answers iOS's "Allow Paste?" if it comes up (the clipboard was set by another app).
    func allowPasteIfAsked() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for allow in [buttons["Allow Paste"], springboard.buttons["Allow Paste"]] where allow.waitForExistence(timeout: 4) {
            allow.tap()
            return
        }
    }

    /// A session command can be on the toolbar or inside More, depending on the available space.
    func tapSessionControl(_ identifier: String) {
        showControls()
        if identifier == "open-files", buttons["transfer-indicator"].exists {
            buttons["transfer-indicator"].tap()
            return
        }
        if buttons[identifier].exists, !buttons["disconnect"].exists {
            buttons[identifier].tap()
        } else {
            openMoreRows()
            tapMoreRow(buttons[identifier])
        }
    }

    /// The displays are in the title bar, and in More while that is hidden.
    func openDisplays() {
        let title = buttons["title-displays"]
        if title.exists, title.isHittable { title.tap() } else { tapSessionControl("view-menu") }
        element("session-displays").waitToExist()
    }

    /// A row of the displays. What stands under its title is in its label too.
    func displayRow(_ title: String) -> XCUIElement {
        element("session-displays").buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", title, title + ", ")).firstMatch
    }

    /// Shows the other display in a window of its own (iPad).
    func openDisplayWindow() {
        openDisplays()
        buttons["open-display-window"].waitToExist().tap()
    }

    /// Opens the control strip if it is folded into its handle.
    func showControls() {
        // With a panel up its Hide button is where the handle is otherwise.
        if element("laptop-controls").exists || buttons["accessory-dismiss"].exists || buttons["hide-panel"].exists { return }
        if buttons["move-toolbar"].exists || buttons["collapse-controls"].waitForExistence(timeout: 2) { return }
        buttons["expand-controls"].waitToExist().tap()
        buttons["collapse-controls"].waitToExist()
    }

    /// A toolbar in the Duo column can fold into a handle only after it leaves the column.
    func floatToolbarIfInColumn() {
        let move = buttons["move-toolbar"]
        if move.exists {
            move.tap()
            buttons["Move Down"].firstMatch.waitToExist().tap()
            buttons["collapse-controls"].waitToExist()
        }
    }

    func disconnectSession() {
        showControls()
        openMoreRows()
        buttons["disconnect"].tap()
    }

    /// A row of the open More, scrolled between its title and its footer.
    func menuItem(_ title: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        // A key pinned to the toolbar can have the same name. What stands under an item is in its label too.
        let row = buttons.matching(NSPredicate(format: "(label == %@ OR label BEGINSWITH %@) AND NOT identifier BEGINSWITH 'pinned-'", title, title + ", ")).firstMatch
        return moreRow(row, file: file, line: line)
    }

    /// The selected button switches its panel off. Its neighbour switches directly to the other one.
    func showInputPanel(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        let dismiss = buttons["accessory-dismiss"]
        if dismiss.exists {
            if title == "System Keyboard" { return }
            dismiss.tap()
            XCTAssertTrue(dismiss.waitForNonExistence(timeout: 5), file: file, line: line)
            if title == "Hidden" { return }
        }
        showControls()
        let keyboard = buttons["show-system-keyboard"].waitToExist()
        let trackpad = buttons["show-trackpad"].waitToExist()
        switch title {
        case "System Keyboard":
            if !keyboard.isSelected { keyboard.tap() }
            dismiss.waitToExist()
            return
        case "Trackpad": if !trackpad.isSelected { trackpad.tap() }
        case "Hidden":
            if keyboard.isSelected { keyboard.tap() }
            if trackpad.isSelected { trackpad.tap() }
        default: XCTFail("Unknown panel \(title)", file: file, line: line)
        }
        XCTAssertFalse(keyboard.isSelected, file: file, line: line)
        XCTAssertEqual(trackpad.isSelected, title == "Trackpad", file: file, line: line)
    }

    /// The phone's shared row keeps the keyboard in place and puts the other keys in Shortcuts.
    func showKeyboardKey(_ name: String, on page: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let key: XCUIElement
        if element("shared-keys").exists || element("shortcut-pages").exists {
            if !element("shortcut-pages").exists {
                element("keyboard-accessory").buttons["pinned-keys"].waitToExist(file: file, line: line).tap()
            }
            buttons[page == "Function Keys" ? "F1–F12" : page].waitToExist(file: file, line: line).tap()
            key = buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'pinned-key.' AND label == %@", name)).firstMatch
            // A partially visible key can be hittable even with its center behind the picker.
            let pages = element("shortcut-pages").waitToExist(file: file, line: line)
            let top = buttons["edit-from-shortcuts"].frame.maxY
            let bottom = pages.frame.minY
            if key.waitToExist(file: file, line: line).frame.maxY > bottom {
                let origin = pages.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
                let start = origin.withOffset(CGVector(dx: 0, dy: (top - bottom) * 0.35))
                let end = origin.withOffset(CGVector(dx: 0, dy: (top - bottom) * 0.75))
                start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
            }
            key.waitForFrame("between the Shortcuts header and page picker", file: file, line: line) {
                $0.minY >= top && $0.maxY <= bottom
            }
        } else {
            showAccessoryPage(page)
            key = element("key-\(name)")
        }
        XCTAssertTrue(key.waitToExist(file: file, line: line).isHittable, file: file, line: line)
        return key
    }

    func showAccessoryPage(_ title: String) {
        let functions = buttons["accessory-page-functionKeys"]
        if title == "Function Keys", functions.exists, functions.isHittable {
            functions.tap()
            return
        }
        buttons["more-menu"].waitToExist().tap()
        buttons[title].waitToExist().tap()
    }

    /// For a failure whose cause is not known: which of these are on screen, where, and what the session says of itself.
    /// Never what was typed.
    func noteWhatShows(_ identifiers: [String]) {
        guard let root = try? snapshot() else { return XCTContext.runActivity(named: "On screen: no answer") { _ in } }
        var notes: [String] = []
        func look(at element: XCUIElementSnapshot) {
            if identifiers.contains(element.identifier) {
                notes.append("\(element.identifier) \(element.frame)\(element.isSelected ? " selected" : "")\(element.isEnabled ? "" : " disabled")")
            }
            if element.identifier == "remote-display", let value = element.value as? String {
                notes.append("session \(["High Performance", "has keyboard focus", "no keyboard focus"].filter(value.contains))")
            }
            element.children.forEach(look)
        }
        look(at: root)
        XCTContext.runActivity(named: "On screen in \(root.frame): \(notes.joined(separator: ", "))") { _ in }
    }

    func revealAccessoryKey(_ identifier: String, scrollingBack: Bool = false,
                            file: StaticString = #filePath, line: UInt = #line) {
        let key = element(identifier)
        let row = element("keyboard-key-scroll").waitToExist()
        for attempt in 0...4 {
            if key.exists, row.frame.insetBy(dx: -1, dy: -1).contains(key.frame), key.isHittable { return }
            guard attempt < 4 else { break }
            if scrollingBack { row.swipeRight() } else { row.swipeLeft() }
        }
        noteWhatShows(["keyboard-key-scroll", identifier, "modifier-command", "key-Escape", "key-Right Arrow", "accessory-page-functionKeys"])
        XCTFail("Could not scroll the whole \(identifier) key into view", file: file, line: line)
    }

    /// Waits for what the simulated Mac copies as it connects to reach this device's clipboard. To
    /// the app that is its own clipboard, which it pastes without iOS asking.
    func waitForTheMacsCopy(file: StaticString = #filePath, line: UInt = #line) {
        let landed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in UIPasteboard.general.hasStrings }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [landed], timeout: 15), .completed, "nothing reached the clipboard", file: file, line: line)
    }

    /// Opens where `item` is and gives it back, ready to be tapped: Paste's menu on a toolbar with room for one,
    /// and otherwise More, where the passwords have a page of their own.
    @discardableResult
    func openPaste(_ item: PasteItem, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        showControls()
        if buttons["paste-menu"].exists {
            buttons["paste-menu"].tap()
            return pasteItem(item).waitToExist(file: file, line: line)
        }
        guard item != .clipboard else {
            openMoreRows(file: file, line: line)
            return moreRow(buttons["more-paste"], file: file, line: line)
        }
        openPasswordsInMore(file: file, line: line)
        return pasteItem(item).waitToExist(file: file, line: line)
    }

    /// More has the passwords whether or not the toolbar has Paste.
    func openPasswordsInMore(file: StaticString = #filePath, line: UInt = #line) {
        openMoreRows(file: file, line: line)
        tapMoreRow(buttons["paste-password-menu"], file: file, line: line)
        pasteItem(.other).waitToExist(file: file, line: line)
    }

    enum PasteItem: String {
        case clipboard = "paste-clipboard", login = "paste-login-password", other = "paste-password"
    }

    /// An item of Paste's menu, or a password on More's page. One that cannot be used has the reason in its label.
    func pasteItem(_ item: PasteItem) -> XCUIElement {
        buttons[item.rawValue].firstMatch
    }

    enum RowPanel: Int { case desktop, keyboard, trackpad }

    /// Holds the panels' button on the row above the keyboard, slides to `panel` and lets go. A row with a button for
    /// each starts from the keyboard's. One button for both opens as the last of the three, and the others are before it.
    /// `isCancelled`: goes on well above the row before letting go.
    func slideKeyboardRow(to panel: RowPanel, isRightToLeft: Bool = false, isCancelled: Bool = false, file: StaticString = #filePath, line: UInt = #line) {
        let row = element("keyboard-accessory").waitToExist(file: file, line: line)
        let (keyboard, trackpad) = (row.buttons["show-system-keyboard"], row.buttons["show-trackpad"])
        let hasBoth = keyboard.exists && trackpad.exists
        let button = keyboard.exists ? keyboard : trackpad.waitToExist(file: file, line: line)
        let steps = panel.rawValue - (hasBoth ? RowPanel.keyboard : .trackpad).rawValue
        let start = button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = start.withOffset(CGVector(dx: CGFloat(steps) * (hasBoth ? button.frame.width : 44) * (isRightToLeft ? -1 : 1), dy: isCancelled ? -140 : 0))
        start.press(forDuration: 0.6, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
    }

    static var isOnDuo: Bool { ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] == "iPhone19,4" }

    /// Skips the rest of a test, from its first hardware key on, where no app ever gets one. Later
    /// simulators have to show for themselves whether they still lose them.
    func requireHardwareKeys() throws {
        if #available(iOS 27.2, *) { return }
        try XCTSkipIf(Self.isOnDuo, "The iPhone Duo simulator (iOS 27.1) gives apps no hardware keys from a test. What came before them passed.")
    }

    /// Types a plain "b" at the remote computer and makes sure it arrived. The simulators lose the
    /// first hardware key after a launch (the first ⌘ combination on iOS 26.1), so the key is pressed
    /// again until one gets through. Afterwards the session has seen exactly one key press.
    func typeFirstHardwareKey(file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<3 {
            typeKey("b", modifierFlags: [])
            if waitForRemoteDisplay(containing: "typed “b”", timeout: 4) { return }
        }
        XCTFail("no hardware key reached the remote display: \(remoteDisplay.value ?? "")", file: file, line: line)
    }

    /// Presses one of the app's own ⌘ combinations until `element` appears, up to three times: the
    /// simulators lose a hardware key now and then, most often the first after a launch. Only for
    /// combinations iOS has no use of its own for (iOS takes a lost ⌘, to open the Settings app),
    /// and that open something: pressed again, a toggle would undo itself.
    func typeKey(_ key: String, modifierFlags: XCUIElement.KeyModifierFlags, until element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<3 {
            typeKey(key, modifierFlags: modifierFlags)
            if element.waitForExistence(timeout: 5) { return }
        }
        XCTFail("\(element) did not appear after pressing the keys three times", file: file, line: line)
    }

    /// Dismisses iOS's "Save Password?" offer, if it appears after a sign-in form. It covers the app
    /// and takes every touch until answered; whether it appears depends on the simulator's AutoFill
    /// state. It is in the app's hierarchy, or on older systems SpringBoard's.
    func answerSavePasswordPrompt() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let candidates = [buttons["Not Now"], springboard.buttons["Not Now"]]
        // It can come several seconds after the form, so both places are watched all along.
        let deadline = Date.now + 10
        var offered = candidates.first { $0.exists }
        while offered == nil, .now < deadline {
            Thread.sleep(forTimeInterval: 0.3)
            offered = candidates.first { $0.exists }
        }
        guard let notNow = offered else { return }
        // The button exists while the sheet is still sliding in, and a tap then is lost (seen on the
        // iPhone 17 simulator, iOS 27): tap until the sheet has gone.
        for _ in 0..<4 where notNow.exists {
            notNow.tap()
            if notNow.waitForNonExistence(timeout: 3) { break }
        }
        // The sheet keeps taking touches until its dismissal has finished.
        Thread.sleep(forTimeInterval: 0.8)
    }

    /// Enters full screen from More, which hides the title bar. A session in a window has none of its
    /// own: `ifOffered` leaves it as it is, and the answer says so.
    @discardableResult
    func enterFullScreen(ifOffered: Bool = false) -> Bool {
        showControls()
        openMoreRows()
        let enter = buttons["enter-full-screen"]
        if ifOffered, !enter.waitForExistence(timeout: 5) {
            closeMore()
            return false
        }
        tapMoreRow(enter)
        XCTAssertTrue(sessionTitle.waitForNonExistence(timeout: 5))
        // A real computer has another title, so More says too.
        openMoreRows()
        buttons["exit-full-screen"].waitToExist()
        closeMore()
        return true
    }

    /// A tap on the picture beside More's menu or Paste's closes it, and does nothing else. iOS gives
    /// one on a button to the button too. The app's own frame is upright on an open iPhone Duo held
    /// sideways, so the tap is placed on the picture. There a toolbar down the right side has its menu
    /// open where the tap would be, so it goes to the left. A sheet at its full height, or on another page, has
    /// its own way out.
    func closeMore() {
        let sheet = element("more-sheet")
        if sheet.exists, !buttons["close-more"].exists || sheet.frame.height > windowFrame.height * 0.75 {
            if !buttons["close-more"].exists { buttons["BackButton"].firstMatch.tap() }
            buttons["close-more"].waitToExist().tap()
            XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
            return
        }
        let more = buttons["more-menu"], isAtRight = more.exists && more.frame.midX > remoteDisplay.frame.midX
        remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: isAtRight ? 0.03 : 0.97, dy: isAtRight ? 0.5 : 0.2)).tap()
        XCTAssertTrue(buttons["Compose Text…"].firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(pasteItem(.other).waitForNonExistence(timeout: 5))
    }

    /// Leaves full screen from More.
    func exitFullScreen() {
        tapSessionControl("exit-full-screen")
        navigationBars.firstMatch.waitToExist()
    }

    // A hidden navigation bar can still be in the hierarchy. Its title is a button or static text.
    var sessionTitle: XCUIElement {
        navigationBars.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Studio Mac")).firstMatch
    }

    /// Presses one of the toolbar's pinned keys, on the toolbar itself or behind Keys.
    func tapPinnedKey(_ id: String) {
        let key = buttons["pinned-\(id)"]
        if !key.exists { buttons["pinned-keys"].waitToExist().tap() }
        key.waitToExist().tap()
    }

    /// Sets a computer in the library to be only watched.
    func makeViewOnly(_ name: String) {
        buttons["computer-\(name)"].waitToExist().press(forDuration: 1.0)
        buttons["Edit"].waitToExist().tap()
        element("address").waitToExist()
        let connection = staticTexts["Connection"]
        for _ in 0..<4 where !connection.exists || !connection.isHittable { slideList(from: 0.7, to: 0.35) }
        connection.waitToExist().tap()
        // On an iPad's short sheet the form has not made it until it is near.
        let viewOnly = switches["View Only"]
        for _ in 0..<4 where !viewOnly.waitForExistence(timeout: 1) || !viewOnly.isHittable { slideList(from: 0.7, to: 0.35) }
        viewOnly.switches.firstMatch.tap()
        XCTAssertEqual(viewOnly.value as? String, "1")
        let save = titleBarButton("Save")
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 5))
    }

    /// A button in the title bar of the sheet on screen. A closed iPhone Duo puts the bar away while a list
    /// scrolls down, until the list is pulled back a little.
    func titleBarButton(_ identifier: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let button = buttons[identifier]
        if !button.waitForExistence(timeout: 1) { slideList(from: 0.5, to: 0.56) }
        return button.waitToExist(file: file, line: line)
    }

    /// Slides a finger along the list on screen, slowly enough that it does not go on by itself.
    func slideList(from start: CGFloat, to end: CGFloat) {
        let list = collectionViews.firstMatch
        list.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: start))
            .press(forDuration: 0.02, thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: end)))
    }

    /// Scrolls the computer editor until all of a row is between its title bar and the end of its sheet. On an iPad a
    /// row that is partly below the sheet exists and counts as hittable, and a tap there goes to what is under it.
    @discardableResult
    func scrollComputerEditor(to row: XCUIElement, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let bar = navigationBars["Edit Computer"].waitToExist(file: file, line: line)
        // The library behind an iPad's sheet has a list of its own, of another width.
        func sheet() -> CGRect? {
            let title = bar.frame
            guard let list = collectionViews.allElementsBoundByIndex.map(\.frame).last(where: { abs($0.midX - title.midX) < 2 && abs($0.width - title.width) < 2 }) else { return nil }
            let bottom = keyboards.firstMatch.exists ? min(list.maxY, keyboards.firstMatch.frame.minY) : list.maxY
            return CGRect(x: list.minX, y: title.maxY, width: list.width, height: bottom - title.maxY)
        }
        for _ in 0..<12 {
            guard let area = sheet(), area.height > 0 else { break }
            if row.exists, area.insetBy(dx: -1, dy: -1).contains(row.frame), row.isHittable { return row }
            let isAbove = row.exists && row.frame.minY < area.minY
            // From the title bar, as the app's own frame can be upright on an iPhone Duo held sideways.
            let start = bar.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: area.width * 0.4, dy: area.midY - bar.frame.minY + area.height * (isAbove ? -0.15 : 0.15)))
            start.press(forDuration: 0.02, thenDragTo: start.withOffset(CGVector(dx: 0, dy: area.height * (isAbove ? 0.3 : -0.3))), withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        XCTFail("\(row) is not all in the editor: \(row.exists ? "\(row.frame)" : "it does not exist") in \(sheet().map { "\($0)" } ?? "no sheet")", file: file, line: line)
        return row
    }

    /// Opens a computer's Password Security, whose switches a closed iPhone Duo has below the screen's end.
    func openPasswordSecurity() {
        staticTexts["Password Security"].waitToExist().tap()
        let backups = switches["include-in-backups"]
        for _ in 0..<3 where !backups.waitForExistence(timeout: 1) || !backups.isHittable { slideList(from: 0.6, to: 0.4) }
        backups.waitToExist()
    }

    /// Opens the toolbar's editor from More.
    func openToolbarEditor() {
        showControls()
        openMoreRows()
        tapMoreRow(buttons["edit-toolbar"])
        buttons["close-toolbar-editor"].waitToExist()
    }

    /// Scrolls the toolbar's editor, or the page of it called `title`, until `element` is on screen.
    @discardableResult
    func scrollEditor(to element: XCUIElement, up: Bool = false, in title: String = "Edit Toolbar", file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let list = collectionViews.firstMatch.waitToExist()
        let bar = navigationBars[title]
        // A row under the title bar, or partly above the screen, can count as hittable too.
        func isShown() -> Bool { element.exists && element.frame.minY >= bar.frame.maxY && element.isHittable }
        for _ in 0..<40 {
            if isShown() { return element }
            // Off the rows' handles, which would take the finger.
            let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: up ? 0.3 : 0.75))
            start.press(forDuration: 0.02, thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: up ? 0.75 : 0.3)))
        }
        XCTAssertTrue(isShown(), "\(element) is not in the editor", file: file, line: line)
        return element
    }

    /// Waits until the remote display reports the given text in its accessibility value. On a busy Mac an
    /// app that has just opened can take a minute to answer at all. To check that a text does not come in
    /// time, use `remoteDisplay.waitForValue`: this looks once more when the time is up.
    @discardableResult
    func waitForRemoteDisplay(containing text: String, timeout: TimeInterval = 60) -> Bool {
        if remoteDisplay.waitForValue(containing: text, timeout: timeout) { return true }
        // One look can take the whole wait, and shows what was there when it began.
        return ((try? remoteDisplay.snapshot())?.value as? String)?.contains(text) ?? false
    }
}

extension XCUIElement {
    /// Waits until the element's accessibility value contains `text`.
    @discardableResult
    func waitForValue(containing text: String, timeout: TimeInterval = 15) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", text), object: self)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    /// Waits until the element's accessibility value is exactly `text`, as what was typed can take a moment to show.
    func waitForValue(_ text: String, timeout: TimeInterval = 5) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", text), object: self)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    /// Waits until the element is where `isThere` says and has stopped moving. What a finger moved
    /// springs to its place after the finger has lifted, later still on a busy Mac.
    func waitForFrame(_ place: String, timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line,
                      where isThere: (CGRect) -> Bool) {
        var last: CGRect?
        var reads = 0
        var isConfirming = false
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            let now = exists ? frame : nil
            if let now, now == last, isThere(now) { return }
            let previous = last
            last = now
            reads += 1
            Thread.sleep(forTimeInterval: 0.2)
            if Date() < deadline || reads < 2 { continue }
            // One read can take the whole wait. The first frame in place still gets one comparison.
            guard !isConfirming, let now, isThere(now), !(previous.map(isThere) ?? false) else { break }
            isConfirming = true
        }
        XCTFail("\(self) is not \(place): \(last.map { "\($0)" } ?? "gone")", file: file, line: line)
    }

    @discardableResult
    func waitToExist(_ timeout: TimeInterval = 15, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        XCTAssertTrue(waitForExistence(timeout: timeout), "\(self) did not appear", file: file, line: line)
        return self
    }

    /// The same, and one that does not come leaves a note of what is there instead.
    @discardableResult
    func waitToExist(in app: XCUIApplication, orNote identifiers: [String], file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let isThere = waitForExistence(timeout: 15)
        if !isThere { app.noteWhatShows(identifiers) }
        XCTAssertTrue(isThere, "\(self) did not appear", file: file, line: line)
        return self
    }
}
