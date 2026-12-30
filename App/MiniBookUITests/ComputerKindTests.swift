// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// The icon beside each computer's name is spoken too: what kind of computer it is comes before
/// when it was last used.
final class ComputerKindTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testEachComputerSaysWhatItIs() {
        let app = XCUIApplication.minibook()
        // Each value may go on to say the computer is on this network, once it is found.
        assertValue(of: app.buttons["computer-Studio Mac"].waitToExist(), startsWith: "Mac Studio, Connected 18 minutes ago")
        assertValue(of: app.buttons["computer-Mac mini"], startsWith: "Mac mini, Connected 1 day ago")
        // A plain VNC server says nothing about the machine behind it.
        assertValue(of: app.buttons["computer-Build Server"], startsWith: "Connected 6 days ago")
        // A Mac seen nearby says which Mac it is, also for one never connected to.
        let laptop = app.buttons["computer-jamies-macbook-air.local"]
        XCTAssertTrue(laptop.waitForValue(containing: "MacBook", timeout: 10), "got “\(laptop.value as? String ?? "")”")
        XCTAssertEqual(app.buttons["discovered-Kitchen iMac"].waitToExist().value as? String, "iMac")
    }

    @MainActor
    func testAnOmarchyDesktopSaysSo() {
        let app = XCUIApplication.minibook(scenario: "omarchy")
        assertValue(of: app.buttons["computer-Studio Mac"].waitToExist(), startsWith: "Omarchy, Connected 18 minutes ago")
    }

    @MainActor
    func testChoosingAnIconAndGoingBackToAutomatic() {
        let app = XCUIApplication.minibook()
        let card = app.buttons["computer-Studio Mac"].waitToExist()
        XCTAssertEqual(openIcon(of: card, in: app).value as? String, "Automatic, Mac Studio")
        // A color for the widget in the same save.
        let (automatic, yellow) = (app.buttons["computer-color-automatic"], app.buttons["computer-color-yellow"])
        XCTAssertTrue(automatic.isSelected)
        yellow.tap()
        XCTAssertTrue(yellow.isSelected && !automatic.isSelected)
        choose("Omarchy", in: app)
        XCTAssertTrue(card.waitForValue(containing: "Omarchy, Connected", timeout: 5), "got “\(card.value as? String ?? "")”")

        XCTAssertEqual(openIcon(of: card, in: app).value as? String, "Omarchy")
        XCTAssertTrue(yellow.isSelected)
        choose("Automatic", in: app)
        XCTAssertTrue(card.waitForValue(containing: "Mac Studio, Connected", timeout: 5), "got “\(card.value as? String ?? "")”")
    }

    @MainActor
    func testChoosingAWidgetColor() {
        let app = XCUIApplication.minibook()
        let card = app.buttons["computer-Studio Mac"].waitToExist()
        _ = openIcon(of: card, in: app)
        XCTAssertTrue(app.buttons["computer-color-automatic"].isSelected)
        app.buttons["computer-color-yellow"].tap()
        XCTAssertTrue(app.buttons["computer-color-yellow"].isSelected)
        XCTAssertFalse(app.buttons["computer-color-automatic"].isSelected)
        app.buttons["Save"].tap()
        XCTAssertTrue(app.buttons["Save"].waitForNonExistence(timeout: 5))

        _ = openIcon(of: card, in: app)
        XCTAssertTrue(app.buttons["computer-color-yellow"].isSelected)
    }

    @MainActor
    private func openIcon(of card: XCUIElement, in app: XCUIApplication) -> XCUIElement {
        card.press(forDuration: 1.0)
        app.buttons["Edit"].waitToExist().tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Appearance")).firstMatch.waitToExist().tap()
        return app.buttons["computer-icon"].waitToExist()
    }

    @MainActor
    private func choose(_ title: String, in app: XCUIApplication) {
        app.buttons["computer-icon"].tap()
        // The widget colors have an Automatic too.
        app.buttons.matching(NSPredicate(format: "label == %@ AND NOT identifier BEGINSWITH 'computer-color-'", title)).firstMatch.waitToExist().tap()
        app.buttons["Save"].tap()
        XCTAssertTrue(app.buttons["Save"].waitForNonExistence(timeout: 5))
    }

    private func assertValue(of element: XCUIElement, startsWith text: String, file: StaticString = #filePath, line: UInt = #line) {
        let value = element.value as? String ?? ""
        XCTAssertTrue(value.hasPrefix(text), "got “\(value)”", file: file, line: line)
    }
}
