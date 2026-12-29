// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later
// Modified 2026-12-12. Test the laptop deck and session controls.

import UIKit
import XCTest

/// Takes the review screenshots. Run through `Scripts/screenshots.sh`, which collects the PNGs from
/// this test runner's Documents folder into `Artifacts/screenshots/<device>/`.
///
/// The script runs the class twice, in light and then dark appearance. Screens laid out with
/// `-MiniBookFoldOverride` carry "simulated-fold" in their name and a label on screen: they show
/// this app's layout for a pose the simulator cannot take, not what the system does.
final class ScreenshotTests: XCTestCase {
    /// The appearance of this pass, chosen by the script. The app is launched with it (see
    /// `XCUIApplication.minibook`) and the files are named after it.
    private var appearance: String {
        ProcessInfo.processInfo.environment["MINIBOOK_SCREENSHOT_APPEARANCE"] ?? "light"
    }

    private var outputDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appending(path: "Screenshots")
    }

    override func setUp() {
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .portrait
        try? FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
    }

    override func tearDown() { XCUIDevice.shared.orientation = .portrait }

    /// Launches the app, lets `prepare` bring it to the screen, and saves what is showing.
    @MainActor
    private func capture(
        _ name: String,
        scenario: String? = nil,
        autoConnect: Bool = false,
        extra: [String] = [],
        settle: TimeInterval = 1.0,
        prepare: (XCUIApplication) -> Void
    ) {
        let app = XCUIApplication.minibook(scenario: scenario, autoConnect: autoConnect, extra: extra)
        prepare(app)
        // Let the last layout pass and a fresh remote frame reach the screen.
        Thread.sleep(forTimeInterval: settle)
        save(name)
        app.terminate()
    }

    /// Saves what is showing.
    @MainActor
    private func save(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let file = outputDirectory.appending(path: "\(name)-\(appearance).png")
        do {
            try screenshot.pngRepresentation.write(to: file)
        } catch {
            XCTFail("could not write \(file.path): \(error)")
        }
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = "\(name)-\(appearance)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func waitForSession(_ app: XCUIApplication, mode: String = "High Performance") {
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: mode))
    }

    // MARK: Library and editor

    @MainActor
    func testLibraryEmpty() {
        capture("01-library-empty", scenario: "empty") { app in
            app.buttons["add-by-address"].waitToExist()
        }
    }

    @MainActor
    func testLibraryPopulated() {
        capture("02-library-populated") { app in
            app.buttons["computer-Studio Mac"].waitToExist()
        }
    }

    @MainActor
    func testLibraryDiscovery() {
        capture("03-library-on-this-network") { app in
            app.buttons["computer-Studio Mac"].waitToExist()
            app.staticTexts["nearby-section"].waitToExist()
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Kitchen iMac")).firstMatch.waitToExist()
        }
    }

    @MainActor
    func testEditor() {
        capture("04-editor-ssh-tunnel") { app in
            app.buttons["computer-Mac mini"].waitToExist().press(forDuration: 1.0)
            app.buttons["Edit"].waitToExist().tap()
            app.element("address").waitToExist()
            // The tunnel is on for this computer; opening Connection shows the mode it forces.
            app.staticTexts["Connection"].waitToExist().tap()
            // On an iPad's short sheet the form has not made it until it is near.
            let viewOnly = app.switches["View Only"]
            for _ in 0..<4 where !viewOnly.waitForExistence(timeout: 1) { app.swipeUp() }
            viewOnly.waitToExist()
        }
    }

    @MainActor
    func testEditorDisplayOptions() {
        capture("04b-editor-display-options") { app in
            app.buttons["computer-Studio Mac"].waitToExist().press(forDuration: 1.0)
            app.buttons["Edit"].waitToExist().tap()
            app.element("address").waitToExist()
            let display = app.staticTexts["Display"]
            for _ in 0..<4 where !display.isHittable { app.swipeUp() }
            display.waitToExist().tap()
            // The options belong to Fit This Device.
            XCTAssertFalse(app.switches["retina-display"].exists)
            let fit = app.buttons["display-fit-device"]
            for _ in 0..<4 where !fit.waitForExistence(timeout: 1) || !fit.isHittable { app.swipeUp() }
            fit.waitToExist().tap()
            let secondary = app.switches["secondary-display"]
            for _ in 0..<4 where !secondary.isHittable { app.swipeUp() }
            app.switches["retina-display"].waitToExist()
            secondary.waitToExist()
        }
    }

    @MainActor
    func testEditorPasswordSecurity() {
        capture("04c-editor-password-security") { app in
            app.buttons["computer-Studio Mac"].waitToExist().press(forDuration: 1.0)
            app.buttons["Edit"].waitToExist().tap()
            app.openPasswordSecurity()
        }
    }

    // MARK: Connecting

    @MainActor
    func testConnecting() {
        capture("05-connecting", scenario: "slow", autoConnect: true) { app in
            app.element("connecting").waitToExist()
        }
    }

    @MainActor
    func testCredentialPrompt() {
        capture("06-credential-prompt-retry", scenario: "bad-password", autoConnect: true) { app in
            // The error can be in the tree while the sheet is still growing around the keyboard.
            let username = app.textFields["prompt-username"].waitToExist()
            let password = app.secureTextFields["prompt-password"].waitToExist()
            let error = app.element("prompt-error").waitToExist()
            error.waitForFrame("below the sign-in fields") { frame in
                !frame.isEmpty && frame.minY >= password.frame.maxY && error.isHittable
            }
            XCTAssertTrue(username.isHittable && password.isHittable)
        }
    }

    @MainActor
    func testHostKeyChanged() {
        capture("07-host-key-changed", scenario: "host-key-changed", autoConnect: true) { app in
            app.staticTexts["This Server’s Identity Has Changed"].waitToExist()
            XCTAssertTrue(app.buttons["Cancel Connection"].waitToExist().isHittable)
        }
    }

    @MainActor
    func testSessionSelect() {
        capture("08-session-select", scenario: "session-select", autoConnect: true) { app in
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Ask to Share the Display")).firstMatch.waitToExist()
        }
    }

    @MainActor
    func testFailure() {
        capture("09-failure-unreachable", scenario: "unreachable", autoConnect: true) { app in
            app.element("connection-failure").waitToExist()
        }
    }

    // MARK: Session

    @MainActor
    func testSession() {
        capture("10-session-fit", autoConnect: true) { app in
            waitForSession(app)
        }
    }

    @MainActor
    func testSessionZoomed() {
        capture("11-session-touch-zoomed", autoConnect: true) { app in
            waitForSession(app)
            app.remoteDisplay.pinch(withScale: 2.6, velocity: 2)
            app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.5)).tap()
        }
    }

    @MainActor
    func testSessionWithInputDeck() {
        capture("12-session-input-deck", autoConnect: true) { app in
            waitForSession(app)
            app.showInputPanel("Trackpad")
            app.element("deck-trackpad").waitToExist()
        }
    }

    @MainActor
    func testSessionWithDeckKeyboard() {
        capture("13-session-input-deck-keyboard-simulated-fold", autoConnect: true, extra: ["-MiniBookFoldOverride", "docked"]) { app in
            waitForSession(app)
            app.element("mac-keyboard").waitToExist()
            app.element("modifier-command").waitToExist().tap()
        }
    }

    @MainActor
    func testSessionUnlockOffer() {
        capture("58-session-unlock-offer", scenario: "locked", autoConnect: true) { app in
            waitForSession(app)
            app.buttons["unlock-offer"].waitToExist()
        }
    }

    @MainActor
    func testSessionFallbackBanner() {
        capture("14-session-fallback-banner", scenario: "fallback", autoConnect: true) { app in
            waitForSession(app, mode: "Standard")
            app.element("session-banner").waitToExist()
        }
    }

    @MainActor
    func testSessionReconnecting() {
        capture("15-session-reconnecting", scenario: "drop", autoConnect: true, settle: 0.5) { app in
            // The session drops three seconds after it connects; on a busy host that can be before
            // the connected state is ever observed, so only the end state is waited for.
            app.remoteDisplay.waitToExist(30)
            app.staticTexts["Reconnecting…"].waitToExist(30)
        }
    }

    @MainActor
    func testSessionSoftwareKeyboard() {
        capture("16-session-software-keyboard", autoConnect: true) { app in
            waitForSession(app)
            app.showInputPanel("System Keyboard")
            _ = app.keyboards.firstMatch.waitForExistence(timeout: 10)
        }
    }

    @MainActor
    func testSessionKeyboardAccessory() {
        capture("18-session-keyboard-accessory", autoConnect: true) { app in
            waitForSession(app)
            app.showInputPanel("System Keyboard")
            _ = app.keyboards.firstMatch.waitForExistence(timeout: 10)
            // One modifier on for the next key, one locked: the three states side by side.
            let shared = app.element("shared-keys").exists
            if !shared { app.revealAccessoryKey("modifier-shift") }
            let option = app.element(shared ? "toolbar-option" : "modifier-option")
            let shift = app.element("modifier-shift")
            XCTAssertTrue(option.isHittable)
            XCTAssertEqual(option.value as? String, "Off")
            option.tap()
            XCTAssertEqual(option.value as? String, "On for the next key")
            shift.tap()
            shift.tap()
            XCTAssertTrue(option.isHittable && shift.isHittable)
            XCTAssertEqual(option.value as? String, "On for the next key")
            XCTAssertEqual(shift.value as? String, "Locked")
        }
        capture("19-session-keyboard-accessory-function-keys", autoConnect: true) { app in
            waitForSession(app)
            app.showInputPanel("System Keyboard")
            _ = app.keyboards.firstMatch.waitForExistence(timeout: 10)
            _ = app.showKeyboardKey("F5", on: "Function Keys")
        }
        capture("19b-session-keyboard-accessory-more-keys", autoConnect: true) { app in
            waitForSession(app)
            app.showInputPanel("System Keyboard")
            _ = app.keyboards.firstMatch.waitForExistence(timeout: 10)
            _ = app.showKeyboardKey("Home", on: "More Keys")
        }
    }

    @MainActor
    func testSessionPasteMenu() {
        capture("28b-session-paste-menu", autoConnect: true) { app in
            waitForSession(app)
            UIPasteboard.general.string = "Copied on this device"
            app.openPaste(.clipboard)
        }
        capture("28c-session-password-entry", autoConnect: true) { app in
            waitForSession(app)
            app.openPaste(.other).tap()
            app.secureTextFields["password-entry-field"].waitToExist()
        }
    }

    @MainActor
    func testSettings() {
        capture("26-settings") { app in
            app.buttons["computer-Studio Mac"].waitToExist()
            if !app.buttons["Settings"].exists { app.buttons["More"].firstMatch.tap() }
            app.buttons["Settings"].waitToExist().tap()
            app.switches["natural-scrolling"].waitToExist()
        }
        capture("27-ssh-keys") { app in
            libraryAction(app, "SSH Keys")
            app.buttons["New Key"].firstMatch.waitToExist().tap()
            app.buttons["Create"].waitToExist().tap()
            app.element("ssh-key-Ed25519 Key").waitToExist()
        }
        capture("27b-ssh-key-new") { app in
            libraryAction(app, "SSH Keys")
            app.buttons["New Key"].firstMatch.waitToExist().tap()
            app.buttons["ssh-key-type"].waitToExist().tap()
            app.buttons["RSA"].waitToExist().tap()
            app.staticTexts["Storage"].waitToExist().tap()
            app.switches["include-in-icloud"].waitToExist()
        }
        capture("27c-ssh-key-import") { app in
            libraryAction(app, "SSH Keys")
            app.buttons["Import Existing Key"].waitToExist().tap()
            app.textViews["ssh-key-text"].waitToExist()
        }
    }

    @MainActor
    func testFiles() {
        capture("23-files", autoConnect: true) { app in
            waitForSession(app)
            app.buttons["title-files"].waitToExist().tap()
            app.buttons["files-browse"].waitToExist().tap()
            app.element("file-Documents").waitToExist().tap()
            app.element("file-Readme.txt").waitToExist().tap()
            app.element("transfer-Readme.txt").waitToExist()
        }
    }

    @MainActor
    func testFilesSendOnly() {
        let downloads = NSPredicate(format: "label CONTAINS %@", "To Downloads")
        capture("29a-files-send-menu", scenario: "files-send-only", autoConnect: true) { app in
            waitForSession(app)
            app.buttons["title-files"].waitToExist().tap()
            let send = app.buttons.matching(identifier: "files-quick-send").matching(downloads).firstMatch
            XCTAssertTrue(send.waitToExist().isEnabled)
            XCTAssertFalse(app.buttons["files-browse"].exists)
        }
        capture("29-files-send-only", scenario: "files-send-only", autoConnect: true, extra: ["-session.fullScreen", "YES"]) { app in
            waitForSession(app)
            XCTAssertFalse(app.buttons["title-files"].exists)
            app.openMoreRows()
            app.tapMoreRow(app.buttons["open-files"])
            let send = app.buttons.matching(identifier: "files-send").matching(downloads).firstMatch
            XCTAssertTrue(send.waitToExist().isEnabled)
        }
    }

    @MainActor
    func testSessionUnreliableNetworkBanner() {
        capture("24-session-unreliable-network-banner", scenario: "unreliable-network", autoConnect: true) { app in
            waitForSession(app, mode: "Standard")
            app.element("session-banner").waitToExist()
        }
    }

    @MainActor
    func testSessionFitToDevice() {
        capture("25-session-fit-to-device", scenario: "fit-to-device", autoConnect: true, settle: 2.5) { app in
            waitForSession(app)
        }
    }

    @MainActor
    func testSessionLandscape() throws {
        defer { XCUIDevice.shared.orientation = .portrait }
        var rotated = false
        capture("17-session-landscape", autoConnect: true, settle: 1.5) { app in
            waitForSession(app)
            rotated = app.turnToLandscape()
        }
        if !rotated {
            // The app did not turn (the Duo's outer display, for one, may not). Do not leave a
            // portrait picture behind under a landscape name.
            try? FileManager.default.removeItem(at: outputDirectory.appending(path: "17-session-landscape-\(appearance).png"))
            throw XCTSkip("the interface did not rotate to landscape on this device")
        }
    }

    /// The system keyboard and the trackpad, upright and on their side.
    @MainActor
    func testInputDeckInEachOrientation() {
        defer { XCUIDevice.shared.orientation = .portrait }
        for orientation in ["portrait", "landscape"] {
            for (number, panel) in [(61, "System Keyboard"), (62, "Trackpad")] {
                let name = "\(number)-input-deck-\(panel == "Trackpad" ? "trackpad" : "keyboard")-\(orientation)"
                var turned = true
                capture(name, autoConnect: true, settle: 1.5) { app in
                    waitForSession(app)
                    if orientation == "landscape" { turned = app.turnToLandscape() }
                    app.showInputPanel(panel)
                    app.element(panel == "Trackpad" ? "deck-trackpad" : "keyboard-accessory").waitToExist()
                }
                // A device that did not turn must not leave an upright picture under this name.
                if !turned { try? FileManager.default.removeItem(at: outputDirectory.appending(path: "\(name)-\(appearance).png")) }
                XCUIDevice.shared.orientation = .portrait
            }
        }
    }

    // MARK: Menus, secondary screens and less common states

    /// Opens a library toolbar action, which a narrow bar keeps in its More menu.
    @MainActor
    private func libraryAction(_ app: XCUIApplication, _ title: String) {
        app.buttons["computer-Studio Mac"].waitToExist()
        if !app.buttons[title].exists { app.buttons["More"].firstMatch.tap() }
        app.buttons[title].waitToExist().tap()
    }

    @MainActor
    func testLibraryContextMenu() {
        capture("30-library-context-menu") { app in
            app.buttons["computer-Studio Mac"].waitToExist().press(forDuration: 1.0)
            app.buttons["Duplicate"].waitToExist()
        }
    }

    @MainActor
    func testLibraryMoreMenu() {
        capture("31-library-more-menu") { app in
            app.buttons["computer-Studio Mac"].waitToExist()
            if app.buttons["More"].firstMatch.exists { app.buttons["More"].firstMatch.tap() }
            app.buttons["Settings"].waitToExist()
        }
    }

    @MainActor
    func testEditorNewComputer() {
        capture("32-editor-new-computer") { app in
            app.buttons["computer-Studio Mac"].waitToExist()
            app.buttons["add-computer"].firstMatch.waitToExist().tap()
            app.element("address").waitToExist()
        }
    }

    @MainActor
    func testHelp() {
        capture("33-help-turn-on-screen-sharing") { app in
            libraryAction(app, "Set Up a Mac")
        }
    }

    @MainActor
    func testLocalNetworkDenied() {
        capture("34-library-local-network-denied", scenario: "local-network-denied") { app in
            app.staticTexts["Local Network Access Is Off"].waitToExist()
        }
    }

    @MainActor
    func testSettingsSubpages() {
        capture("35-ssh-keys-known-hosts") { app in
            libraryAction(app, "SSH Keys")
            app.buttons["Known Hosts"].waitToExist().tap()
            app.staticTexts["No Known Hosts"].waitToExist()
        }
        capture("36-settings-licences") { app in
            libraryAction(app, "Settings")
            let licences = app.buttons["Licences"]
            for _ in 0..<4 where !licences.isHittable { app.swipeUp() }
            licences.waitToExist().tap()
        }
    }

    @MainActor
    func testSessionSelectWaiting() {
        capture("37-session-select-waiting", scenario: "session-select-waiting", autoConnect: true) { app in
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Ask to Share the Display")).firstMatch.waitToExist().tap()
            app.staticTexts["Waiting for permission…"].waitToExist()
        }
    }

    @MainActor
    func testSessionSelectDeclined() {
        capture("38-session-select-declined", scenario: "session-select-declined", autoConnect: true) { app in
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Ask to Share the Display")).firstMatch.waitToExist().tap()
            app.staticTexts["Alex declined your request to share the display."].waitToExist()
        }
    }

    @MainActor
    func testHostKeyNew() {
        capture("39-host-key-new", scenario: "host-key", autoConnect: true) { app in
            app.buttons["Trust"].waitToExist()
        }
    }

    @MainActor
    func testKeyboardInteractive() {
        capture("40-ssh-two-factor", scenario: "keyboard-interactive", autoConnect: true) { app in
            app.buttons["Continue"].waitToExist()
        }
    }

    @MainActor
    func testFailureBusy() {
        capture("41-failure-busy", scenario: "busy", autoConnect: true) { app in
            app.element("connection-failure").waitToExist()
        }
    }

    @MainActor
    func testSessionEnded() {
        capture("42-session-ended", scenario: "remote-closed", autoConnect: true) { app in
            app.remoteDisplay.waitToExist()
            app.buttons["Reconnect"].waitToExist(20)
        }
    }

    @MainActor
    func testSessionMenus() {
        capture("43-session-title-menu", autoConnect: true) { app in
            waitForSession(app)
            app.buttons["title-connection"].waitToExist().tap()
            app.element("connection-protection").waitToExist()
        }
        capture("44-session-more-menu", autoConnect: true) { app in
            waitForSession(app)
            app.buttons["more-menu"].waitToExist().tap()
            app.buttons["Disconnect"].waitToExist()
        }
        // High Dynamic Range is available only on a screen that shows HDR.
        capture("44b-session-more-menu-hdr-screen", autoConnect: true, extra: ["-MiniBookHDRScreen"]) { app in
            waitForSession(app)
            app.buttons["more-menu"].waitToExist().tap()
            app.descendants(matching: .any)["high-dynamic-range"].waitToExist()
        }
        capture("45-session-view-menu-two-displays", scenario: "two-displays", autoConnect: true) { app in
            waitForSession(app)
            app.openDisplays()
            app.displayRow("Built-in Display").waitToExist()
        }
        capture("46-session-keyboard-shortcuts", autoConnect: true) { app in
            waitForSession(app)
            app.openMoreRows()
            app.tapMoreRow(app.buttons["keyboard-shortcuts"])
            app.navigationBars["All Keyboard Shortcuts"].waitToExist()
        }
        capture("46b-session-keyboard-shortcuts-omarchy", scenario: "omarchy", autoConnect: true) { app in
            app.element("desktop-zone").waitToExist(30)
            app.openMoreRows()
            app.tapMoreRow(app.buttons["keyboard-shortcuts"])
            app.navigationBars["All Keyboard Shortcuts"].waitToExist()
        }
    }

    /// More as each surface offers it, and the Omarchy strip, which draw on the same commands.
    @MainActor
    func testCommandSurfaces() {
        capture("70-keys-row-more-menu", autoConnect: true) { app in
            waitForSession(app)
            app.showInputPanel("System Keyboard")
            app.element("keyboard-accessory").buttons["more-menu"].waitToExist().tap()
            app.element("more-sheet").waitToExist().buttons["disconnect"].waitToExist()
        }
        capture("71-laptop-row-more-menu-simulated-fold", autoConnect: true, extra: ["-MiniBookFoldOverride", "docked"]) { app in
            waitForSession(app)
            app.element("laptop-controls").buttons["more-menu"].waitToExist().tap()
            app.buttons["Disconnect"].waitToExist()
        }
        capture("72-omarchy-workspace-strip-simulated-fold", scenario: "omarchy", autoConnect: true,
                extra: ["-MiniBookFoldOverride", "docked"]) { app in
            app.element("workspace-strip").waitToExist(30)
            app.buttons["strip-menu"].waitToExist()
        }
        capture("73-omarchy-laptop-more-menu-simulated-fold", scenario: "omarchy", autoConnect: true,
                extra: ["-MiniBookFoldOverride", "docked"]) { app in
            app.element("workspace-strip").waitToExist(30)
            app.element("laptop-controls").buttons["more-menu"].waitToExist().tap()
            app.buttons["Disconnect"].waitToExist()
        }
        capture("74-vnc-more-menu", scenario: "vnc", autoConnect: true, settle: 2) { app in
            app.remoteDisplay.waitToExist(30)
            app.showControls()
            app.buttons["more-menu"].waitToExist().tap()
            app.buttons["Disconnect"].waitToExist()
        }
    }

    /// The toolbar's zones: whole, down a side, with its keys open, at the largest text size, and with a Mac's apps.
    @MainActor
    func testToolbarZones() {
        capture("75-toolbar", autoConnect: true) { app in waitForSession(app) }
        capture("76-toolbar-omarchy", scenario: "omarchy", autoConnect: true) { app in
            app.element("desktop-zone").waitToExist(30)
        }
        // The iPhone Duo has its clock and signal down one of them.
        for (name, x) in [("77-toolbar-down-the-side", 0.06), ("88-toolbar-down-the-other-side", 0.94)] {
            capture(name, autoConnect: true) { app in
                waitForSession(app)
                let side = app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.5))
                app.buttons["collapse-controls"].waitToExist().coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                    .press(forDuration: 0.15, thenDragTo: side)
            }
        }
        capture("79-toolbar-keys-open", autoConnect: true) { app in
            waitForSession(app)
            if app.buttons["pinned-keys"].exists { app.buttons["pinned-keys"].tap() }
            app.buttons["pinned-screenshots.selection"].waitToExist()
        }
        // The toolbar cannot grow in height, so its names stop short of the accessibility sizes.
        capture("86-toolbar-largest-text", autoConnect: true, extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]) { app in
            waitForSession(app)
            if app.buttons["pinned-keys"].exists { app.buttons["pinned-keys"].tap() }
        }
        capture("87-toolbar-apps-page", scenario: "mac-apps", autoConnect: true, settle: 2) { app in
            app.element("desktop-zone").waitToExist(30).tap()
            app.buttons["apps-show"]
                .waitToExist(in: app, orNote: ["desktop-zone", "mac-apps", "hide-panel", "deck-trackpad", "more-menu"]).tap()
            app.buttons["Trust"].firstMatch.waitToExist().tap()
            app.buttons["app-com.apple.mail"].waitToExist()
        }
    }

    /// Editing the toolbar: what is on it, the tray, a combination being recorded, and what comes of it.
    @MainActor
    func testToolbarEditor() {
        defer { XCUIDevice.shared.orientation = .portrait }
        for (suffix, extra) in [("", []), ("-laptop-simulated-fold", ["-MiniBookFoldOverride", "docked"]),
                                ("-largest-text", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])] {
            let app = XCUIApplication.minibook(autoConnect: true, extra: extra)
            waitForSession(app)
            if UIDevice.current.userInterfaceIdiom == .pad {
                XCUIDevice.shared.orientation = .landscapeLeft
                let isTurned = NSPredicate { _, _ in app.remoteDisplay.frame.width > app.remoteDisplay.frame.height }
                XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: isTurned, object: nil)], timeout: 20), .completed)
            }
            app.openToolbarEditor()
            app.element("edit-key.41").waitToExist()
            save("90-toolbar-editor\(suffix)")
            app.buttons["add-to-toolbar"].waitToExist().tap()
            let files = app.scrollEditor(to: app.buttons["add-files"], in: "Add to Toolbar")
            files.tap()
            XCTAssertTrue(files.wait(for: \.isEnabled, toEqual: false, timeout: 5))
            save("91-toolbar-editor-tray\(suffix)")
            app.scrollEditor(to: app.buttons["record-shortcut"], up: true, in: "Add to Toolbar").tap()
            app.element("record-option").waitToExist().tap()
            app.element("record-command").tap()
            // Keys typed by a test do not reach an iPhone Duo's simulator.
            if app.keys["k"].exists { app.keys["k"].tap() } else { app.element("shortcut-recorder").typeText("k") }
            XCTAssertTrue(app.element("shortcut-recorder").waitForValue(containing: "Option-Command-K"))
            save("92-toolbar-recorder\(suffix)")
            app.buttons["add-shortcut"].tap()
            app.buttons["close-toolbar-editor"].waitToExist().tap()
            XCTAssertTrue(app.buttons["close-toolbar-editor"].waitForNonExistence(timeout: 5))
            if app.buttons["pinned-keys"].exists { app.buttons["pinned-keys"].tap() }
            app.buttons["pinned-recorded.option+command.14"].waitToExist()
            save("93-toolbar-edited\(suffix)")
            app.terminate()
        }
    }

    /// What a finger held on the Desktop zone sees, which is gone by the time it lifts.
    @MainActor
    func testDesktopZoneSlides() {
        captureSlide("80-toolbar-app-switch")
        captureSlide("81-toolbar-workspace-slide", scenario: "omarchy")
        captureSlide("82-toolbar-app-switch-down-the-side", settle: 1) { app in
            let left = app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.5))
            app.buttons["collapse-controls"].waitToExist().coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(forDuration: 0.15, thenDragTo: left)
        }
        captureSlide("83-toolbar-app-switch-laptop-simulated-fold", extra: ["-MiniBookFoldOverride", "docked"])
    }

    @MainActor
    func testToolbarInLandscape() throws {
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication.minibook(autoConnect: true)
        waitForSession(app)
        try XCTSkipUnless(app.turnToLandscape(), "The simulator must support rotation")
        app.terminate()
        capture("78-toolbar-landscape", autoConnect: true, settle: 2) { app in waitForSession(app) }
        captureSlide("84-toolbar-app-switch-landscape", settle: 2)
    }

    @MainActor private var heldName: String?

    @MainActor @objc private func saveHeld() {
        guard let name = heldName else { return }
        heldName = nil
        save(name)
    }

    @MainActor
    private func captureSlide(_ name: String, scenario: String? = nil, extra: [String] = [], settle: TimeInterval = 0,
                              prepare: (XCUIApplication) -> Void = { _ in }) {
        let app = XCUIApplication.minibook(scenario: scenario, autoConnect: true, extra: extra)
        let zone = app.element("desktop-zone").waitToExist(30)
        prepare(app)
        Thread.sleep(forTimeInterval: settle)
        let start = zone.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let isDownTheSide = app.element("control-strip").exists && app.element("control-strip").frame.height > app.element("control-strip").frame.width
        // The press spins the main run loop until the finger lifts.
        heldName = name
        perform(#selector(saveHeld), with: nil, afterDelay: 4)
        start.press(forDuration: 0.6, thenDragTo: start.withOffset(isDownTheSide ? CGVector(dx: 0, dy: 45) : CGVector(dx: 45, dy: 0)),
                    withVelocity: .default, thenHoldForDuration: 6)
        XCTAssertNil(heldName, "the picture must be taken while the finger is down")
        app.terminate()
    }

    /// Nothing can be sent to a computer that is only watched, so its actions are dimmed.
    @MainActor
    func testViewOnlyMoreMenu() {
        capture("85-view-only-more-menu") { app in
            app.makeViewOnly("Studio Mac")
            app.buttons["computer-Studio Mac"].tap()
            waitForSession(app)
            app.showControls()
            app.buttons["more-menu"].waitToExist().tap()
            XCTAssertFalse(app.buttons["Lock Screen"].waitToExist().isEnabled)
            XCTAssertTrue(app.buttons["Disconnect"].exists)
        }
    }

    @MainActor
    func testSessionFullScreen() {
        capture("47-session-full-screen", autoConnect: true, settle: 2.5) { app in
            waitForSession(app)
            app.enterFullScreen()
        }
        capture("53-session-full-screen-controls-folded", autoConnect: true, settle: 1.5) { app in
            waitForSession(app)
            app.enterFullScreen()
            app.buttons["collapse-controls"].waitToExist().tap()
            app.buttons["expand-controls"].waitToExist()
        }
        capture("55-session-controls-over-picture", scenario: "fit-to-device", autoConnect: true, settle: 3.0) { app in
            // The Mac's display fills the screen, so the strip floats over the picture itself.
            waitForSession(app)
            app.enterFullScreen()
        }
        capture("56-session-in-a-window", autoConnect: true, extra: ["-MiniBookWindowed"], settle: 2.5) { app in
            // As in an iPad window smaller than the screen: always full screen, at the window's size.
            waitForSession(app)
            app.buttons["more-menu"].waitToExist()
        }
        capture("54-session-controls-folded", autoConnect: true, settle: 1.0) { app in
            waitForSession(app)
            app.buttons["collapse-controls"].waitToExist().tap()
            app.buttons["expand-controls"].waitToExist()
        }
    }

    @MainActor
    func testSessionVNC() {
        capture("48-session-vnc", scenario: "vnc", autoConnect: true, settle: 2) { app in
            app.remoteDisplay.waitToExist(30)
        }
    }

    @MainActor
    func testDisplayWindow() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "windows of their own are an iPad feature")
        capture("49-ipad-display-window", scenario: "two-displays", autoConnect: true, settle: 2) { app in
            waitForSession(app)
            app.openDisplayWindow()
            app.element("display-window").waitToExist(20)
        }
    }

    @MainActor
    func testFirstLaunch() {
        capture("50-library-first-launch", scenario: "first-launch") { app in
            app.staticTexts["nearby-section"].waitToExist()
            let title = app.staticTexts["Add a Computer"].waitToExist()
            let nearby = app.buttons["discovered-Studio Mac"].waitToExist()
            XCTAssertLessThanOrEqual(title.frame.maxY, nearby.frame.minY)
        }
    }

    @MainActor
    func testSignInToAFoundComputer() {
        capture("51-sign-in-save-computer", scenario: "first-launch") { app in
            app.buttons["Close"].firstMatch.waitToExist().tap()
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Kitchen iMac")).firstMatch.waitToExist().tap()
            app.element("prompt-save-computer").waitToExist()
        }
    }

    @MainActor
    func testWorkspaceMap() {
        capture("52-session-workspace-map", scenario: "omarchy", autoConnect: true) { app in
            app.element("desktop-zone").waitToExist(30).tap()
            app.buttons["map-show-windows"].waitToExist().tap()
            app.buttons["Trust"].firstMatch.waitToExist().tap()
            app.buttons["window-0xc1"].waitToExist()
        }
    }

    @MainActor
    func testHeldWorkspaces() {
        for (name, scenario, held, listed) in [
            ("63-workspace-held", "omarchy-crowded", "workspace-1", "listed-window-0xa7"), ("63b-workspace-held-on-a-tile", "omarchy-crowded", "window-0xc1", "listed-window-0xc1"),
            ("63c-workspace-held-empty", "omarchy-crowded", "workspace-4", ""),
        ] {
            capture(name, scenario: scenario, autoConnect: true, settle: 1.5) { app in
                app.element("desktop-zone").waitToExist(30).tap()
                app.buttons["map-show-windows"].waitToExist().tap()
                app.buttons["Trust"].firstMatch.waitToExist().tap()
                app.buttons["window-0xc1"].waitToExist()
                app.buttons[held].coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.12)).press(forDuration: 1.2)
                if !listed.isEmpty { app.buttons[listed].waitToExist() }
            }
        }
        // An iPad has room for every window of these.
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        capture("63d-workspace-more-windows", scenario: "omarchy-crowded", autoConnect: true, settle: 1.5) { app in
            app.element("desktop-zone").waitToExist(30).tap()
            app.buttons["map-show-windows"].waitToExist().tap()
            app.buttons["Trust"].firstMatch.waitToExist().tap()
            app.buttons["more-windows-2"].waitToExist().tap()
            app.buttons["listed-window-0xb3"].waitToExist()
        }
    }

    @MainActor
    func testMacApps() {
        capture("60-session-mac-apps", scenario: "mac-apps", autoConnect: true) { app in
            app.element("desktop-zone").waitToExist(30).tap()
            app.buttons["apps-show"].waitToExist().tap()
            app.buttons["Trust"].firstMatch.waitToExist().tap()
            app.buttons["app-com.apple.mail"].waitToExist()
        }
        capture("60b-session-mac-apps-more-menu", scenario: "mac-apps", autoConnect: true) { app in
            app.element("desktop-zone").waitToExist(30).tap()
            app.buttons["apps-show"].waitToExist()
            app.showControls()
            app.buttons["more-menu"].waitToExist().tap()
            XCTAssertTrue(app.element("show-windows").waitToExist().label.hasPrefix("Show Apps"))
        }
    }

    /// Folded like a laptop, a small iPhone has room for the page's keys only.
    @MainActor
    func testMacAppsOnAShortDeck() {
        capture("60c-session-mac-apps-short-deck", scenario: "mac-apps", autoConnect: true, extra: ["-MiniBookFoldOverride", "docked"]) { app in
            app.element("desktop-zone").waitToExist(30).tap()
            app.buttons["mac-apps-hide"].waitToExist()
            app.buttons["more-menu"].waitToExist().tap()
            app.element("show-windows").waitToExist().tap()
            app.buttons["Trust"].firstMatch.waitToExist().tap()
            app.element("mac-battery").waitToExist()
        }
    }

    /// A Mac's Spaces: one, eight, on two displays, and only what is on screen.
    @MainActor
    func testMacSpaces() {
        for (name, scenario, extra) in [
            ("62-mac-spaces-one", "mac-spaces-one", []), ("62b-mac-spaces-eight", "mac-spaces-eight", []),
            ("62c-mac-spaces-displays", "mac-spaces-displays", []), ("62d-mac-spaces-backup", "mac-spaces-backup", []),
            ("62e-mac-spaces-largest-text", "mac-apps", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]),
        ] {
            capture(name, scenario: scenario, autoConnect: true, extra: extra, settle: 2) { app in showSpaces(of: scenario, in: app) }
        }
        guard MacSpacesTests.hasSpaces else { return }
        capture("62f-mac-spaces-window-menu", scenario: "mac-spaces-eight", autoConnect: true, settle: 1.5) { app in
            showSpaces(of: "mac-spaces-eight", in: app)
            let fifth = app.buttons["space-5"].waitToExist(), map = app.scrollViews.containing(.button, identifier: "space-1").firstMatch
            XCTAssertTrue(app.buttons["space-1"].wait(for: \.isHittable, toEqual: true, timeout: 5))
            for _ in 0..<4 where !map.frame.contains(fifth.frame) { map.swipeLeft(velocity: .slow) }
            fifth.press(forDuration: 1.2)
            app.buttons["listed-app-com.apple.mail"].waitToExist()
        }
        let rightToLeft = ["-AppleTextDirection", "YES", "-NSForceRightToLeftWritingDirection", "YES"]
        for (name, extra) in [("62l-mac-spaces-next-page", []), ("62m-mac-spaces-right-to-left", rightToLeft)] {
            capture(name, scenario: "mac-spaces-eight", autoConnect: true, extra: extra, settle: 1.5) { app in
                showSpaces(of: "mac-spaces-eight", in: app)
                let map = app.scrollViews.containing(.button, identifier: "space-1").firstMatch
                // Nothing on an iPad's page is hittable to XCTest from right to left, though taps work.
                XCTAssertTrue(map.frame.insetBy(dx: -1, dy: -1).contains(app.buttons["space-1"].frame))
                if extra.isEmpty { map.swipeLeft(velocity: .fast) }
            }
        }
    }

    @MainActor
    func testMacSpacesSideways() throws {
        defer { XCUIDevice.shared.orientation = .portrait }
        for (name, scenario) in [("62g-mac-spaces-landscape", "mac-apps"), ("62h-mac-spaces-eight-landscape", "mac-spaces-eight"), ("62i-mac-spaces-backup-landscape", "mac-spaces-backup")] {
            var turned = false
            capture(name, scenario: scenario, autoConnect: true, settle: 2) { app in
                waitForSession(app)
                turned = app.turnToLandscape()
                showSpaces(of: scenario, in: app)
            }
            guard !turned else { continue }
            try? FileManager.default.removeItem(at: outputDirectory.appending(path: "\(name)-\(appearance).png"))
            throw XCTSkip("the interface did not rotate to landscape on this device")
        }
    }

    @MainActor
    func testMacSpacesOnASimulatedFold() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["MINIBOOK_SCREENSHOT_FOLD"] == "1", "only captured on the iPhone Duo")
        for (name, pose) in [("62j-mac-spaces-laptop-simulated-fold", "docked"), ("62k-mac-spaces-book-simulated-fold", "book")] {
            capture(name, scenario: "mac-spaces-eight", autoConnect: true, extra: ["-MiniBookFoldOverride", pose], settle: 2) { app in
                waitForSession(app)
                // Half of the outer display has room for the page's keys only. The inner one has more.
                if pose == "docked", app.windowFrame.height < 800 {
                    app.element("desktop-zone").waitToExist().tap()
                    app.buttons["mac-apps-hide"].waitToExist()
                } else {
                    showSpaces(of: "mac-spaces-eight", in: app)
                }
            }
        }
    }

    @MainActor
    private func showSpaces(of scenario: String, in app: XCUIApplication) {
        app.element("desktop-zone").waitToExist(30).tap()
        app.buttons["apps-show"].waitToExist().tap()
        app.buttons["Trust"].firstMatch.waitToExist().tap()
        app.buttons[scenario != "mac-spaces-backup" && MacSpacesTests.hasSpaces ? "space-1" : "space-next"].waitToExist()
    }

    @MainActor
    func testMacAppsWithoutSSH() {
        capture("61-session-mac-apps-without-ssh", autoConnect: true) { app in
            app.element("desktop-zone").waitToExist(30).tap()
            app.element("mac-apps-without-ssh").waitToExist()
        }
    }

    @MainActor
    func testMenuBar() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "the menu bar is an iPad feature")
        capture("57-ipad-menu-bar", autoConnect: true, settle: 1.5) { app in
            waitForSession(app)
            // The menu bar belongs to the system, so it is reached through SpringBoard.
            let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            let name = system.staticTexts["MiniBook"].firstMatch
            if name.waitForExistence(timeout: 3) {
                name.tap()
            } else {
                let top = system.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.0))
                top.press(forDuration: 0.3, thenDragTo: system.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.03)), withVelocity: .slow, thenHoldForDuration: 0.5)
            }
            for candidate in [system.menuBarItems["Session"], system.buttons["Session"], app.menuBarItems["Session"], app.buttons["Session"]] where candidate.waitForExistence(timeout: 2) {
                candidate.tap()
                break
            }
        }
    }

    // MARK: Simulated fold (iPhone Duo)

    @MainActor
    func testSimulatedFoldDocked() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["MINIBOOK_SCREENSHOT_FOLD"] == "1", "only captured on the iPhone Duo")
        capture("20-session-docked-trackpad-simulated-fold", autoConnect: true, extra: ["-MiniBookFoldOverride", "docked"]) { app in
            waitForSession(app)
            app.element("simulated-fold-label").waitToExist()
            app.buttons["expand-trackpad"].waitToExist().tap()
            XCTAssertTrue(app.element("mac-keyboard").waitForNonExistence(timeout: 5))
            app.element("deck-trackpad").waitToExist()
        }
        capture("21-session-docked-keyboard-simulated-fold", autoConnect: true, extra: ["-MiniBookFoldOverride", "docked"]) { app in
            waitForSession(app)
            app.element("mac-keyboard").waitToExist()
            app.element("deck-trackpad").waitToExist()
        }
    }

    @MainActor
    func testSimulatedFoldDockedUnlockOffer() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["MINIBOOK_SCREENSHOT_FOLD"] == "1", "only captured on the iPhone Duo")
        capture("59-session-docked-unlock-simulated-fold", scenario: "locked", autoConnect: true, extra: ["-MiniBookFoldOverride", "docked"]) { app in
            waitForSession(app)
            app.element("simulated-fold-label").waitToExist()
            app.buttons["unlock-offer"].waitToExist()
        }
    }

    @MainActor
    func testSimulatedFoldBook() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["MINIBOOK_SCREENSHOT_FOLD"] == "1", "only captured on the iPhone Duo")
        capture("22-session-book-simulated-fold", autoConnect: true, extra: ["-MiniBookFoldOverride", "book"]) { app in
            waitForSession(app)
            app.element("simulated-fold-label").waitToExist()
        }
    }
}
