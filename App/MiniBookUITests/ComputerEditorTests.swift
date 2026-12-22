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
            app.buttons[identifier].press(forDuration: 1.0)
            app.buttons["Edit"].waitToExist().tap()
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
        name.tap()
        name.typeText(" Renamed")
        app.buttons["Save"].tap()
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'computer-' AND identifier CONTAINS 'Renamed'")).firstMatch.waitToExist()
        XCTAssertFalse(app.buttons[identifier].exists)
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
            try XCTUnwrap(front(app.buttons.matching(identifier: identifier)), identifier).press(forDuration: 1.0)
            app.buttons["Edit"].waitToExist().tap()
        }
        func type(_ text: String, in identifier: String) throws {
            try field(identifier).tap()
            try field(identifier).typeText(text)
        }
        func save() throws { try XCTUnwrap(front(app.buttons.matching(identifier: "Save"))).tap() }
        func chooseInDock(_ title: String) {
            XCUIDevice.shared.press(.home)
            springboard.icons["MiniBook"].firstMatch.waitToExist().press(forDuration: 1.5)
            springboard.buttons[title].waitToExist().tap()
        }

        try edit(identifier)
        let noPassword = try field("password").value as? String
        chooseInDock("New Window")
        XCTAssertTrue(app.windows.element(boundBy: 1).waitForExistence(timeout: 10))
        try edit(identifier)
        try type("2", in: "username")
        let username = try field("username").value as? String
        try type("remembered", in: "password")
        let password = try field("password").value as? String
        XCTAssertNotEqual(password, noPassword, "the computer had none")
        try save()

        // Windows left by earlier runs come back too: the one wanted has the editor open. The cards change
        // places as windows come to the front, so each is found by its name.
        let cards = springboard.otherElements.matching(NSPredicate(format: "identifier BEGINSWITH 'card:' AND label == 'MiniBook'"))
        chooseInDock("Show All Windows")
        cards.firstMatch.waitToExist()
        for (index, card) in cards.allElementsBoundByIndex.map(\.identifier).enumerated() {
            if index > 0 { chooseInDock("Show All Windows") }
            springboard.otherElements[card].firstMatch.waitToExist().tap()
            _ = app.wait(for: .runningForeground, timeout: 10)
            if front(app.buttons.matching(identifier: "Save"), within: 5) != nil { break }
        }
        try type(" Renamed", in: "name")
        try save()

        let renamed = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'computer-' AND identifier CONTAINS 'Renamed'")).firstMatch.waitToExist()
        try edit(renamed.identifier)
        XCTAssertEqual([try field("username").value as? String, try field("password").value as? String], [username, password])
    }
}
