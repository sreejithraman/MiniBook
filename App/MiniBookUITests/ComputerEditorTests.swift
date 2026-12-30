// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

final class ComputerEditorTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// Cancel with nothing edited closes the editor at once. With an edit it asks, and discarding
    /// leaves the computer as it was; Save changes it.
    @MainActor
    func testOnlySaveChangesTheComputer() throws {
        let app = XCUIApplication.minibook()
        let saved = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'computer-'")).firstMatch.waitToExist()
        let identifier = saved.identifier
        let name = app.textFields["name"]
        func edit() {
            app.buttons[identifier].press(until: app.buttons["Edit"]).tap()
            name.waitToExist()
        }

        edit()
        app.buttons["Cancel"].tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 5), "nothing was edited, so nothing is asked")

        edit()
        name.tap()
        name.typeText(" Renamed")
        app.buttons["Cancel"].tap()
        app.buttons["Discard Changes"].waitToExist().tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons[identifier].waitForExistence(timeout: 5), "the computer keeps its name")

        edit()
        // An address that cannot be used says so, not by colour alone, until it is corrected.
        let address = app.textFields["address"].waitToExist(), problem = app.staticTexts["Enter a host name or IP address."]
        let before = try XCTUnwrap(address.value as? String)
        // At its end, as the text is trailing.
        address.coordinate(withNormalizedOffset: CGVector(dx: 0.99, dy: 0.5)).tap()
        address.typeText(" x")
        problem.waitToExist()
        XCTAssertEqual(address.value as? String, "\(before) x, Invalid")
        XCTAssertFalse(app.titleBarButton("Save").isEnabled)
        address.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 2))
        XCTAssertTrue(problem.waitForNonExistence(timeout: 5))
        XCTAssertEqual(address.value as? String, before)

        name.tap()
        name.typeText(" Renamed")
        app.titleBarButton("Save").tap()
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'computer-' AND identifier CONTAINS 'Renamed'")).firstMatch.waitToExist()
        XCTAssertFalse(app.buttons[identifier].exists)
    }

    /// What is typed on the SSH page is part of the editor's draft. A tunnel hides the away address and gives
    /// it back when it is turned off.
    @MainActor
    func testTheSSHPageKeepsTheDraft() throws {
        let app = XCUIApplication.minibook()
        edit("Studio Mac", in: app)
        app.buttons["Connection"].waitToExist().tap()
        let away = app.textFields["away-address"].waitToExist()
        away.tap()
        away.typeText("studio.example.ts.net")
        app.buttons["Connection"].tap()
        XCTAssertTrue(away.waitForExistence(timeout: 5), "it is still there with Connection closed")

        openSSH(in: app)
        flip(app.switches["use-ssh-tunnel"].waitToExist())
        app.textFields["ssh-server"].tap()
        app.textFields["ssh-server"].typeText("gateway.example.com")
        let port = app.textFields["ssh-port"]
        port.tap()
        port.typeText("70000")
        XCTAssertEqual(port.value as? String, "70000, Invalid")
        XCTAssertTrue(app.staticTexts["Enter a port from 1 to 65535."].exists)
        closeNumberPad(in: app)
        closeSSH(in: app)

        XCTAssertFalse(app.titleBarButton("Save").isEnabled)
        XCTAssertFalse(away.exists, "a tunnel doesn’t use it")
        openSSH(in: app)
        XCTAssertEqual(app.textFields["ssh-server"].waitToExist().value as? String, "gateway.example.com")
        // At its end: a tap in the middle puts the insertion point before the text, which is trailing.
        port.coordinate(withNormalizedOffset: CGVector(dx: 0.99, dy: 0.5)).tap()
        port.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 5) + "2222")
        XCTAssertEqual(port.value as? String, "2222")
        closeNumberPad(in: app)
        flip(app.switches["use-ssh-tunnel"])
        closeSSH(in: app)
        XCTAssertEqual(away.waitToExist().value as? String, "studio.example.ts.net")
        XCTAssertTrue(app.titleBarButton("Save").isEnabled)
        app.titleBarButton("Save").tap()
        XCTAssertTrue(away.waitForNonExistence(timeout: 5))
        edit("Studio Mac", in: app)
        XCTAssertEqual(away.waitToExist().value as? String, "studio.example.ts.net")
        openSSH(in: app)
        XCTAssertEqual(port.waitToExist().value as? String, "2222")
    }

    /// Closing Connection leaves the away address in place while someone types in it. With the animations a person sees and the
    /// keyboard up, the one field stays, with the text, and goes on being typed in.
    @MainActor
    func testClosingConnectionWhileTypingKeepsTheAwayAddress() {
        let app = XCUIApplication()
        app.launchArguments = ["-MiniBookScenario", "hp"]
        app.launch()
        edit("Studio Mac", in: app)
        let connection = app.buttons["Connection"]
        for _ in 0..<3 where !connection.exists || !connection.isHittable { app.swipeUp() }
        connection.waitToExist().tap()
        let fields = app.textFields.matching(identifier: "away-address")
        let away = fields.firstMatch.waitToExist()
        away.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        away.typeText("studio.example")
        XCTAssertTrue(connection.isHittable)
        connection.tap()
        // The row says nothing of being open. What only it holds has gone.
        XCTAssertTrue(app.textFields["port"].waitForNonExistence(timeout: 5), "Connection closed")

        XCTAssertEqual(app.state, .runningForeground)
        XCTAssertEqual(fields.count, 1)
        XCTAssertEqual(away.value as? String, "studio.example")
        XCTAssertTrue(app.keyboards.firstMatch.exists, "the keyboard stays")
        away.typeText(".net")
        XCTAssertEqual(away.value as? String, "studio.example.net")
        app.titleBarButton("Save").tap()
        XCTAssertTrue(away.waitForNonExistence(timeout: 5))
        edit("Studio Mac", in: app)
        XCTAssertEqual(away.waitToExist().value as? String, "studio.example.net", "saved")
    }

    /// Closing Connection leaves the field where it is, with its caret, for as long as someone types in it.
    @MainActor
    func testTheAwayAddressMovesOnlyOnceItIsLeft() {
        let app = XCUIApplication()
        // With animations, which UI-test mode turns off.
        app.launchArguments = ["-MiniBookScenario", "hp"]
        app.launch()
        edit("Studio Mac", in: app)
        let connection = app.buttons["Connection"]
        for _ in 0..<3 where !connection.exists || !connection.isHittable { app.swipeUp() }
        connection.waitToExist().tap()
        let fields = app.textFields.matching(identifier: "away-address")
        let away = fields.firstMatch.waitToExist()
        away.tap()
        away.typeText("studio.example.net")
        // Somewhere in its text, which is trailing.
        away.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)).tap()
        app.typeText("1")
        let marked = away.value as? String ?? ""
        XCTAssertTrue(marked.contains("1") && !marked.hasSuffix("1"), marked)

        connection.tap()
        XCTAssertTrue(app.textFields["port"].waitForNonExistence(timeout: 5), "Connection closed")
        XCTAssertTrue(app.keyboards.firstMatch.exists, "the keyboard stays")
        app.typeText("2")
        XCTAssertEqual(away.value as? String, marked.replacingOccurrences(of: "1", with: "12"), "the caret stays where it was")
        XCTAssertEqual(fields.count, 1)
        app.typeText(" ")
        XCTAssertTrue(app.staticTexts["Enter a host name or IP address."].waitForExistence(timeout: 5))
        XCTAssertFalse(app.titleBarButton("Save").isEnabled)
        app.typeText(XCUIKeyboardKey.delete.rawValue)
        XCTAssertTrue(app.titleBarButton("Save").isEnabled)

        app.titleBarButton("Cancel").tap()
        let keepEditing = app.buttons["Keep Editing"].waitToExist()
        keepEditing.tap()
        XCTAssertTrue(keepEditing.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the field has the focus again")
        app.typeText("4")
        XCTAssertEqual(away.value as? String, marked.replacingOccurrences(of: "1", with: "124"), "and its caret")
        XCTAssertGreaterThan(away.frame.minY, connection.frame.minY, "it hasn’t moved")

        let username = app.textFields["username"]
        username.tap()
        app.typeText("3")
        XCTAssertTrue((username.value as? String)?.contains("3") == true, "typing goes on in the field tapped")

        // The keyboard can put the first rows above the visible part of the form on a closed Duo.
        let address = app.textFields["address"], name = app.textFields["name"]
        for _ in 0..<4 where !address.exists || !address.isHittable {
            app.slideList(from: 0.2, to: 0.5)
        }
        XCTAssertLessThan(address.waitToExist().frame.minY, away.waitToExist().frame.minY)
        XCTAssertLessThan(away.frame.minY, name.waitToExist().frame.minY, "it moves below the address")
        XCTAssertEqual(fields.count, 1)
        XCTAssertEqual(away.value as? String, marked.replacingOccurrences(of: "1", with: "124"))
        app.titleBarButton("Cancel").tap()
        app.buttons["Discard Changes"].waitToExist().tap()
        XCTAssertTrue(away.waitForNonExistence(timeout: 5))
        edit("Studio Mac", in: app)
        XCTAssertFalse(away.exists, "nothing was saved")
    }

    /// Not by colour alone, and only until it is corrected.
    @MainActor
    func testAnAddressThatCannotBeUsedSaysSo() {
        let app = XCUIApplication.minibook()
        edit("Studio Mac", in: app)
        let address = app.textFields["address"].waitToExist()
        let problem = app.staticTexts["Enter a host name or IP address."]
        // At its end, as the text is trailing.
        address.coordinate(withNormalizedOffset: CGVector(dx: 0.99, dy: 0.5)).tap()
        address.typeText(" x")
        XCTAssertTrue(problem.waitForExistence(timeout: 5))
        XCTAssertEqual(address.value as? String, "studio-mac.local x, Invalid")
        XCTAssertFalse(app.titleBarButton("Save").isEnabled)
        address.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 2))
        XCTAssertTrue(problem.waitForNonExistence(timeout: 5))
        XCTAssertEqual(address.value as? String, "studio-mac.local")
    }

    /// The question Cancel asks gives the draft back as it was, with the caret where it was in the text.
    @MainActor
    func testKeepEditingReturnsTheCaret() {
        let app = XCUIApplication.minibook()
        edit("Studio Mac", in: app)
        for (identifier, position) in [("address", 0.8), ("name", 0.88)] {
            let field = app.textFields[identifier].waitToExist()
            // Between two words of its text, which is trailing.
            field.coordinate(withNormalizedOffset: CGVector(dx: position, dy: 0.5)).tap()
            app.typeText("1")
            let marked = field.value as? String ?? ""
            XCTAssertTrue(marked.contains("1") && !marked.hasPrefix("1") && !marked.hasSuffix("1"), marked)

            app.titleBarButton("Cancel").tap()
            let keepEditing = app.buttons["Keep Editing"].waitToExist()
            keepEditing.tap()
            XCTAssertTrue(keepEditing.waitForNonExistence(timeout: 5))
            app.typeText("2")
            XCTAssertEqual(field.value as? String, marked.replacingOccurrences(of: "1", with: "12"))
        }
    }

    /// What is entered before a tunnel is turned on is saved with it, though a tunnel doesn’t use it.
    @MainActor
    func testANewComputersAwayAddressReturnsAfterATunnel() throws {
        let app = XCUIApplication.minibook()
        app.buttons["add-computer"].firstMatch.waitToExist().tap()
        let address = app.textFields["address"].waitToExist()
        address.tap()
        address.typeText("attic.local")
        app.buttons["Connection"].tap()
        let away = app.textFields["away-address"].waitToExist()
        away.tap()
        away.typeText("attic.example.ts.net")
        app.buttons["Connection"].tap()
        openSSH(in: app)
        flip(app.switches["use-ssh-tunnel"].waitToExist())
        closeSSH(in: app)
        XCTAssertTrue(away.waitForNonExistence(timeout: 5))
        app.titleBarButton("Add").tap()

        edit("attic.local", in: app)
        XCTAssertFalse(away.exists)
        openSSH(in: app)
        flip(app.switches["use-ssh-tunnel"].waitToExist())
        closeSSH(in: app)
        XCTAssertEqual(away.waitToExist().value as? String, "attic.example.ts.net")
    }

    @MainActor
    func testDeletingNamesTheComputerAndCanBeCancelled() {
        let app = XCUIApplication.minibook()
        edit("Studio Mac", in: app)
        let delete = app.buttons["Delete Computer"]
        for _ in 0..<6 where !delete.exists || !delete.isHittable { app.swipeUp() }
        delete.waitToExist().tap()
        let alert = app.alerts["Delete “Studio Mac”?"].waitToExist()
        alert.buttons["Cancel"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
        app.titleBarButton("Cancel").tap()
        app.buttons["computer-Studio Mac"].waitToExist()
    }

    @MainActor
    private func edit(_ name: String, in app: XCUIApplication) {
        app.buttons["computer-\(name)"].waitToExist().press(until: app.buttons["Edit"]).tap()
        app.textFields["address"].waitToExist()
    }

    @MainActor
    private func openSSH(in app: XCUIApplication) {
        let ssh = app.buttons["ssh-settings"]
        for _ in 0..<4 where !ssh.waitForExistence(timeout: 1) || !ssh.isHittable { app.swipeUp() }
        ssh.waitToExist().tap()
    }

    /// The closed Duo puts Back at the side, outside the navigation bar.
    @MainActor
    private func closeSSH(in app: XCUIApplication) {
        app.buttons["BackButton"].firstMatch.waitToExist().tap()
        XCTAssertTrue(app.switches["use-ssh-tunnel"].waitForNonExistence(timeout: 5))
    }

    /// An iPad's number pad floats over the page, and the first tap outside only closes it.
    @MainActor
    private func closeNumberPad(in app: XCUIApplication) {
        guard UIDevice.current.userInterfaceIdiom == .pad else { return }
        app.navigationBars["SSH"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["BackButton"].firstMatch.wait(for: \.isHittable, toEqual: true, timeout: 5))
    }

    /// Taps a switch where its control is: tapping a form row's title does not toggle it.
    @MainActor
    private func flip(_ toggle: XCUIElement) {
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
    }

    /// A user name and a password saved in one window stay when an editor that was open in another
    /// all along saves a new name.
    @MainActor
    func testAnEditorLeftOpenKeepsWhatAnotherWindowSaved() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "only an iPad has several windows")
        let app = XCUIApplication.minibook(scenario: "credentials")
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let identifier = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'computer-'")).firstMatch.waitToExist().identifier
        /// The match in the window in front, once it is there: those of the windows behind can't be tapped.
        func front(_ query: XCUIElementQuery, within timeout: TimeInterval = 15) -> XCUIElement? {
            let deadline = Date(timeIntervalSinceNow: timeout)
            repeat {
                if let match = query.allElementsBoundByIndex.first(where: { $0.isHittable }) { return match }
                Thread.sleep(forTimeInterval: 0.2)
            } while Date() < deadline
            return nil
        }
        func field(_ identifier: String) throws -> XCUIElement {
            try XCTUnwrap(front(app.descendants(matching: .any).matching(identifier: identifier)), identifier)
        }
        func edit(_ identifier: String) throws {
            try XCTUnwrap(front(app.buttons.matching(identifier: identifier)), identifier).press(until: app.buttons["Edit"]).tap()
        }
        func type(_ text: String, in identifier: String) throws {
            for _ in 0 ..< 3 {
                try field(identifier).tap()
                if app.keyboards.firstMatch.waitForExistence(timeout: 3) { break }
            }
            try field(identifier).typeText(text)
        }
        func save() throws { try XCTUnwrap(front(app.buttons.matching(identifier: "Save"))).tap() }
        func chooseInDock(_ title: String) {
            XCUIDevice.shared.press(.home)
            springboard.icons["MiniBook"].firstMatch.waitToExist().press(until: springboard.buttons[title]).tap()
        }

        try edit(identifier)
        func signIn() throws -> [String?] { [try field("username").value as? String, try field("password").value as? String] }
        let before = try signIn()
        chooseInDock("New Window")
        XCTAssertTrue(app.windows.element(boundBy: 1).waitForExistence(timeout: 10))
        try edit(identifier)
        try type("2", in: "username")
        try type("remembered", in: "password")
        let saved = try signIn()
        XCTAssertNotEqual(saved[0], before[0])
        XCTAssertNotEqual(saved[1], before[1], "the computer had none")
        try save()
        app.answerSavePasswordPrompt()
        XCTAssertNotNil(front(app.buttons.matching(identifier: identifier)), "the editor closed")

        // Windows left by earlier runs come back too: the one wanted has the editor open. The cards change
        // places as windows come to the front, so each is found by its name.
        let cards = springboard.otherElements.matching(NSPredicate(format: "identifier BEGINSWITH 'card:' AND label == 'MiniBook'"))
        chooseInDock("Show All Windows")
        cards.firstMatch.waitToExist()
        for (index, card) in cards.allElementsBoundByIndex.map(\.identifier).enumerated() {
            if index > 0 { chooseInDock("Show All Windows") }
            let wanted = springboard.otherElements[card].firstMatch.waitToExist()
            for _ in 0 ..< 3 where wanted.exists {
                wanted.tap()
                if wanted.waitForNonExistence(timeout: 5) { break }
            }
            if front(app.buttons.matching(identifier: "Save"), within: 5) != nil { break }
        }
        XCTAssertEqual(try signIn(), before, "the editor left open still shows what it opened with")
        try type(" Renamed", in: "name")
        try save()

        let renamed = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'computer-' AND identifier CONTAINS 'Renamed'")).firstMatch.waitToExist()
        try edit(renamed.identifier)
        XCTAssertEqual(try signIn(), saved)
    }
}

private extension XCUIElement {
    /// Holds this element until `item` of its menu appears: a busy simulator loses some of the holds.
    func press(until item: XCUIElement) -> XCUIElement {
        for _ in 0 ..< 2 {
            press(forDuration: 1.5)
            if item.waitForExistence(timeout: 5) { return item }
        }
        press(forDuration: 1.5)
        return item.waitToExist()
    }
}
