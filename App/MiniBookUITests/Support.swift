// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later
// Modified 2026-12-12. Test the laptop deck and session controls.

import UIKit
import XCTest

extension XCUIApplication {
    /// Launches MiniBook in UI-test mode (seeded in-memory library, simulated back end, no animations).
    /// `nudgesToolbar`: elsewhere its keys keep still, for the taps on them.
    static func minibook(scenario: String? = nil, autoConnect: Bool = false, nudgesToolbar: Bool = false, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        var arguments = ["-MiniBookUITestMode"]
        if let scenario { arguments += ["-MiniBookScenario", scenario] }
        if autoConnect { arguments.append("-MiniBookAutoConnect") }
        if !nudgesToolbar { arguments += ["-toolbar.nudges", "3"] }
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
        if identifier == "compose-text" { return tapPinnedKey("composeText") }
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

    /// Shows the whole toolbar if it is small. Folded like a laptop it always is whole.
    func showControls() {
        if wait(2, until: { let look = self.lookAtToolbar(); return look.isLaptopRow || look.has("collapse-controls") }) { return }
        buttons["expand-controls"].waitToExist().tap()
        buttons["collapse-controls"].waitToExist()
    }

    /// Holds the toolbar's handle and takes it to the middle of `edge`, and waits until it is there.
    func moveToolbar(to edge: ScreenEdge, height: CGFloat = 0.5, file: StaticString = #filePath, line: UInt = #line) {
        let handle = buttons["collapse-controls"].exists ? buttons["collapse-controls"] : buttons["expand-controls"].waitToExist(file: file, line: line)
        let screen = remoteDisplay.frame
        let (x, y): (CGFloat, CGFloat) = switch edge {
        case .left: (0.04, height)
        case .right: (0.96, height)
        case .top: (0.5, 0.06)
        case .bottom: (0.5, 0.95)
        }
        handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: Self.toolbarHold, thenDragTo: remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)), withVelocity: .default, thenHoldForDuration: 0.2)
        element("control-strip").waitForFrame("at the \(edge)", file: file, line: line) {
            switch edge {
            case .left: $0.height > $0.width && $0.midX < screen.midX
            case .right: $0.height > $0.width && $0.midX > screen.midX
            case .top: $0.width > $0.height && $0.midY < screen.midY
            case .bottom: $0.width > $0.height && $0.midY > screen.midY
            }
        }
    }

    enum ScreenEdge { case left, right, top, bottom }

    /// Longer than the handle needs, for a simulator that is late.
    static let toolbarHold: TimeInterval = 0.8

    /// The panels in the toolbar's order, which is that of the list too.
    enum Panel: Int {
        case desktop, keyboard, trackpad

        fileprivate var identifiers: [String] {
            switch self {
            case .desktop: ["show-apps", "show-workspaces"]
            case .keyboard: ["show-system-keyboard", "show-mac-keyboard"]
            case .trackpad: ["show-trackpad", "expand-trackpad"]
            }
        }
        fileprivate var titles: [String] {
            switch self {
            case .desktop: ["Apps", "Workspaces"]
            case .keyboard: ["System Keyboard", "Keyboard"]
            case .trackpad: ["Trackpad"]
            }
        }
    }

    /// The toolbar, or a laptop's row, in one look at the screen, so that nothing changes between two questions about it.
    /// Only for deciding what to do next. After an action it takes a new look.
    struct ToolbarLook {
        fileprivate var controls: [String: any XCUIElementSnapshot] = [:]
        fileprivate(set) var isLaptopRow = false

        func has(_ identifier: String) -> Bool { controls[identifier] != nil }

        /// The panel's own button, on a toolbar long enough for one each.
        fileprivate func ownButton(of panel: Panel) -> String? { panel.identifiers.first(where: has) }

        func isOpen(_ panel: Panel) -> Bool {
            if let own = ownButton(of: panel) { return controls[own]?.isSelected == true }
            guard let folded = controls["panels"] else { return false }
            return folded.isSelected && panel.titles.contains(folded.label)
        }
    }

    func lookAtToolbar() -> ToolbarLook {
        var look = ToolbarLook()
        let bar = descendants(matching: .any).matching(NSPredicate(format: "identifier IN {'control-strip', 'laptop-controls'}")).firstMatch
        // It can be drawn anew between the two.
        guard bar.exists, let root = (try? bar.snapshot()) ?? (try? bar.snapshot()) else { return look }
        look.isLaptopRow = root.identifier == "laptop-controls"
        func note(_ part: any XCUIElementSnapshot) {
            // The outer one speaks for a button of the system's inside it.
            if part.elementType == .button, !part.identifier.isEmpty, look.controls[part.identifier] == nil { look.controls[part.identifier] = part }
            part.children.forEach(note)
        }
        note(root)
        return look
    }

    /// The panel's own button, on a toolbar long enough for one each.
    func ownButton(of panel: Panel) -> XCUIElement? { lookAtToolbar().ownButton(of: panel).map { buttons[$0] } }

    func isOpen(_ panel: Panel) -> Bool { lookAtToolbar().isOpen(panel) }

    /// Presses a panel's button, or takes the panel from the list of the one button for all of them. An open one closes.
    func press(_ panel: Panel, isCancelled: Bool = false, file: StaticString = #filePath, line: UInt = #line) {
        // They can be folding as the session starts.
        var look = lookAtToolbar()
        _ = wait(30) {
            if look.has("panels") || look.ownButton(of: panel) != nil { return true }
            look = self.lookAtToolbar()
            return false
        }
        if let own = look.ownButton(of: panel), !isCancelled { return buttons[own].tap() }
        guard let folded = look.controls["panels"] else { return XCTFail("The toolbar has no button for \(panel)", file: file, line: line) }
        if panel.titles.contains(folded.label), !isCancelled { return buttons["panels"].tap() }
        slideOverPanels(to: panel, isCancelled: isCancelled)
    }

    /// An app of the Mac's, on the Apps page or in the row on top of every panel.
    func macApp(_ id: String) -> XCUIElement {
        buttons.matching(NSPredicate(format: "identifier IN %@", ["app-\(id)", "row-app-\(id)"])).firstMatch
    }

    /// In the panel, or in Full View where the panel is too short for it.
    var workspaceMap: XCUIElement {
        descendants(matching: .any).matching(NSPredicate(format: "identifier IN {'workspace-map', 'full-page-content'}")).firstMatch
    }

    func openWorkspaceMap(file: StaticString = #filePath, line: UInt = #line) {
        press(.desktop, file: file, line: line)
        showWorkspaceMap(file: file, line: line)
    }

    /// From its panel: a question closes Full View.
    func showWorkspaceMap(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(wait(10) { self.workspaceMap.exists || self.buttons["full-page"].exists }, file: file, line: line)
        if !workspaceMap.exists {
            // The panel may still be on its way up.
            let full = buttons["full-page"], screen = windowFrame
            full.waitForFrame("at rest") { screen.contains($0) }
            full.tap()
        }
        workspaceMap.waitToExist(file: file, line: line)
    }

    /// Holds the one button for all of the panels, slides to `panel` in its list and lets go, or lets go far from it.
    func slideOverPanels(to panel: Panel, isCancelled: Bool = false) {
        let button = buttons["panels"].waitToExist(), at = button.frame, bar = element("control-strip").frame, screen = remoteDisplay.frame
        // The list keeps out from under the title.
        let title = buttons["title-connection"], start = (title.exists ? title.frame.maxY : screen.minY) + 8
        let row: CGFloat = 46, size = CGSize(width: 190, height: 3 * row + 12), below = 6 + row * (CGFloat(panel.rawValue) + 0.5)
        let end: CGPoint
        if bar.height > bar.width {
            let top = min(max(at.midY - size.height / 2, start), screen.maxY - size.height)
            end = CGPoint(x: bar.midX > screen.midX ? bar.minX - size.width / 2 : bar.maxX + size.width / 2, y: top + below)
        } else {
            let top = bar.midY > screen.midY ? bar.minY - 8 - size.height : bar.maxY + 8
            end = CGPoint(x: min(max(at.midX, screen.minX + size.width / 2), screen.maxX - size.width / 2), y: top + below)
        }
        let finger = button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let away = CGVector(dx: screen.midX - at.midX, dy: (bar.midY > screen.midY ? -1 : 1) * 320)
        finger.press(forDuration: 0.6, thenDragTo: finger.withOffset(isCancelled ? away : CGVector(dx: end.x - at.midX, dy: end.y - at.midY)),
                    withVelocity: .slow, thenHoldForDuration: 0.3)
    }

    func disconnectSession() {
        openMoreRows()
        buttons["disconnect"].tap()
    }

    /// A tile of the open More, scrolled into view.
    func menuItem(_ title: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        // A key pinned to the toolbar can have the same name. What stands under an item is in its label too.
        let row = buttons.matching(NSPredicate(format: "(label == %@ OR label BEGINSWITH %@) AND NOT identifier BEGINSWITH 'pinned-'", title, title + ", ")).firstMatch
        return moreRow(row, file: file, line: line)
    }

    /// Opens a panel, or with "Hidden" closes the open one.
    func showInputPanel(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        // One that is small has the panels' button by default.
        var look = lookAtToolbar()
        if !look.has("panels") {
            showControls()
            look = lookAtToolbar()
        }
        let panels: [Panel] = [.desktop, .keyboard, .trackpad]
        guard title != "Hidden" else {
            if let open = panels.first(where: look.isOpen) { press(open, file: file, line: line) }
            XCTAssertTrue(wait(5) {
                let now = self.lookAtToolbar()
                // One without its buttons says nothing about the panels.
                return panels.allSatisfy { (now.has("panels") || now.ownButton(of: $0) != nil) && !now.isOpen($0) }
            }, "a panel is still open", file: file, line: line)
            return
        }
        let panel: Panel
        switch title {
        case "System Keyboard":
            // Where MiniBook's own keyboard is the usual one, iOS's is in the button's menu.
            if chooseKeyboard("iOS Keyboard") { look = lookAtToolbar() }
            panel = .keyboard
        case "Trackpad": panel = .trackpad
        case "Desktop": panel = .desktop
        default: return XCTFail("Unknown panel \(title)", file: file, line: line)
        }
        if !look.isOpen(panel) { press(panel, file: file, line: line) }
        XCTAssertTrue(wait(5) { self.isOpen(panel) }, "\(title) did not open", file: file, line: line)
        if panel == .trackpad { element("deck-trackpad").waitToExist(file: file, line: line) }
    }

    /// Holds the keyboard's button for its menu, on a screen with room for MiniBook's own keyboard. False on any other.
    @discardableResult
    func chooseKeyboard(_ title: String, file: StaticString = #filePath, line: UInt = #line) -> Bool {
        let look = lookAtToolbar()
        guard !look.isLaptopRow, look.has("show-mac-keyboard") || UIDevice.current.userInterfaceIdiom == .pad && look.has("show-system-keyboard") else { return false }
        buttons[look.has("show-mac-keyboard") ? "show-mac-keyboard" : "show-system-keyboard"].press(forDuration: 1)
        let choice = buttons[title].waitToExist(file: file, line: line)
        choice.tap()
        XCTAssertTrue(choice.waitForNonExistence(timeout: 5), file: file, line: line)
        return true
    }

    /// The tip about the handle comes before any other of the toolbar's.
    func closeHandleTip() {
        guard staticTexts["Tap to shrink. Hold to move."].waitForExistence(timeout: 5) else { return }
        element("TipView").buttons["Close"].tap()
        _ = staticTexts["Tap to shrink. Hold to move."].waitForNonExistence(timeout: 5)
    }

    func wait(_ timeout: TimeInterval, until isTrue: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !isTrue() {
            if Date() > deadline { return false }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return true
    }

    /// One of the toolbar's keys by its identifier, scrolled into view, or in the grid of a toolbar that has them in one button.
    @discardableResult
    func toolbarKey(_ identifier: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let strip = element("toolbar-key-strip"), key = element(identifier)
        guard strip.exists else {
            // In the grid a modifier has the identifier of a pinned one.
            let inGrid = element(identifier.hasPrefix("toolbar-") ? identifier.replacing("toolbar-", with: "pinned-modifier.") : identifier)
            if !element("shortcut-pages").exists { buttons["pinned-keys"].waitToExist(file: file, line: line).tap() }
            element("shortcut-pages").waitToExist(file: file, line: line)
            return inGrid.waitToExist(file: file, line: line)
        }
        key.waitToExist(file: file, line: line)
        for _ in 0..<30 {
            let area = strip.frame, now = key.frame
            if area.insetBy(dx: -1, dy: -1).contains(now) { return key }
            let isVertical = area.height > area.width
            let away = isVertical ? area.midY - now.midY : area.midX - now.midX
            let most = (isVertical ? area.height : area.width) * 0.35, step = min(max(away, -most), most)
            let middle = strip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            func at(_ part: CGFloat) -> XCUICoordinate { middle.withOffset(isVertical ? CGVector(dx: 0, dy: step * part) : CGVector(dx: step * part, dy: 0)) }
            at(-1).press(forDuration: 0.05, thenDragTo: at(1), withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        noteWhatShows(["toolbar-key-strip", identifier, "control-strip"])
        XCTFail("Could not scroll the whole \(identifier) key into view", file: file, line: line)
        return key
    }

    /// A key of the grid's other pages.
    func showKeyboardKey(_ name: String, on page: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        if !element("shortcut-pages").exists { toolbarKey("pinned-keys", file: file, line: line).tap() }
        buttons[page == "Function Keys" ? "F1–F12" : page].waitToExist(file: file, line: line).tap()
        let key = buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'pinned-key.' AND label == %@", name)).firstMatch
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
        key.waitForFrame("between the grid's header and its pages", file: file, line: line) {
            $0.minY >= top && $0.maxY <= bottom
        }
        XCTAssertTrue(key.isHittable, file: file, line: line)
        return key
    }

    /// Closes the grid of keys with a tap on the desktop.
    func closeKeys(file: StaticString = #filePath, line: UInt = #line) {
        guard element("shortcut-pages").exists else { return }
        let isBarAtBottom = element("control-strip").frame.midY > remoteDisplay.frame.midY
        remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: isBarAtBottom ? 0.08 : 0.6)).tap()
        XCTAssertTrue(element("shortcut-pages").waitForNonExistence(timeout: 5), file: file, line: line)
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

    /// Waits for what the simulated Mac copies as it connects to reach this device's clipboard. To
    /// the app that is its own clipboard, which it pastes without iOS asking.
    func waitForTheMacsCopy(file: StaticString = #filePath, line: UInt = #line) {
        let landed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in UIPasteboard.general.hasStrings }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [landed], timeout: 15), .completed, "nothing reached the clipboard", file: file, line: line)
    }

    /// Opens where `item` is and gives it back, ready to be tapped: Paste's own list, which a hold opens.
    @discardableResult
    func openPaste(_ item: PasteItem, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        showControls()
        buttons["paste-menu"].waitToExist(file: file, line: line).press(forDuration: 0.8)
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

    static var isOnDuo: Bool { ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] == "iPhone19,4" }

    /// Skips the rest of a test, from its first hardware key on, where no app ever gets one. Later
    /// simulators have to show for themselves whether they still lose them.
    func requireHardwareKeys() throws {
        if #available(iOS 27.2, *) { return }
        try XCTSkipIf(Self.isOnDuo, "The iPhone Duo simulator (iOS 27.1) gives apps no hardware keys from a test. What came before them passed.")
    }

    /// XCTest's `typeKey` sends no Escape, Return or Delete at all, here or on Apple's simulator, and reports nothing.
    func pressEscape(file: StaticString = #filePath, line: UInt = #line) { pressHardwareKey(0x29, file: file, line: line) }

    /// A key of a hardware keyboard by its HID usage, as XCTest presses a device's buttons. It does not wait for the app to idle.
    func pressHardwareKey(_ usage: UInt32, file: StaticString = #filePath, line: UInt = #line) {
        typealias Make = @convention(c) (AnyClass, Selector, UInt32, UInt32, TimeInterval) -> AnyObject
        typealias Perform = @convention(c) (AnyObject, Selector, AnyObject, UnsafeMutablePointer<NSError?>?) -> Bool
        let device = XCUIDevice.shared
        let make = NSSelectorFromString("deviceEventWithPage:usage:duration:"), perform = NSSelectorFromString("performDeviceEvent:error:")
        guard let event = NSClassFromString("XCDeviceEvent"), let maker = class_getClassMethod(event, make), device.responds(to: perform) else {
            return XCTFail("This XCTest cannot press a key", file: file, line: line)
        }
        let press = unsafeBitCast(method_getImplementation(maker), to: Make.self)(event, make, 0x07, usage, 0.02)
        var error: NSError?
        let isDone = unsafeBitCast(device.method(for: perform), to: Perform.self)(device, perform, press, &error)
        XCTAssertTrue(isDone, "the key was not pressed: \(error?.localizedDescription ?? "")", file: file, line: line)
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

    /// Yes to the question before Login Password, which it takes after a moment.
    func typeLoginPassword() {
        let type = buttons["login-password-type"].waitToExist()
        Thread.sleep(forTimeInterval: 0.6)
        type.tap()
    }

    /// Closes More with its button, and Paste's menu with a tap beside it, which does nothing else.
    func closeMore() {
        let more = element("more-panel")
        if more.exists {
            buttons["more-menu"].waitToExist().tap()
            XCTAssertTrue(more.waitForNonExistence(timeout: 5))
            return
        }
        let isBarAtBottom = element("control-strip").frame.midY > windowFrame.midY
        remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: isBarAtBottom ? 0.2 : 0.9)).tap()
        XCTAssertTrue(pasteItem(.other).waitForNonExistence(timeout: 5))
    }

    /// Leaves full screen from More.
    func exitFullScreen() {
        tapSessionControl("exit-full-screen")
        buttons["title-connection"].waitToExist()
    }

    // A hidden navigation bar can still be in the hierarchy. Its title is a button or static text.
    var sessionTitle: XCUIElement {
        // XCTest finds no navigation bar on an open Duo.
        if Self.isOnDuo, !navigationBars.firstMatch.exists { return buttons["title-connection"] }
        return navigationBars.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Studio Mac")).firstMatch
    }

    /// Presses one of the toolbar's pinned keys, on the toolbar itself or in the grid.
    func tapPinnedKey(_ id: String) { toolbarKey("pinned-\(id)").tap() }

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
        for _ in 0..<30 {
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
    /// app that has just opened can take a minute to answer at all.
    @discardableResult
    func waitForRemoteDisplay(containing text: String, timeout: TimeInterval = 60) -> Bool {
        remoteDisplay.waitForValue(containing: text, timeout: timeout)
    }

    /// What reached the computer comes to `text`, and nothing is added to it: a stray click or key can come a moment late.
    /// Any check that something was not sent is one of these. One look would pass before the click has come.
    func expectRemoteDisplay(staysAt text: String, _ message: String = "", timeout: TimeInterval = 15, for seconds: TimeInterval = 1,
                             file: StaticString = #filePath, line: UInt = #line) {
        let isThere = remoteDisplay.waitForValue(containing: text, timeout: timeout)
        let stays = isThere && remoteDisplay.stays(for: seconds) { (remoteDisplay.value as? String)?.contains(text) == true }
        XCTAssertTrue(stays, "\(message) \(isThere ? "it was" : "it is not") “\(text)”, now: \(remoteDisplay.value ?? "")", file: file, line: line)
    }
}

/// XCTest's own waits pause for a second before their first look, and most of the time what they wait for is there already.
/// These look at once and then ten times a second. In this target they take the place of XCTest's, by having their names.
extension XCUIElement {
    @nonobjc func waitForExistence(timeout: TimeInterval) -> Bool { poll(timeout) { exists } }

    /// True at once for what was never there: a check that something went needs one before it that it came.
    @nonobjc func waitForNonExistence(timeout: TimeInterval) -> Bool { poll(timeout) { !exists } }

    @nonobjc func wait<Value: Equatable>(for property: KeyPath<XCUIElement, Value>, toEqual value: Value, timeout: TimeInterval) -> Bool {
        poll(timeout) { exists && self[keyPath: property] == value }
    }

    /// Whether something is so now and at every look for about a second.
    func stays(for seconds: TimeInterval = 1, _ isTrue: () -> Bool) -> Bool { !poll(seconds) { !isTrue() } }

    /// The last look begins no earlier than the time is up, as one look can take the whole wait on a busy Mac.
    private func poll(_ timeout: TimeInterval, _ isTrue: () -> Bool) -> Bool {
        let deadline = Date(timeIntervalSinceNow: timeout)
        while true {
            let isLast = Date() >= deadline
            if isTrue() { return true }
            if isLast { return false }
            Thread.sleep(forTimeInterval: 0.1)
        }
    }

    /// Typing goes to it.
    var hasFocus: Bool { exists && (value(forKey: "hasKeyboardFocus") as? Bool) == true }

    /// Waits until the element's accessibility value contains `text`.
    @discardableResult
    func waitForValue(containing text: String, timeout: TimeInterval = 15) -> Bool {
        poll(timeout) { exists && (value as? String)?.contains(text) == true }
    }

    /// Waits until the element's accessibility value is exactly `text`, as what was typed can take a moment to show.
    func waitForValue(_ text: String, timeout: TimeInterval = 5) -> Bool {
        poll(timeout) { exists && value as? String == text }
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

    /// Where it is once it has stopped moving, to compare with later. While a panel opens, it can still be on its way.
    func frameAtRest(file: StaticString = #filePath, line: UInt = #line) -> CGRect {
        waitForFrame("at rest", file: file, line: line) { !$0.isEmpty }
        return frame
    }

    /// Taps it once it has stopped moving. A tap at where it was a moment ago, as while its panel comes up, is lost.
    func tapAtRest(file: StaticString = #filePath, line: UInt = #line) {
        waitToExist(file: file, line: line)
        waitForFrame("at rest", file: file, line: line) { !$0.isEmpty }
        tap()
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
