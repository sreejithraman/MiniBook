// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// Not part of the regular run: walks through Siri's and Shortcuts' actions, the Computers widget and
/// the Connect control on a simulator, against the live app, and saves a screenshot of each. Opt-in
/// with `TEST_RUNNER_MINIBOOK_SYSTEM_SURFACES=<folder for the screenshots>`, on a full (not slim)
/// simulator, since a slim one turns widgets, Siri and search off. The tests run in order: the first
/// adds two computers to the simulator's library and leaves them there.
final class SystemSurfaceChecks: XCTestCase {
    private var output: URL!
    @MainActor private var springboard: XCUIApplication { XCUIApplication(bundleIdentifier: "com.apple.springboard") }
    @MainActor private var shortcuts: XCUIApplication { XCUIApplication(bundleIdentifier: "com.apple.shortcuts") }

    override func setUpWithError() throws {
        continueAfterFailure = false
        guard let folder = ProcessInfo.processInfo.environment["MINIBOOK_SYSTEM_SURFACES"], !folder.isEmpty else {
            throw XCTSkip("opt-in: set MINIBOOK_SYSTEM_SURFACES")
        }
        output = URL(fileURLWithPath: folder, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    }

    /// Saves the screen, and what `app` holds for finding its elements.
    @MainActor
    private func capture(_ name: String, of app: XCUIApplication? = nil) {
        Thread.sleep(forTimeInterval: 1)
        let screenshot = XCUIScreen.main.screenshot()
        try? screenshot.pngRepresentation.write(to: output.appending(path: "\(name).png"))
        if let app { try? app.debugDescription.write(to: output.appending(path: "\(name).txt"), atomically: true, encoding: .utf8) }
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func dismissSystemAlerts() {
        for title in ["Allow", "Not Now", "Continue", "OK"] where springboard.buttons[title].waitForExistence(timeout: 1) {
            springboard.buttons[title].tap()
        }
    }

    @MainActor
    private func label(_ text: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", text)).firstMatch
    }

    /// A computer on the Home Screen widget, which can be on another page than the one Home goes to.
    @MainActor
    private func widgetLink(to computer: String) -> XCUIElement {
        let springboard = springboard
        let link = label("Connect to \(computer)", in: springboard)
        XCUIDevice.shared.press(.home)
        if link.waitForExistence(timeout: 3) { return link }
        // Home from any page goes to the first.
        XCUIDevice.shared.press(.home)
        for _ in 0..<5 where !link.waitForExistence(timeout: 2) { springboard.swipeLeft() }
        return link.waitToExist()
    }

    /// Closes a shortcut's result, which stays over whatever comes next.
    @MainActor
    private func dismissDialog() {
        for app in [springboard, shortcuts] where app.buttons["Done"].waitForExistence(timeout: 1) {
            app.buttons["Done"].tap()
            return
        }
    }

    /// A session's screen while it connects or after it failed: the test computers have addresses
    /// that never answer.
    @MainActor
    private func sessionScreen(of app: XCUIApplication) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label IN %@", ["Contacting computer…", "Couldn’t Connect"])).firstMatch
    }

    /// Waits for a session with one computer, by its title: any session looks the same otherwise.
    /// Saves the screen as `shot`, also when it is the wrong one.
    @MainActor
    private func assertSession(with name: String, in app: XCUIApplication, _ message: String, shot: String, file: StaticString = #filePath, line: UInt = #line) {
        let isShown = app.navigationBars[name].waitForExistence(timeout: 20) && sessionScreen(of: app).waitForExistence(timeout: 15)
        capture(shot, of: app)
        XCTAssertTrue(isShown, "\(message): \(name)", file: file, line: line)
    }

    /// Opens MiniBook's page of shortcuts in the Shortcuts app.
    @MainActor
    @discardableResult
    private func openMiniBookInShortcuts() -> XCUIApplication {
        // Shortcuts forgets the computers when the app is installed again, until its next launch.
        let minibook = XCUIApplication()
        minibook.launch()
        minibook.buttons["add-computer"].firstMatch.waitToExist()
        minibook.terminate()
        let shortcuts = shortcuts
        shortcuts.launch()
        if shortcuts.buttons["Continue"].waitForExistence(timeout: 5) { shortcuts.buttons["Continue"].tap() }
        dismissSystemAlerts()
        if shortcuts.buttons["BackButton"].waitForExistence(timeout: 3) { shortcuts.buttons["BackButton"].tap() }
        // A button on an iPhone, a row of the sidebar on an iPad.
        label("MiniBook", in: shortcuts).waitToExist().tap()
        return shortcuts
    }

    /// Two saved computers, added through the editor.
    @MainActor
    func test1AddComputers() {
        let app = XCUIApplication()
        app.launch()
        dismissSystemAlerts()
        for (name, address) in [("Studio Mac", "studio-mac.invalid"), ("Workstation", "workstation.invalid")] {
            if app.buttons["computer-\(name)"].waitForExistence(timeout: 3) { continue }
            app.buttons["add-computer"].firstMatch.waitToExist().tap()
            let field = app.textFields["address"].waitToExist()
            field.tap()
            field.typeText(address)
            let nameField = app.textFields["name"]
            nameField.tap()
            nameField.typeText(name)
            app.buttons["Add"].tap()
            app.buttons["computer-\(name)"].waitToExist()
        }
        dismissSystemAlerts()
        capture("1-library", of: app)
        app.terminate()
    }

    /// MiniBook's page in Shortcuts: Disconnect, and Connect for each saved computer.
    @MainActor
    func test2Shortcuts() {
        let shortcuts = openMiniBookInShortcuts()
        for text in ["Disconnect", "Studio Mac", "Workstation"] { label(text, in: shortcuts).waitToExist() }
        capture("2-shortcuts-minibook", of: shortcuts)
    }

    /// Runs Connect for one computer from Shortcuts, then Disconnect.
    @MainActor
    func test3RunFromShortcuts() {
        let minibook = XCUIApplication()
        let shortcuts = openMiniBookInShortcuts()
        label("Studio Mac", in: shortcuts).waitToExist().tap()
        XCTAssertTrue(minibook.wait(for: .runningForeground, timeout: 15), "Connect opens MiniBook")
        dismissSystemAlerts()
        assertSession(with: "Studio Mac", in: minibook, "Connect opens a session", shot: "3-connect-from-shortcuts")
        shortcuts.activate()
        label("Disconnect", in: shortcuts).waitToExist().tap()
        // Shortcuts shows the dialog over its own window, or SpringBoard does.
        let said = NSPredicate(format: "label CONTAINS 'Disconnected from Studio Mac'")
        let dialog = [shortcuts, springboard].map { $0.descendants(matching: .any).matching(said).firstMatch }
        let deadline = Date().addingTimeInterval(10)
        while !dialog.contains(where: \.exists), Date() < deadline { Thread.sleep(forTimeInterval: 0.2) }
        capture("3-disconnect-from-shortcuts", of: springboard)
        XCTAssertTrue(dialog.contains(where: \.exists), "Disconnect says which session it ended")
        dismissDialog()
        minibook.activate()
        XCTAssertTrue(minibook.buttons["computer-Studio Mac"].waitForExistence(timeout: 10), "the session is gone")
        XCTAssertTrue(sessionScreen(of: minibook).waitForNonExistence(timeout: 10))
        capture("3-after-disconnect", of: minibook)
    }

    /// Adds the Computers widget to the Home Screen and taps a computer on it.
    @MainActor
    func test4Widget() {
        let springboard = springboard
        // iOS suspends Shortcuts behind other apps, and looking into a suspended app fails the test.
        shortcuts.terminate()
        dismissDialog()
        XCUIDevice.shared.press(.home)
        // A long press on an empty part of the Home Screen starts editing it.
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)).press(forDuration: 1.5)
        capture("4-edit", of: springboard)
        let edit = springboard.buttons["Edit"]
        edit.waitToExist().tap()
        springboard.buttons["Add Widget"].waitToExist().tap()
        capture("4-gallery", of: springboard)
        let search = springboard.searchFields.firstMatch.waitToExist()
        search.tap()
        search.typeText("MiniBook")
        capture("4-gallery-search", of: springboard)
        springboard.cells["MiniBook"].waitToExist().tap()
        capture("4-gallery-small", of: springboard)
        // The sizes go small, medium, large.
        springboard.swipeLeft()
        capture("4-gallery-medium", of: springboard)
        springboard.buttons.matching(NSPredicate(format: "label ENDSWITH 'Add Widget'")).firstMatch.waitToExist().tap()
        springboard.buttons["Done"].waitToExist().tap()
        capture("4-home-widget", of: springboard)
        let minibook = XCUIApplication()
        label("Connect to Workstation", in: springboard).waitToExist().tap()
        XCTAssertTrue(minibook.wait(for: .runningForeground, timeout: 15), "the widget opens MiniBook")
        assertSession(with: "Workstation", in: minibook, "the widget connects", shot: "4-connect-from-widget")

        // Another computer takes the place of the session that is open.
        XCUIDevice.shared.press(.home)
        label("Connect to Studio Mac", in: springboard).waitToExist().tap()
        assertSession(with: "Studio Mac", in: minibook, "the widget switches computers", shot: "4-switch-computers")
        minibook.buttons["Disconnect"].firstMatch.waitToExist().tap()
        minibook.buttons["computer-Studio Mac"].waitToExist()

        // An editor with changes asks first, and stays as it was if they are kept.
        minibook.buttons["add-computer"].firstMatch.tap()
        let address = minibook.textFields["address"].waitToExist()
        address.tap()
        address.typeText("unfinished.invalid")
        XCUIDevice.shared.press(.home)
        label("Connect to Workstation", in: springboard).waitToExist().tap()
        minibook.buttons["Keep Editing"].waitToExist()
        capture("4-asks-first", of: minibook)
        minibook.buttons["Keep Editing"].tap()
        XCTAssertEqual(address.waitToExist().value as? String, "unfinished.invalid", "the editor keeps what was typed")
        // The answer is for the computer asked for last.
        for computer in ["Workstation", "Studio Mac"] {
            XCUIDevice.shared.press(.home)
            label("Connect to \(computer)", in: springboard).waitToExist().tap()
            minibook.buttons["Discard and Connect"].waitToExist()
        }
        minibook.buttons["Discard and Connect"].tap()
        assertSession(with: "Studio Mac", in: minibook, "the widget connects past an open editor", shot: "4-connect-past-editor")
        minibook.buttons["Disconnect"].firstMatch.waitToExist().tap()
        minibook.buttons["computer-Studio Mac"].waitToExist()

        // A sheet with nothing to lose closes by itself.
        minibook.buttons["add-computer"].firstMatch.tap()
        minibook.textFields["address"].waitToExist()
        XCUIDevice.shared.press(.home)
        label("Connect to Studio Mac", in: springboard).waitToExist().tap()
        assertSession(with: "Studio Mac", in: minibook, "the widget connects past an empty editor", shot: "4-connect-past-empty-editor")
        minibook.terminate()
    }

    /// Text composed for one computer is asked about before the widget from test4 switches to another.
    @MainActor
    func test6UnsentText() {
        let minibook = XCUIApplication()
        minibook.launch()
        minibook.buttons["More"].firstMatch.waitToExist().tap()
        minibook.buttons["Try Demo"].firstMatch.waitToExist().tap()
        minibook.tapSessionControl("compose-text")
        let draft = minibook.element("text-draft").waitToExist()
        draft.typeText("not sent yet")
        widgetLink(to: "Workstation").tap()
        minibook.buttons["Keep Editing"].waitToExist()
        capture("6-asks-about-text", of: minibook)
        minibook.buttons["Keep Editing"].tap()
        XCTAssertEqual(draft.waitToExist().value as? String, "not sent yet")
        widgetLink(to: "Workstation").tap()
        minibook.buttons["Discard and Connect"].waitToExist().tap()
        assertSession(with: "Workstation", in: minibook, "the widget replaces a session with a sheet open", shot: "6-connect-past-text")
        minibook.terminate()
    }

    /// An SSH key being imported is asked about too, from the library and over an editor with changes.
    @MainActor
    func test7UnsavedKey() {
        let minibook = XCUIApplication()
        minibook.launch()
        minibook.buttons["More"].firstMatch.waitToExist().tap()
        minibook.buttons["SSH Keys"].firstMatch.waitToExist().tap()
        nameImportedKey(in: minibook)
        widgetLink(to: "Workstation").tap()
        minibook.buttons["Keep Editing"].waitToExist().tap()
        XCTAssertEqual(minibook.textFields["ssh-key-name"].waitToExist().value as? String, "Work key")
        widgetLink(to: "Workstation").tap()
        minibook.buttons["Discard and Connect"].waitToExist().tap()
        assertSession(with: "Workstation", in: minibook, "the widget connects past a key", shot: "7-connect-past-key")
        minibook.buttons["Disconnect"].firstMatch.waitToExist().tap()

        minibook.buttons["add-computer"].firstMatch.waitToExist().tap()
        minibook.textFields["address"].waitToExist().tap()
        minibook.textFields["address"].typeText("unfinished.invalid\n")
        let manage = minibook.buttons["Manage SSH Keys"]
        for _ in 0..<8 where !(manage.exists && manage.isHittable) {
            minibook.swipeUp()
            let ssh = minibook.buttons["ssh-settings"].firstMatch
            if !manage.exists, ssh.exists, ssh.isHittable { ssh.tap() }
        }
        manage.tap()
        nameImportedKey(in: minibook)
        widgetLink(to: "Studio Mac").tap()
        minibook.buttons["Discard and Connect"].waitToExist()
        capture("7-asks-about-key", of: minibook)
        minibook.buttons["Discard and Connect"].tap()
        assertSession(with: "Studio Mac", in: minibook, "one answer covers the key and the editor", shot: "7-connect-past-both")
        minibook.terminate()
    }

    @MainActor
    private func nameImportedKey(in minibook: XCUIApplication) {
        minibook.buttons["add-ssh-key"].firstMatch.waitToExist().tap()
        minibook.buttons["Import Existing Key"].firstMatch.waitToExist().tap()
        let name = minibook.textFields["ssh-key-name"].waitToExist()
        name.tap()
        name.typeText("Work key")
    }

    /// Adds a Connect control for Studio Mac to Control Center and uses it.
    @MainActor
    func test5Control() {
        let springboard = springboard
        // Home leaves Control Center and its editing from an earlier run.
        XCUIDevice.shared.press(.home)
        XCUIDevice.shared.press(.home)
        let top = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.005))
        top.press(forDuration: 0.1, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.7)))
        capture("5-control-center", of: springboard)
        // Control Center fills an iPhone's screen, and is a column down one side of an iPad's.
        let page = springboard.otherElements["cc-root-folder-view"].waitToExist()
        let add = springboard.buttons["Add a Control"]
        if !add.waitForExistence(timeout: 8) { springboard.buttons["Add Controls"].waitToExist().tap() }
        add.waitToExist()
        // Remove controls an earlier run left, by their minus badge.
        let placed = springboard.icons["Connect to Computer"]
        for _ in 0..<8 where placed.firstMatch.exists && placed.firstMatch.frame.width > 0 {
            placed.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.14, dy: 0.14)).tap()
            Thread.sleep(forTimeInterval: 1)
        }
        add.tap()
        let search = springboard.searchFields.firstMatch.waitToExist()
        search.tap()
        search.typeText("MiniBook")
        capture("5-control-gallery", of: springboard)
        // Until its preview has loaded, the control has another name and a tap on it does nothing.
        springboard.buttons.matching(NSPredicate(format: "identifier == 'world.sree.minibook.connect-computer' AND label == 'Connect'"))
            .firstMatch.waitToExist().tap()
        springboard.buttons["Choose"].waitToExist().tap()
        capture("5-control-choose", of: springboard)
        label("Studio Mac", in: springboard).waitToExist().tap()
        capture("5-control-configured", of: springboard)
        // Tapping outside the card places the control; tapping outside again stops editing.
        let outside = page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.82))
        outside.tap()
        capture("5-control-placed", of: springboard)
        outside.tap()
        let control = springboard.buttons.matching(identifier: "world.sree.minibook.connect-computer")
        XCTAssertEqual(control.count, 1)
        let configured = control.matching(NSPredicate(format: "label == 'Studio Mac'")).firstMatch
        XCTAssertTrue(configured.waitForExistence(timeout: 20), "the control shows the chosen computer")
        capture("5-control-center-done", of: springboard)
        configured.tap()
        let minibook = XCUIApplication()
        XCTAssertTrue(minibook.wait(for: .runningForeground, timeout: 15), "the control opens MiniBook")
        assertSession(with: "Studio Mac", in: minibook, "the control connects", shot: "5-connect-from-control")
        minibook.terminate()
    }
}
