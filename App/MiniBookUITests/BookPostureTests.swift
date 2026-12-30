// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// Held like a book, with a simulated fold.
final class BookPostureTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    override func tearDown() async throws { await MainActor.run { XCUIDevice.shared.orientation = .portrait } }

    /// The trackpad is there from the start. Once hidden it stays so in the next session, with a mouse too, and the
    /// toolbar has its grip again.
    @MainActor
    private func checkBook(_ extra: [String] = []) throws {
        let app = XCUIApplication.minibook(scenario: "controls", autoConnect: true, extra: ["-MiniBookFoldOverride", "book"] + extra)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        try XCTSkipUnless(app.turnToLandscape(), "The simulator must support rotation")
        let hinge = app.element("simulated-fold-label").waitToExist().frame.midX
        XCTAssertGreaterThan(app.element("deck-trackpad").waitToExist().frame.minX, hinge)
        XCTAssertLessThan(app.element("remote-picture").waitToExist().frame.maxX, hinge)
        let strip = app.element("control-strip").waitToExist().frame
        XCTAssertFalse(strip.minX < hinge && strip.maxX > hinge, "\(strip) lies across the hinge")
        app.showInputPanel("Hidden")
        XCTAssertTrue(app.element("deck-trackpad").waitForNonExistence(timeout: 5))
        app.buttons["collapse-controls"].waitToExist()

        app.disconnectSession()
        app.buttons["computer-Studio Mac"].waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.buttons["more-menu"].waitToExist()
        XCTAssertFalse(app.element("deck-trackpad").waitForExistence(timeout: 2), "it was hidden")
        app.showInputPanel("Trackpad")
        XCTAssertGreaterThan(app.element("deck-trackpad").waitToExist().frame.minX, hinge)
    }

    /// Upright, where the toolbar fits on one side of the fold.
    @MainActor
    func testTheGripTakesTheToolbarToTheOutsideEdge() {
        let app = XCUIApplication.minibook(scenario: "controls", autoConnect: true, extra: ["-MiniBookFoldOverride", "book"])
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.element("deck-trackpad").waitToExist()
        app.showInputPanel("Hidden")
        XCTAssertTrue(app.element("deck-trackpad").waitForNonExistence(timeout: 5))
        app.moveToolbar(to: .left)
        let middle = app.remoteDisplay.frame.midX
        app.element("control-strip").waitForFrame("on the left half") { $0.maxX < middle }
        XCTAssertFalse(app.element("deck-trackpad").waitForExistence(timeout: 2), "moving the toolbar opened the trackpad")
    }

    @MainActor func testTheTrackpadIsThereUntilItIsHidden() throws { try checkBook() }

    @MainActor func testTheSameWithAMouse() throws { try checkBook(["-MiniBookAccessories", "pointer"]) }
}
