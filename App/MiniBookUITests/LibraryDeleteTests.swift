// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// Deleting a saved computer from its context menu asks first, next to that computer.
final class LibraryDeleteTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// Where the question shows as a popover (iPad, an open Duo), it points at the saved computer
    /// being deleted, not at a card under Nearby.
    @MainActor
    func testTheDeleteQuestionAppearsAtTheComputerBeingDeleted() throws {
        let app = XCUIApplication.minibook()
        let saved = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'computer-'")).firstMatch.waitToExist()
        let nearby = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'discovered-'"))
        XCTAssertTrue(nearby.firstMatch.waitForExistence(timeout: 10), "the scenario should show computers nearby")
        saved.press(forDuration: 1.0)
        app.buttons["Delete"].waitToExist().tap()
        app.buttons["Delete Computer"].waitToExist()
        // The popover is the window-sized element holding the question's title.
        let confirm = app.otherElements.containing(NSPredicate(format: "elementType == %d AND label BEGINSWITH 'Delete “'", XCUIElement.ElementType.staticText.rawValue)).allElementsBoundByIndex
            .filter { $0.frame.width < app.windows.firstMatch.frame.width / 2 }.min { $0.frame.width < $1.frame.width } ?? app.buttons["Delete Computer"]
        // The gap between two frames' edges; 0 where they touch or overlap. A popover's arrow
        // touches what it points at.
        func distance(_ a: CGRect, _ b: CGRect) -> CGFloat {
            hypot(max(0, max(a.minX, b.minX) - min(a.maxX, b.maxX)), max(0, max(a.minY, b.minY) - min(a.maxY, b.maxY)))
        }
        let toSaved = distance(confirm.frame, saved.frame)
        let toNearby = nearby.allElementsBoundByIndex.map { distance(confirm.frame, $0.frame) }.min() ?? .infinity
        print("DELETE QUESTION at \(confirm.frame); saved card \(saved.frame), \(toSaved) away; nearest card nearby \(toNearby) away")
        if UIDevice.current.userInterfaceIdiom == .pad {
            XCTAssertLessThan(toSaved, toNearby, "the question should be at the computer being deleted")
        }
        // A popover has no Cancel: a tap elsewhere closes it, and nothing is deleted.
        let identifier = saved.identifier
        if app.buttons["Cancel"].exists { app.buttons["Cancel"].tap() } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap() }
        XCTAssertTrue(app.buttons["Delete Computer"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons[identifier].exists, "closing the question deletes nothing")
    }

    @MainActor
    func testDeletingTheLastComputerDoesNotRepeatWelcome() {
        let app = XCUIApplication.minibook(scenario: "empty")
        app.staticTexts["Welcome to MiniBook"].waitToExist()
        app.buttons["add-by-address"].waitToExist().tap()
        let address = app.textFields["address"].waitToExist()
        address.tap()
        address.typeText("attic.local")
        XCTAssertTrue(address.waitForValue("attic.local"))
        app.titleBarButton("Add").tap()
        app.buttons["computer-attic.local"].waitToExist()

        deleteAllComputers(in: app)
        app.staticTexts["No Saved Computers"].waitToExist()
        assertWaysToStart(in: app)
    }

    /// An empty library has a button for it. With computers saved the demo is in More.
    @MainActor
    func testTheDemoIsInMoreBesideSavedComputers() {
        let app = XCUIApplication.minibook(scenario: "hp")
        app.buttons["computer-Studio Mac"].waitToExist()
        XCTAssertFalse(app.buttons["try-demo"].exists)
        app.buttons["More"].firstMatch.waitToExist().tap()
        app.buttons["Try Demo"].waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "On this device"))
    }

    @MainActor
    private func deleteAllComputers(in app: XCUIApplication) {
        let saved = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'computer-'"))
        saved.firstMatch.waitToExist()
        for _ in 0..<saved.count {
            saved.firstMatch.waitToExist().press(forDuration: 1.0)
            app.buttons["Delete"].waitToExist().tap()
            app.buttons["Delete Computer"].waitToExist().tap()
            XCTAssertTrue(app.buttons["Delete Computer"].waitForNonExistence(timeout: 5))
        }
        XCTAssertTrue(saved.firstMatch.waitForNonExistence(timeout: 5))
    }

    @MainActor
    private func assertWaysToStart(in app: XCUIApplication) {
        app.buttons["add-by-address"].waitToExist()
        XCTAssertTrue(app.buttons["try-demo"].exists)
        XCTAssertTrue(app.buttons["setup-guide-mac"].exists)
        XCTAssertTrue(app.buttons["setup-guide-omarchy"].exists)
        XCTAssertFalse(app.staticTexts["Welcome to MiniBook"].exists)
    }
}
