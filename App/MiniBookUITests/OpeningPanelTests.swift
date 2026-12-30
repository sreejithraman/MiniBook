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
        app.buttons["more-menu"].waitToExist()
        XCTAssertTrue(app.element("deck-trackpad").waitForNonExistence(timeout: 10))
        app.press(.trackpad)
        app.element("deck-trackpad").waitToExist()
    }

    /// One that is attached during the session moves nothing.
    @MainActor
    func testAMouseThatComesLaterLeavesTheTrackpad() {
        let app = launch("trackpad", ["-MiniBookAccessories", "keyboard,pointer", "-MiniBookAccessoryDelay", "15000"])
        let pad = app.element("deck-trackpad").waitToExist(), screen = app.windowFrame
        // On its way it can look the same twice. It is there once it has not moved for a second.
        var last = CGRect.null, since = Date()
        pad.waitForFrame("at rest", timeout: 20) { frame in
            if frame != last { (last, since) = (frame, Date()) }
            return screen.contains(frame) && Date().timeIntervalSince(since) >= 1
        }
        let frame = pad.frame, end = Date().addingTimeInterval(18)
        repeat {
            XCTAssertTrue(pad.exists)
            XCTAssertEqual(pad.frame, frame)
            RunLoop.current.run(until: Date().addingTimeInterval(1))
        } while Date() < end
        XCTAssertTrue(app.isOpen(.trackpad))
    }

    /// The keyboard that iOS takes away is still what the next session opens with. One that the person hides with the
    /// app's own button is not.
    @MainActor
    func testAKeyboardThatIsTakenComesBackInTheNextSession() {
        // Chosen here: a panel named at launch would hide what is remembered.
        let app = XCUIApplication.minibook(autoConnect: true, extra: ["-MiniBookKeyboardIsTaken"])
        app.remoteDisplay.waitToExist(30)
        let studio = app.buttons["computer-Studio Mac"]
        app.press(.keyboard)
        // It can be gone again before the first look.
        _ = app.wait(5) { app.isOpen(.keyboard) }
        XCTAssertTrue(app.wait(15) { !app.isOpen(.keyboard) }, "it was not taken")
        app.disconnectSession()
        studio.waitToExist().tap()
        app.remoteDisplay.waitToExist(30)
        XCTAssertTrue(app.wait(20) { app.isOpen(.keyboard) })
        app.showInputPanel("Hidden")
        app.disconnectSession()
        studio.waitToExist().tap()
        app.remoteDisplay.waitToExist(30)
        app.buttons["more-menu"].waitToExist(20)
        XCTAssertFalse(app.wait(4) { app.isOpen(.keyboard) })
    }
}
