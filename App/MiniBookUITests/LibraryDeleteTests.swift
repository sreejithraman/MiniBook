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

    /// Backing out keeps the computer.
    @MainActor
    func testCancelingKeepsTheComputer() {
        let app = XCUIApplication.minibook()
        let card = app.buttons["computer-Mac mini"].waitToExist()
        card.press(forDuration: 1.0)
        app.buttons["Delete"].waitToExist().tap()
        app.buttons["Delete Computer"].waitToExist()
        if app.buttons["Cancel"].exists {
            app.buttons["Cancel"].tap()
        } else {
            // A popover has no Cancel: a tap beside it closes it.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)).tap()
        }
        XCTAssertTrue(app.buttons["Delete Computer"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(card.exists)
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

    @MainActor
    func testDeletingTheLastComputerLeavesTheWaysToStart() {
        let app = XCUIApplication.minibook(scenario: "local-network-denied")
        deleteAllComputers(in: app)
        app.staticTexts["Local Network Access Is Off"].waitToExist()
        assertWaysToStart(in: app)
        openDemoFromMore(in: app)
    }

    /// The demo stays in More beside the button an empty library shows.
    @MainActor
    func testTheDemoIsInMoreWithAndWithoutComputers() {
        for scenario in ["hp", "empty"] {
            let app = XCUIApplication.minibook(scenario: scenario)
            app.buttons["add-computer"].waitToExist()
            XCTAssertEqual(app.buttons["try-demo"].waitForExistence(timeout: 3), scenario == "empty")
            openDemoFromMore(in: app)
            app.terminate()
        }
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

    @MainActor
    private func openDemoFromMore(in app: XCUIApplication) {
        app.buttons["More"].firstMatch.waitToExist().tap()
        // The toolbar drops its items' identifiers in More, which tells this one from the button in the page.
        app.buttons.matching(NSPredicate(format: "label == 'Try Demo' AND identifier != 'try-demo'")).firstMatch.waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "On this device"))
    }
}
