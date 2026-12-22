// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit
import XCTest

/// The menu the control strip's paste glyph opens when held, and what its password items do.
///
/// The system's password picker is another process's and cannot be driven from here: the field is
/// typed into instead.
final class PasteMenuTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    private func connect() -> XCUIApplication {
        let app = XCUIApplication.minibook(autoConnect: true)
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        return app
    }

    @MainActor
    func testTheLoginPasswordIsTypedAndNotSentAsAClipboard() {
        let app = connect()
        app.openPasteMenu()
        XCTAssertTrue(app.pasteMenuItem("Password…").waitToExist().isEnabled)
        app.pasteMenuItem("Login Password").tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 passwords"), "\(app.remoteDisplay.value ?? "")")
        // The session's own tally does not spell a password out.
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “”"))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "0 clipboard sends"))
    }

    @MainActor
    func testAPasswordEnteredInTheFieldIsSentWithReturnAndTheKeyboardGoesBack() {
        let app = connect()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "has keyboard focus"))
        app.openPasteMenu()
        app.pasteMenuItem("Password…").waitToExist().tap()
        let field = app.secureTextFields["password-entry-field"].waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "no keyboard focus"))
        XCTAssertFalse(app.buttons["more-menu"].exists, "the field stands in the strip's place")
        field.typeText("hunter2\n")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 passwords"), "\(app.remoteDisplay.value ?? "")")
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "has keyboard focus"))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “”"), "none of it went to the remote display as keys: \(app.remoteDisplay.value ?? "")")

        app.openPasteMenu()
        app.pasteMenuItem("Password…").waitToExist().tap()
        app.buttons["password-entry-cancel"].waitToExist().tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["more-menu"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "has keyboard focus"))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 passwords"))
    }

    /// Paste reads the clipboard in the press. On iOS 26.1 such a read, triggered by XCUITest, can
    /// block the app's main thread until the test times out.
    @MainActor
    func testPasteInMoreSendsTheClipboard() throws {
        guard #available(iOS 27, *) else { throw XCTSkip("Paste cannot be pressed by XCUITest before iOS 27") }
        UIPasteboard.general.items = []
        let app = connect()
        app.waitForTheMacsCopy()
        app.tapSessionControl("paste-clipboard")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 clipboard sends"))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "has keyboard focus"))
    }
}
