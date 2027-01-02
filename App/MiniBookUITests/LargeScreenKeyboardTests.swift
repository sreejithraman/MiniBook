// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// MiniBook's own keyboard on an iPad or an open iPhone Duo. Which screens have it, and where everything goes on them, is
/// `SessionLayoutTests`' and `KeyboardChoiceTests`'.
final class LargeScreenKeyboardTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    override func tearDown() { XCUIDevice.shared.orientation = .portrait }

    @MainActor
    private func launch(_ scenario: String? = nil, extra: [String] = []) throws -> XCUIApplication {
        let app = XCUIApplication.minibook(scenario: scenario, autoConnect: true, extra: extra)
        app.remoteDisplay.waitToExist(30)
        let screen = app.windowFrame.size
        try XCTSkipUnless(min(screen.width, screen.height) >= 600, "needs an iPad or an open iPhone Duo")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        return app
    }

    /// An open iPhone Duo is on its side in what an iPad calls portrait.
    @MainActor
    private func turn(_ app: XCUIApplication, upright: Bool) throws {
        let isThere = { (app.windowFrame.height > app.windowFrame.width) == upright }
        for orientation in [XCUIDevice.shared.orientation, .portrait, .landscapeRight, .landscapeLeft] where !isThere() {
            XCUIDevice.shared.orientation = orientation
            _ = app.wait(6, until: isThere)
        }
        try XCTSkipUnless(isThere(), "the interface did not rotate on this device")
        // iOS takes no touches until the turn is over.
        Thread.sleep(forTimeInterval: 2)
    }

    private func settle() { Thread.sleep(forTimeInterval: 0.8) }

    /// One tap for each panel, and upright neither the toolbar nor the desktop moves.
    @MainActor
    func testTheKeyboardAndTheTrackpadAreOneTapApart() throws {
        let app = try launch()
        try turn(app, upright: true)
        let keyboard = app.buttons["show-mac-keyboard"].waitToExist(), trackpad = app.buttons["show-trackpad"].waitToExist()
        keyboard.tap()
        app.element("mac-keyboard").waitToExist()
        XCTAssertFalse(app.keyboards.firstMatch.exists, "iOS's keyboard came up as well")
        settle()
        let strip = app.element("control-strip").frame, picture = app.element("remote-picture").frame
        for _ in 0..<2 {
            trackpad.tap()
            app.element("deck-trackpad").waitToExist()
            XCTAssertTrue(app.element("mac-keyboard").waitForNonExistence(timeout: 5))
            settle()
            XCTAssertEqual(app.element("control-strip").frame, strip)
            XCTAssertEqual(app.element("remote-picture").frame, picture)
            keyboard.tap()
            app.element("mac-keyboard").waitToExist()
            settle()
            XCTAssertEqual(app.element("control-strip").frame, strip)
            XCTAssertEqual(app.element("remote-picture").frame, picture)
        }
        for key in ["h", "i"] { app.element("mac-key-\(key)").tap() }
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “hi”"))
        keyboard.tap()
        XCTAssertTrue(app.element("mac-keyboard").waitForNonExistence(timeout: 5))
        app.expectRemoteDisplay(staysAt: "2 key presses, 0 clicks")
    }

    /// A keyboard that is closing takes no new touch.
    @MainActor
    func testAKeyTouchedAsTheKeyboardClosesSendsNothing() throws {
        let app = try launch(extra: ["-MiniBookPanelsCloseLate"])
        let keyboard = app.buttons["show-mac-keyboard"].waitToExist()
        keyboard.tap()
        // Away from where the toolbar goes, so that a finger that comes too late clicks on the desktop.
        let key = app.element("mac-key-t").waitToExist()
        settle()
        let place = key.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        keyboard.tap()
        XCTAssertTrue(key.exists, "the keyboard had gone before the touch")
        place.press(forDuration: 14)
        XCTAssertTrue(app.element("mac-keyboard").waitForNonExistence(timeout: 5))
        app.expectRemoteDisplay(staysAt: "typed “”, 0 key presses, 0 clicks, 0 secondary clicks")
        // The next time it is open the first key works.
        keyboard.tap()
        key.waitToExist()
        settle()
        key.tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “t”, 1 key presses"), "\(app.remoteDisplay.value ?? "")")
    }

    /// Upright the row on top of the trackpad is the keyboard's, Escape first, and stays still as they are switched.
    @MainActor
    func testTheRowOnTopStaysStillAndHasEscapeInBothPanels() throws {
        let app = try launch("omarchy")
        try turn(app, upright: true)
        app.press(.keyboard)
        app.element("mac-keyboard").waitToExist()
        settle()
        func row() -> [String: CGRect] {
            Dictionary(app.element("workspace-strip").buttons.allElementsBoundByIndex.map { ($0.identifier, $0.frame) }) { one, _ in one }
        }
        let onKeyboard = row()
        XCTAssertTrue(onKeyboard["strip-escape"] != nil && onKeyboard["workspace-1"] != nil, "\(onKeyboard)")
        app.press(.trackpad)
        app.element("deck-trackpad").waitToExist()
        settle()
        XCTAssertEqual(row(), onKeyboard)
        app.buttons["strip-escape"].tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 1 key presses, 0 clicks"))
        app.press(.keyboard)
        app.element("mac-keyboard").waitToExist()
        settle()
        XCTAssertEqual(row(), onKeyboard)
        app.buttons["strip-escape"].tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 2 key presses, 0 clicks"))
        // Beside the desktop there is no room for it.
        try turn(app, upright: false)
        app.press(.trackpad)
        app.element("deck-trackpad").waitToExist()
        settle()
        XCTAssertFalse(app.buttons["strip-escape"].exists)
    }

    /// More workspaces than fit: the row scrolls between Escape and the window buttons, with part of the next one in view,
    /// and the one on screen comes into view.
    @MainActor
    func testTenWorkspacesScrollBetweenEscapeAndTheWindowButtons() throws {
        let app = try launch("omarchy-ten")
        try turn(app, upright: true)
        app.press(.keyboard)
        app.buttons["strip-show-windows"].tapAtRest()
        app.buttons["Trust"].firstMatch.waitToExist().tap()
        app.buttons["workspace-10"].waitToExist()
        settle()
        let escape = app.buttons["strip-escape"], end = app.buttons["strip-fullScreen"], menu = app.buttons["strip-menu"]
        let (first, last) = (escape.frame, end.frame)
        func current(_ number: Int) -> CGRect { app.staticTexts["workspace-\(number)"].waitToExist().frame }
        XCTAssertTrue(current(1).minX > first.maxX)
        for button in [escape, end, app.buttons["strip-close"], menu] { XCTAssertTrue(button.isHittable && button.frame.width >= 43.5 && button.frame.height >= 43.5) }
        if app.buttons["workspace-10"].frame.maxX > last.minX {
            app.buttons["workspace-4"].swipeLeft()
            settle()
            XCTAssertLessThanOrEqual(app.buttons["workspace-10"].frame.maxX, last.minX)
        }
        XCTAssertEqual(escape.frame, first)
        XCTAssertEqual(end.frame, last)
        app.buttons["workspace-8"].tap()
        settle()
        let eighth = current(8)
        XCTAssertTrue(eighth.minX > first.maxX && eighth.maxX < last.minX, "\(eighth)")
        // At each end the button that is cut off there shows by more than its edge.
        let others = (1...10).filter { $0 != 8 }.map { app.buttons["workspace-\($0)"].frame }
        for (edge, isStart) in [(first.maxX + 4, true), (last.minX - 4, false)] {
            guard let cut = others.first(where: { $0.minX < edge - 1 && $0.maxX > edge + 1 }) else { continue }
            XCTAssertGreaterThan(isStart ? cut.maxX - edge : edge - cut.minX, 8, "\(cut)")
        }
        app.press(.trackpad)
        app.element("deck-trackpad").waitToExist()
        settle()
        XCTAssertEqual(current(8), eighth)
    }

    /// A Mac's row of apps is there with the keyboard and the trackpad: upright over Escape and the function keys, and on its
    /// side in their place, as an Omarchy desktop's workspaces.
    @MainActor
    func testAMacsRowOfAppsStaysStill() throws {
        let app = try launch("mac-apps")
        try turn(app, upright: true)
        app.press(.desktop)
        app.buttons["apps-show"].tapAtRest()
        app.buttons["Trust"].firstMatch.waitToExist().tap()
        let mail = app.element("row-app-com.apple.mail").waitToExist(), escape = app.buttons["strip-escape"]
        func places() -> [CGRect] { ["row-app-com.apple.mail", "row-app-com.apple.Safari", "control-strip", "remote-picture"].map { app.element($0).waitToExist().frame } }
        app.press(.keyboard)
        XCTAssertGreaterThan(app.element("mac-key-escape").waitToExist().frame.minY, mail.frame.minY)
        settle()
        let onKeyboard = places()
        app.press(.trackpad)
        app.element("deck-trackpad").waitToExist()
        settle()
        XCTAssertEqual(places(), onKeyboard)
        XCTAssertFalse(escape.exists)
        let handle = app.element("bottom-panel-handle").waitToExist()
        XCTAssertTrue(handle.isHittable)
        XCTAssertGreaterThanOrEqual(handle.frame.minY, mail.frame.maxY)
        XCTAssertLessThanOrEqual(handle.frame.maxY, app.element("deck-trackpad").frame.minY)

        try turn(app, upright: false)
        XCTAssertTrue(mail.waitToExist().isHittable && !escape.exists)
        app.press(.keyboard)
        app.element("mac-keyboard").waitToExist()
        settle()
        XCTAssertTrue(mail.exists && mail.isHittable)
        XCTAssertFalse(app.element("mac-key-escape").exists || app.element("mac-key-f1").exists)
        XCTAssertLessThanOrEqual(escape.frame.maxX, app.element("row-app-com.apple.finder").frame.minX)
        escape.tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 1 key presses, 0 clicks"))
    }

    /// Brightness, Dictation and Do Not Disturb are in Shortcuts, which stays open for another step of brightness.
    @MainActor
    func testTheMacsOwnKeysAreInShortcuts() throws {
        let app = try launch("mac-apps")
        app.press(.keyboard)
        app.toolbarKey("pinned-keys").tap()
        app.buttons["F1–F12"].waitToExist().tap()
        let up = app.buttons["pinned-macBook.brightnessUp"].waitToExist()
        for count in 1...2 {
            up.tap()
            XCTAssertTrue(app.waitForRemoteDisplay(containing: " \(count) key presses"))
            XCTAssertTrue(up.exists)
        }
        app.buttons["pinned-macBook.doNotDisturb"].tap()
        XCTAssertTrue(up.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 3 key presses"))
    }

    /// The key is called what it sends, until fn is used up.
    @MainActor
    func testFnNamesTheKeysByWhatTheySend() throws {
        let app = try launch()
        app.press(.keyboard)
        let digit = app.element("mac-key-digit1").waitToExist()
        XCTAssertEqual(digit.label, "1")
        app.element("modifier-function").tap()
        XCTAssertTrue(digit.wait(for: \.label, toEqual: "F1", timeout: 5))
        XCTAssertEqual(app.element("mac-key-upArrow").label, "Page Up")
        digit.tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 1 key presses"))
        XCTAssertTrue(digit.wait(for: \.label, toEqual: "1", timeout: 5))
    }

    /// The first keyboard has a switch beside the toolbar. It changes the keyboard where it is, sends nothing to the
    /// computer and moves nothing. Closed without Done it comes back once.
    @MainActor
    func testTheFirstKeyboardOffersTheOther() throws {
        // A simulator can count as having a hardware keyboard, with which there is no switch.
        let app = try launch(extra: ["-MiniBookAccessories", "none"])
        try turn(app, upright: true)
        let offer = app.element("keyboard-switch"), ours = app.buttons["keyboard-switch-minibook"], theirs = app.buttons["keyboard-switch-ios"]
        let handleTip = app.staticTexts["Tap to shrink. Hold to move."]
        XCTAssertFalse(offer.exists)
        app.press(.keyboard)
        offer.waitToExist()
        settle()
        XCTAssertTrue(ours.isSelected && !theirs.isSelected)
        XCTAssertFalse(handleTip.exists)
        let picture = app.element("remote-picture"), strip = app.element("control-strip"), before = picture.frame
        XCTAssertFalse(offer.frame.intersects(strip.frame), "\(offer.frame) \(strip.frame)")
        for button in [ours, theirs, app.buttons["keyboard-switch-done"]] {
            XCTAssertTrue(button.isHittable && button.frame.height >= 43.5 && button.frame.width >= 43.5, "\(button.frame)")
        }

        theirs.tap()
        XCTAssertTrue(app.element("mac-keyboard").waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.isOpen(.keyboard), "the keyboard’s button went off after the switch")
        XCTAssertTrue(theirs.isSelected && !ours.isSelected)
        settle()
        XCTAssertFalse(offer.frame.intersects(strip.frame), "\(offer.frame) \(strip.frame)")
        ours.tap()
        app.element("mac-keyboard").waitToExist()
        settle()
        XCTAssertTrue(ours.isSelected)
        XCTAssertEqual(picture.frame, before)

        // Beside the toolbar of a screen on its side as well, and all of it in one piece.
        try turn(app, upright: false)
        offer.waitToExist()
        let sideways = offer.frame
        theirs.tap()
        XCTAssertTrue(app.element("mac-keyboard").waitForNonExistence(timeout: 5))
        // It goes along with the keyboard.
        offer.waitForFrame("beside the toolbar in one piece") { abs($0.midX - sideways.midX) < 40 && $0.contains(theirs.frame) && $0.contains(ours.frame) }
        ours.tap()
        app.element("mac-keyboard").waitToExist()
        try turn(app, upright: true)

        app.press(.trackpad)
        XCTAssertTrue(offer.waitForNonExistence(timeout: 5))
        app.press(.keyboard)
        offer.waitToExist()
        settle()
        app.buttons["keyboard-switch-done"].tap()
        XCTAssertTrue(offer.waitForNonExistence(timeout: 5))
        XCTAssertEqual(picture.frame, before)
        app.press(.trackpad)
        app.element("deck-trackpad").waitToExist()
        app.press(.keyboard)
        app.element("mac-keyboard").waitToExist()
        XCTAssertFalse(offer.waitForExistence(timeout: 2))
        app.expectRemoteDisplay(staysAt: " 0 key presses, 0 clicks")
    }

    @MainActor
    func testMovingTheToolbarAfterAddingTheTrackpadKeepsTheDesktopPanned() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Needs a sideways iPad.")
        let app = try launch("fit-to-device", extra: ["-session.sideways.controlsEdge", "left"])
        try turn(app, upright: false)
        XCTAssertTrue(app.chooseKeyboard("keyboard-choice-keyboard"))
        app.element("mac-keyboard").waitToExist()
        XCTAssertFalse(app.element("deck-trackpad").exists)
        let picture = app.element("remote-picture")
        let fitted = picture.frameAtRest()
        XCTAssertTrue(app.chooseKeyboard("keyboard-choice-keyboardAndTrackpad"))
        app.element("deck-trackpad").waitToExist()
        XCTAssertEqual(picture.frameAtRest(), fitted)

        let desktop = app.remoteDisplay
        let tap = CGVector(dx: 0.5, dy: 0.55)
        let low = desktop.coordinate(withNormalizedOffset: tap)
        desktop.pinch(withScale: 3, velocity: 2)
        picture.waitForFrame("zoomed in") { $0.height > fitted.height + 150 }
        let zoomed = picture.frame
        let keyboardTop = app.element("mac-keyboard").frame.minY
        let pointerY = desktop.frame.minY + desktop.frame.height * tap.dy
        XCTAssertLessThan(pointerY, keyboardTop)
        low.tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 clicks", timeout: 10))
        desktop.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.18))
            .press(forDuration: 0.05, thenDragTo: low, withVelocity: .slow, thenHoldForDuration: 0.3)
        picture.waitForFrame("panned past the pointer") { pointerY + $0.minY - zoomed.minY > keyboardTop }
        let panned = picture.frame
        XCTAssertLessThan(app.element("control-strip").frame.midX, desktop.frame.midX)
        // Well above the bottom's place, which is just over the keyboard.
        app.moveToolbar(to: .right, height: 0.35)
        let moved = picture.frameAtRest()
        XCTAssertEqual(moved.minY, panned.minY, accuracy: 1)
        XCTAssertEqual(moved.height, panned.height, accuracy: 1)
    }

    /// The choice shows at once, and is still there in the next session.
    @MainActor
    func testHoldingTheKeyboardsButtonChoosesTheKeyboard() throws {
        let app = try launch()
        XCTAssertTrue(app.chooseKeyboard("Keyboard and Trackpad"))
        let keys = app.element("mac-keyboard").waitToExist(), pad = app.element("deck-trackpad").waitToExist()
        settle()
        XCTAssertFalse(pad.frame.intersects(app.element("mac-key-a").frame))
        XCTAssertGreaterThanOrEqual(app.element("mac-key-a").frame.height, 36)
        app.element("mac-key-a").tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “a”"))
        pad.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 clicks"))

        app.disconnectSession()
        app.buttons["computer-Studio Mac"].waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        if !app.isOpen(.keyboard) { app.press(.keyboard) }
        keys.waitToExist()
        pad.waitToExist()

        XCTAssertTrue(app.chooseKeyboard("iOS Keyboard"))
        XCTAssertTrue(keys.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.isOpen(.keyboard))
        if !XCUIApplication.isOnDuo { app.keyboards.firstMatch.waitToExist() }
        app.buttons["show-trackpad"].tap()
        pad.waitToExist()
        app.buttons["show-system-keyboard"].tap()
        XCTAssertTrue(app.wait(5) { app.isOpen(.keyboard) })
        XCTAssertFalse(keys.exists)
    }

    /// A place for one way up is not for the other.
    @MainActor
    func testTheToolbarKeepsAPlaceForEachWayUp() throws {
        let app = try launch()
        try turn(app, upright: true)
        let strip = app.element("control-strip")
        strip.waitForFrame("at the bottom to begin with") { $0.width > $0.height && $0.midY > app.windowFrame.midY }
        try turn(app, upright: false)
        app.moveToolbar(to: .left)
        try turn(app, upright: true)
        strip.waitForFrame("still at the bottom upright", timeout: 20) { $0.width > $0.height && $0.midY > app.windowFrame.midY }
        try turn(app, upright: false)
        strip.waitForFrame("on the left again", timeout: 20) { $0.height > $0.width && $0.midX < app.windowFrame.midX }
    }

    @MainActor
    func testTheHandlesTipIsSaidOnceAndGoesWithATap() throws {
        let app = try launch()
        let tip = app.staticTexts["Tap to shrink. Hold to move."]
        tip.waitToExist(10)
        app.buttons["collapse-controls"].tap()
        app.buttons["expand-controls"].waitToExist().tap()
        app.buttons["collapse-controls"].waitToExist()
        XCTAssertFalse(tip.waitForExistence(timeout: 2))
        app.expectRemoteDisplay(staysAt: " 0 clicks")
    }

    /// With one button for the panels, on the small toolbar, the choice is in More.
    @MainActor
    func testMoreHasTheKeyboardsWhereThePanelsShareAButton() throws {
        let app = XCUIApplication.minibook(autoConnect: true, extra: ["-session.controlsCollapsed", "YES", "-toolbar.kept.mac", "more"])
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        let screen = app.windowFrame.size
        try XCTSkipUnless(min(screen.width, screen.height) >= 600, "needs an iPad or an open iPhone Duo")
        app.openMoreRows()
        app.tapMoreRow(app.buttons["keyboard-types"])
        app.buttons["keyboard-choice-keyboardAndTrackpad"].waitToExist().tap()
        app.element("mac-keyboard").waitToExist()
        app.element("deck-trackpad").waitToExist()
    }
}
