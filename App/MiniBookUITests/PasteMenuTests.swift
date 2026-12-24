// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit
import XCTest

/// The toolbar's Paste menu: this device's clipboard, the computer's own password, or another.
///
/// The system's password picker is another process's and cannot be driven from here: the field is
/// typed into instead.
final class PasteMenuTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    private func connect(scenario: String? = nil, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication.minibook(scenario: scenario, autoConnect: true, extra: extra)
        app.buttons["paste-menu"].waitToExist(30)
        return app
    }

    @MainActor
    func testTheMenuHasThreeChoicesAndMoreHasNone() {
        for scenario in [nil, "omarchy", "vnc"] {
            let app = connect(scenario: scenario)
            app.openPasteMenu()
            for (item, title) in [(.clipboard, "Paste"), (.login, "Login Password"), (.other, "Password…")] as [(XCUIApplication.PasteItem, String)] {
                XCTAssertTrue(app.pasteItem(item).label.hasPrefix(title), "\(app.pasteItem(item).label) on \(scenario ?? "a Mac")")
            }
            app.closeMore()
            app.buttons["more-menu"].tap()
            app.buttons["Compose Text…"].firstMatch.waitToExist()
            XCTAssertFalse(app.buttons["paste-clipboard"].exists || app.buttons["paste-password-menu"].exists)
            app.terminate()
        }
    }

    @MainActor
    func testTheLoginPasswordIsTypedAndNotSentAsAClipboard() {
        let app = connect()
        app.openPasteMenu()
        XCTAssertTrue(app.pasteItem(.other).isEnabled)
        app.pasteItem(.login).tap()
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
        app.pasteItem(.other).tap()
        let field = app.secureTextFields["password-entry-field"].waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "no keyboard focus"))
        XCTAssertFalse(app.buttons["more-menu"].exists, "the field stands in the strip's place")
        field.typeText("hunter2\n")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 passwords"), "\(app.remoteDisplay.value ?? "")")
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "has keyboard focus"))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “”"), "none of it went to the remote display as keys: \(app.remoteDisplay.value ?? "")")

        app.openPasteMenu()
        app.pasteItem(.other).tap()
        app.buttons["password-entry-cancel"].waitToExist().tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["more-menu"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "has keyboard focus"))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 passwords"))
    }

    /// The bar above the keyboard has the system's Paste for the clipboard, and More beside it.
    @MainActor
    func testPasswordsAreInMoreAboveTheKeyboard() {
        let app = connect()
        app.showInputPanel("System Keyboard")
        app.buttons["more-menu"].waitToExist().tap()
        app.buttons["Paste Password"].waitToExist().tap()
        // The items of a submenu lose their identifiers (iOS 27.0 iPad simulator).
        app.buttons["Login Password"].firstMatch.waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 passwords"), "\(app.remoteDisplay.value ?? "")")

        // The password field borrows the keyboard, and System Keyboard is still on after it.
        app.buttons["more-menu"].waitToExist().tap()
        app.buttons["Paste Password"].waitToExist().tap()
        app.buttons["Password…"].firstMatch.waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "no keyboard focus"))
        app.buttons["password-entry-cancel"].waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "has keyboard focus"))
        app.element("keyboard-accessory").waitToExist()
    }

    /// Paste reads the clipboard in the press. On iOS 26.1 such a read, triggered by XCUITest, can
    /// block the app's main thread until the test times out.
    @MainActor
    func testPasteSendsTheClipboard() throws {
        guard #available(iOS 27, *) else { throw XCTSkip("Paste cannot be pressed by XCUITest before iOS 27") }
        UIPasteboard.general.items = []
        let app = connect()
        app.waitForTheMacsCopy()
        app.openPasteMenu()
        app.pasteItem(.clipboard).tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 clipboard sends"))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "has keyboard focus"))
    }

    /// With sharing off MiniBook watches no clipboard, so the menu has to look as it opens.
    @MainActor
    func testPasteFollowsTheClipboardWithSharingOff() {
        UIPasteboard.general.items = []
        let app = connect(extra: ["-MiniBookClipboardMode", "off"])
        app.openPasteMenu()
        XCTAssertFalse(app.pasteItem(.clipboard).isEnabled)
        XCTAssertTrue(app.pasteItem(.clipboard).label.contains("No text on the clipboard"), app.pasteItem(.clipboard).label)
        XCTAssertTrue(app.pasteItem(.login).isEnabled)
        app.closeMore()
        UIPasteboard.general.string = "typed"
        app.openPasteMenu()
        XCTAssertTrue(app.pasteItem(.clipboard).isEnabled)
        XCTAssertFalse(app.pasteItem(.clipboard).label.contains("No text"))
    }
}
