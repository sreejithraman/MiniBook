// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later
// Modified 2026-12-13. Test the laptop deck and the movable toolbar grip.

import UIKit
import XCTest

/// End-to-end flows against the simulated back end.
final class SessionFlowTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    /// Also after a failure or a skip, for the classes that come next.
    override func tearDown() { XCUIDevice.shared.orientation = .portrait }

    @MainActor
    func testSessionHidesTheLibraryFromAccessibilityUntilDisconnect() {
        let app = XCUIApplication()
        app.launchArguments = ["-MiniBookScenario", "hp", "-MiniBookDiagnostics"]
        app.launch()
        let card = app.buttons["computer-Studio Mac"].waitToExist()
        let add = app.buttons["add-computer"].waitToExist()
        let cards = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'computer-' OR identifier BEGINSWITH 'discovered-'"))
        card.tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "has keyboard focus"))
        XCTAssertTrue(app.remoteDisplay.isHittable)
        XCTAssertTrue(card.waitForNonExistence(timeout: 5))
        XCTAssertEqual(cards.count, 0)
        XCTAssertFalse(add.exists)
        XCTAssertFalse(app.navigationBars["Computers"].exists)

        app.disconnectSession()
        XCTAssertTrue(app.remoteDisplay.waitForNonExistence(timeout: 10))
        XCTAssertTrue(card.waitToExist().isHittable)
        XCTAssertTrue(add.waitToExist().isHittable)
        add.tap()
        app.textFields["address"].waitToExist()
        app.titleBarButton("Cancel").tap()
        XCTAssertTrue(card.waitToExist().isHittable)
    }

    @MainActor
    func testConnectTypeClickZoomAndDisconnect() {
        let app = XCUIApplication.minibook()
        app.buttons["computer-Studio Mac"].waitToExist().tap()
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))

        app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 clicks"))

        app.showInputPanel("System Keyboard")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        app.typeText("hi")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “hi”"))
        app.showInputPanel("Hidden")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 10))

        XCTAssertTrue(app.waitForRemoteDisplay(containing: "touch mode"))
        let before = app.remoteDisplay.value as? String ?? ""
        app.remoteDisplay.pinch(withScale: 2.5, velocity: 2)
        let predicate = NSPredicate(format: "value != %@", before)
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: app.remoteDisplay)], timeout: 10), .completed)
        XCTAssertTrue((app.remoteDisplay.value as? String ?? "").contains("1 clicks"), "a pinch must not click")

        app.tapSessionControl("toggle-input-mode")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "trackpad mode"))

        app.disconnectSession()
        app.buttons["computer-Studio Mac"].waitToExist()
    }

    /// A display fitted to an HDR screen is HDR, and the connection details say so beside its size.
    /// The Studio Mac shows the Mac's own displays, which are never HDR, until it fits this device.
    @MainActor
    func testTheConnectionDetailsSayHDROnlyWhileADisplayIsHDR() {
        let app = XCUIApplication.minibook(extra: ["-MiniBookHDRScreen"])
        // The display's own row, so that details that are closed or without it never pass for SDR.
        let row = app.element("connection-details-view").descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS ' × '")).firstMatch
        func openDetails() {
            app.buttons["title-connection"].waitToExist().tap()
            let protection = app.element("connection-protection").waitToExist()
            XCTAssertTrue(protection.label.hasPrefix("Direct Connection"), protection.label)
        }
        func closeDetails() {
            // Beside the panel, which can be nearly as high as the screen, and above the toolbar.
            app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.5)).tap()
            XCTAssertTrue(app.element("connection-protection").waitForNonExistence(timeout: 5))
        }
        /// Leaves the details open on what it saw.
        func assertDisplay(isHDR: Bool, _ message: String, line: UInt = #line) {
            var label = ""
            for attempt in 1...5 {
                openDetails()
                // At least two looks, however long one takes: the details can follow a change a moment later.
                for look in 1...2 {
                    label = row.waitToExist().label
                    if label.contains(" × "), label.contains("HDR") == isHDR { return }
                    if look == 1 { Thread.sleep(forTimeInterval: 1.5) }
                }
                if attempt < 5 { closeDetails() }
            }
            XCTFail("\(message): \(label)", line: line)
        }

        app.buttons["computer-Studio Mac"].waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        assertDisplay(isHDR: false, "the Mac's own displays are SDR")
        closeDetails()
        app.disconnectSession()

        // Just after a session closes, a long press sometimes opens no context menu on iPad.
        let edit = app.buttons["Edit"]
        for _ in 0..<3 {
            app.buttons["computer-Studio Mac"].waitToExist().press(forDuration: 1.0)
            if edit.waitForExistence(timeout: 3) { break }
        }
        edit.waitToExist().tap()
        let display = app.staticTexts["Display"]
        for _ in 0..<4 where !display.isHittable { app.swipeUp() }
        display.waitToExist().tap()
        // On a short screen (the iPhone Duo's outer display) the section opens below the fold.
        let fit = app.buttons["display-fit-device"]
        for _ in 0..<4 where !fit.waitForExistence(timeout: 1) || !fit.isHittable { app.swipeUp() }
        fit.waitToExist().tap()
        // Scrolled down, the sheet's bar leaves its buttons out of the hierarchy.
        let save = app.buttons["Save"]
        for _ in 0..<4 where !save.waitForExistence(timeout: 1) { app.swipeDown() }
        save.waitToExist().tap()

        app.buttons["computer-Studio Mac"].waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        // HDR follows the screen's report once the session is up, a display change later.
        assertDisplay(isHDR: true, "fitted to an HDR screen")

        // Turned off in More, the display goes back to SDR, and the details say so.
        closeDetails()
        app.buttons["more-menu"].waitToExist().tap()
        let toggle = app.switches["high-dynamic-range"].waitToExist()
        let exit = app.buttons["disconnect"].waitToExist()
        app.moreRow(toggle)
        XCTAssertEqual(toggle.value as? String, "1")
        flip(toggle)
        XCTAssertTrue(toggle.waitForValue("0"), "\(toggle.value ?? "")")
        app.buttons["close-more"].tap()
        XCTAssertTrue(exit.waitForNonExistence(timeout: 5))
        assertDisplay(isHDR: false, "turned off")
    }

    @MainActor
    func testWrongPasswordShowsInlineErrorThenConnects() {
        let app = XCUIApplication.minibook(scenario: "bad-password", autoConnect: true)
        app.element("prompt-error").waitToExist()
        let password = app.secureTextFields["prompt-password"].waitToExist()
        password.tap()
        password.typeText("demo")
        app.buttons["Connect"].tap()
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “”, 0 key presses, 0 clicks"))
    }

    @MainActor
    func testChangedHostKeyOffersCancelAsTheSafeChoice() {
        let app = XCUIApplication.minibook(scenario: "host-key-changed", autoConnect: true)
        let bar = app.navigationBars["Warning"].waitToExist()
        let cancel = app.buttons["Cancel Connection"].waitToExist()
        XCTAssertTrue(cancel.isHittable)
        XCTAssertFalse(app.buttons["Trust"].exists)

        // Keep the list by index even when scrolling takes Cancel out of the hierarchy.
        guard let list = app.collectionViews.allElementsBoundByIndex.first(where: { $0.buttons["Cancel Connection"].exists }) else {
            return XCTFail("Missing server warning list")
        }
        func fullyVisible(_ button: XCUIElement, record name: String? = nil) -> Bool {
            guard button.exists, button.isHittable else { return false }
            let frame = button.frame
            let bounds = list.frame
            let top = bar.frame.maxY
            if let name {
                XCTContext.runActivity(named: "Warning \(name) \(frame) list \(bounds) barBottom \(top)") { _ in }
            }
            return !frame.isEmpty && bounds.contains(frame) && frame.minY >= top
        }

        let connect = list.buttons["Connect Anyway"]
        for _ in 0..<6 {
            if fullyVisible(connect) { break }
            list.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(fullyVisible(connect, record: "connect"))
        XCTAssertTrue(connect.isEnabled)
        XCTAssertFalse(app.buttons["Trust"].exists)

        for _ in 0..<6 {
            if fullyVisible(cancel) { break }
            list.swipeDown(velocity: .slow)
        }
        guard fullyVisible(cancel, record: "cancel"), cancel.isEnabled else { return XCTFail("Cancel Connection is out of reach") }
        cancel.tap()
        app.element("connection-failure").waitToExist()
        XCTAssertTrue(app.staticTexts["Host Key Not Trusted"].exists)
    }

    @MainActor
    func testFailureOffersRecoveryActions() {
        let app = XCUIApplication.minibook(scenario: "hp-unavailable", autoConnect: true)
        app.buttons["Connect in Standard Mode"].waitToExist().tap()
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "Standard"))
    }

    @MainActor
    func testARefusedConnectionSaysWhatToTurnOn() {
        let app = XCUIApplication.minibook(scenario: "refused", autoConnect: true)
        app.element("connection-failure").waitToExist()
        XCTAssertTrue(app.staticTexts["Connection Refused"].exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Check that Screen Sharing is turned on")).firstMatch.exists)
        XCTAssertTrue(app.buttons["Try Again"].exists)
        XCTAssertTrue(app.buttons["How to Turn On Screen Sharing"].exists)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "connection-refused"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testAComputerThatHangsUpWithoutAWordMayHaveItsDisplayOff() {
        let app = XCUIApplication.minibook(scenario: "display-off", autoConnect: true)
        app.element("connection-failure").waitToExist()
        XCTAssertTrue(app.staticTexts["Display May Be Off"].exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Press a key on the computer")).firstMatch.exists)
        XCTAssertTrue(app.buttons["Try Again"].exists)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "display-off"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testConnectingToASleepingMacSaysThatItIsWaking() {
        let app = XCUIApplication.minibook(scenario: "waking", autoConnect: true)
        let progress = app.progressIndicators["Connection Progress"].waitToExist()
        XCTAssertTrue(progress.waitForValue(containing: "Waking…"))
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "waking"
        attachment.lifetime = .keepAlways
        add(attachment)
        app.remoteDisplay.waitToExist(60)
    }

    @MainActor
    func testOpeningAMacStraightAfterLeavingItSaysThatItIsClosingTheLastSession() {
        let app = XCUIApplication.minibook()
        let mac = app.buttons["computer-Studio Mac"]
        mac.waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.disconnectSession()
        // The Mac can finish closing during XCTest's first polling interval. Look immediately,
        // and check the indicator and its value together in the same accessibility snapshot.
        XCTAssertTrue(mac.exists || mac.waitForExistence(timeout: 15))
        mac.tap()
        let closing = app.progressIndicators.matching(NSPredicate(
            format: "label == %@ AND value CONTAINS %@", "Connection Progress", "Closing the last session…"
        )).firstMatch
        XCTAssertTrue(closing.exists || closing.waitForExistence(timeout: 15))
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "closing-last-session"
        attachment.lifetime = .keepAlways
        add(attachment)
        app.buttons["Cancel"].tap()
        // It still opens, once the Mac has had its time.
        mac.waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
    }

    @MainActor
    func testAnUnreachableTailscaleAddressOffersToOpenTailscale() {
        let app = XCUIApplication.minibook(scenario: "unreachable-tailscale", autoConnect: true)
        app.element("connection-failure").waitToExist()
        let openTailscale = app.buttons["open-tailscale"].waitToExist()
        XCTAssertTrue(openTailscale.isEnabled)
        XCTAssertTrue(openTailscale.isHittable)
        XCTAssertTrue(app.buttons["Try Again"].exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Tailscale looks off")).firstMatch.exists)
    }

    @MainActor
    func testCancelWhileConnectingReturnsToTheLibrary() {
        let app = XCUIApplication.minibook(scenario: "slow", autoConnect: true)
        app.element("connecting").waitToExist()
        app.buttons["Cancel"].tap()
        app.buttons["computer-Studio Mac"].waitToExist()
    }

    @MainActor
    func testConnectingToAFoundComputerAndSavingIt() {
        let app = XCUIApplication.minibook(scenario: "first-launch")
        app.staticTexts["Add a Computer"].waitToExist()
        // What is behind the tip stays usable: tapping a Mac closes the tip and connects.
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Kitchen iMac")).firstMatch.waitToExist().tap()
        let save = app.switches["prompt-save-computer"].waitToExist()
        XCTAssertEqual(save.value as? String, "1")
        let username = app.textFields["prompt-username"].waitToExist()
        username.tap()
        username.typeText("demo")
        app.secureTextFields["prompt-password"].tap()
        app.secureTextFields["prompt-password"].typeText("demo")
        app.buttons["Connect"].tap()
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.answerSavePasswordPrompt()
        app.disconnectSession()
        // Saved, with its password: it is now a computer of the library, and connects without asking.
        let saved = app.buttons["computer-Kitchen iMac"].waitToExist()
        saved.tap()
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        XCTAssertFalse(app.secureTextFields["prompt-password"].exists)
    }

    @MainActor
    func testKeyboardControlFullScreenAndStripCarryOverToTheNextSession() {
        let app = XCUIApplication.minibook(autoConnect: true)
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))

        let control = app.buttons["show-system-keyboard"].waitToExist()
        XCTAssertFalse(control.isSelected)
        XCTAssertFalse(app.buttons["show-trackpad"].isSelected)
        control.press(forDuration: 0.4, thenDragTo: app.buttons["show-trackpad"])
        app.element("deck-trackpad").waitToExist()
        XCTAssertTrue(app.buttons["show-trackpad"].isSelected)
        control.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        app.element("keyboard-accessory").waitToExist()
        XCTAssertFalse(app.element("mac-keyboard").exists)
        XCTAssertTrue(app.element("control-strip").waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["more-menu"].isHittable)
        app.showInputPanel("Hidden")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 10))

        app.enterFullScreen()
        app.floatToolbarIfInColumn()
        app.buttons["collapse-controls"].tap()
        let handle = app.buttons["expand-controls"].waitToExist()
        XCTAssertTrue(control.isHittable)
        XCTAssertFalse(app.buttons["show-trackpad"].exists)
        control.tap()
        app.element("keyboard-accessory").waitToExist()
        XCTAssertTrue(handle.waitForNonExistence(timeout: 5))
        app.showInputPanel("Hidden")
        handle.waitToExist()
        control.tap()
        app.buttons["accessory-dismiss"].waitToExist()
        app.disconnectSession()

        app.buttons["computer-Studio Mac"].waitToExist().tap()
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        app.showInputPanel("Hidden")
        app.showControls()
        XCTAssertFalse(app.sessionTitle.exists, "still in full screen")
        app.exitFullScreen()
        app.sessionTitle.waitToExist()
    }

    @MainActor
    func testAddingAComputerFromTheEmptyLibrary() {
        let app = XCUIApplication.minibook(scenario: "empty")
        app.buttons["add-by-address"].waitToExist().tap()
        let address = app.textFields["address"].waitToExist()
        XCTAssertFalse(app.buttons["Add"].isEnabled)
        address.tap()
        address.typeText("studio-mac.local")
        XCTAssertTrue(app.buttons["Add"].isEnabled)
        app.buttons["Add"].tap()
        app.buttons["computer-studio-mac.local"].waitToExist()
    }

    @MainActor
    func testTryDemoAcceptsInputAndLeavesTheLibraryEmpty() {
        let app = XCUIApplication.minibook(scenario: "empty")
        app.buttons["try-demo"].waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "On this device"))
        XCTAssertFalse(app.secureTextFields["prompt-password"].exists)
        // The demo shows what is typed, so it takes neither the clipboard nor a password.
        app.showControls()
        app.buttons["more-menu"].waitToExist().tap()
        app.buttons["Compose Text…"].firstMatch.waitToExist()
        XCTAssertFalse(app.buttons["paste-menu"].exists || app.buttons["paste-password-menu"].exists)
        app.closeMore()
        app.buttons["gesture-guide"].waitToExist().tap()
        app.buttons["close-guide"].waitToExist().tap()
        app.buttons["quick-compose"].waitToExist()
        app.element("deck-trackpad").waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 clicks"))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 of 4 complete"))
        app.buttons["quick-editing.copy"].waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "2 key presses"))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "2 of 4 complete"))
        app.buttons["show-system-keyboard"].waitToExist().tap()
        app.element("keyboard-accessory").waitToExist()
        app.typeText("hello")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “hello”"))
        app.buttons["finish-demo"].waitToExist().tap()
        app.buttons["add-by-address"].waitToExist()
        XCTAssertFalse(app.buttons["computer-Demo Mac"].exists)
    }

    @MainActor
    func testTheDemoCanBeClosedFromDesktopOnly() {
        let app = XCUIApplication.minibook(scenario: "empty")
        app.buttons["try-demo"].waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "On this device"))
        let trackpad = app.element("deck-trackpad").waitToExist()
        app.tapSessionControl("desktop-only")
        XCTAssertTrue(trackpad.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["finish-demo"].waitForNonExistence(timeout: 5))
        app.disconnectSession()
        app.buttons["try-demo"].waitToExist()
    }

    @MainActor
    func testTheZoomControlSlidesAndATapGoesThereAndBackWithoutClicking() throws {
        let app = XCUIApplication.minibook(autoConnect: true)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.buttons["show-trackpad"].waitToExist().tap()
        app.element("deck-trackpad").waitToExist()
        let zoom = app.element("zoom")
        guard zoom.waitForExistence(timeout: 5) else {
            try checkZoomPresets(app)
            return
        }
        let fitted = try zoomValue(app)
        let strip = app.element("control-strip").frame
        let further = strip.width > strip.height ? CGVector(dx: 80, dy: 0) : CGVector(dx: 0, dy: -80)
        let centre = zoom.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        // Begin sliding before the hold timer opens the track.
        centre.press(forDuration: 0.05, thenDragTo: centre.withOffset(further))
        XCTAssertTrue(waitForRemoteDisplayValue(app) { !$0.contains(fitted) })
        // And all the way back, near as the toolbar's end is.
        let back = CGVector(dx: further.dx == 0 ? 0 : -max(80, zoom.frame.midX - strip.minX), dy: further.dy == 0 ? 0 : strip.maxY - zoom.frame.midY)
        centre.press(forDuration: 0.05, thenDragTo: centre.withOffset(back))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: fitted))
        centre.press(forDuration: 0.05, thenDragTo: centre.withOffset(further))
        XCTAssertTrue(waitForRemoteDisplayValue(app) { !$0.contains(fitted) })
        let chosen = try zoomValue(app)
        XCTAssertEqual(app.element("control-strip").frame, strip, "the toolbar must not move with the finger")
        zoom.press(forDuration: 0.22)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: fitted))
        zoom.tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: chosen))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "0 clicks, 0 secondary clicks"))
        // With one display and no monitor, there are no displays to choose, and More leaves them out.
        app.buttons["more-menu"].tap()
        app.buttons["Disconnect"].waitToExist()
        XCTAssertFalse(app.buttons["view-menu"].exists)
    }

    @MainActor
    private func zoomValue(_ app: XCUIApplication) throws -> String {
        let value = try XCTUnwrap(app.remoteDisplay.value as? String)
        return try XCTUnwrap(value.components(separatedBy: ", ").first { $0.hasPrefix("zoom ") })
    }

    @MainActor
    func testTheKeyboardRowSwapsTheKeyboardForATrackpadInItsPlace() {
        let app = XCUIApplication.minibook(autoConnect: true)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.showInputPanel("System Keyboard")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        let row = app.element("keyboard-accessory").waitToExist()
        let place = row.frame
        let button = row.buttons["show-trackpad"].waitToExist()
        button.tap()
        let trackpad = app.element("deck-trackpad").waitToExist()
        XCTAssertFalse(app.keyboards.keys["q"].exists)
        XCTAssertEqual(row.frame.minY, place.minY, accuracy: 1, "The row stays where it is")
        XCTAssertGreaterThanOrEqual(trackpad.frame.minY, row.frame.maxY - 1)
        // Both the trackpad and the desktop take a tap as always.
        trackpad.tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 clicks"))
        app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.42)).tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "2 clicks"))
        XCTAssertTrue(trackpad.exists)
        // A phone's own row of keys goes with the keyboard, but for Shift and Paste. A bar that has the keys itself keeps them.
        let escape = app.element("key-Escape"), hasRowOfKeys = app.element("shared-paste").exists
        if hasRowOfKeys {
            XCTAssertTrue(app.element("modifier-shift").exists)
            XCTAssertFalse(escape.exists)
        } else {
            escape.waitToExist().tap()
            XCTAssertTrue(app.waitForRemoteDisplay(containing: " 1 key presses"))
        }
        // The keyboard comes back to type on.
        row.buttons["show-system-keyboard"].tap()
        XCTAssertTrue(app.keyboards.keys["q"].waitForExistence(timeout: 5))
        if hasRowOfKeys {
            XCTAssertTrue(app.waitForRemoteDisplay(containing: " 0 key presses"))
            escape.waitToExist().tap()
        }
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 1 key presses"))
        XCTAssertEqual(row.frame.minY, place.minY, accuracy: 1)
        app.typeText("ok")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “ok”"))
        // Slid to, the keyboard and the trackpad are swapped as by a tap.
        app.slideKeyboardRow(to: .trackpad)
        trackpad.waitToExist()
        XCTAssertEqual(row.frame.minY, place.minY, accuracy: 1)
        app.slideKeyboardRow(to: .keyboard)
        XCTAssertTrue(app.keyboards.keys["q"].waitForExistence(timeout: 5))
        app.slideKeyboardRow(to: .trackpad)
        trackpad.waitToExist()
        app.buttons["accessory-dismiss"].tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 5))
        XCTAssertFalse(trackpad.exists)
    }

    @MainActor
    func testHoldingTheKeyboardRowsButtonGoesToTheMap() {
        let app = XCUIApplication.minibook(scenario: "omarchy", autoConnect: true)
        let keyboard = app.buttons["show-system-keyboard"].waitToExist(30)
        // Held, the switch goes on to the desktop's page. The finger takes the panel it lifts from.
        let start = keyboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.6, thenDragTo: start.withOffset(CGVector(dx: -keyboard.frame.width, dy: 0)), withVelocity: .slow,
                    thenHoldForDuration: 0.2)
        let map = app.element("workspace-map").waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 0 key presses, 0 clicks"), "\(app.remoteDisplay.value ?? "")")
        app.buttons["hide-panel"].waitToExist().tap()
        XCTAssertTrue(map.waitForNonExistence(timeout: 5))
        keyboard.tap()
        let row = app.element("keyboard-accessory").waitToExist()
        let button = row.buttons["show-trackpad"].waitToExist()
        button.tap()
        // Whoever used the map last is told of the way back to it.
        // The slide on the toolbar did not count as having found the row's.
        app.staticTexts["Slide to Workspaces"].waitToExist()
        checkTheRowsSlide(app)
        checkTheTipIsGone("Slide to Workspaces", app)
    }

    @MainActor
    func testSlidingToTheAppsFromTheKeyboardRowIsTaughtOnce() {
        let app = XCUIApplication.minibook(autoConnect: true)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.element("desktop-zone").waitToExist().tap()
        let apps = app.element("mac-apps").waitToExist()
        app.buttons["hide-panel"].waitToExist().tap()
        XCTAssertTrue(apps.waitForNonExistence(timeout: 5))
        app.buttons["show-system-keyboard"].tap()
        app.element("keyboard-accessory").buttons["show-trackpad"].waitToExist().tap()
        let tip = app.staticTexts["Slide to Apps"]
            .waitToExist(in: app, orNote: ["keyboard-accessory", "show-system-keyboard", "show-trackpad", "deck-trackpad", "mac-apps", "accessory-dismiss"])
        app.slideKeyboardRow(to: .desktop, isCancelled: true)
        XCTAssertFalse(apps.waitForExistence(timeout: 2), "called off")
        XCTAssertTrue(tip.exists, "a slide that was called off teaches nothing")
        app.slideKeyboardRow(to: .desktop)
        apps.waitToExist()
        app.buttons["hide-panel"].waitToExist().tap()
        XCTAssertTrue(apps.waitForNonExistence(timeout: 5))
        app.buttons["show-system-keyboard"].tap()
        checkTheTipIsGone("Slide to Apps", app)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 0 key presses, 0 clicks"), "\(app.remoteDisplay.value ?? "")")
    }

    /// Back on the trackpad in the keyboard's place, in the same session.
    @MainActor
    private func checkTheTipIsGone(_ title: String, _ app: XCUIApplication) {
        let row = app.element("keyboard-accessory")
        if !row.exists {
            app.buttons["hide-panel"].waitToExist().tap()
            app.buttons["show-system-keyboard"].waitToExist().tap()
        }
        row.waitToExist().buttons["show-trackpad"].waitToExist().tap()
        app.element("deck-trackpad").waitToExist()
        XCTAssertFalse(app.staticTexts[title].waitForExistence(timeout: 3), "the slide has been found")
    }

    /// Mirrored, the desktop's page is at the other end.
    @MainActor
    func testTheKeyboardRowSlidesToTheMapFromRightToLeft() {
        let app = XCUIApplication.minibook(scenario: "omarchy", autoConnect: true, extra: [
            "-AppleTextDirection", "YES", "-NSForceRightToLeftWritingDirection", "YES"
        ])
        app.buttons["show-system-keyboard"].waitToExist(30).tap()
        app.element("keyboard-accessory").buttons["show-trackpad"].waitToExist().tap()
        checkTheRowsSlide(app, isRightToLeft: true)
    }

    /// From the trackpad in the keyboard's place: a hold that ends where it began, one that is called off, the slide,
    /// and the desktop's own button where the row has it. None of them reaches the computer.
    @MainActor
    private func checkTheRowsSlide(_ app: XCUIApplication, isRightToLeft: Bool = false) {
        let row = app.element("keyboard-accessory"), map = app.element("workspace-map"), trackpad = app.element("deck-trackpad")
        trackpad.waitToExist()
        let tip = app.staticTexts["Slide to Workspaces"], hadTip = tip.exists
        app.slideKeyboardRow(to: .desktop, isRightToLeft: isRightToLeft, isCancelled: true)
        XCTAssertFalse(map.waitForExistence(timeout: 2), "called off")
        XCTAssertTrue(trackpad.exists && row.exists)
        XCTAssertEqual(tip.exists, hadTip, "a slide that was called off teaches nothing")
        app.slideKeyboardRow(to: .trackpad, isRightToLeft: isRightToLeft)
        XCTAssertFalse(map.waitForExistence(timeout: 2))
        XCTAssertTrue(trackpad.exists && row.exists)
        app.slideKeyboardRow(to: .desktop, isRightToLeft: isRightToLeft)
        map.waitToExist()
        XCTAssertTrue(row.waitForNonExistence(timeout: 5))
        // The desktop's own button goes there with a tap.
        app.buttons["hide-panel"].waitToExist().tap()
        XCTAssertTrue(map.waitForNonExistence(timeout: 5))
        app.buttons["show-system-keyboard"].tap()
        row.waitToExist()
        if row.buttons["desktop-zone"].exists {
            row.buttons["desktop-zone"].tap()
            map.waitToExist()
        }
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 0 key presses, 0 clicks"), "\(app.remoteDisplay.value ?? "")")
    }

    @MainActor
    func testTheTrackpadUnderTheMapGrowsOverItWhileAFingerCrossesIt() {
        let app = XCUIApplication.minibook(scenario: "omarchy", autoConnect: true)
        app.element("desktop-zone").waitToExist(30).tap()
        let workspace = app.buttons["workspace-2"].waitToExist()
        let start = app.element("deck-trackpad").waitToExist().coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: workspace.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "0 key presses, 0 clicks"), "\(app.remoteDisplay.value ?? "")")
        // With the finger up the map is a map again.
        XCTAssertTrue(workspace.waitToExist().isHittable)
        workspace.tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "2 key presses"), "\(app.remoteDisplay.value ?? "")")
    }

    @MainActor
    func testComposeTextKeepsEditsLocalUntilSendAndReturnsTheKeyboard() {
        let app = XCUIApplication.minibook(autoConnect: true)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.buttons["show-trackpad"].waitToExist().tap()
        app.buttons["quick-compose"].waitToExist().tap()
        let draft = app.element("text-draft").waitToExist()
        XCTAssertFalse(app.buttons["send-text"].isEnabled)
        draft.typeText("cancelled")
        app.buttons["cancel-text"].tap()
        app.buttons["Discard Draft"].waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “”, 0 key presses, 0 clicks"))
        app.buttons["show-system-keyboard"].waitToExist().tap()
        app.element("keyboard-accessory").waitToExist()
        XCTAssertTrue(app.element("control-strip").waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["more-menu"].isHittable)
        app.tapSessionControl("compose-text")
        draft.waitToExist().typeText("a draft")
        app.buttons["send-text"].waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “a draft”"))
        app.element("keyboard-accessory").waitToExist()
        app.typeText("!")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “a draft!”"))
    }

    @MainActor
    func testSendingMultipleLinesRequiresConfirmationAndAddsNoTrailingReturn() {
        let app = XCUIApplication.minibook(autoConnect: true)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.tapSessionControl("compose-text")
        let draft = app.element("text-draft").waitToExist()
        draft.typeText("first\nsecond")
        app.buttons["send-text"].tap()
        app.alerts.buttons["Keep Editing"].waitToExist().tap()
        XCTAssertEqual(draft.value as? String, "first\nsecond")
        app.buttons["send-text"].tap()
        app.alerts.buttons["Send"].waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “firstsecond”, 1 key presses"))
    }

    @MainActor
    func testTheGuideAndLandscapePadLeaveTheDesktopUsable() throws {
        let app = XCUIApplication.minibook(autoConnect: true)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        XCTAssertFalse(app.buttons["gesture-guide"].exists, "only the demo has a button for the guide")
        app.buttons["more-menu"].waitToExist().tap()
        app.menuItem("Controls and Gestures").tap()
        app.buttons["close-guide"].waitToExist().tap()
        app.buttons["show-trackpad"].waitToExist().tap()
        app.element("deck-trackpad").waitToExist()
        try XCTSkipUnless(app.turnToLandscape(), "The simulator must support rotation")
        let pad = app.element("deck-trackpad")
        let picture = app.element("remote-picture").waitToExist()
        let strip = app.element("control-strip").waitToExist()
        XCTAssertLessThanOrEqual(picture.frame.maxX, pad.frame.minX)
        XCTAssertLessThanOrEqual(strip.frame.maxX, pad.frame.minX)
        pad.tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 clicks, 0 secondary clicks"))
    }

    /// The iPad's keyboard has a Hide key of its own, which only iOS hears.
    @MainActor
    func testTheKeyboardsOwnHideKeyTurnsSystemKeyboardOff() throws {
        var app = XCUIApplication(), isHidden = false
        // The simulator counts as having a hardware keyboard, with which the key may only minimize this one
        // and leave the bar. A stay on the Home Screen ends that: in a new simulator with a hardware key
        // typed after it, in one that has run other tests without.
        for types in [true, false, true, false] {
            app = XCUIApplication.minibook(autoConnect: true)
            XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
            app.showInputPanel("System Keyboard")
            let bar = app.buttons["accessory-dismiss"].waitToExist(), hide = app.keyboards.buttons["Hide keyboard"]
            try XCTSkipUnless(hide.waitForExistence(timeout: 5), "Only an iPad's keyboard has the key")
            XCUIDevice.shared.press(.home)
            Thread.sleep(forTimeInterval: 3)
            app.activate()
            XCTAssertTrue(bar.waitForExistence(timeout: 10), "leaving the app keeps System Keyboard on")
            if types { app.typeKey("a", modifierFlags: []) }
            // iOS may minimize the keyboard for that, a moment later.
            Thread.sleep(forTimeInterval: 1.5)
            guard hide.isHittable else { continue }
            hide.tap()
            isHidden = bar.waitForNonExistence(timeout: 5)
            if isHidden { break }
            XCTAssertFalse(hide.isHittable, "the keyboard came back by itself")
        }
        try XCTSkipUnless(isHidden, "iOS only minimized the keyboard")

        XCTAssertTrue(app.waitForRemoteDisplay(containing: "has keyboard focus"), "a hardware keyboard goes on working")
        let button = app.buttons["show-system-keyboard"].waitToExist()
        XCTAssertFalse(button.isSelected)
        app.typeKey("b", modifierFlags: [])
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "b”"))
        button.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10), "one tap brings it back")
    }

    /// The iOS keyboard repeats a held Delete, and leaves what is typed as it is.
    @MainActor
    func testAHeldDeleteRepeatsAndTypingStaysVerbatim() {
        let app = XCUIApplication.minibook(autoConnect: true)
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.showInputPanel("System Keyboard")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        app.noteWhatShows(["delete", "accessory-dismiss"])
        let verbatim = "Teh  cafe's -- \"é\" 😀日本"
        app.typeText(verbatim)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “\(verbatim)”, 0 key presses"), "\(app.remoteDisplay.value ?? "")")
        let delete = app.keyboards.keys["delete"].firstMatch.waitToExist()
        // Keys of a keyboard that is off the screen are still there to be found.
        delete.waitForFrame("on screen after typing") { app.windowFrame.insetBy(dx: -1, dy: -1).contains($0) }
        func count() -> Int {
            (app.remoteDisplay.value as? String ?? "").firstMatch(of: /(\d+) deletes/).flatMap { Int($0.1) } ?? 0
        }
        delete.tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 deletes,"))
        delete.press(forDuration: 1.4)
        let first = count()
        XCTAssertGreaterThan(first, 2)
        delete.press(forDuration: 3)
        let released = count()
        XCTAssertGreaterThan(released - first, first - 1)
        XCTAssertGreaterThan(released, 8)
        // No other key should be needed to stop it.
        let extra = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in count() > released }, object: nil)
        extra.isInverted = true
        wait(for: [extra], timeout: 1)
        XCTAssertEqual(count(), released)
        app.typeText("ok")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "日本ok”, \(released) key presses"), "\(app.remoteDisplay.value ?? "")")
    }

    @MainActor
    func testKeyboardAccessory() {
        let app = XCUIApplication.minibook(autoConnect: true)
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.showInputPanel("System Keyboard")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))

        // ⌘ latched on the bar applies to the next key typed on the system keyboard, then lets go.
        let shared = app.element("shared-keys").exists
        let command = app.element(shared ? "toolbar-command" : "modifier-command").waitToExist()
        XCTAssertTrue(command.isHittable)
        XCTAssertEqual(command.value as? String, "Off")
        command.tap()
        XCTAssertEqual(command.value as? String, "On for the next key")
        app.typeText("c")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "2 key presses"))
        XCTAssertEqual(command.value as? String, "Off")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “”"), "⌘C types nothing")

        app.element("key-Escape").tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "3 key presses"))

        // Held and lifted, it is a press of its own and is not left on.
        command.press(forDuration: 0.8)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "4 key presses"))
        XCTAssertEqual(command.value as? String, "Off")
        app.typeText("d")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “d”"))

        app.showKeyboardKey("F5", on: "Function Keys").tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "5 key presses"))
        app.showKeyboardKey("Page Down", on: "More Keys").tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "6 key presses"))
        if shared {
            app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.2)).tap()
            XCTAssertTrue(app.element("shortcut-pages").waitForNonExistence(timeout: 5))
            XCTAssertTrue(app.waitForRemoteDisplay(containing: "6 key presses, 0 clicks"))
        } else {
            app.element("accessory-page-keys").tap()
        }
        app.element("key-Escape").waitToExist()

        app.element("accessory-dismiss").tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 10))
    }

    @MainActor
    func testSwipingTheKeyboardBarKeepsControlsInPlaceAndSendsNoKeys() throws {
        let app = XCUIApplication.minibook(autoConnect: true)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        let width = app.windowFrame.width
        try XCTSkipUnless(width < 540, "Start with a compact keyboard")
        app.showInputPanel("System Keyboard")
        if app.element("shared-keys").exists {
            app.element("direction-key").waitToExist().tap()
            XCTAssertTrue(app.element("arrow-right").waitToExist().isHittable)
            app.buttons["close-arrow-pad"].tap()
            let command = app.element("toolbar-command").waitToExist()
            command.press(forDuration: 0.05, thenDragTo: app.element("key-Escape"))
            XCTAssertEqual(command.value as? String, "Off")
            XCTAssertTrue(app.element("shared-paste").waitToExist().isHittable)
            XCTAssertTrue(app.waitForRemoteDisplay(containing: " 0 key presses, 0 clicks"))
            // The shared row is fixed. The sideways keyboard has the scrolling row.
            XCTAssertTrue(app.turnToLandscape())
            app.element("keyboard-key-scroll").waitToExist()
        }
        let command = app.element("modifier-command").waitToExist()
        if width >= 375 {
            XCTAssertTrue(app.element("key-Right Arrow").waitToExist().isHittable)
        }
        command.press(forDuration: 0.05, thenDragTo: app.element("key-Escape"))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 0 key presses, 0 clicks"))
        XCTAssertEqual(command.value as? String, "Off")
        // The drag can have turned the row to its next page, with Paste on the one before.
        let paste = app.element("accessory-paste").waitToExist()
        app.revealAccessoryKey("accessory-paste", scrollingBack: paste.frame.midX < app.element("keyboard-key-scroll").frame.midX)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 0 key presses, 0 clicks"))
        if app.element("accessory-page-functionKeys").exists {
            app.revealAccessoryKey("accessory-page-functionKeys")
        }
        app.showAccessoryPage("Function Keys")
        let row = app.element("keyboard-key-scroll").waitToExist()
        let more = app.buttons["more-menu"]
        let dismiss = app.buttons["accessory-dismiss"]
        let moreFrame = more.frame
        let dismissFrame = dismiss.frame
        if moreFrame.minX < row.frame.minX {
            XCTAssertLessThanOrEqual(moreFrame.maxX, row.frame.minX)
            XCTAssertLessThanOrEqual(row.frame.maxX, dismissFrame.minX)
        } else {
            XCTAssertLessThanOrEqual(row.frame.maxX, moreFrame.minX)
        }
        XCTAssertLessThanOrEqual(moreFrame.maxX, dismissFrame.minX)
        app.element("accessory-page-keys").waitToExist().press(forDuration: 0.6, thenDragTo: app.element("key-F4"))
        XCTAssertTrue(app.element("key-F1").waitToExist().isHittable)
        app.revealAccessoryKey("key-F12")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 0 key presses, 0 clicks"))
        XCTAssertEqual(more.frame, moreFrame)
        XCTAssertEqual(dismiss.frame, dismissFrame)
        app.revealAccessoryKey("key-F1", scrollingBack: true)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 0 key presses, 0 clicks"))
        if row.frame.contains(app.element("key-F12").frame) {
            // When all twelve fit, use the longer page to exercise both ends of the scroll view.
            app.openMoreRows()
            app.tapMoreRow(app.buttons["More Keys"])
            let home = app.element("key-Home").waitToExist()
            let end = app.element("key-Keypad Enter")
            XCTAssertFalse(row.frame.contains(end.frame))
            app.revealAccessoryKey("key-Keypad Enter")
            XCTAssertFalse(row.frame.contains(home.frame))
            XCTAssertEqual(more.frame, moreFrame)
            XCTAssertEqual(dismiss.frame, dismissFrame)
            app.revealAccessoryKey("key-Home", scrollingBack: true)
            XCTAssertTrue(app.waitForRemoteDisplay(containing: " 0 key presses, 0 clicks"))
            app.element("accessory-page-keys").tap()
            app.revealAccessoryKey("accessory-page-functionKeys")
            app.showAccessoryPage("Function Keys")
        }
        app.element("key-F1").tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 1 key presses, 0 clicks"))
        dismiss.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 10))
    }

    @MainActor
    func testZoomCommandsInTheCompactLaptopRow() throws {
        let app = openSessionForControls(docked: true)
        try XCTSkipIf(app.element("zoom").exists, "The laptop row fits the zoom control")
        try checkZoomPresets(app)
    }

    @MainActor
    private func checkZoomPresets(_ app: XCUIApplication) throws {
        let value = try XCTUnwrap(app.remoteDisplay.value as? String)
        let zoom = try XCTUnwrap(value.components(separatedBy: ", ").first { $0.hasPrefix("zoom ") })
        app.tapSessionControl("zoom-presets")
        XCTAssertTrue(app.buttons["scale-to-fit"].waitToExist().isSelected)
        app.buttons["actual-size"].waitToExist().tap()
        XCTAssertTrue(app.buttons["actual-size"].wait(for: \.isSelected, toEqual: true, timeout: 5))
        app.closeMore()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "zoom 100 %"))
        app.tapSessionControl("zoom-presets")
        app.buttons["scale-to-fit"].waitToExist().tap()
        app.closeMore()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: zoom))
    }

    @MainActor
    func testBookFoldKeepsTheTrackpadAcrossFromTheDesktop() throws {
        let app = openInBook()
        let pad = app.element("deck-trackpad").waitToExist()
        try XCTSkipUnless(app.turnToLandscape(), "The simulator must support rotation")
        let hinge = app.element("simulated-fold-label").waitToExist().frame.midX
        pad.waitForFrame("beyond the hinge") { $0.minX > hinge }
        XCTAssertGreaterThan(app.buttons["quick-compose"].waitToExist().frame.minX, hinge)
        XCTAssertLessThan(app.element("remote-picture").waitToExist().frame.maxX, hinge)
        XCTAssertLessThan(app.element("control-strip").waitToExist().frame.maxX, hinge)
    }

    /// A trackpad hidden in book posture is still hidden on return there. Flat has a choice of its own.
    @MainActor
    func testBookFoldAndFlatEachKeepTheirOwnTrackpadChoice() {
        let hiddenInBook = ["-session.inputPanel.book", "hidden", "-session.inputPanel", "trackpad"]
        var app = openInBook(extra: hiddenInBook)
        app.buttons["collapse-controls"].waitToExist()
        XCTAssertFalse(app.element("deck-trackpad").exists)
        app.terminate()

        app = .minibook(scenario: "controls", autoConnect: true, extra: hiddenInBook)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.element("deck-trackpad").waitToExist()
        app.terminate()

        app = openInBook(extra: ["-session.inputPanel", "hidden"])
        app.element("deck-trackpad").waitToExist()
    }

    @MainActor
    private func openInBook(extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication.minibook(scenario: "controls", autoConnect: true, extra: ["-MiniBookFoldOverride", "book"] + extra)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        return app
    }

    /// Guards against a pinch right after switching displays doing nothing until the pointer moves.
    @MainActor
    func testPinchRightAfterSwitchingDisplays() {
        let app = XCUIApplication.minibook(scenario: "two-displays", autoConnect: true)
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "zoom"))
        let first = app.remoteDisplay.value as? String ?? ""
        app.openDisplays()
        app.displayRow("External Display").waitToExist().tap()
        // The other display is a different size, so the report changes once it is showing.
        XCTAssertTrue(waitForRemoteDisplayValue(app) { $0 != first }, "the display did not switch")
        let zoom = { (value: String) in value.components(separatedBy: ", ").first { $0.hasPrefix("zoom") } }
        let before = zoom(app.remoteDisplay.value as? String ?? "")
        app.remoteDisplay.pinch(withScale: 2.5, velocity: 2)
        XCTAssertTrue(waitForRemoteDisplayValue(app) { zoom($0) != before }, "the pinch did not zoom: \(app.remoteDisplay.value ?? "")")
    }

    /// Waits until the remote display's accessibility value passes the test.
    @MainActor
    private func waitForRemoteDisplayValue(_ app: XCUIApplication, timeout: TimeInterval = 10, _ test: @escaping (String) -> Bool) -> Bool {
        let predicate = NSPredicate { object, _ in test((object as? XCUIElement)?.value as? String ?? "") }
        return XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: app.remoteDisplay)], timeout: timeout) == .completed
    }

    @MainActor
    func testAboutShowsMiniBookVersionAndUpstreamCredit() {
        let app = XCUIApplication.minibook()
        app.buttons["computer-Studio Mac"].waitToExist()
        openLibraryMenuItem(app, "Settings")
        let licences = app.buttons["Licences"]
        for _ in 0..<4 where !licences.isHittable { app.swipeUp() }
        let version = app.element("app-version").waitToExist()
        XCTAssertEqual(version.label, "MiniBook version")
        XCTAssertFalse((version.value as? String ?? "").isEmpty)
        XCTAssertEqual(app.element("privacy-policy").waitToExist().label, "Privacy Policy")
        licences.waitToExist().tap()
        let notice = app.element("software-notices").waitToExist().label
        XCTAssertTrue(notice.contains("MiniBook"))
        XCTAssertTrue(notice.contains("Marionette"))
        XCTAssertTrue(notice.contains("Turing Software, LLC"))
    }

    /// The system keeps the icon, so the choice is still there after a relaunch.
    @MainActor
    func testChoosesAnAppIcon() {
        func openIcons() -> XCUIApplication {
            let app = XCUIApplication.minibook()
            app.buttons["computer-Studio Mac"].waitToExist()
            openLibraryMenuItem(app, "Settings")
            let icon = app.buttons["app-icon-mac"]
            for _ in 0..<4 where !icon.isHittable { app.swipeUp() }
            return app
        }
        func selected(in app: XCUIApplication) -> [String] {
            ["mac", "both", "omarchy"].filter { app.buttons["app-icon-\($0)"].isSelected }
        }
        func choose(_ icon: String, in app: XCUIApplication) {
            let button = app.buttons["app-icon-\(icon)"].waitToExist()
            button.tap()
            // The last alert can cover the icons for seconds after its button has gone, and take the tap.
            if !button.wait(for: \.isSelected, toEqual: true, timeout: 3) { button.tap() }
            // The system says that the icon has changed.
            let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            let confirm = springboard.alerts.buttons["OK"].waitToExist()
            confirm.tap()
            // A tap while the alert is still arriving is lost.
            if !confirm.waitForNonExistence(timeout: 3) { confirm.tap() }
            XCTAssertTrue(confirm.waitForNonExistence(timeout: 5), "the system’s alert stayed")
            XCTAssertTrue(button.isSelected)
        }

        var app = openIcons()
        // A run that stopped halfway leaves its icon.
        if !app.buttons["app-icon-mac"].isSelected { choose("mac", in: app) }
        for icons in [["omarchy", "both"], ["omarchy"], ["mac"]] {
            for icon in icons { choose(icon, in: app) }
            XCTAssertEqual(selected(in: app), Array(icons.suffix(1)))
            // A new launch asks the system which icon it has.
            app.terminate()
            app = openIcons()
            XCTAssertEqual(selected(in: app), Array(icons.suffix(1)), "the system kept another icon")
        }
    }

    @MainActor
    func testSettingsInputAndClipboard() {
        let app = XCUIApplication.minibook()
        app.buttons["computer-Studio Mac"].waitToExist()
        openLibraryMenuItem(app, "Settings")
        let natural = app.switches["natural-scrolling"].waitToExist()
        XCTAssertEqual(natural.value as? String, "1", "natural scrolling is on by default")
        app.buttons["Automatically"].waitToExist().tap()
        app.buttons["When You Paste"].waitToExist().tap()
        XCTAssertFalse(app.buttons["SSH Keys"].exists, "SSH keys have their own page")
    }

    @MainActor
    func testSSHKeysAreMadeImportedAndListed() {
        let app = XCUIApplication.minibook()
        app.buttons["computer-Studio Mac"].waitToExist()
        openLibraryMenuItem(app, "SSH Keys")
        app.staticTexts["No SSH Keys"].waitToExist()

        // A new key: an older type warns about its strength, and an unnamed key gets a generic name.
        app.buttons["New Key"].firstMatch.waitToExist().tap()
        app.navigationBars["New SSH Key"].waitToExist()
        app.buttons["ssh-key-type"].waitToExist().tap()
        app.buttons["RSA"].waitToExist().tap()
        app.buttons["ssh-key-strength"].waitToExist().tap()
        app.buttons["1024"].waitToExist().tap()
        app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "A 1024-bit RSA key can be broken.")).firstMatch.waitToExist()
        app.buttons["Create"].tap()
        app.element("ssh-key-RSA 1024 Key").waitToExist()
        XCTAssertTrue(app.buttons["Copy Public Key"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "SHA256:")).firstMatch.exists)
        XCTAssertTrue(app.staticTexts["Backed Up"].exists, "backed up, and out of iCloud Keychain, unless chosen")

        // The Secure Enclave keeps a key out of backups and iCloud Keychain.
        app.buttons["add-ssh-key"].tap()
        app.buttons["New Key"].waitToExist().tap()
        app.staticTexts["Storage"].waitToExist().tap()
        let enclave = app.switches["secure-enclave"].waitToExist()
        flip(enclave)
        XCTAssertEqual(app.switches["include-in-backups"].value as? String, "0")
        XCTAssertEqual(app.switches["include-in-icloud"].value as? String, "0")
        app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "The key is stored in the Secure Enclave")).firstMatch.waitToExist()
        flip(app.switches["require-owner"])
        app.textFields["ssh-key-name"].tap()
        app.textFields["ssh-key-name"].typeText("Enclave")
        app.buttons["Create"].tap()
        app.element("ssh-key-Enclave").waitToExist()
        XCTAssertTrue(app.staticTexts["Secure Enclave · Face ID"].exists)

        // What is not a private key is refused, in the form.
        app.buttons["add-ssh-key"].tap()
        app.buttons["Import Existing Key"].waitToExist().tap()
        app.navigationBars["Import SSH Key"].waitToExist()
        XCTAssertFalse(app.buttons["Import"].isEnabled, "nothing pasted yet")
        XCTAssertTrue(app.buttons["choose-ssh-key-file"].exists)
        let text = app.textViews["ssh-key-text"].waitToExist()
        text.tap()
        text.typeText("ssh-ed25519 AAAA not-a-private-key")
        app.buttons["Import"].tap()
        app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "This isn’t an SSH private key.")).firstMatch.waitToExist()
        app.buttons["Cancel"].tap()
        app.buttons["Discard Changes"].waitToExist().tap()

        app.buttons["Known Hosts"].waitToExist().tap()
        app.staticTexts["No Known Hosts"].waitToExist()
    }

    @MainActor
    func testPasswordSecurityKeepsPasswordsOnThisDevice() {
        let app = XCUIApplication.minibook()
        app.buttons["computer-Studio Mac"].waitToExist().press(forDuration: 1.0)
        app.buttons["Edit"].waitToExist().tap()
        app.openPasswordSecurity()
        let owner = app.switches["require-owner"].waitToExist()
        let backups = app.switches["include-in-backups"]
        XCTAssertEqual(owner.value as? String, "0")
        XCTAssertEqual(backups.value as? String, "1")
        XCTAssertFalse(app.switches["include-in-icloud"].exists, "passwords stay out of iCloud Keychain")
        flip(owner)
        XCTAssertEqual(owner.value as? String, "1")
        XCTAssertEqual(backups.value as? String, "1", "Face ID and backups go together")

        // Without a password there is nothing to keep.
        let password = app.secureTextFields["password"]
        password.tap()
        password.press(forDuration: 1.2)
        if app.menuItems["Select All"].waitForExistence(timeout: 2) { app.menuItems["Select All"].tap() }
        password.typeText(XCUIKeyboardKey.delete.rawValue)
        XCTAssertTrue(owner.waitForNonExistence(timeout: 15))
        XCTAssertFalse(app.staticTexts["Password Security"].exists)
    }

    /// Taps a switch where its control is: tapping a form row's title does not toggle it.
    @MainActor
    private func flip(_ toggle: XCUIElement) {
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
    }

    @MainActor
    private func openLibraryMenuItem(_ app: XCUIApplication, _ title: String) {
        if !app.buttons[title].exists { app.buttons["More"].firstMatch.tap() }
        app.buttons[title].waitToExist().tap()
    }

    /// A hardware keyboard's combinations go to the remote machine as key codes, not as text.
    @MainActor
    func testHardwareKeyCombination() throws {
        let app = XCUIApplication.minibook(autoConnect: true)
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        // A plain key first: on the iOS 26.1 simulator the first ⌘ combination XCUITest types after a
        // launch never reaches the app.
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "has keyboard focus"), "the remote display takes hardware keys: \(app.remoteDisplay.value ?? "")")
        try app.requireHardwareKeys()
        app.typeFirstHardwareKey()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 key presses"))
        app.typeKey("a", modifierFlags: .command)
        // ⌘ down and A down: two more key presses, and nothing more typed.
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "3 key presses"))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “b”"))
    }

    /// This device's clipboard goes to the remote computer when the user pastes: with the system
    /// paste control on the keyboard bar, then with ⌘V on a hardware keyboard.
    ///
    /// The clipboard is set by this runner, so to the app it is another app's. The system paste
    /// control hands it over without iOS asking. ⌘V and the toolbar's Paste menu read it in the
    /// press; on iOS 26.1 such a read, triggered by XCUITest, can block the app's main thread until
    /// the test times out, so the ⌘V half runs on iOS 27 and later.
    @MainActor
    func testClipboardHardwarePasteAndPasteControl() throws {
        let app = XCUIApplication.minibook(autoConnect: true)
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        // The simulated Mac puts something on the clipboard as it connects; let that land first.
        Thread.sleep(forTimeInterval: 2)

        // A copy can arrive while the paste key is already on screen.
        app.showInputPanel("System Keyboard")
        let shared = app.element("shared-keys").exists
        if !shared { app.revealAccessoryKey("accessory-paste") }
        let paste = app.element(shared ? "shared-paste" : "accessory-paste")
        XCTAssertTrue(paste.waitToExist().isHittable)
        UIPasteboard.general.string = "from the phone"
        // The key is made again for the copy, which is noticed within a second.
        Thread.sleep(forTimeInterval: 2)
        paste.waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 clipboard sends"))
        // ⌘ down, then V down: the paste reached the Mac as ⌘V.
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "2 key presses"))
        app.element("accessory-dismiss").tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 10))

        guard #available(iOS 27, *) else { return }
        // The remote display takes the hardware keyboard back from the system keyboard's field a
        // moment after that has gone; a key pressed before then is lost.
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "has keyboard focus"))
        try app.requireHardwareKeys()
        // A plain key first: on a freshly booted simulator the first ⌘ combination XCUITest types is
        // dropped before it reaches the app.
        app.typeFirstHardwareKey()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "3 key presses"))
        app.typeKey("v", modifierFlags: .command)
        // The simulator loses a hardware key now and then. Pressed again only if nothing at all
        // arrived: a ⌘V that came as keys without the clipboard is a failure, not a lost key.
        if !app.waitForRemoteDisplay(containing: "2 clipboard sends", timeout: 5),
           (app.remoteDisplay.value as? String ?? "").contains("3 key presses") {
            app.typeKey("v", modifierFlags: .command)
        }
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "2 clipboard sends"), "\(app.remoteDisplay.value ?? "")")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "5 key presses"), "\(app.remoteDisplay.value ?? "")")
    }

    @MainActor
    func testQualityIsChosenFromMore() {
        let app = XCUIApplication.minibook(scenario: "standard", autoConnect: true)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "Standard"))
        app.tapSessionControl("quality-menu")
        XCTAssertTrue(app.buttons["Adaptive Quality"].waitToExist().isSelected)
        // The page stays open and shows the choice, and so does the way to it.
        let full = app.buttons["Full Quality"]
        full.tap()
        XCTAssertTrue(full.wait(for: \.isSelected, toEqual: true, timeout: 5))
        XCTAssertFalse(app.buttons["Adaptive Quality"].isSelected)
        app.openMoreRows()
        let row = app.moreRow(app.buttons["quality-menu"])
        XCTAssertTrue(row.label.contains("Full Quality") || (row.value as? String ?? "").contains("Full Quality"), "\(row.label), \(row.value ?? "")")
        app.closeMore()
        app.tapSessionControl("quality-menu")
        XCTAssertTrue(full.waitToExist().isSelected)
    }

    @MainActor
    func testFilesBrowseAndDownload() {
        let app = XCUIApplication.minibook(autoConnect: true)
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.buttons["title-files"].waitToExist().tap()
        app.buttons["files-browse"].waitToExist().tap()
        // The simulated Mac's home folder.
        app.element("file-Documents").waitToExist().tap()
        app.element("file-Readme.txt").waitToExist().tap()
        let transfer = app.element("transfer-Readme.txt").waitToExist()
        let saved = NSPredicate(format: "label CONTAINS %@", "Saved to Files")
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: saved, object: transfer)], timeout: 15), .completed)
        app.buttons["files-up"].tap()
        app.element("file-Documents").waitToExist()
        app.buttons["Done"].tap()
        XCTAssertTrue(app.remoteDisplay.waitForExistence(timeout: 5))
    }

    @MainActor
    func testAppShortcutsFromAHardwareKeyboard() throws {
        let app = XCUIApplication.minibook(autoConnect: true)
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        try app.requireHardwareKeys()
        // A plain key first: the simulator drops the first modified key after a launch.
        app.typeFirstHardwareKey()

        // ⌃⌥⌘F is the app's own: full screen, and the Mac never sees an F.
        let chord: XCUIElement.KeyModifierFlags = [.control, .option, .command]
        app.typeKey("f", modifierFlags: chord)
        XCTAssertTrue(app.sessionTitle.waitForNonExistence(timeout: 5))
        app.typeKey("f", modifierFlags: chord)
        app.sessionTitle.waitToExist()
        // ⌃⌥⌘K presses the keyboard control: the on-screen input from Settings comes, then goes.
        app.typeKey("k", modifierFlags: chord)
        XCTAssertTrue(app.buttons["accessory-dismiss"].waitForExistence(timeout: 3) || app.buttons["show-system-keyboard"].isSelected)
        app.typeKey("k", modifierFlags: chord)
        XCTAssertFalse(app.buttons["show-system-keyboard"].waitToExist().isSelected)
        XCTAssertTrue((app.remoteDisplay.value as? String ?? "").contains("typed “b”,"), "only the b was typed at the Mac: \(app.remoteDisplay.value ?? "")")

        // Any other combination is the Mac's, ⌘ ones included: ⌘W closes a window there, not this session.
        app.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(app.remoteDisplay.exists)
        app.buttons["more-menu"].waitToExist()

        // ⌃⌥⌘W disconnects; in the library the usual ⌘N adds a computer.
        app.typeKey("w", modifierFlags: chord, until: app.buttons["computer-Studio Mac"])
        app.typeKey("n", modifierFlags: .command, until: app.textFields["address"])
    }

    @MainActor
    func testLibraryShortcutsFromAHardwareKeyboard() throws {
        let app = XCUIApplication.minibook()
        app.buttons["computer-Studio Mac"].waitToExist()
        try app.requireHardwareKeys()
        // ⌘N first: iOS has no use of its own for it, so it can be pressed again when the simulator
        // loses the first key after a launch.
        app.typeKey("n", modifierFlags: .command, until: app.textFields["address"])
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.textFields["address"].waitForNonExistence(timeout: 5))
        // iOS sometimes takes ⌘, for itself and opens the Settings app at its top level: about half
        // the time on the iPhone 17 simulator, now and then on the iPad Pro (both iOS 27.0). Not yet
        // checked on a device.
        XCTExpectFailure("iOS can take ⌘, and open the Settings app", options: .nonStrict())
        addTeardownBlock { @MainActor in XCUIApplication(bundleIdentifier: "com.apple.Preferences").terminate() }
        app.typeKey(",", modifierFlags: .command)
        app.switches["natural-scrolling"].waitToExist()
    }

    @MainActor
    func testInAWindowTheSessionIsAlwaysFullScreen() {
        let app = XCUIApplication.minibook(autoConnect: true, extra: ["-MiniBookWindowed"])
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        // No title bar, and nothing that leaves full screen: the session is the window.
        app.buttons["more-menu"].waitToExist()
        XCTAssertFalse(app.sessionTitle.exists)
        let top = app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08))
        let grip = app.buttons["collapse-controls"].waitToExist()
        grip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.15, thenDragTo: top)
        let middle = app.remoteDisplay.frame.midY
        app.element("control-strip").waitForFrame("at the top") { $0.midY < middle }
        XCTAssertGreaterThanOrEqual(grip.frame.minY.rounded(), 44)
        app.buttons["more-menu"].waitToExist().tap()
        app.buttons["Fit & Hide Controls"].waitToExist()
        XCTAssertFalse(app.buttons["Full Screen"].exists || app.buttons["Exit Full Screen"].exists)
        app.buttons["disconnect"].tap()
        app.buttons["computer-Studio Mac"].waitToExist()
    }

    @MainActor
    func testMovingTheToolbarAndItsHandleDoesNotClickTheDesktop() throws {
        let app = XCUIApplication.minibook(autoConnect: true)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        let centre = CGVector(dx: 0.5, dy: 0.5)
        let strip = app.element("control-strip")
        let grip = app.buttons["collapse-controls"].waitToExist()
        let more = app.buttons["more-menu"].waitToExist()
        let left = app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.5))
        grip.coordinate(withNormalizedOffset: centre).press(forDuration: 0.15, thenDragTo: left)
        let middle = app.remoteDisplay.frame
        strip.waitForFrame("down the left side") { $0.width < $0.height && $0.midX < middle.midX }
        // The closed iPhone Duo's side has room for the Keys button only, and for no Touch Mode.
        let mode = app.buttons["toggle-input-mode"]
        if mode.exists { XCTAssertLessThanOrEqual(mode.frame.maxY, grip.frame.minY) }
        let keys = app.buttons["pinned-key.41"].exists ? app.buttons["pinned-key.41"] : app.buttons["pinned-keys"].waitToExist()
        XCTAssertFalse(keys.frame.intersects(app.buttons["show-trackpad"].frame))
        let value = try XCTUnwrap(app.remoteDisplay.value as? String)
        let display = try XCTUnwrap(value.components(separatedBy: ", ").first { $0.hasPrefix("display ") })
        grip.tap()
        let handle = app.buttons["expand-controls"].waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: display), "Fit must not resize the remote desktop")
        let top = app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.18))
        handle.coordinate(withNormalizedOffset: centre).press(forDuration: 0.15, thenDragTo: top)
        handle.tap()
        grip.waitToExist()
        strip.waitForFrame("along the top") { $0.width > $0.height && $0.midY < middle.midY }
        XCTAssertFalse(grip.frame.intersects(more.frame))
        XCTAssertTrue((app.remoteDisplay.value as? String ?? "").contains("0 clicks"))
        app.disconnectSession()
        app.buttons["computer-Studio Mac"].waitToExist().tap()
        grip.waitToExist()
        strip.waitForFrame("still at the top") { $0.midY < middle.midY }
    }

    @MainActor
    func testSlidingDownThePanelSwitchDoesNotMoveTheToolbar() {
        let app = XCUIApplication.minibook(autoConnect: true)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        // A vertical toolbar has room to follow the finger down, even on a narrow phone.
        let grip = app.buttons["collapse-controls"].waitToExist()
        let left = app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.5))
        grip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.15, thenDragTo: left)
        app.element("control-strip").waitForFrame("down a side") { $0.width < $0.height }
        let keyboard = app.buttons["show-system-keyboard"].waitToExist()
        let trackpad = app.buttons["show-trackpad"].waitToExist()
        XCTAssertGreaterThan(trackpad.frame.midY, keyboard.frame.midY)
        let before = grip.frame.midY
        keyboard.press(forDuration: 0.4, thenDragTo: trackpad)
        app.element("deck-trackpad").waitToExist()
        XCTAssertTrue(trackpad.isSelected)
        // Opening the panel can temporarily displace the strip.
        app.buttons["hide-panel"].waitToExist().tap()
        grip.waitForFrame("back at \(before)") { abs($0.midY - before) <= 1 }
    }

    @MainActor
    func testDraggingAButtonToTheTopKeepsNoticesClear() {
        let app = XCUIApplication.minibook(scenario: "fallback", autoConnect: true)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "Standard"))
        let notice = app.element("session-banner").waitToExist()
        // A key on a wide toolbar, and the button that has them all on a narrow one.
        let keys = app.buttons["pinned-keys"].waitForExistence(timeout: 5) ? app.buttons["pinned-keys"] : app.buttons["pinned-key.41"]
        let top = app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15))
        keys.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.15, thenDragTo: top)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "0 key presses, 0 clicks"))
        app.element("control-strip").waitForFrame("above the notice") { $0.maxY < notice.frame.minY }
        app.buttons["collapse-controls"].tap()
        XCTAssertLessThan(app.buttons["expand-controls"].waitToExist().frame.maxY, notice.frame.minY)
    }

    @MainActor
    func testDoubleTappingTheGripDoesNotClickTheDesktop() {
        let app = XCUIApplication.minibook(autoConnect: true)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        let grip = app.buttons["collapse-controls"].waitToExist()
        grip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).doubleTap()
        app.buttons["expand-controls"].waitToExist()
        XCTAssertTrue((app.remoteDisplay.value as? String ?? "").contains("0 clicks"))
    }

    @MainActor
    func testKeyboardModifiersApplyToKeysWithoutClickingTheDesktop() {
        let app = XCUIApplication.minibook(autoConnect: true)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.showInputPanel("System Keyboard")
        app.keyboards.firstMatch.waitToExist()
        let bar = app.element("keyboard-accessory").waitToExist()
        let shared = app.element("shared-keys").exists
        let command = bar.buttons[shared ? "toolbar-command" : "modifier-command"].waitToExist()
        let option = bar.buttons[shared ? "toolbar-option" : "modifier-option"]
        let shift = app.element("modifier-shift")

        func expect(_ presses: Int, clicks: Int = 0, line: UInt = #line) {
            let counts = "typed “”, \(presses) key presses, \(clicks) clicks, 0 secondary clicks"
            XCTAssertTrue(app.waitForRemoteDisplay(containing: counts, timeout: 5), "\(app.remoteDisplay.value ?? "")", line: line)
        }
        expect(0)
        command.tap()
        expect(1)
        XCTAssertEqual(command.value as? String, "On for the next key")
        app.typeText("c")
        expect(2)
        XCTAssertEqual(command.value as? String, "Off")

        if !shared { app.revealAccessoryKey("modifier-option") }
        option.waitToExist().tap()
        expect(3)
        XCTAssertEqual(option.value as? String, "On for the next key")
        if !shared { app.revealAccessoryKey("modifier-shift") }
        shift.waitToExist().tap()
        shift.tap()
        expect(4)
        XCTAssertEqual(option.value as? String, "On for the next key")
        XCTAssertEqual(shift.value as? String, "Locked")
        if !shared { app.revealAccessoryKey("key-Escape", scrollingBack: true) }
        app.element("key-Escape").tap()
        expect(5)
        XCTAssertEqual(option.value as? String, "Off")
        XCTAssertEqual(shift.value as? String, "Locked")
        if !shared { app.revealAccessoryKey("modifier-shift") }
        shift.tap()
        XCTAssertEqual(shift.value as? String, "Off")
        expect(5)

        app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)).tap()
        expect(5, clicks: 1)
    }

    @MainActor
    func testClosingMoreAboveTheKeyboardDoesNotClickTheDesktop() {
        let app = XCUIApplication.minibook(autoConnect: true)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.showInputPanel("System Keyboard")
        app.buttons["more-menu"].waitToExist().tap()
        let item = app.buttons["Compose Text…"].firstMatch.waitToExist()
        let picture = app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.2))
        picture.tap()
        XCTAssertTrue(item.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "0 clicks, 0 secondary clicks"))
        picture.tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 clicks"))
    }

    /// On an iPhone More covers the trackpad, which then has no point beside it to tap. An iPad's popover leaves it in sight.
    @MainActor
    func testATapThatClosesAMenuDoesNotClickTheDesktopOrTheTrackpad() {
        let app = XCUIApplication.minibook(autoConnect: true)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.buttons["show-trackpad"].waitToExist().tap()
        let pad = app.element("deck-trackpad").waitToExist()
        let more = app.element("more-sheet"), isPad = UIDevice.current.userInterfaceIdiom == .pad

        func isBeside(_ menu: CGRect, _ offset: CGVector, of element: XCUIElement) -> Bool {
            let frame = element.frame
            let point = CGPoint(x: frame.minX + frame.width * offset.dx, y: frame.minY + frame.height * offset.dy)
            return app.windowFrame.contains(point) && !menu.contains(point)
        }
        /// Where More was, which has gone without a click.
        func closeMore(tapping offset: CGVector, of element: XCUIElement, line: UInt = #line) -> CGRect {
            app.openMoreRows(line: line)
            let menu = more.frame
            XCTAssertTrue(isBeside(menu, offset, of: element), "\(offset) of \(element.frame) is not beside \(menu)", line: line)
            element.coordinate(withNormalizedOffset: offset).tap()
            // A row can go because More went to another page.
            XCTAssertTrue(more.waitForNonExistence(timeout: 5), line: line)
            let value = app.remoteDisplay.value as? String ?? ""
            XCTAssertTrue(value.contains(", 0 clicks, 0 secondary clicks"), value, line: line)
            return menu
        }

        // More opens at the toolbar's leading end. An iPhone Duo has its clock at the other edge.
        let menu = closeMore(tapping: CGVector(dx: 0.75, dy: 0.2), of: app.remoteDisplay)
        let corner = CGVector(dx: 0.95, dy: 0.95)
        let others = [CGVector(dx: 0.05, dy: 0.95), CGVector(dx: 0.95, dy: 0.05), CGVector(dx: 0.05, dy: 0.05)]
        if let beside = isPad ? corner : ([corner] + others).first(where: { isBeside(menu, $0, of: pad) }) {
            _ = closeMore(tapping: beside, of: pad)
        } else {
            let area = pad.frame.insetBy(dx: pad.frame.width * 0.05, dy: pad.frame.height * 0.05)
            XCTAssertTrue(menu.contains(area), "\(menu) leaves some of \(area) in sight")
            XCTContext.runActivity(named: "More at \(menu) covers the trackpad at \(pad.frame)") { _ in }
        }
        // The next one counts, once.
        pad.coordinate(withNormalizedOffset: corner).tap()
        let once = ", 1 clicks, 0 secondary clicks"
        XCTAssertTrue(app.waitForRemoteDisplay(containing: once), "\(app.remoteDisplay.value ?? "")")
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue((app.remoteDisplay.value as? String ?? "").contains(once), "\(app.remoteDisplay.value ?? "")")
    }

    @MainActor
    func testControlStripFoldsAndOpens() {
        let app = XCUIApplication.minibook(autoConnect: true)
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.buttons["collapse-controls"].waitToExist().tap()
        let handle = app.buttons["expand-controls"].waitToExist()
        XCTAssertTrue(app.buttons["more-menu"].waitForNonExistence(timeout: 5))
        handle.tap()
        app.buttons["more-menu"].waitToExist()
        // Folding and opening the strip clicks nothing on the Mac.
        XCTAssertTrue((app.remoteDisplay.value as? String ?? "").contains("0 clicks"))
    }

    @MainActor
    func testOpeningTheTrackpadWithTwoTapsDoesNotPaste() {
        let app = XCUIApplication.minibook(autoConnect: true)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.waitForTheMacsCopy()
        // On a side edge other buttons, Paste among them, can come under the finger as the strip moves up.
        let grip = app.buttons["collapse-controls"].waitToExist()
        let side = app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.26))
        grip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.15, thenDragTo: side)
        app.showInputPanel("Trackpad")
        // Until the panel has settled, the app takes another tap for the second of a double tap.
        app.element("deck-trackpad").waitToExist().waitForFrame("open") { !$0.isEmpty }
        let control = app.buttons["show-trackpad"]
        control.tap()
        XCTAssertTrue(app.element("deck-trackpad").waitForNonExistence(timeout: 5))
        control.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).doubleTap()
        app.element("deck-trackpad").waitToExist()
        XCTAssertFalse(app.buttons["paste-clipboard"].exists)
        XCTAssertTrue((app.remoteDisplay.value as? String ?? "").contains("0 clipboard sends"))
    }

    /// At the top the toolbar stays where it is as the iOS keyboard comes up, and its keys row takes the
    /// toolbar's place.
    @MainActor
    func testAtTheTopADoubleTapOnTheKeyboardDoesNotClickTheDesktop() {
        let app = XCUIApplication.minibook(autoConnect: true)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        let centre = CGVector(dx: 0.5, dy: 0.5)
        app.enterFullScreen()
        app.floatToolbarIfInColumn()
        app.buttons["collapse-controls"].waitToExist().coordinate(withNormalizedOffset: centre)
            .press(forDuration: 0.15, thenDragTo: app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)))
        let middle = app.remoteDisplay.frame.midY
        app.element("control-strip").waitForFrame("at the top") { $0.midY < middle }
        // The toolbar has not moved, so another page's button takes the next touch.
        app.buttons["show-trackpad"].waitToExist().tap()
        app.element("deck-trackpad").waitToExist()
        app.buttons["show-trackpad"].tap()
        XCTAssertTrue(app.element("deck-trackpad").waitForNonExistence(timeout: 5))
        app.buttons["show-system-keyboard"].coordinate(withNormalizedOffset: centre).doubleTap()
        app.buttons["accessory-dismiss"].waitToExist()
        XCTAssertTrue((app.remoteDisplay.value as? String ?? "").contains("0 clicks, 0 secondary clicks"))
    }

    @MainActor
    func testSwitchingFromTrackpadToKeyboardDoesNotClickTheDesktop() {
        let app = XCUIApplication.minibook(autoConnect: true)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.showInputPanel("Trackpad")
        let button = app.buttons["show-system-keyboard"].waitToExist()
        button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).doubleTap()
        XCTAssertTrue(app.element("deck-trackpad").waitForNonExistence(timeout: 5))
        XCTAssertTrue((app.remoteDisplay.value as? String ?? "").contains("0 clicks, 0 secondary clicks"))
    }

    @MainActor
    func testFloatingTrackpad() {
        let app = XCUIApplication.minibook(autoConnect: true)
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))

        app.showInputPanel("Trackpad")
        let trackpad = app.element("deck-trackpad").waitToExist()
        trackpad.tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 clicks"))
        let strip = app.element("control-strip").frame
        let deck = app.element("input-deck").frame
        XCTAssertTrue(strip.maxY <= deck.minY + 1 || strip.maxX <= deck.minX + 1)

        app.showInputPanel("Hidden")
        XCTAssertTrue(trackpad.waitForNonExistence(timeout: 5))
    }

    @MainActor
    func testMacKeyLabelsMatchTouchesInARightToLeftDemo() {
        let app = XCUIApplication.minibook(scenario: "empty", autoConnect: true, extra: [
            "-MiniBookFoldOverride", "docked", "-AppleTextDirection", "YES", "-NSForceRightToLeftWritingDirection", "YES"
        ])
        app.remoteDisplay.waitToExist()
        // The row starts at the right, and the keys do not turn with it.
        XCTAssertGreaterThan(app.buttons["more-menu"].waitToExist().frame.midX, app.buttons["expand-trackpad"].waitToExist().frame.midX)
        XCTAssertLessThan(app.element("mac-key-s").waitToExist().frame.midX, app.element("mac-key-f").frame.midX)
        app.element("mac-key-s").waitToExist().tap()
        app.element("mac-key-f").tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “sf”"))
    }

    @MainActor
    func testLaptopKeyboardModifiers() {
        let app = openSessionForControls(docked: true)
        XCTAssertEqual(app.element("modifier-command-right").waitToExist().label, "Right Command")
        let command = app.element("mac-keyboard").descendants(matching: .any).matching(identifier: "modifier-command").firstMatch
        command.waitToExist()
        // Whatever trackpad the keys leave room for lies beside them, never over one.
        let beside = app.element("deck-trackpad")
        if beside.exists { XCTAssertFalse(beside.frame.intersects(app.element("mac-key-a").frame)) }
        command.tap()
        XCTAssertEqual(command.value as? String, "On for the next key")
        command.tap()
        XCTAssertEqual(command.value as? String, "Locked")
        command.tap()
        XCTAssertEqual(command.value as? String, "Off")
        app.element("mac-key-a").tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “a”"))
        let shift = app.element("mac-keyboard").descendants(matching: .any).matching(identifier: "modifier-shift").firstMatch
        shift.tap()
        app.element("mac-key-a").tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “aA”"))
        XCTAssertEqual(shift.value as? String, "Off", "a one-shot modifier is used up by the key")
        // XCUITest has no gesture that keeps a finger down while another taps, so what a held modifier does
        // to other keys is the package's `HeldModifierTests`'.
        shift.press(forDuration: 0.8)
        XCTAssertEqual(shift.value as? String, "Off", "a hold is not a tap")
        app.element("mac-key-a").tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “aAa”"))
    }

    /// Finish launching the library before starting the renderer on a cold simulator.
    @MainActor
    private func openSessionForControls(docked: Bool = false) -> XCUIApplication {
        let extra = docked ? ["-MiniBookFoldOverride", "docked"] : []
        let app = XCUIApplication.minibook(scenario: "controls", extra: extra)
        let computer = app.buttons["computer-Studio Mac"].waitToExist(60)
        // A busy Mac can lose the first tap after a launch. The library is then still there to tap.
        for _ in 0..<3 {
            computer.tap()
            if app.remoteDisplay.waitForExistence(timeout: 15) || !(computer.exists && computer.isHittable) { break }
        }
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance", timeout: 60))
        return app
    }

    @MainActor
    func testFoldedLikeALaptopTheKeysAndTrackpadShareTheLowerPane() {
        let app = openSessionForControls(docked: true)
        let controls = app.buttons["more-menu"].waitToExist()
        let keyboard = app.element("mac-keyboard").waitToExist()
        let trackpad = app.element("deck-trackpad").waitToExist()
        let expand = app.buttons["expand-trackpad"].waitToExist()
        let keys = app.buttons["show-mac-keyboard"].waitToExist()
        XCTAssertFalse(app.buttons["collapse-controls"].exists)
        XCTAssertFalse(app.buttons["expand-controls"].exists)
        XCTAssertFalse(app.buttons["enter-full-screen"].exists)
        XCTAssertTrue(keys.isSelected)
        XCTAssertFalse(expand.isSelected)
        XCTAssertLessThanOrEqual(app.remoteDisplay.frame.maxY, controls.frame.minY)
        XCTAssertLessThanOrEqual(controls.frame.maxY, keyboard.frame.minY)
        XCTAssertLessThanOrEqual(keyboard.frame.maxY, trackpad.frame.minY)
        let smallPad = trackpad.frame
        // On a Mac the top row, where the pane is tall enough for one, is a MacBook's.
        if app.element("mac-key-escape").exists {
            XCTAssertEqual(app.element("mac-key-f1").label, "Brightness Down")
            XCTAssertEqual(app.element("mac-key-f2").label, "Brightness Up")
            XCTAssertEqual(app.element("mac-key-f3").label, "Mission Control")
            XCTAssertEqual(app.element("mac-key-f4").label, "Spotlight")
            XCTAssertEqual(app.element("mac-key-f5").label, "Dictation")
            XCTAssertEqual(app.element("mac-key-f6").label, "Do Not Disturb")
            XCTAssertEqual(app.element("mac-key-f7").label, "F7")
        }
        app.element("mac-key-a").tap()
        trackpad.tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “a”"))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: ", 1 clicks, 0 secondary clicks"))

        app.tapSessionControl("toggle-input-mode")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "trackpad mode"))
        XCTAssertTrue(keyboard.exists)
        // Changing the mode leaves More open. Close it before testing the switch underneath.
        let more = app.element("more-sheet")
        if more.exists {
            app.buttons["close-more"].waitToExist().tap()
            XCTAssertTrue(more.waitForNonExistence(timeout: 5))
        }
        XCTAssertTrue(expand.isHittable)
        // Both outer edges of the switch take the first tap.
        let centre = CGVector(dx: 0.5, dy: 0.5)
        expand.coordinate(withNormalizedOffset: centre).withOffset(CGVector(dx: 0, dy: -20)).tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        XCTAssertTrue(expand.isSelected)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: ", 1 clicks, 0 secondary clicks"))
        XCTAssertFalse(keys.isSelected)
        XCTAssertGreaterThan(trackpad.frame.height, smallPad.height)
        XCTAssertLessThanOrEqual(controls.frame.maxY, trackpad.frame.minY)
        XCTAssertTrue(keys.isHittable)
        keys.coordinate(withNormalizedOffset: centre).withOffset(CGVector(dx: 0, dy: 20)).tap()
        keyboard.waitToExist()
        XCTAssertTrue(keys.isSelected)
        XCTAssertFalse(expand.isSelected)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: ", 1 clicks, 0 secondary clicks"))
    }

    /// Typing dims the row. The touch that brings it back also does its work.
    @MainActor
    func testTheLaptopRowLeavesOutTheKeyboardsKeysAndStillTakesATapWhileTyping() {
        let app = openSessionForControls(docked: true)
        app.element("mac-key-returnOrEnter").waitToExist()
        XCTAssertFalse(app.buttons["pinned-key.40"].exists, "return is on the keyboard below")
        for key in ["a", "s", "d", "f", "g"] { app.element("mac-key-\(key)").tap() }
        app.buttons["expand-trackpad"].tap()
        XCTAssertTrue(app.element("mac-keyboard").waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “asdfg”"))
        // Return is back, or behind the Keys button where the row is short.
        XCTAssertTrue(app.buttons["pinned-key.40"].waitForExistence(timeout: 5) || app.buttons["pinned-keys"].exists)
        app.buttons["show-mac-keyboard"].tap()
        app.element("mac-keyboard").waitToExist()
        XCTAssertTrue(app.buttons["pinned-key.40"].waitForNonExistence(timeout: 5))
    }

    @MainActor
    func testTheFoldedControlsStillWarnAboutPlainVNC() {
        let app = XCUIApplication.minibook(scenario: "vnc", autoConnect: true, extra: ["-MiniBookFoldOverride", "docked"])
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "Not Secure", timeout: 30))
        let more = app.buttons["more-menu"].waitToExist()
        let title = app.buttons["title-connection"]
        // Whichever leads to the connection says so.
        let button = title.exists ? title : more
        XCTAssertTrue((button.value as? String ?? "").contains("Not Secure"), "\(button.value ?? "")")
        if title.exists {
            title.tap()
        } else {
            app.openMoreRows()
            app.tapMoreRow(app.buttons["connection-details"])
        }
        let protection = app.element("connection-protection").waitToExist()
        XCTAssertTrue(protection.label.contains("Not Secure"), protection.label)
    }

    @MainActor
    func testAnOmarchyDesktopShowsItsWorkspacesAndWindowsAboveTheKeyboard() {
        let app = XCUIApplication.minibook(scenario: "omarchy", autoConnect: true, extra: ["-MiniBookFoldOverride", "docked"])
        app.buttons["workspace-2"].waitToExist()
        XCTAssertEqual(app.element("modifier-command").waitToExist().label, "Left Super")
        let menu = app.element("mac-key-omarchy-menu").waitToExist()
        XCTAssertEqual(menu.label, "Omarchy Menu")
        XCTAssertEqual(app.buttons["strip-menu"].waitToExist().label, menu.label)
        XCTAssertFalse(app.element("modifier-command-right").exists)
        menu.tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “”, 2 key presses"))
        XCTAssertEqual(app.element("modifier-command").value as? String, "Off")
        app.buttons["strip-show-windows"].waitToExist().tap()
        app.buttons["Trust"].firstMatch.waitToExist().tap()
        app.buttons["window-0xa1"].waitToExist()
        XCTAssertFalse(app.buttons["strip-show-windows"].exists)
        app.buttons["workspace-2"].waitToExist().tap()
        XCTAssertTrue(app.buttons["window-0xa1"].waitForNonExistence(timeout: 10))
    }

    @MainActor
    func testASleepingOmarchyScreenIsWokenFirstByItselfAndThenByATap() {
        let app = XCUIApplication.minibook(scenario: "omarchy-asleep", autoConnect: true)
        // Woken on connecting, and asleep again after eight seconds without input.
        app.buttons["wake-screen"].waitToExist(40).tap()
        XCTAssertTrue(app.buttons["wake-screen"].waitForNonExistence(timeout: 5))
    }

    /// Use the Duo’s own posture. Dividing even its open screen in half can leave room for only the strip.
    @MainActor
    private func showWindowsOnTheMap() throws -> XCUIApplication {
        let extra = XCUIApplication.isOnDuo ? [] : ["-MiniBookFoldOverride", "docked"]
        let app = XCUIApplication.minibook(scenario: "omarchy", autoConnect: true, extra: extra)
        // The toolbar slides to its place as the session starts, and a tap meanwhile misses.
        let zone = app.element("desktop-zone").waitToExist()
        zone.waitForFrame("at rest") { !$0.isEmpty }
        zone.tap()
        let show = app.buttons["map-show-windows"]
        if app.windowFrame.height < 700, !show.waitForExistence(timeout: 5), app.element("workspace-strip").exists {
            throw XCTSkip("this screen has no room for the Workspaces page")
        }
        show.waitToExist().tap()
        app.buttons["Trust"].firstMatch.waitToExist().tap()
        return app
    }

    @MainActor
    func testAWindowIsDraggedToAnotherWorkspaceOnTheMap() throws {
        let app = try showWindowsOnTheMap()
        // Alone on its workspace, so that it has a tile on the smallest phone too.
        let window = app.buttons["window-0xc1"].waitToExist()
        let source = app.buttons["workspace-3"].waitToExist()
        let destination = app.buttons["workspace-4"].waitToExist()
        // Empty cards shrink on narrow maps, so the cards change width after the drop.
        XCTAssertTrue(source.frame.contains(window.frame))
        window.press(forDuration: 0.1, thenDragTo: destination)
        let moved = expectation(for: NSPredicate { _, _ in window.exists && destination.frame.contains(window.frame) }, evaluatedWith: nil)
        wait(for: [moved], timeout: 10)
    }

    /// An empty workspace after the first five has no card to drag to. It is in the list of a held window, and
    /// has a card for as long as it is in use or on screen.
    @MainActor
    func testAWindowIsMovedToAnEmptyWorkspaceThatHasNoCard() throws {
        let app = try showWindowsOnTheMap()
        let window = app.buttons["window-0xc1"].waitToExist(), card = app.buttons["workspace-9"]
        XCTAssertFalse(card.exists)
        window.press(forDuration: 1.2)
        let move = app.buttons["move-window-0xc1"].waitToExist()
        XCTAssertEqual(move.label, "Move Night Drive to Workspace")
        move.tap()
        app.buttons["Workspace 9"].waitToExist()
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "move-to-workspace"
        shot.lifetime = .keepAlways
        add(shot)
        app.buttons["Workspace 9"].tap()
        XCTAssertTrue(move.waitForNonExistence(timeout: 5), "the list closes")
        card.waitToExist()
        wait(for: [expectation(for: NSPredicate { _, _ in window.exists && card.frame.contains(window.frame) }, evaluatedWith: nil)], timeout: 10)
        XCTAssertFalse(app.buttons["workspace-8"].exists)
        // Its last window closes: on screen it stays, and then it goes.
        window.tap()
        XCTAssertTrue(card.wait(for: \.isSelected, toEqual: true, timeout: 10))
        app.buttons["map-close"].waitToExist().tap()
        XCTAssertTrue(window.waitForNonExistence(timeout: 10))
        XCTAssertTrue(card.exists && card.isSelected)
        app.buttons["workspace-1"].tap()
        XCTAssertTrue(card.waitForNonExistence(timeout: 10))
    }

    /// Windows minimized or in the scratchpad are on no card, and come back to the workspace on screen.
    @MainActor
    func testHiddenWindowsComeBackToTheWorkspaceOnScreen() {
        let app = XCUIApplication.minibook(scenario: "omarchy-hidden", autoConnect: true)
        app.element("desktop-zone").waitToExist(30).tap()
        app.buttons["map-show-windows"].waitToExist().tap()
        app.buttons["Trust"].firstMatch.waitToExist().tap()
        app.buttons["workspace-3"].waitToExist().tap()
        XCTAssertTrue(app.buttons["workspace-3"].wait(for: \.isSelected, toEqual: true, timeout: 10))
        // How the workspaces arrange their windows, here and on the button that changes it.
        XCTAssertEqual(app.buttons["map-layout"].value as? String, "Scrolling")
        XCTAssertEqual(app.buttons["workspace-2"].value as? String, "2 windows, Floating")
        XCTAssertEqual(app.buttons["workspace-4"].value as? String, "0 windows, Tiling")
        let hidden = app.buttons["hidden-windows"].waitToExist()
        XCTAssertEqual(hidden.label, "3 hidden")
        hidden.tap()
        app.staticTexts["Minimized"].waitToExist()
        XCTAssertTrue(app.staticTexts["Scratchpad"].exists)
        XCTAssertFalse(app.buttons["btop, Foot"].waitToExist().isSelected)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "hidden-windows"
        shot.lifetime = .keepAlways
        add(shot)
        app.buttons["Reading list, Obsidian"].tap()
        let window = app.buttons["window-0xe1"].waitToExist()
        XCTAssertTrue(window.isSelected && app.buttons["workspace-3"].isSelected)
        XCTAssertEqual(hidden.label, "2 hidden")
    }

    /// On the open Duo the app frame is upright, but the list is on the right of a landscape window.
    @MainActor
    private func tapOutsideWindowList(in app: XCUIApplication) {
        if app.windowFrame.width > app.frame.width {
            app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.5)).tap()
        } else {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)).tap()
        }
    }

    /// Holding a workspace's card lists its windows, wherever it is held. A tap and a drag are as before.
    @MainActor
    func testAHeldWorkspaceListsItsWindows() {
        let app = XCUIApplication.minibook(scenario: "omarchy-crowded", autoConnect: true)
        app.element("desktop-zone").waitToExist(30).tap()
        app.buttons["map-show-windows"].waitToExist().tap()
        app.buttons["Trust"].firstMatch.waitToExist().tap()
        let tile = app.buttons["window-0xc1"].waitToExist()
        let listed = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'listed-window-'"))
        func dismiss() {
            tapOutsideWindowList(in: app)
            XCTAssertTrue(listed.firstMatch.waitForNonExistence(timeout: 5))
        }
        func hold(_ element: XCUIElement, at offset: CGVector = CGVector(dx: 0.5, dy: 0.5)) {
            element.coordinate(withNormalizedOffset: offset).press(forDuration: 1.2)
        }
        // By its number: all of them, by their titles, with the focused one marked.
        hold(app.buttons["workspace-1"], at: CGVector(dx: 0.1, dy: 0.1))
        let focused = app.buttons["listed-window-0xa1"].waitToExist()
        XCTAssertEqual(listed.count, 7)
        XCTAssertTrue(app.buttons["listed-window-0xa5"].label.hasPrefix("~/notes — nvim Ideas for the spring release.md"))
        XCTAssertEqual(focused.label, "~/app, Foot")
        XCTAssertTrue(focused.isSelected && !app.buttons["listed-window-0xa2"].isSelected)
        let move = app.element("move-window-0xa1").waitToExist()
        XCTAssertEqual(move.label, "Move ~/app to Workspace")
        XCTAssertGreaterThanOrEqual(min(move.frame.width, move.frame.height).rounded(), 44)
        XCTAssertLessThanOrEqual(focused.frame.maxX, move.frame.minX + 1)
        dismiss()
        // On a tile.
        hold(tile)
        XCTAssertEqual(app.buttons["listed-window-0xc1"].waitToExist().label, "Night Drive, Spotify")
        XCTAssertTrue(tile.label == "Spotify" && tile.value as? String == "Night Drive")
        XCTAssertEqual(listed.count, 1)
        dismiss()
        // One with nothing on it has no list: held, it is only tapped slowly.
        hold(app.buttons["workspace-4"])
        XCTAssertFalse(listed.firstMatch.waitForExistence(timeout: 1))
        // Choosing one goes to it.
        hold(app.buttons["workspace-2"], at: CGVector(dx: 0.1, dy: 0.1))
        app.buttons["listed-window-0xb3"].waitToExist().tap()
        XCTAssertTrue(app.buttons["workspace-2"].wait(for: \.isSelected, toEqual: true, timeout: 10))
        // To it, and not only to its workspace, which would be to another.
        hold(app.buttons["workspace-2"], at: CGVector(dx: 0.1, dy: 0.1))
        XCTAssertTrue(app.buttons["listed-window-0xb3"].waitToExist().isSelected && !app.buttons["listed-window-0xb1"].isSelected)
        dismiss()
        // Tapped, a card is gone to, and a tile's window too.
        app.buttons["workspace-4"].tap()
        XCTAssertTrue(app.buttons["workspace-4"].wait(for: \.isSelected, toEqual: true, timeout: 10))
        tile.tap()
        XCTAssertTrue(app.buttons["workspace-3"].wait(for: \.isSelected, toEqual: true, timeout: 10))
        // Dragged after a pause that has begun to lift the card, a window still moves. Nothing is listed or
        // gone to.
        app.buttons["workspace-2"].coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.1)).tap()
        XCTAssertTrue(app.buttons["workspace-2"].wait(for: \.isSelected, toEqual: true, timeout: 10))
        let destination = app.buttons["workspace-4"]
        tile.press(forDuration: 0.45, thenDragTo: destination)
        XCTAssertFalse(listed.firstMatch.exists)
        wait(for: [expectation(for: NSPredicate { _, _ in tile.exists && destination.frame.contains(tile.frame) }, evaluatedWith: nil)], timeout: 10)
        XCTAssertTrue(app.buttons["workspace-2"].isSelected)
    }

    /// As in a system menu, the finger that holds the card open slides to a window and is let go of on it.
    @MainActor
    func testAFingerHoldsAWorkspaceAndSlidesToAWindow() throws {
        let app = XCUIApplication.minibook(scenario: "omarchy-crowded", autoConnect: true)
        app.element("desktop-zone").waitToExist(30).tap()
        app.buttons["map-show-windows"].waitToExist().tap()
        app.buttons["Trust"].firstMatch.waitToExist().tap()
        let card = app.buttons["workspace-1"].waitToExist(), start = card.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.1))
        // Aim at a fully visible row. The closed Duo clips the sixth row above its map.
        start.press(forDuration: 1.2)
        let row = app.buttons["listed-window-0xa3"].waitToExist(), frame = row.frame, origin = app.remoteDisplay.frame.origin
        tapOutsideWindowList(in: app)
        XCTAssertTrue(row.waitForNonExistence(timeout: 5))
        let end = app.remoteDisplay.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX - origin.x, dy: frame.midY - origin.y))
        start.press(forDuration: 1.2, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertTrue(row.waitForNonExistence(timeout: 5), "letting go chooses the window")
        start.press(forDuration: 1.2)
        XCTAssertTrue(row.waitToExist().wait(for: \.isSelected, toEqual: true, timeout: 5))
        XCTAssertFalse(app.buttons["listed-window-0xa1"].isSelected)
        // The lower rows can be scrolled into view and chosen by tapping.
        let downloads = app.buttons["listed-window-0xa6"].waitToExist()
        end.withOffset(CGVector(dx: 0, dy: 55)).press(
            forDuration: 0.05, thenDragTo: end.withOffset(CGVector(dx: 0, dy: -50)), withVelocity: .slow, thenHoldForDuration: 0.2
        )
        downloads.tap()
        XCTAssertTrue(downloads.waitForNonExistence(timeout: 5))
        start.press(forDuration: 1.2)
        XCTAssertTrue(downloads.waitToExist().wait(for: \.isSelected, toEqual: true, timeout: 5))
    }

    @MainActor
    func testWindowsOffEveryScreenAreBroughtBackOrClosedFromTheMap() throws {
        let app = try showWindowsOnTheMap()
        let offScreen = app.buttons["off-screen-windows"].waitToExist()
        offScreen.tap()
        let closeAll = app.buttons["close-all-messages"].waitToExist()
        XCTAssertEqual(closeAll.label, "Close All Messages")
        // A tap near the top of this row used to bring Calculator forward instead.
        closeAll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .withOffset(CGVector(dx: 0, dy: -18)).tap()
        wait(for: [expectation(for: NSPredicate(format: "label BEGINSWITH '1 '"), evaluatedWith: offScreen)], timeout: 10)
        // To an empty workspace, so that it has a tile on the smallest phone too.
        let card = app.buttons["workspace-4"].waitToExist()
        card.tap()
        wait(for: [expectation(for: NSPredicate { _, _ in offScreen.exists && card.frame.contains(offScreen.frame) }, evaluatedWith: nil)], timeout: 10)
        offScreen.tap()
        let more = app.buttons["More for Calculator"].waitToExist()
        XCTAssertGreaterThanOrEqual(min(more.frame.width, more.frame.height).rounded(), 44)
        more.tap()
        XCTAssertTrue(app.buttons["Close"].waitForExistence(timeout: 5))
        app.buttons["Bring Here"].tap()
        XCTAssertTrue(offScreen.waitForNonExistence(timeout: 10))
        app.buttons["window-0xd3"].waitToExist()
    }

    @MainActor
    func testAnOmarchyDesktopIsSetUpToShowItsWindows() {
        let app = XCUIApplication.minibook(scenario: "omarchy-new", autoConnect: true, extra: ["-MiniBookFoldOverride", "docked"])
        app.buttons["strip-show-windows"].waitToExist().tap()
        app.buttons["Trust"].firstMatch.waitToExist().tap()
        app.buttons["window-setup-begin"].waitToExist().tap()
        let add = app.buttons["window-setup-add"].waitToExist()
        wait(for: [expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: add)], timeout: 10)
        add.tap()
        app.buttons["window-0xa1"].waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "authorized_keys"))
    }

    /// SSH is off at first, and still off the first time the user says it is on.
    @MainActor
    func testSSHIsTurnedOnFromTheSessionToShowAnOmarchyDesktopsWindows() {
        let app = XCUIApplication.minibook(scenario: "omarchy-no-ssh", autoConnect: true, extra: ["-MiniBookFoldOverride", "docked"])
        app.buttons["strip-show-windows"].waitToExist().tap()
        turnOnSSH(in: app)
        app.buttons["window-0xa1"].waitToExist()
        XCTAssertFalse(app.buttons["ssh-startup-connect"].exists)
    }

    @MainActor
    func testFilesTurnOnSSHAtAnOmarchyDesktopAndComeBack() {
        checkFilesSSHSetup(extra: [])
    }

    @MainActor
    func testFilesSSHSetupAtTheLargestTextSize() {
        checkFilesSSHSetup(extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
    }

    @MainActor
    private func checkFilesSSHSetup(extra: [String]) {
        let app = XCUIApplication.minibook(scenario: "omarchy-no-ssh", autoConnect: true,
                                       extra: ["-session.controlsCollapsed", "YES", "-toolbar.kept.omarchy", "more"] + extra)
        app.buttons["title-files"].waitToExist().tap()
        app.buttons["files-sign-in"].waitToExist().tap()
        app.navigationBars["Files"].waitToExist()
        // At the largest sizes the list hasn't loaded the row below the explanation yet.
        let setup = app.buttons["files-turn-on-ssh"]
        for _ in 0..<3 where !setup.exists || !setup.isHittable { app.swipeUp() }
        XCTAssertTrue(setup.waitToExist().isHittable)
        setup.tap()
        turnOnSSH(in: app, collapsed: true)
        app.navigationBars.buttons["Done"].waitToExist()
        XCTAssertFalse(app.buttons["ssh-startup-connect"].exists)
    }

    @MainActor
    private func turnOnSSH(in app: XCUIApplication, collapsed: Bool = false) {
        let command = app.staticTexts["window-setup-command"]
            .waitToExist(in: app, orNote: ["strip-show-windows", "Turn On SSH", "Set Up Windows", "window-setup-begin", "window-setup-add", "ssh-startup-connect"])
        XCTAssertTrue(command.label.hasPrefix("omarchy-setup-security-sshd --key="))
        keepPicture(of: app, "ssh-offer")
        app.buttons["window-setup-begin"].tap()
        let enter = app.buttons["window-setup-add"].waitToExist()
        wait(for: [expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: enter)], timeout: 10)
        keepPicture(of: app, "ssh-terminal")
        enter.tap()
        let connect = app.buttons["ssh-startup-connect"].waitToExist()
        XCTAssertEqual(connect.label, "Connect")
        // The end of the command: the display tells only the last of what was typed.
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "MiniBook"))
        keepPicture(of: app, "ssh-startup")
        if collapsed {
            let expand = app.buttons["expand-controls"].waitToExist()
            let prompt = app.element("ssh-startup").waitToExist()
            XCTAssertFalse(prompt.frame.intersects(app.element("control-strip").frame))
            XCTAssertTrue(expand.isHittable)
        }
        connect.tap()
        wait(for: [expectation(for: NSPredicate(format: "label == 'Try Again'"), evaluatedWith: connect)], timeout: 10)
        keepPicture(of: app, "ssh-still-off")
        connect.tap()
        app.buttons["Trust"].firstMatch.waitToExist().tap()
    }

    @MainActor
    private func keepPicture(of app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testSettingUpOmarchyIsExplainedBesideAMac() {
        let app = XCUIApplication.minibook(scenario: "empty")
        app.buttons["Set Up Omarchy"].waitToExist().tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'omarchy pkg add wayshare'")).firstMatch.waitForExistence(timeout: 10))
        keepPicture(of: app, "omarchy-help")
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["Set Up a Mac"].waitForExistence(timeout: 5))
    }

    /// The badge on a saved computer says Nearby too, so the section has a name of its own.
    @MainActor
    func testNearbyListsOnlyComputersThatAreNotSaved() {
        var app = XCUIApplication.minibook(scenario: "showcase")
        app.buttons["discovered-Kitchen iMac"].waitToExist()
        XCTAssertEqual(app.staticTexts["nearby-section"].waitToExist().label, "Nearby")
        app.terminate()
        app = XCUIApplication.minibook(scenario: "saved-nearby")
        let card = app.buttons["computer-Studio Mac"].waitToExist()
        let online = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS 'On this network'"), object: card)
        XCTAssertEqual(XCTWaiter().wait(for: [online], timeout: 10), .completed, "the saved computer is near")
        XCTAssertFalse(app.staticTexts["nearby-section"].exists)
    }

    @MainActor
    func testDesktopOnlyClearsTheInputDeckAndRestoresControlsOnDemand() {
        let app = openSessionForControls()
        app.buttons["show-system-keyboard"].waitToExist().tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        app.buttons["more-menu"].tap()
        app.menuItem("Fit & Hide Controls").tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        if app.buttons["move-toolbar"].exists {
            XCTAssertTrue(app.buttons["more-menu"].isHittable)
            XCTAssertFalse(app.buttons["collapse-controls"].exists || app.buttons["expand-controls"].exists)
        } else {
            app.buttons["expand-controls"].waitToExist()
            XCTAssertTrue(app.buttons["more-menu"].waitForNonExistence(timeout: 5))
        }
        XCTAssertFalse(app.buttons["enter-full-screen"].exists)
        XCTAssertTrue(app.remoteDisplay.exists)
        app.showControls()
        XCTAssertFalse(app.buttons["show-system-keyboard"].waitToExist().isSelected)
        XCTAssertFalse(app.buttons["show-trackpad"].isSelected)
        app.exitFullScreen()
    }

    @MainActor
    func testTheTrackpadBesideTheMacKeyboardGrowsOverTheKeysWhileAFingerCrossesThem() {
        let app = openSessionForControls(docked: true)
        let keyboard = app.element("mac-keyboard").waitToExist()
        let trackpad = app.element("deck-trackpad").waitToExist()
        XCTAssertFalse(trackpad.frame.intersects(app.element("mac-key-a").frame), "the trackpad is beside the keys")
        app.element("mac-key-a").tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “a”"))

        // Slide before tapping the trackpad. A tap immediately followed by a slide is a drag.
        // The pointer goes with the finger, and no key is pressed where it lifts.
        let start = trackpad.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: app.element("mac-key-g").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “a”,"), "\(app.remoteDisplay.value ?? "")")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 0 clicks"), "\(app.remoteDisplay.value ?? "")")
        // With the finger up the keys are keys again.
        app.element("mac-key-g").tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “ag”"), "\(app.remoteDisplay.value ?? "")")
        trackpad.tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 clicks"))

        app.buttons["expand-trackpad"].waitToExist().tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["expand-trackpad"].isSelected)
        // The trackpad alone is the whole deck, and its button is where the other was.
        let restore = app.buttons["show-mac-keyboard"].waitToExist()
        app.element("deck-trackpad").waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "2 clicks"))
        restore.tap()
        app.element("mac-keyboard").waitToExist()
        XCTAssertTrue(restore.isSelected)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “ag”,"), "\(app.remoteDisplay.value ?? "")")
    }
}
