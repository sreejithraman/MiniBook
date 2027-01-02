// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later
// Modified 2026-12-13. Test the laptop deck and the movable toolbar grip.

import GameController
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
        app.expectRemoteDisplay(staysAt: "1 clicks", "a pinch must not click")

        app.tapSessionControl("toggle-input-mode")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "trackpad mode"))

        app.disconnectSession()
        app.buttons["computer-Studio Mac"].waitToExist()
    }

    @MainActor
    func testFitThisDeviceFillsTheSpaceAboveAndBesideTheToolbar() throws {
        let app = XCUIApplication.minibook(scenario: "fit-to-device", autoConnect: true)
        let strip = app.element("control-strip").waitToExist()
        let screen = app.remoteDisplay.waitToExist().frame
        try XCTSkipIf(screen.width > screen.height || strip.frame.height > strip.frame.width, "Needs an upright screen with the toolbar below.")
        app.expectRemoteDisplay(staysAt: ", display requests 0")
        let picture = app.element("remote-picture").frameAtRest()
        XCTAssertEqual(picture.minX, screen.minX, accuracy: 3)
        XCTAssertEqual(picture.maxX, screen.maxX, accuracy: 3)
        XCTAssertEqual(picture.maxY, strip.frame.minY - 8, accuracy: 3)

        app.moveToolbar(to: .left)
        let left = strip.frame.maxX + 8
        app.element("remote-picture").waitForFrame("beside the toolbar") {
            abs($0.minX - left) <= 3 && abs($0.maxX - screen.maxX) <= 3 && $0.height > picture.height + 50
        }
        app.expectRemoteDisplay(staysAt: ", display requests 1")
    }

    @MainActor
    func testFitThisDeviceResizesOnceForAppsAndTrackpadTogether() {
        let app = XCUIApplication.minibook(scenario: "fit-to-device", autoConnect: true, extra: ["-session.inputPanel", "hidden"])
        app.expectRemoteDisplay(staysAt: ", display requests 0")
        app.press(.trackpad)
        app.element("deck-trackpad").waitToExist()
        app.expectRemoteDisplay(staysAt: ", display requests 1")
        app.press(.desktop)
        XCTAssertTrue(app.wait(5) { app.isOpen(.desktop) })
        app.expectRemoteDisplay(staysAt: ", display requests 1")
        app.press(.trackpad)
        app.expectRemoteDisplay(staysAt: ", display requests 1")
        app.press(.trackpad)
        app.expectRemoteDisplay(staysAt: ", display requests 2")
    }

    @MainActor
    func testEachTurnResizesOnceWithTheKeyboardOpenOrInFullScreen() throws {
        let app = XCUIApplication.minibook(scenario: "fit-to-device", autoConnect: true)
        let screen = app.remoteDisplay.waitToExist().frame
        try XCTSkipUnless(screen.width < screen.height, "Starts upright.")
        app.press(.keyboard)
        XCTAssertTrue(app.wait(5) { app.isOpen(.keyboard) })
        app.expectRemoteDisplay(staysAt: ", display requests 0")
        XCTAssertTrue(app.turnToLandscape())
        app.expectRemoteDisplay(staysAt: ", display requests 1")
        app.press(.keyboard)
        XCTAssertTrue(app.wait(5) { !app.isOpen(.keyboard) })
        app.expectRemoteDisplay(staysAt: ", display requests 1")

        if app.enterFullScreen(ifOffered: true) {
            app.expectRemoteDisplay(staysAt: ", display requests 1")
            XCUIDevice.shared.orientation = .portrait
            XCTAssertTrue(app.wait(10) { app.windowFrame.height > app.windowFrame.width })
            app.expectRemoteDisplay(staysAt: ", display requests 2")
            app.exitFullScreen()
            app.expectRemoteDisplay(staysAt: ", display requests 2")
        }
    }

    /// A display fitted to an HDR screen is HDR, and the connection details say so beside its size.
    @MainActor
    func testTheConnectionDetailsSayHDROnlyWhileADisplayIsHDR() {
        let app = XCUIApplication.minibook(scenario: "fit-to-device", autoConnect: true, extra: ["-MiniBookHDRScreen"])
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        // The display's own row, so that details that are closed or without it never pass for SDR.
        let row = app.element("connection-details-view").descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS ' × '")).firstMatch
        /// The details can follow a change a moment later.
        func assertDisplay(isHDR: Bool, _ message: String, line: UInt = #line) {
            app.buttons["title-connection"].waitToExist().tap()
            let protection = app.element("connection-protection").waitToExist()
            XCTAssertTrue(protection.label.hasPrefix("Direct Connection"), protection.label)
            row.waitToExist()
            XCTAssertTrue(app.wait(15) { row.exists && row.label.contains("HDR") == isHDR }, "\(message): \(row.label)", line: line)
        }

        assertDisplay(isHDR: true, "fitted to an HDR screen")
        // Beside the panel, which can be nearly as high as the screen, and above the toolbar.
        app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.5)).tap()
        XCTAssertTrue(app.element("connection-protection").waitForNonExistence(timeout: 5))

        // Turned off in More, the display goes back to SDR, and the details say so.
        app.openMoreRows()
        let toggle = app.element("high-dynamic-range")
        XCTAssertTrue(app.moreRow(toggle).isSelected)
        app.tapMoreRow(toggle)
        XCTAssertTrue(toggle.wait(for: \.isSelected, toEqual: false, timeout: 5))
        app.closeMore()
        assertDisplay(isHDR: false, "turned off")
    }

    /// At the largest text sizes an address takes most of the screen, so the sheet is full height and the
    /// keyboard waits. With only one of the two, it opens as ever.
    @MainActor
    func testAnAddressInTheLargestTextIsReadBeforeTheKeyboardOpens() {
        let largest = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        func signIn(isLarge: Bool, hasAddress: Bool) -> XCUIApplication {
            let app = XCUIApplication.minibook(
                scenario: hasAddress ? "first-launch" : "bad-password", autoConnect: !hasAddress, extra: isLarge ? largest : []
            )
            if hasAddress {
                let found = app.buttons["discovered-Kitchen iMac"].waitToExist()
                for _ in 0..<8 where !found.isHittable { app.swipeUp() }
                found.tap()
            }
            let identity = app.element("prompt-identity").waitToExist().label
            XCTAssertEqual(identity, hasAddress ? "Kitchen iMac, kitchen-imac.local, Screen Sharing" : "Studio Mac, Screen Sharing")
            return app
        }
        for (isLarge, hasAddress) in [(false, true), (true, false)] {
            let app = signIn(isLarge: isLarge, hasAddress: hasAddress)
            XCTAssertTrue(app.buttons["Sheet Grabber"].waitForExistence(timeout: 5), "half height, large text: \(isLarge)")
            let fields = [app.textFields["prompt-username"], app.secureTextFields["prompt-password"]]
            XCTAssertTrue(app.wait(10) { fields.contains(where: \.hasFocus) }, "ready to type, large text: \(isLarge)")
        }

        let app = signIn(isLarge: true, hasAddress: true)
        let username = app.textFields["prompt-username"], password = app.secureTextFields["prompt-password"]
        XCTAssertFalse(app.wait(3) { username.hasFocus || password.hasFocus || app.keyboards.firstMatch.exists || app.buttons["Sheet Grabber"].exists })
        for field in [username, password] {
            // Typing in the one before may still move it.
            for _ in 0..<6 where !app.wait(3, until: { field.isHittable }) { app.swipeUp(velocity: .slow) }
            field.tap()
            XCTAssertTrue(app.wait(10) { field.hasFocus })
            field.typeText("demo")
            XCTAssertTrue(field.isHittable, "what is typed can be seen")
        }
        XCTAssertEqual(username.value as? String, "demo")
        app.buttons["Connect"].tap()
        app.remoteDisplay.waitToExist()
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
        app.expectRemoteDisplay(staysAt: "typed “”, 0 key presses, 0 clicks")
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
        // Nobody typed its name, so where it is goes with it.
        let identity = app.element("prompt-identity").label
        XCTAssertTrue(identity.contains("Kitchen iMac") && identity.contains("kitchen-imac.local"), identity)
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
        // Saved, with its password: it is now a computer of the library, and connects without asking. It goes by the
        // name it gave for itself, which every simulated Mac has.
        let saved = app.buttons["computer-Studio Mac"].waitToExist()
        saved.tap()
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        XCTAssertFalse(app.secureTextFields["prompt-password"].exists)
    }

    /// What was on screen as one session ended is there in the next.
    @MainActor
    func testKeyboardControlFullScreenAndStripCarryOverToTheNextSession() {
        let app = XCUIApplication.minibook(autoConnect: true)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        XCTAssertFalse(app.isOpen(.keyboard) || app.isOpen(.trackpad))
        app.enterFullScreen()
        app.showInputPanel("System Keyboard")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        // More opens from the whole toolbar, and stays open as it is made small.
        app.openMoreRows()
        app.buttons["collapse-controls"].tap()
        let handle = app.buttons["expand-controls"].waitToExist()
        app.buttons["disconnect"].tap()

        app.buttons["computer-Studio Mac"].waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.wait(5) { app.isOpen(.keyboard) })
        handle.waitToExist()
        XCTAssertFalse(app.sessionTitle.exists, "still in full screen")
    }

    @MainActor
    func testAddingAnOmarchyComputerOffersAnOverrideOnlyForTailRemote() {
        let app = XCUIApplication.minibook(scenario: "tailremote")
        app.buttons["add-computer"].waitToExist().tap()
        let address = app.textFields["address"].waitToExist()
        address.tap()
        address.typeText("omarchy")
        let toggle = app.switches["use-tailremote"].firstMatch.waitToExist()
        XCTAssertTrue(app.staticTexts["TailRemote for Omarchy"].waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "1")
        flip(toggle)
        XCTAssertTrue(app.wait(5) { toggle.value as? String == "0" })
        XCTAssertTrue(app.staticTexts["TailRemote for Omarchy"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.textFields["username"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testSavedMacRemembersTailRemote() {
        let app = XCUIApplication.minibook(scenario: "tailremote-mac")
        let computer = app.buttons["computer-Studio Mac"]
        computer.waitToExist().tap()
        app.remoteDisplay.waitToExist()
        app.disconnectSession()
        computer.waitToExist().tap()
        XCTAssertTrue(app.buttons["Keep Using Screen Sharing"].waitForExistence(timeout: 5))
        app.buttons["Use TailRemote"].tap()
        app.remoteDisplay.waitToExist()
        app.disconnectSession()
        computer.waitToExist().tap()
        app.remoteDisplay.waitToExist()
        XCTAssertFalse(app.buttons["Use TailRemote"].exists)
    }

    @MainActor
    func testSavedOmarchyRemembersTheConnectionChoice() {
        let app = XCUIApplication.minibook(scenario: "tailremote")
        let computer = app.buttons["computer-Omarchy"]
        computer.waitToExist().tap()
        app.remoteDisplay.waitToExist()
        app.disconnectSession()
        computer.waitToExist().tap()
        app.buttons["Keep Using WayShare"].waitToExist().tap()
        app.remoteDisplay.waitToExist()
        app.disconnectSession()
        computer.waitToExist().tap()
        app.remoteDisplay.waitToExist()
        XCTAssertFalse(app.buttons["Keep Using WayShare"].exists)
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
        app.element("deck-trackpad").waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 clicks"))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 of 4 complete"))
        app.tapPinnedKey("editing.copy")
        app.closeKeys()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "2 key presses"))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "2 of 4 complete"))
        app.press(.keyboard)
        XCTAssertTrue(app.wait(5) { app.isOpen(.keyboard) })
        app.typeText("hello")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “hello”"))
        app.buttons["finish-demo"].waitToExist().tap()
        app.buttons["add-by-address"].waitToExist()
        XCTAssertFalse(app.buttons["computer-Demo Mac"].exists)
    }

    @MainActor
    func testTheZoomControlSlidesAndATapGoesThereAndBackWithoutClicking() throws {
        // Along a side even an iPhone's toolbar is long enough for Zoom.
        let app = XCUIApplication.minibook(autoConnect: true, extra: ["-session.upright.controlsEdge", "left"])
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        let zoom = app.element("zoom").waitToExist()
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
        app.expectRemoteDisplay(staysAt: "0 clicks, 0 secondary clicks")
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
    func testSwitchingPanelsLeavesTheToolbarWhereItIs() {
        let app = XCUIApplication.minibook(autoConnect: true)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.showInputPanel("System Keyboard")
        XCTAssertTrue(app.keyboards.keys["q"].waitForExistence(timeout: 10))
        let strip = app.element("control-strip"), place = strip.frameAtRest()
        app.showInputPanel("Trackpad")
        let trackpad = app.element("deck-trackpad").waitToExist()
        XCTAssertTrue(app.keyboards.keys["q"].waitForNonExistence(timeout: 5))
        XCTAssertEqual(strip.frame, place)
        let deck = app.element("input-deck").frame
        XCTAssertTrue(place.maxY <= deck.minY + 1 || place.maxX <= deck.minX + 1, "\(place) over \(deck)")
        // Both the trackpad and the desktop take a tap as always.
        trackpad.tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 clicks"))
        app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.3)).tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "2 clicks"))
        XCTAssertTrue(trackpad.exists)
        // Behind Keys, a key can be pressed again. A shortcut closes them.
        for (key, presses) in [("key.41", 1), ("key.43", 2), ("system.spotlight", 4)] {
            app.tapPinnedKey(key)
            XCTAssertTrue(app.waitForRemoteDisplay(containing: " \(presses) key presses, 2 clicks"), "\(app.remoteDisplay.value ?? "")")
        }
        app.closeKeys()
        app.showInputPanel("Desktop")
        XCTAssertEqual(strip.frame, place)
        app.showInputPanel("System Keyboard")
        XCTAssertTrue(app.keyboards.keys["q"].waitForExistence(timeout: 5))
        XCTAssertEqual(strip.frame, place)
        app.typeText("ok")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “ok”"))
        app.showInputPanel("Hidden")
        XCTAssertFalse(trackpad.exists)
    }

    /// Paste and the grid of keys open over the keyboard without closing it, so the toolbar does not move. More has
    /// the keyboard's place, and closing it brings back both.
    @MainActor
    func testMenusOverTheKeyboardLeaveTheToolbarAndMoreBringsItBack() {
        let app = XCUIApplication.minibook(autoConnect: true)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.showInputPanel("Trackpad")
        let panel = app.element("input-deck").waitToExist()
        panel.waitForFrame("open") { !$0.isEmpty }
        let trackpad = panel.frame
        app.showInputPanel("System Keyboard")
        let key = app.keyboards.keys["q"]
        XCTAssertTrue(key.waitForExistence(timeout: 10))
        let strip = app.element("control-strip"), place = strip.frameAtRest()
        func check(_ name: String) {
            // Longer than the keyboard takes to leave.
            for _ in 0..<5 {
                XCTAssertEqual(strip.frame, place, name)
                XCTAssertTrue(key.exists && app.isOpen(.keyboard), name)
                Thread.sleep(forTimeInterval: 0.15)
            }
        }
        app.openMoreRows()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        // More has the panel's place, and the toolbar keeps its own.
        let more = app.element("more-panel")
        more.waitForFrame("in the panel's place") {
            // On an iPad the keyboard is taller than the panels, and leaves More the room up to the toolbar.
            abs($0.minX - trackpad.minX) < 1 && abs($0.maxY - trackpad.maxY) < 1
                && abs($0.width - trackpad.width) < 1 && $0.height > trackpad.height * 0.8 && !$0.intersects(place)
        }
        XCTAssertEqual(strip.frame, place)
        app.closeMore()
        XCTAssertTrue(key.waitForExistence(timeout: 10))
        strip.waitForFrame("where it was") { $0 == place }
        XCTAssertTrue(strip.stays { strip.frame == place }, "\(strip.frame) and not \(place)")
        check("More closed")
        app.buttons["paste-menu"].press(forDuration: 0.8)
        app.pasteItem(.other).waitToExist()
        check("Paste")
        app.closeMore()
        app.toolbarKey("pinned-keys").tap()
        app.element("shortcut-pages").waitToExist()
        check("the keys")
        app.closeKeys()
        app.expectRemoteDisplay(staysAt: " 0 key presses, 0 clicks")
    }

    @MainActor
    func testTheTrackpadUnderTheMapGrowsOverItWhileAFingerCrossesIt() {
        let app = XCUIApplication.minibook(scenario: "omarchy", autoConnect: true)
        app.press(.desktop)
        let workspace = app.buttons["workspace-2"].waitToExist()
        let start = app.element("deck-trackpad").waitToExist().coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: workspace.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)))
        app.expectRemoteDisplay(staysAt: "0 key presses, 0 clicks")
        // With the finger up the map is a map again.
        XCTAssertTrue(workspace.waitToExist().isHittable)
        workspace.tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "2 key presses"), "\(app.remoteDisplay.value ?? "")")
    }

    @MainActor
    func testComposeTextKeepsEditsLocalUntilSendAndReturnsTheKeyboard() {
        let app = XCUIApplication.minibook(autoConnect: true)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.press(.trackpad)
        app.tapPinnedKey("composeText")
        let draft = app.element("text-draft").waitToExist()
        XCTAssertFalse(app.buttons["send-text"].isEnabled)
        draft.typeText("cancelled")
        app.buttons["cancel-text"].tap()
        app.buttons["Discard Draft"].waitToExist().tap()
        XCTAssertTrue(draft.waitForNonExistence(timeout: 5))
        app.expectRemoteDisplay(staysAt: "typed “”, 0 key presses, 0 clicks")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "has keyboard focus"))
        XCTAssertFalse(draft.exists, "once is enough")
        app.press(.keyboard)
        XCTAssertTrue(app.wait(5) { app.isOpen(.keyboard) })
        app.tapPinnedKey("composeText")
        draft.waitToExist().typeText("a draft")
        app.buttons["send-text"].waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “a draft”"))
        XCTAssertTrue(app.wait(5) { app.isOpen(.keyboard) })
        app.typeText("!")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “a draft!”"))
    }

    /// Whatever has the keyboard as the sheet opens can be slow to let go of it. Nobody taps the text here.
    @MainActor
    func testComposeTextGetsTheKeyboardFromWhatIsSlowToLetGo() {
        let app = XCUIApplication.minibook(autoConnect: true, extra: ["-MiniBookKeyboardIsHeld", "-toolbar.kept.mac", "more", "-toolbar.pinned.mac", "(\"composeText\")"])
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "has keyboard focus"))
        let draft = app.element("text-draft")
        for isFromMore in [false, true] {
            if isFromMore {
                app.buttons["collapse-controls"].waitToExist().tap()
                app.buttons["expand-controls"].waitToExist()
                // The whole toolbar has one of its own until it has gone.
                XCTAssertTrue(app.wait(5) { app.buttons.matching(identifier: "more-menu").count == 1 })
                app.buttons["more-menu"].tap()
                app.buttons["compose-text"].waitToExist().tap()
            } else {
                app.tapPinnedKey("composeText")
            }
            draft.waitToExist()
            XCTAssertTrue(app.wait(10) { draft.hasFocus }, "no keyboard, from More: \(isFromMore)")
            app.typeText("ab")
            XCTAssertTrue(draft.waitForValue("ab"), "\(draft.value ?? "")")
            // Asking has stopped: the question has the screen, and the session gets the keyboard back.
            app.buttons["cancel-text"].tap()
            app.buttons["Discard Draft"].waitToExist().tap()
            XCTAssertTrue(draft.waitForNonExistence(timeout: 5))
            XCTAssertTrue(app.waitForRemoteDisplay(containing: "has keyboard focus"))
            app.expectRemoteDisplay(staysAt: "typed “”, 0 key presses, 0 clicks")
        }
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

    /// The iPad's keyboard has a Hide key of its own, which only iOS hears.
    @MainActor
    func testTheKeyboardsOwnHideKeyTurnsSystemKeyboardOff() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Only an iPad's keyboard has the key")
        var app = XCUIApplication(), isHidden = false
        // The simulator counts as having a hardware keyboard, with which the key may only minimize this one
        // and leave the bar. A stay on the Home Screen ends that: in a new simulator with a hardware key
        // typed after it, in one that has run other tests without.
        for types in [true, false, true, false] {
            app = XCUIApplication.minibook(autoConnect: true)
            XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
            app.showInputPanel("System Keyboard")
            let hide = app.keyboards.buttons["Hide keyboard"]
            hide.waitToExist()
            XCUIDevice.shared.press(.home)
            Thread.sleep(forTimeInterval: 3)
            app.activate()
            XCTAssertTrue(app.wait(10) { app.isOpen(.keyboard) }, "leaving the app keeps the keyboard on")
            if types { app.typeKey("a", modifierFlags: []) }
            // iOS may minimize the keyboard for that, a moment later.
            Thread.sleep(forTimeInterval: 1.5)
            guard hide.isHittable else { continue }
            hide.tap()
            isHidden = app.wait(5) { !app.isOpen(.keyboard) }
            if isHidden { break }
            XCTAssertFalse(hide.isHittable, "the keyboard came back by itself")
        }
        if !isHidden {
            // iOS keeps the keyboard's bar only for a hardware keyboard. Without both, the app missed the key.
            let bar = app.keyboards.firstMatch, height = bar.exists ? bar.frame.intersection(app.windowFrame).height : 0
            XCTAssertTrue(GCKeyboard.coalesced != nil && height > 0 && height < 120, "Hide left System Keyboard on, with \(height) points of the keyboard on screen")
            throw XCTSkip("iOS only minimized the keyboard for a hardware one")
        }

        XCTAssertTrue(app.waitForRemoteDisplay(containing: "has keyboard focus"), "a hardware keyboard goes on working")
        app.typeKey("b", modifierFlags: [])
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "b”"))
        app.press(.keyboard)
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
        app.noteWhatShows(["delete", "control-strip"])
        let verbatim = "Teh  cafe's -- \"é\" 😀日本"
        app.typeText(verbatim)
        app.expectRemoteDisplay(staysAt: "typed “\(verbatim)”, 0 key presses")
        let delete = app.keyboards.keys["delete"].firstMatch.waitToExist()
        // Keys of a keyboard that is off the screen are still there to be found.
        delete.waitForFrame("on screen after typing") { app.windowFrame.insetBy(dx: -1, dy: -1).contains($0) }
        func count() -> Int {
            (app.remoteDisplay.value as? String ?? "").firstMatch(of: /(\d+) deletes/).flatMap { Int($0.1) } ?? 0
        }
        delete.tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 deletes,"))
        delete.press(forDuration: 1.6)
        let released = count()
        XCTAssertGreaterThan(released, 4, "it doesn't repeat")
        // No other key should be needed to stop it.
        let extra = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in count() > released }, object: nil)
        extra.isInverted = true
        wait(for: [extra], timeout: 1)
        XCTAssertEqual(count(), released)
        app.typeText("ok")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "日本ok”, \(released) key presses"), "\(app.remoteDisplay.value ?? "")")
    }

    @MainActor
    func testScrollingTheKeysPressesNoneAndMovesNothingElse() throws {
        let app = XCUIApplication.minibook(autoConnect: true)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        let keys = app.element("toolbar-key-strip")
        try XCTSkipUnless(keys.waitForExistence(timeout: 5), "This toolbar has its keys in one button")
        app.showInputPanel("System Keyboard")
        keys.waitForFrame("above the keyboard") { !$0.isEmpty }
        let fixed = ["more-menu", "paste-menu", "collapse-controls", "control-strip"].map { app.element($0) }, before = fixed.map(\.frame)
        let area = keys.frame, last = app.element("pinned-keys")
        app.toolbarKey("pinned-keys")
        XCTAssertTrue(area.insetBy(dx: -1, dy: -1).contains(last.frame))
        app.toolbarKey("toolbar-control")
        // A slow stroke that begins on a key is a scroll too.
        let control = app.element("toolbar-control"), start = control.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let isAcross = area.width > area.height
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: isAcross ? -30 : 0, dy: isAcross ? 0 : -30)), withVelocity: .slow, thenHoldForDuration: 0.2)
        XCTAssertEqual(app.toolbarKey("toolbar-control").value as? String, "Off")
        XCTAssertEqual(fixed.map(\.frame), before)
        app.expectRemoteDisplay(staysAt: " 0 key presses, 0 clicks")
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
        choose("omarchy", in: app)
        XCTAssertEqual(selected(in: app), ["omarchy"])
        // A new launch asks the system which icon it has.
        app.terminate()
        app = openIcons()
        XCTAssertEqual(selected(in: app), ["omarchy"], "the system kept another icon")
        choose("mac", in: app)
        XCTAssertEqual(selected(in: app), ["mac"])
    }

    @MainActor
    func testSSHKeysAreMadeImportedAndListed() {
        let app = XCUIApplication.minibook()
        app.buttons["computer-Studio Mac"].waitToExist()
        openLibraryMenuItem(app, "SSH Keys")
        app.staticTexts["No SSH Keys"].waitToExist()

        // The Secure Enclave keeps a key out of backups and iCloud Keychain.
        app.buttons["New Key"].firstMatch.waitToExist().tap()
        app.navigationBars["New SSH Key"].waitToExist()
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
        XCTAssertTrue(app.buttons["Copy Public Key"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "SHA256:")).firstMatch.exists)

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
        // ⌘ down and A down: two more key presses, and nothing more typed. The simulators sometimes lose the whole
        // combination, so it is pressed again only if nothing of it arrived.
        for attempt in 1...3 {
            if attempt > 1 { XCTContext.runActivity(named: "⌘A was lost, attempt \(attempt)") { _ in print("⌘A was lost, attempt \(attempt)") } }
            app.typeKey("a", modifierFlags: .command)
            if app.waitForRemoteDisplay(containing: "3 key presses", timeout: 4) { break }
            guard (app.remoteDisplay.value as? String)?.contains(", 1 key presses") == true else { break }
        }
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "3 key presses"), "\(app.remoteDisplay.value ?? "")")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “b”"))
    }

    /// This device's clipboard goes to the remote computer when the user pastes: with the toolbar's Paste, then with
    /// ⌘V on a hardware keyboard.
    ///
    /// It has the simulated Mac's copy, which is the app's own: iOS asks about another app's. On iOS 26.1 such a read,
    /// triggered by XCUITest, can block the app's main thread until the test times out.
    @MainActor
    func testClipboardHardwarePasteAndPasteControl() throws {
        guard #available(iOS 27, *) else { throw XCTSkip("Paste cannot be pressed by XCUITest before iOS 27") }
        UIPasteboard.general.items = []
        let app = XCUIApplication.minibook(autoConnect: true)
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.waitForTheMacsCopy()
        app.showInputPanel("System Keyboard")
        let paste = app.buttons["paste-menu"].waitToExist()
        XCTAssertTrue(paste.isHittable)
        paste.tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 clipboard sends"))
        // ⌘ down, then V down: the paste reached the Mac as ⌘V.
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "2 key presses"))
        app.showInputPanel("Hidden")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 10))
        // The remote display takes the hardware keyboard back from the system keyboard's field a
        // moment after that has gone; a key pressed before then is lost.
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "has keyboard focus"))
        // From the menu that a held Paste opens.
        app.openPaste(.clipboard).tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "2 clipboard sends"))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "4 key presses"))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "has keyboard focus"))
        try app.requireHardwareKeys()
        // A plain key first: on a freshly booted simulator the first ⌘ combination XCUITest types is
        // dropped before it reaches the app.
        app.typeFirstHardwareKey()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "5 key presses"))
        app.typeKey("v", modifierFlags: .command)
        // The simulator loses a hardware key now and then. Pressed again only if nothing at all
        // arrived: a ⌘V that came as keys without the clipboard is a failure, not a lost key.
        if !app.waitForRemoteDisplay(containing: "3 clipboard sends", timeout: 5),
           (app.remoteDisplay.value as? String ?? "").contains("5 key presses") {
            app.typeKey("v", modifierFlags: .command)
        }
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "3 clipboard sends"), "\(app.remoteDisplay.value ?? "")")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "7 key presses"), "\(app.remoteDisplay.value ?? "")")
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
        XCTAssertTrue(app.wait(5) { app.isOpen(.keyboard) || app.isOpen(.trackpad) })
        app.typeKey("k", modifierFlags: chord)
        XCTAssertTrue(app.wait(5) { !app.isOpen(.keyboard) && !app.isOpen(.trackpad) })
        app.expectRemoteDisplay(staysAt: "typed “b”,", "only the b was typed at the Mac")

        // Any other combination is the Mac's, ⌘ ones included: ⌘W closes a window there, not this session.
        app.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(app.remoteDisplay.exists)
        app.buttons["more-menu"].waitToExist()

        // ⌃⌥⌘W disconnects; in the library the usual ⌘N adds a computer.
        app.typeKey("w", modifierFlags: chord, until: app.buttons["computer-Studio Mac"])
        app.typeKey("n", modifierFlags: .command, until: app.textFields["address"])
    }

    @MainActor
    func testMovingTheToolbarAndItsHandleDoesNotClickTheDesktop() throws {
        let app = XCUIApplication.minibook(autoConnect: true)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        let handle = app.buttons["collapse-controls"].waitToExist()
        let value = try XCTUnwrap(app.remoteDisplay.value as? String)
        let display = try XCTUnwrap(value.components(separatedBy: ", ").first { $0.hasPrefix("display ") })
        for edge in [XCUIApplication.ScreenEdge.left, .top, .right] {
            app.moveToolbar(to: edge)
            // The handle is at the end, after everything else.
            let more = app.buttons["more-menu"].frame
            XCTAssertTrue(edge == .top ? more.maxX <= handle.frame.minX + 1 : more.maxY <= handle.frame.minY + 1, "\(edge)")
        }
        handle.tap()
        let small = app.buttons["expand-controls"].waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: display), "the toolbar must not resize the remote desktop")
        // Small, it is dragged as well.
        app.moveToolbar(to: .top)
        small.tap()
        handle.waitToExist()
        app.expectRemoteDisplay(staysAt: "0 clicks")
        app.disconnectSession()
        app.buttons["computer-Studio Mac"].waitToExist().tap()
        handle.waitToExist()
        let middle = app.remoteDisplay.frame.midY
        app.element("control-strip").waitForFrame("still at the top") { $0.width > $0.height && $0.midY < middle }
    }

    /// So a swipe up from the bottom of the screen that begins on the handle only leaves the app.
    @MainActor
    func testTheHandleIsHeldBeforeItMovesTheToolbar() {
        let app = XCUIApplication.minibook(autoConnect: true)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        let strip = app.element("control-strip")
        for (small, id) in [(false, "collapse-controls"), (true, "expand-controls")] {
            if small { app.buttons["collapse-controls"].tap() }
            let handle = app.buttons[id].waitToExist()
            Thread.sleep(forTimeInterval: 0.8)
            let place = strip.frame, middle = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            // Moved at once.
            middle.press(forDuration: 0, thenDragTo: app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)))
            Thread.sleep(forTimeInterval: 0.8)
            XCTAssertEqual(strip.frame, place, "small: \(small)")
            // Held, and let go where it is: no tap either.
            middle.press(forDuration: XCUIApplication.toolbarHold)
            Thread.sleep(forTimeInterval: 0.8)
            XCTAssertEqual(strip.frame, place, "small: \(small)")
            XCTAssertTrue(handle.exists, "small: \(small)")
        }
        app.moveToolbar(to: .top)
        app.buttons["expand-controls"].tap()
        app.moveToolbar(to: .bottom)
        app.expectRemoteDisplay(staysAt: "0 key presses, 0 clicks")
    }

    /// A drag that starts on a button is the button's, not the toolbar's.
    @MainActor
    func testOnlyTheHandleMovesTheToolbar() {
        let app = XCUIApplication.minibook(autoConnect: true)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        let strip = app.element("control-strip"), place = strip.frameAtRest(), more = app.buttons["more-menu"].waitToExist()
        more.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.15, thenDragTo: app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)))
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertEqual(strip.frame, place)
        app.expectRemoteDisplay(staysAt: "0 key presses, 0 clicks")
    }

    @MainActor
    func testDoubleTappingTheGripDoesNotClickTheDesktop() {
        let app = XCUIApplication.minibook(autoConnect: true)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        let more = app.buttons["more-menu"].waitToExist()
        let grip = app.buttons["collapse-controls"].waitToExist()
        grip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).doubleTap()
        let handle = app.buttons["expand-controls"].waitToExist()
        XCTAssertTrue(more.waitForNonExistence(timeout: 5))
        app.expectRemoteDisplay(staysAt: "0 clicks")
        handle.tap()
        more.waitToExist()
        app.expectRemoteDisplay(staysAt: "0 clicks")
    }

    @MainActor
    func testKeyboardModifiersApplyToKeysWithoutClickingTheDesktop() {
        let app = XCUIApplication.minibook(autoConnect: true)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.showInputPanel("System Keyboard")
        app.keyboards.firstMatch.waitToExist()

        func counts(_ presses: Int, clicks: Int) -> String { "typed “”, \(presses) key presses, \(clicks) clicks, 0 secondary clicks" }
        func expect(_ presses: Int, clicks: Int = 0, line: UInt = #line) {
            XCTAssertTrue(app.waitForRemoteDisplay(containing: counts(presses, clicks: clicks), timeout: 5), "\(app.remoteDisplay.value ?? "")", line: line)
        }
        func value(_ modifier: String) -> String? { app.toolbarKey("toolbar-\(modifier)").value as? String }
        expect(0)
        app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)).tap()
        expect(0, clicks: 1)
        // The grid's other pages.
        app.showKeyboardKey("F5", on: "Function Keys").tap()
        expect(1, clicks: 1)
        app.showKeyboardKey("Page Down", on: "More Keys").tap()
        expect(2, clicks: 1)
        app.closeKeys()
        // The counts only grow, so this is for all that came before too.
        app.expectRemoteDisplay(staysAt: counts(2, clicks: 1))

        // The modifiers last, so that one that fails leaves out nothing else.
        // Held and lifted, one is a press of its own and is not left on.
        app.toolbarKey("toolbar-command").press(forDuration: 0.8)
        expect(3, clicks: 1)
        XCTAssertEqual(value("command"), "Off")
        app.toolbarKey("toolbar-option").tap()
        expect(4, clicks: 1)
        let shift = app.toolbarKey("toolbar-shift")
        shift.tap()
        shift.tap()
        expect(5, clicks: 1)
        XCTAssertTrue(app.toolbarKey("toolbar-option").waitForValue("On for the next key"))
        XCTAssertEqual(value("shift"), "Locked")
        app.tapPinnedKey("key.41")
        expect(6, clicks: 1)
        XCTAssertEqual(value("option"), "Off")
        XCTAssertEqual(value("shift"), "Locked")
        app.toolbarKey("toolbar-shift").tap()
        XCTAssertEqual(value("shift"), "Off")
        app.closeKeys()
        app.expectRemoteDisplay(staysAt: counts(6, clicks: 1))

        app.toolbarKey("toolbar-command").tap()
        expect(7, clicks: 1)
        XCTAssertTrue(app.toolbarKey("toolbar-command").waitForValue("On for the next key"))
        app.closeKeys()
        app.typeText("c")
        expect(8, clicks: 1)
        XCTAssertEqual(value("command"), "Off")
        // Text again, and not a shortcut.
        app.typeText("d")
        app.expectRemoteDisplay(staysAt: "typed “d”, 8 key presses, 1 clicks, 0 secondary clicks")
    }

    /// As beside any other panel, a tap on the desktop is a click there.
    @MainActor
    func testTheDesktopBesideMoreTakesItsOwnTaps() {
        let app = XCUIApplication.minibook(autoConnect: true)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        for (panel, clicks) in [("System Keyboard", 1), ("Trackpad", 2)] {
            app.showInputPanel(panel)
            app.openMoreRows()
            app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.3)).tap()
            app.expectRemoteDisplay(staysAt: ", \(clicks) clicks, 0 secondary clicks")
            XCTAssertTrue(app.element("more-panel").exists)
            app.closeMore()
        }
    }

    @MainActor
    func testOpeningTheTrackpadWithTwoTapsDoesNotPaste() {
        let app = XCUIApplication.minibook(autoConnect: true)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.waitForTheMacsCopy()
        // On a side edge other buttons, Paste among them, can come under the finger as the strip moves up.
        let grip = app.buttons["collapse-controls"].waitToExist()
        let side = app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.26))
        grip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: XCUIApplication.toolbarHold, thenDragTo: side)
        app.showInputPanel("Trackpad")
        // Until the panel has settled, the app takes another tap for the second of a double tap.
        app.element("deck-trackpad").waitToExist().waitForFrame("open") { !$0.isEmpty }
        app.showInputPanel("Hidden")
        XCTAssertTrue(app.element("deck-trackpad").waitForNonExistence(timeout: 5))
        (app.ownButton(of: .trackpad) ?? app.buttons["panels"]).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).doubleTap()
        app.element("deck-trackpad").waitToExist()
        XCTAssertFalse(app.buttons["paste-clipboard"].exists)
        app.expectRemoteDisplay(staysAt: "0 clipboard sends")
    }

    @MainActor
    func testAtTheTopADoubleTapOnAPanelsButtonDoesNotClickTheDesktop() {
        let app = XCUIApplication.minibook(autoConnect: true)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.enterFullScreen()
        app.moveToolbar(to: .top)
        app.showInputPanel("Trackpad")
        app.showInputPanel("Hidden")
        XCTAssertTrue(app.element("deck-trackpad").waitForNonExistence(timeout: 5))
        // The second tap can land before the toolbar has moved, and must not undo the first.
        let button = app.ownButton(of: .trackpad) ?? app.buttons["panels"]
        button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).doubleTap()
        app.element("deck-trackpad").waitToExist()
        app.expectRemoteDisplay(staysAt: "0 clicks, 0 secondary clicks")
    }

    @MainActor
    func testSwitchingFromTrackpadToKeyboardDoesNotClickTheDesktop() throws {
        let app = XCUIApplication.minibook(autoConnect: true)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.showInputPanel("Trackpad")
        // One button for all of the panels takes no second tap for another.
        try XCTSkipIf(app.buttons["panels"].exists, "This toolbar has its panels in one button")
        let button = try XCTUnwrap(app.ownButton(of: .keyboard))
        button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).doubleTap()
        XCTAssertTrue(app.element("deck-trackpad").waitForNonExistence(timeout: 5))
        app.expectRemoteDisplay(staysAt: "0 clicks, 0 secondary clicks")
    }

    @MainActor
    func testMacKeyLabelsMatchTouchesInARightToLeftDemo() {
        let app = XCUIApplication.minibook(scenario: "empty", autoConnect: true, extra: [
            "-MiniBookFoldOverride", "docked", "-AppleTextDirection", "YES", "-NSForceRightToLeftWritingDirection", "YES"
        ])
        app.remoteDisplay.waitToExist()
        // The row starts at the right, and the keys do not turn with it.
        XCTAssertLessThan(app.buttons["more-menu"].waitToExist().frame.midX, app.buttons["expand-trackpad"].waitToExist().frame.midX)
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
        let smallPad = trackpad.frameAtRest()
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
        if app.element("more-panel").exists { app.closeMore() }
        XCTAssertTrue(expand.isHittable)
        // Both outer edges of the switch take the first tap.
        let centre = CGVector(dx: 0.5, dy: 0.5)
        expand.coordinate(withNormalizedOffset: centre).withOffset(CGVector(dx: 0, dy: -20)).tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        XCTAssertTrue(expand.isSelected)
        app.expectRemoteDisplay(staysAt: ", 1 clicks, 0 secondary clicks")
        XCTAssertFalse(keys.isSelected)
        XCTAssertGreaterThan(trackpad.frame.height, smallPad.height)
        XCTAssertLessThanOrEqual(controls.frame.maxY, trackpad.frame.minY)
        // The trackpad alone is the whole deck, and takes a tap there.
        trackpad.tap()
        app.expectRemoteDisplay(staysAt: "typed “a”, 1 key presses, 2 clicks, 0 secondary clicks")
        XCTAssertTrue(keys.isHittable)
        keys.coordinate(withNormalizedOffset: centre).withOffset(CGVector(dx: 0, dy: 20)).tap()
        keyboard.waitToExist()
        XCTAssertTrue(keys.isSelected)
        XCTAssertFalse(expand.isSelected)
        app.expectRemoteDisplay(staysAt: "typed “a”, 1 key presses, 2 clicks, 0 secondary clicks")

        // The row can be too short for Zoom, and More has its sizes.
        app.tapSessionControl("zoom-presets")
        XCTAssertTrue(app.buttons["scale-to-fit"].waitToExist().isSelected)
        app.buttons["actual-size"].waitToExist().tap()
        app.closeMore()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "zoom 100 %"))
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
            app.buttons["connection-menu"].tap()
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
        app.expectRemoteDisplay(staysAt: "typed “”, 2 key presses")
        XCTAssertEqual(app.element("modifier-command").value as? String, "Off")
        app.buttons["strip-show-windows"].tapAtRest()
        app.buttons["Trust"].firstMatch.waitToExist().tap()
        app.buttons["window-0xa1"].waitToExist()
        XCTAssertFalse(app.buttons["strip-show-windows"].exists)
        app.buttons["workspace-2"].waitToExist().tap()
        XCTAssertTrue(app.buttons["window-0xa1"].waitForNonExistence(timeout: 10))
    }

    /// Use the Duo’s own posture. Dividing even its open screen in half can leave room for only the strip.
    @MainActor
    private func showWindowsOnTheMap(scenario: String = "omarchy") throws -> XCUIApplication {
        let app = XCUIApplication.minibook(scenario: scenario, autoConnect: true)
        // The toolbar slides to its place as the session starts, and a tap meanwhile misses.
        app.buttons["more-menu"].waitToExist().waitForFrame("at rest") { !$0.isEmpty }
        app.openWorkspaceMap()
        app.buttons["map-show-windows"].tapAtRest()
        app.buttons["Trust"].firstMatch.waitToExist().tap()
        XCTAssertTrue(app.buttons["Trust"].firstMatch.waitForNonExistence(timeout: 5))
        app.showWorkspaceMap()
        return app
    }

    /// An empty workspace after the first five has no card to drag to. It is in the list of a held window, and
    /// has a card for as long as it is in use or on screen.
    @MainActor
    func testAWindowIsMovedToAnEmptyWorkspaceThatHasNoCard() throws {
        let app = try showWindowsOnTheMap()
        let window = app.workspaceMap.buttons["window-0xc1"].waitToExist(), card = app.workspaceMap.buttons["workspace-9"]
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
        XCTAssertFalse(app.workspaceMap.buttons["workspace-8"].exists)
        // Its last window closes: on screen it stays, and then it goes.
        window.tap()
        XCTAssertTrue(card.wait(for: \.isSelected, toEqual: true, timeout: 10))
        app.buttons["map-close"].waitToExist().tap()
        XCTAssertTrue(window.waitForNonExistence(timeout: 10))
        XCTAssertTrue(card.exists && card.isSelected)
        app.workspaceMap.buttons["workspace-1"].tap()
        XCTAssertTrue(card.waitForNonExistence(timeout: 10))
    }

    /// Windows minimized or in the scratchpad are on no card, and come back to the workspace on screen.
    @MainActor
    func testHiddenWindowsComeBackToTheWorkspaceOnScreen() {
        let app = XCUIApplication.minibook(scenario: "omarchy-hidden", autoConnect: true)
        app.openWorkspaceMap()
        app.buttons["map-show-windows"].tapAtRest()
        app.buttons["Trust"].firstMatch.waitToExist().tap()
        XCTAssertTrue(app.buttons["Trust"].firstMatch.waitForNonExistence(timeout: 5))
        app.showWorkspaceMap()
        app.workspaceMap.buttons["workspace-3"].waitToExist().tap()
        XCTAssertTrue(app.workspaceMap.buttons["workspace-3"].wait(for: \.isSelected, toEqual: true, timeout: 10))
        // How the workspaces arrange their windows, here and on the button that changes it.
        XCTAssertEqual(app.buttons["map-layout"].value as? String, "Scrolling")
        XCTAssertEqual(app.workspaceMap.buttons["workspace-2"].value as? String, "2 windows, Floating")
        XCTAssertEqual(app.workspaceMap.buttons["workspace-4"].value as? String, "0 windows, Tiling")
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
        let window = app.workspaceMap.buttons["window-0xe1"].waitToExist()
        XCTAssertTrue(window.isSelected && app.workspaceMap.buttons["workspace-3"].isSelected)
        XCTAssertEqual(hidden.label, "2 hidden")
    }

    /// Each window has its own place and share on its workspace's card, whatever arranges them.
    @MainActor
    func testWindowsAreOnTheMapWhereTheyAreOnTheDesktop() throws {
        let app = try showWindowsOnTheMap(scenario: "omarchy-layouts")
        let map = app.workspaceMap
        func window(_ id: String) -> XCUIElement { map.buttons["window-\(id)"].waitToExist() }
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "workspace-layouts"
        shot.lifetime = .keepAlways
        add(shot)
        // Tiled: one beside two above each other, the lower of them two tabs in one place.
        let large = window("0xa1").frame, upper = window("0xa2").frame, tabs = window("0xa3")
        XCTAssertTrue(large.maxX <= upper.minX + 1 && large.height > upper.height * 1.3, "\(large), \(upper)")
        XCTAssertGreaterThan(tabs.frame.midY, upper.midY)
        XCTAssertFalse(map.buttons["window-0xa4"].exists)
        XCTAssertEqual(tabs.value as? String, "Pull requests, 2 windows in tabs")
        // Floating: the later one over the other.
        let lower = window("0xb1"), upperOne = window("0xb2")
        XCTAssertTrue(lower.frame.intersects(upperOne.frame))
        // Each where it is in view: the lower one by its top left corner, and the other where it covers that one.
        lower.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.15)).tap()
        XCTAssertTrue(lower.wait(for: \.isSelected, toEqual: true, timeout: 10))
        let below = lower.frame, over = upperOne.frame, both = below.intersection(over)
        map.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: both.midX - map.frame.minX, dy: both.midY - map.frame.minY)).tap()
        XCTAssertTrue(upperOne.wait(for: \.isSelected, toEqual: true, timeout: 10))
        // Full screen: nothing but that window.
        window("0xf2")
        XCTAssertFalse(map.buttons["window-0xf1"].exists)
        // Scrolling: the last one is out of view until it is chosen.
        XCTAssertFalse(map.buttons["window-0xc4"].exists)
        map.buttons["workspace-3"].coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.1)).press(forDuration: 1.2)
        app.buttons["listed-window-0xc4"].waitToExist().tap()
        XCTAssertTrue(window("0xc4").wait(for: \.isSelected, toEqual: true, timeout: 10))
        XCTAssertTrue(map.buttons["window-0xc1"].waitForNonExistence(timeout: 10))
        XCTAssertTrue(map.buttons["workspace-3"].isSelected)
    }

    @MainActor
    func testACoveredWindowCannotTakeATapOrDrag() throws {
        let app = try showWindowsOnTheMap(scenario: "omarchy-overlap")
        let map = app.workspaceMap, card = map.buttons["workspace-1"].waitToExist()
        let behind = map.buttons["window-0xa1"].waitToExist(), signal = map.buttons["window-0xa3"].waitToExist()
        let music = map.buttons["window-0xa4"].waitToExist()
        XCTAssertFalse(map.buttons["window-0xa2"].exists)
        // Just above the seam where Signal and Music overlap by 20 desktop units.
        let exposed = CGPoint(x: (music.frame.maxX + signal.frame.minX) / 2, y: min(music.frame.minY, signal.frame.minY) - 4)
        XCTAssertTrue(behind.frame.contains(exposed))
        let point = card.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: exposed.x - card.frame.minX, dy: exposed.y - card.frame.minY))
        point.tap()
        XCTAssertTrue(behind.wait(for: \.isSelected, toEqual: true, timeout: 10))
        let destination = map.buttons["workspace-5"]
        point.press(forDuration: 0.1, thenDragTo: destination.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)))
        wait(for: [expectation(for: NSPredicate { _, _ in behind.exists && destination.frame.contains(behind.frame) }, evaluatedWith: nil)], timeout: 10)
        signal.tap()
        XCTAssertTrue(signal.wait(for: \.isSelected, toEqual: true, timeout: 10))
        card.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.1)).press(forDuration: 1.2)
        let covered = app.buttons["listed-window-0xa2"].waitToExist()
        XCTAssertFalse(covered.isSelected)
        XCTAssertTrue(app.buttons["listed-window-0xa3"].isSelected)
        covered.tap()
        XCTAssertTrue(covered.waitForNonExistence(timeout: 5))
        card.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.1)).press(forDuration: 1.2)
        XCTAssertTrue(covered.waitToExist().isSelected)
        app.buttons["listed-window-0xa3"].tap()
        XCTAssertTrue(covered.waitForNonExistence(timeout: 5))

        // The left window is read first even though it is drawn last.
        let left = map.buttons["window-0xb2"].waitToExist(), right = map.buttons["window-0xb1"].waitToExist()
        let ids = map.buttons.allElementsBoundByIndex.map(\.identifier).filter { $0.hasPrefix("window-0xb") }
        XCTAssertEqual(ids, ["window-0xb2", "window-0xb1"])
        XCTAssertLessThan(left.frame.minX, right.frame.minX)
        let overlap = left.frame.intersection(right.frame)
        XCTAssertFalse(overlap.isEmpty)
        map.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: overlap.midX - map.frame.minX, dy: overlap.midY - map.frame.minY)).tap()
        XCTAssertTrue(left.wait(for: \.isSelected, toEqual: true, timeout: 10))
    }

    /// A tap on a tile too small for a finger goes to the workspace, and not to a window beside it. The list has that window.
    /// A large iPad has none that small, and there the tap is for the window.
    @MainActor
    func testATileTooSmallToTapIsReachedFromTheList() throws {
        let app = try showWindowsOnTheMap(scenario: "omarchy-crowded")
        let map = app.workspaceMap, card = map.buttons["workspace-1"].waitToExist()
        map.buttons["workspace-4"].tap()
        XCTAssertTrue(map.buttons["workspace-4"].wait(for: \.isSelected, toEqual: true, timeout: 10))
        let small = map.buttons["window-0xa7"].waitToExist()
        let side = min(small.frame.width, small.frame.height), middle = small.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        if UIDevice.current.userInterfaceIdiom == .pad, side >= 24 {
            // The card is large enough there for a finger to choose it.
            middle.tap()
            return XCTAssertTrue(small.wait(for: \.isSelected, toEqual: true, timeout: 10))
        }
        XCTAssertLessThan(side, 24)
        middle.tap()
        XCTAssertTrue(card.wait(for: \.isSelected, toEqual: true, timeout: 10))
        card.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.1)).press(forDuration: 1.2)
        // The simulated desktop gives a workspace's first window the focus.
        XCTAssertTrue(app.buttons["listed-window-0xa1"].waitToExist().isSelected)
        XCTAssertFalse(app.buttons["listed-window-0xa6"].isSelected)
        let listed = app.buttons["listed-window-0xa7"]
        if !listed.isHittable { app.buttons["listed-window-0xa4"].swipeUp(velocity: .slow) }
        app.element("move-window-0xa7").waitToExist()
        listed.tap()
        XCTAssertTrue(small.wait(for: \.isSelected, toEqual: true, timeout: 10))
        // And it is moved from there.
        card.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.1)).press(forDuration: 1.2)
        let move = app.element("move-window-0xa7").waitToExist()
        if !move.isHittable { app.buttons["listed-window-0xa4"].swipeUp(velocity: .slow) }
        move.tap()
        // The menu's, not the card of that name.
        app.buttons.matching(NSPredicate(format: "label == 'Workspace 4' AND identifier != 'workspace-4'")).firstMatch.waitToExist().tap()
        let destination = map.buttons["workspace-4"]
        wait(for: [expectation(for: NSPredicate { _, _ in small.exists && destination.frame.contains(small.frame) }, evaluatedWith: nil)], timeout: 10)
        XCTAssertGreaterThan(min(small.frame.width, small.frame.height), 24)
    }

    /// With a keyboard lower than iOS's own the panel has no room for the workspaces. In Full View they are in rows, and a window
    /// is dragged to any of them, also to an empty one.
    @MainActor
    func testFullViewHasTheWorkspacesInRows() throws {
        let heights = "<array><array><real>402</real><real>874</real><real>34</real><real>195</real></array></array>"
        let app = XCUIApplication.minibook(scenario: "omarchy-layouts", autoConnect: true, extra: ["-session.keyboardHeights", heights])
        app.buttons["more-menu"].waitToExist(30)
        try XCTSkipUnless(app.windowFrame.size == CGSize(width: 402, height: 874), "only on the iPhone whose keyboard that is")
        app.press(.desktop)
        app.buttons["full-page"].tapAtRest()
        app.buttons["map-show-windows"].tapAtRest()
        app.buttons["Trust"].firstMatch.waitToExist().tap()
        XCTAssertTrue(app.buttons["Trust"].firstMatch.waitForNonExistence(timeout: 5))
        app.showWorkspaceMap()
        let map = app.workspaceMap
        func card(_ number: Int) -> XCUIElement { map.buttons["workspace-\(number)"].waitToExist() }
        let before = (1...5).map { card($0).frame }
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "workspaces-in-full-view"
        shot.lifetime = .keepAlways
        add(shot)
        XCTAssertTrue(before[0].minY == before[1].minY && before[2].minY == before[3].minY && before[2].minY > before[0].maxY && before[4].minY > before[2].maxY, "\(before)")
        XCTAssertTrue(before.prefix(4).allSatisfy { abs($0.width - before[0].width) < 1 && $0.width > 150 } && before[4].height >= 43.9)
        card(5).tap()
        XCTAssertTrue(card(5).wait(for: \.isSelected, toEqual: true, timeout: 10))
        XCTAssertEqual((1...5).map { card($0).frame }, before, "nothing moves for the one that is current")
        for (id, number) in [("0xb2", 5), ("0xa1", 3)] {
            let window = map.buttons["window-\(id)"].waitToExist()
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.8)).press(forDuration: 0.1, thenDragTo: card(number).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)))
            let destination = card(number)
            wait(for: [expectation(for: NSPredicate { _, _ in map.buttons["window-\(id)"].exists && destination.frame.intersects(map.buttons["window-\(id)"].frame) }, evaluatedWith: nil)], timeout: 10)
        }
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
        app.openWorkspaceMap()
        app.buttons["map-show-windows"].tapAtRest()
        app.buttons["Trust"].firstMatch.waitToExist().tap()
        XCTAssertTrue(app.buttons["Trust"].firstMatch.waitForNonExistence(timeout: 5))
        app.showWorkspaceMap()
        let tile = app.workspaceMap.buttons["window-0xc1"].waitToExist()
        let listed = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'listed-window-'"))
        func dismiss() {
            tapOutsideWindowList(in: app)
            XCTAssertTrue(listed.firstMatch.waitForNonExistence(timeout: 5))
        }
        func hold(_ element: XCUIElement, at offset: CGVector = CGVector(dx: 0.5, dy: 0.5)) {
            element.coordinate(withNormalizedOffset: offset).press(forDuration: 1.2)
        }
        // By its number: all of them, by their titles, with the focused one marked.
        hold(app.workspaceMap.buttons["workspace-1"], at: CGVector(dx: 0.1, dy: 0.1))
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
        hold(app.workspaceMap.buttons["workspace-4"])
        XCTAssertFalse(listed.firstMatch.waitForExistence(timeout: 1))
        // Choosing one goes to it.
        hold(app.workspaceMap.buttons["workspace-2"], at: CGVector(dx: 0.1, dy: 0.1))
        app.buttons["listed-window-0xb3"].waitToExist().tap()
        XCTAssertTrue(app.workspaceMap.buttons["workspace-2"].wait(for: \.isSelected, toEqual: true, timeout: 10))
        // To it, and not only to its workspace, which would be to another.
        hold(app.workspaceMap.buttons["workspace-2"], at: CGVector(dx: 0.1, dy: 0.1))
        XCTAssertTrue(app.buttons["listed-window-0xb3"].waitToExist().isSelected && !app.buttons["listed-window-0xb1"].isSelected)
        dismiss()
        // Tapped, a card is gone to, and a tile's window too.
        app.workspaceMap.buttons["workspace-4"].tap()
        XCTAssertTrue(app.workspaceMap.buttons["workspace-4"].wait(for: \.isSelected, toEqual: true, timeout: 10))
        tile.tap()
        XCTAssertTrue(app.workspaceMap.buttons["workspace-3"].wait(for: \.isSelected, toEqual: true, timeout: 10))
        // Dragged after a pause that has begun to lift the card, a window still moves. Nothing is listed or
        // gone to.
        app.workspaceMap.buttons["workspace-2"].coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.1)).tap()
        XCTAssertTrue(app.workspaceMap.buttons["workspace-2"].wait(for: \.isSelected, toEqual: true, timeout: 10))
        let destination = app.workspaceMap.buttons["workspace-4"]
        tile.press(forDuration: 0.45, thenDragTo: destination)
        XCTAssertFalse(listed.firstMatch.exists)
        wait(for: [expectation(for: NSPredicate { _, _ in tile.exists && destination.frame.contains(tile.frame) }, evaluatedWith: nil)], timeout: 10)
        XCTAssertTrue(app.workspaceMap.buttons["workspace-2"].isSelected)
    }

    /// As in a system menu, the finger that holds the card open slides to a window and is let go of on it.
    @MainActor
    func testAFingerHoldsAWorkspaceAndSlidesToAWindow() throws {
        let app = XCUIApplication.minibook(scenario: "omarchy-crowded", autoConnect: true)
        app.openWorkspaceMap()
        app.buttons["map-show-windows"].tapAtRest()
        app.buttons["Trust"].firstMatch.waitToExist().tap()
        XCTAssertTrue(app.buttons["Trust"].firstMatch.waitForNonExistence(timeout: 5))
        app.showWorkspaceMap()
        let card = app.workspaceMap.buttons["workspace-1"].waitToExist(), start = card.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.1))
        // Aim at a fully visible row. The closed Duo clips the sixth row above its map.
        start.press(forDuration: 1.2)
        let row = app.buttons["listed-window-0xa3"].waitToExist(), frame = row.frame, map = app.workspaceMap, origin = map.frame.origin
        tapOutsideWindowList(in: app)
        XCTAssertTrue(row.waitForNonExistence(timeout: 5))
        card.waitForFrame("in place") { !$0.isEmpty }
        let end = map.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX - origin.x, dy: frame.midY - origin.y))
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
        let card = app.workspaceMap.buttons["workspace-4"].waitToExist()
        card.tap()
        wait(for: [expectation(for: NSPredicate { _, _ in offScreen.exists && card.frame.contains(offScreen.frame) }, evaluatedWith: nil)], timeout: 10)
        offScreen.tap()
        let more = app.buttons["More for Calculator"].waitToExist()
        XCTAssertGreaterThanOrEqual(min(more.frame.width, more.frame.height).rounded(), 44)
        more.tap()
        XCTAssertTrue(app.buttons["Close"].waitForExistence(timeout: 5))
        app.buttons["Bring Here"].tap()
        XCTAssertTrue(offScreen.waitForNonExistence(timeout: 10))
        app.workspaceMap.buttons["window-0xd3"].waitToExist()
    }

    /// Another computer takes the same name during the session, so both steps say which one gets the key.
    @MainActor
    func testAnOmarchyDesktopIsSetUpToShowItsWindows() {
        let app = XCUIApplication.minibook(
            scenario: "omarchy-new", autoConnect: true, extra: ["-MiniBookFoldOverride", "docked", "-MiniBookSharedName"]
        )
        func isNamed(in words: String) -> Bool {
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch.waitForExistence(timeout: 5)
        }
        app.buttons["strip-show-windows"].tapAtRest()
        app.buttons["Trust"].firstMatch.waitToExist().tap()
        let begin = app.buttons["window-setup-begin"].waitToExist()
        XCTAssertTrue(isNamed(in: "“Omarchy (studio-mac.local)” doesn’t know this iPhone yet."))
        begin.tap()
        let add = app.buttons["window-setup-add"].waitToExist()
        XCTAssertTrue(isNamed(in: "A terminal is opening on “Omarchy (studio-mac.local)”."))
        wait(for: [expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: add)], timeout: 10)
        add.tap()
        app.buttons["window-0xa1"].waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "authorized_keys"))
    }

    /// SSH is off at first, and still off the first time the user says it is on.
    @MainActor
    func testSSHIsTurnedOnFromTheSessionToShowAnOmarchyDesktopsWindows() {
        let app = XCUIApplication.minibook(scenario: "omarchy-no-ssh", autoConnect: true, extra: ["-MiniBookFoldOverride", "docked"])
        app.buttons["strip-show-windows"].tapAtRest()
        turnOnSSH(in: app)
        app.buttons["window-0xa1"].waitToExist()
        XCTAssertFalse(app.buttons["ssh-startup-connect"].exists)
    }

    @MainActor
    func testFilesSSHSetupAtTheLargestTextSize() {
        let app = XCUIApplication.minibook(scenario: "omarchy-no-ssh", autoConnect: true,
                                       extra: ["-session.controlsCollapsed", "YES", "-toolbar.kept.omarchy", "more",
                                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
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
    func testDesktopOnlyClearsTheInputDeckAndRestoresControlsOnDemand() {
        let app = openSessionForControls()
        app.showInputPanel("System Keyboard")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        app.buttons["more-menu"].tap()
        app.menuItem("Fit & Hide Controls").tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        app.buttons["expand-controls"].waitToExist()
        XCTAssertTrue(app.buttons["more-menu"].waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.buttons["enter-full-screen"].exists)
        XCTAssertTrue(app.remoteDisplay.exists)
        app.showControls()
        XCTAssertTrue(app.stays { !app.isOpen(.keyboard) && !app.isOpen(.trackpad) })
        app.expectRemoteDisplay(staysAt: " 0 key presses, 0 clicks")
        app.exitFullScreen()
        app.disconnectSession()
        app.buttons["computer-Studio Mac"].waitToExist()
    }

    @MainActor
    func testTheTrackpadBesideTheMacKeyboardGrowsOverTheKeysWhileAFingerCrossesThem() {
        let app = openSessionForControls(docked: true)
        app.element("mac-keyboard").waitToExist()
        let trackpad = app.element("deck-trackpad").waitToExist()
        XCTAssertFalse(trackpad.frame.intersects(app.element("mac-key-a").frame), "the trackpad is beside the keys")
        app.element("mac-key-a").tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “a”"))

        // Slide before tapping the trackpad. A tap immediately followed by a slide is a drag.
        // The pointer goes with the finger, and no key is pressed where it lifts.
        let start = trackpad.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: app.element("mac-key-g").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)))
        app.expectRemoteDisplay(staysAt: "typed “a”,")
        app.expectRemoteDisplay(staysAt: " 0 clicks")
        // With the finger up the keys are keys again.
        app.element("mac-key-g").tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “ag”"), "\(app.remoteDisplay.value ?? "")")
        trackpad.tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 clicks"))
        app.expectRemoteDisplay(staysAt: "typed “ag”,")
    }
}
