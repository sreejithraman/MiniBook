// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

final class ComputerEditorTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testMacConnectionMethodKeepsTypingAndSettings() {
        let app = XCUIApplication.minibook(scenario: "tailremote-mac")
        app.buttons["add-computer"].waitToExist().tap()
        let address = app.textFields["address"].waitToExist()
        address.tap()
        address.typeText("studio-mac")
        let method = app.buttons["connection-method"].waitToExist()
        XCTAssertEqual(method.label, "Connection Method")
        XCTAssertEqual(method.value as? String, "Screen Sharing")
        address.typeText(".tail1234.ts.net")
        XCTAssertEqual(address.value as? String, "studio-mac.tail1234.ts.net")
        let username = app.textFields["username"].waitToExist()
        username.tap()
        username.typeText("alex")
        method.waitToExist().tap()
        app.buttons["TailRemote"].waitToExist().tap()
        XCTAssertTrue(username.waitForNonExistence(timeout: 5))
        XCTAssertEqual(method.label, "Connection Method")
        XCTAssertEqual(method.value as? String, "TailRemote")
        XCTAssertTrue(app.switches["Data Saver"].firstMatch.waitForExistence(timeout: 5))
        method.tap()
        app.buttons["Screen Sharing"].waitToExist().tap()
        XCTAssertEqual(username.waitToExist().value as? String, "alex")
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

    /// A computer saved by address goes by its own name once a session has learned it, and by a typed name
    /// for as long as there is one.
    @MainActor
    func testAComputerSavedByAddressTakesItsOwnName() {
        let app = XCUIApplication.minibook(scenario: "empty")
        app.buttons["add-by-address"].waitToExist().tap()
        let address = app.textFields["address"].waitToExist()
        address.tap()
        address.typeText("10.0.0.5")
        app.titleBarButton("Add").tap()
        app.buttons["computer-10.0.0.5"].waitToExist().tap()
        let username = app.textFields["prompt-username"].waitToExist()
        username.tap()
        username.typeText("demo")
        app.secureTextFields["prompt-password"].tap()
        app.secureTextFields["prompt-password"].typeText("demo")
        app.buttons["Connect"].tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.answerSavePasswordPrompt()
        app.disconnectSession()

        let learned = app.buttons["computer-Studio Mac"].waitToExist()
        XCTAssertEqual(learned.label, "Studio Mac")
        XCTAssertFalse(app.buttons["computer-10.0.0.5"].exists)

        edit("Studio Mac", in: app)
        let name = app.textFields["name"]
        XCTAssertEqual(name.placeholderValue, "Studio Mac")
        XCTAssertTrue(["", "Studio Mac"].contains(name.value as? String ?? ""), "an empty field may give its placeholder")
        name.tap()
        name.typeText("Desk")
        app.titleBarButton("Save").tap()
        app.buttons["computer-Desk"].waitToExist()

        edit("Desk", in: app)
        // At its end, as the text is trailing.
        name.coordinate(withNormalizedOffset: CGVector(dx: 0.99, dy: 0.5)).tap()
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 4))
        XCTAssertNotEqual(name.value as? String, "Desk")
        app.titleBarButton("Save").tap()
        learned.waitToExist()
    }

    /// What is typed on the SSH page is part of the editor's draft.
    @MainActor
    func testTheSSHPageKeepsTheDraft() {
        let app = XCUIApplication.minibook()
        edit("Studio Mac", in: app)
        XCTAssertTrue(app.titleBarButton("Save").isEnabled)
        openSSH(in: app)
        flip(app.switches["use-ssh-tunnel"].waitToExist())
        let server = app.textFields["ssh-server"].waitToExist()
        server.tap()
        server.typeText("gateway.example.com")
        let port = app.textFields["ssh-port"]
        port.tap()
        port.typeText("70000")
        XCTAssertEqual(port.value as? String, "70000, Invalid")
        XCTAssertTrue(app.staticTexts["Enter a port from 1 to 65535."].exists)
        closeNumberPad(in: app)
        closeSSH(in: app)
        XCTAssertFalse(app.titleBarButton("Save").isEnabled, "the port is no port")
        // Something was typed there, so leaving asks.
        app.titleBarButton("Cancel").tap()
        app.buttons["Discard Changes"].waitToExist().tap()
        XCTAssertTrue(app.textFields["address"].waitForNonExistence(timeout: 5))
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

        // The row after it goes. On an iPad the keyboard covers that one, and the arrow says it.
        let mode = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Mode")).firstMatch
        let isPhone = UIDevice.current.userInterfaceIdiom == .phone
        (isPhone ? mode : connection.images["expanded"]).waitToExist()
        connection.tap()
        XCTAssertTrue(isPhone ? mode.waitForNonExistence(timeout: 5) : connection.images["collapsed"].waitForExistence(timeout: 5), "Connection closed")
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
        keepEditing.waitForFrame("in place") { !$0.isEmpty }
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
        app.buttons["Discard Changes"].tapAtRest()
        XCTAssertTrue(away.waitForNonExistence(timeout: 5))
        edit("Studio Mac", in: app)
        XCTAssertFalse(away.exists, "nothing was saved")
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
