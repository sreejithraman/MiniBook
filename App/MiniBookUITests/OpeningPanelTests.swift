// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// Which panel a session opens with, with simulated accessories.
final class OpeningPanelTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    private func launch(_ panel: String, _ extra: [String]) -> XCUIApplication {
        let app = XCUIApplication.minibook(autoConnect: true, extra: ["-session.inputPanel", panel] + extra)
        app.remoteDisplay.waitToExist(30)
        return app
    }

    /// iOS reports a mouse that was there all along only a moment after an app first asks.
    @MainActor
    func testAMouseThatWasThereHidesTheTrackpadThoughReportedLate() {
        let app = launch("trackpad", ["-MiniBookAccessories", "pointer", "-MiniBookAccessoryDelay", "500"])
        app.buttons["show-trackpad"].waitToExist()
        XCTAssertTrue(app.element("deck-trackpad").waitForNonExistence(timeout: 10))
        app.buttons["show-trackpad"].tap()
        app.element("deck-trackpad").waitToExist()
    }

    /// One that is attached during the session moves nothing.
    @MainActor
    func testAMouseThatComesLaterLeavesTheTrackpad() {
        let app = launch("trackpad", ["-MiniBookAccessories", "keyboard,pointer", "-MiniBookAccessoryDelay", "15000"])
        let pad = app.element("deck-trackpad").waitToExist(), frame = pad.frame, end = Date().addingTimeInterval(18)
        repeat {
            XCTAssertTrue(pad.exists)
            XCTAssertEqual(pad.frame, frame)
            RunLoop.current.run(until: Date().addingTimeInterval(1))
        } while Date() < end
        XCTAssertTrue(app.buttons["show-trackpad"].isSelected)
    }

    /// The keyboard that iOS takes away by itself is still what the next session opens with. One that the person
    /// hides is not.
    @MainActor
    func testAKeyboardThatIsTakenComesBackInTheNextSession() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "an iPad's keyboard has a key to hide it")
        // Chosen here: a panel named at launch would hide what is remembered.
        let app = XCUIApplication.minibook(autoConnect: true, extra: ["-MiniBookKeyboardIsTaken"])
        app.remoteDisplay.waitToExist(30)
        let dismiss = app.buttons["accessory-dismiss"], studio = app.buttons["computer-Studio Mac"], show = app.buttons["show-system-keyboard"]
        show.waitToExist().tap()
        XCTAssertTrue(show.wait(for: \.isSelected, toEqual: false, timeout: 15))
        show.waitToExist(15)
        XCTAssertFalse(dismiss.exists, "it was not taken")
        app.disconnectSession()
        studio.waitToExist().tap()
        app.remoteDisplay.waitToExist(30)
        dismiss.waitToExist(20).tap()
        XCTAssertTrue(dismiss.waitForNonExistence(timeout: 5))
        app.disconnectSession()
        studio.waitToExist().tap()
        app.remoteDisplay.waitToExist(30)
        app.buttons["show-system-keyboard"].waitToExist(20)
        XCTAssertFalse(dismiss.waitForExistence(timeout: 4))
    }
}
