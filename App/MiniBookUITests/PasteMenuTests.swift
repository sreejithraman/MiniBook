// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit
import XCTest

/// Pasting this device's clipboard, the computer's own password, or another: from the toolbar's Paste menu, or from
/// More where the toolbar has no room for one.
///
/// The system's password picker is another process's and cannot be driven from here: the field is
/// typed into instead.
final class PasteMenuTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    override func tearDown() { XCUIDevice.shared.orientation = .portrait }

    @MainActor
    private func connect(scenario: String? = nil, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication.minibook(scenario: scenario, autoConnect: true, extra: extra)
        app.buttons["more-menu"].waitToExist(30)
        return app
    }

    /// The button is over the toolbar and not in it. It has to be at its own place from right to left too, and not on a key.
    @MainActor
    func testPasteIsWhereItIsSeenFromRightToLeft() {
        let app = connect(extra: ["-AppleTextDirection", "YES", "-NSForceRightToLeftWritingDirection", "YES"])
        let shift = app.buttons["toolbar-shift"].waitToExist()
        XCTAssertTrue(shift.isHittable)
        shift.tap()
        XCTAssertTrue(shift.waitForValue(containing: "On"))
        app.buttons["paste-menu"].press(forDuration: 0.8)
        app.pasteItem(.other).waitToExist()
    }

    @MainActor
    func testTheLoginPasswordIsTypedAndNotSentAsAClipboard() {
        let app = connect()
        let login = app.openPaste(.login)
        XCTAssertTrue(app.pasteItem(.other).isEnabled)
        login.tap()
        app.typeLoginPassword()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 passwords"), "\(app.remoteDisplay.value ?? "")")
        // The session's own tally does not spell a password out.
        app.expectRemoteDisplay(staysAt: "typed “”")
        app.expectRemoteDisplay(staysAt: "0 clipboard sends")
    }

    @MainActor
    func testLoginPasswordSaysTheNameAndAddressTogether() {
        let app = connect(extra: ["-MiniBookSharedName"])
        app.openPaste(.login).tap()
        app.buttons["login-password-type"].waitToExist()
        XCTAssertTrue(app.staticTexts["Type the Password on “Studio Mac”?, studio-mac.local"].exists)
    }

    /// Of the keys only Escape answers.
    @MainActor
    func testLoginPasswordIsAskedAboutAndReturnDoesNotAnswer() throws {
        let app = connect()
        app.openPaste(.login).tap()
        let type = app.buttons["login-password-type"].waitToExist(), cancel = app.buttons["login-password-cancel"]
        XCTAssertTrue(app.staticTexts["Type the Password on “Studio Mac”?"].exists)
        for button in [type, cancel] {
            XCTAssertTrue(button.frame.height >= 44 && app.windowFrame.contains(button.frame), "\(button.frame)")
        }
        XCTAssertFalse(app.buttons["more-menu"].isHittable, "what is behind can't be reached")
        // Let it arrive.
        Thread.sleep(forTimeInterval: 1)
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = "login-password-question"
        picture.lifetime = .keepAlways
        add(picture)
        cancel.tapAtRest()
        XCTAssertTrue(type.waitForNonExistence(timeout: 5))
        app.expectRemoteDisplay(staysAt: "0 passwords")

        try app.requireHardwareKeys()
        app.openPaste(.login).tap()
        type.waitToExist()
        app.pressHardwareKey(0x28)
        app.typeKey("x", modifierFlags: [])
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(type.exists && cancel.exists)
        app.pressEscape()
        XCTAssertTrue(type.waitForNonExistence(timeout: 5))
        app.expectRemoteDisplay(staysAt: "typed “”, 0 key presses, 0 clicks")
        app.expectRemoteDisplay(staysAt: "0 passwords")
        app.typeFirstHardwareKey()
    }

    @MainActor
    func testMiniBooksKeyboardStaysAvailable() throws {
        let app = connect()
        let screen = app.windowFrame.size
        try XCTSkipUnless(min(screen.width, screen.height) >= 600, "needs an iPad or an open iPhone Duo")
        app.press(.keyboard)
        let key = app.element("mac-key-b")
        key.waitToExist()
        checkKeyStaysAvailable(key, in: app)
    }

    @MainActor
    func testTheIOSKeyboardStaysAvailable() {
        let app = connect()
        app.showInputPanel("System Keyboard")
        checkKeyStaysAvailable(app.keyboards.keys["b"].firstMatch.waitToExist(), in: app)
    }

    @MainActor
    private func checkKeyStaysAvailable(_ key: XCUIElement, in app: XCUIApplication) {
        let place = key.frame
        app.openPaste(.login).tap()
        let cancel = app.buttons["login-password-cancel"].waitToExist()
        // Let it arrive.
        Thread.sleep(forTimeInterval: 1)
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = "login-password-question-keyboard"
        picture.lifetime = .keepAlways
        add(picture)
        // Measured from Cancel: XCTest answers an alert by itself before a tap on anything else.
        cancel.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: place.midX - cancel.frame.minX, dy: place.midY - cancel.frame.minY)).tap()
        app.expectRemoteDisplay(staysAt: "typed “”, 0 key presses")
        XCTAssertTrue(cancel.exists)
        cancel.tapAtRest()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 0.6)
        key.waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “b”"), "\(app.remoteDisplay.value ?? "")")
    }

    @MainActor
    func testLoginPasswordIsAskedAboutOnAPlainVNCComputerToo() {
        let app = connect(scenario: "vnc")
        app.openPaste(.login).tap()
        let type = app.buttons["login-password-type"].waitToExist()
        app.buttons["login-password-cancel"].tapAtRest()
        XCTAssertTrue(type.waitForNonExistence(timeout: 5))
        app.expectRemoteDisplay(staysAt: "0 passwords")
        app.openPaste(.login).tap()
        app.typeLoginPassword()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 passwords"), "\(app.remoteDisplay.value ?? "")")
    }

    @MainActor
    func testAPasswordEnteredInTheFieldIsSentWithReturnAndTheKeyboardGoesBack() {
        let app = connect()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "has keyboard focus"))
        app.openPaste(.other).tap()
        let field = app.secureTextFields["password-entry-field"].waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "no keyboard focus"))
        XCTAssertFalse(app.buttons["more-menu"].exists, "the field stands in the strip's place")
        field.typeText("hunter2\n")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 passwords"), "\(app.remoteDisplay.value ?? "")")
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "has keyboard focus"))
        app.expectRemoteDisplay(staysAt: "typed “”", "none of it went to the remote display as keys")

        app.openPaste(.other).tap()
        app.buttons["password-entry-cancel"].tapAtRest()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["more-menu"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "has keyboard focus"))
        app.expectRemoteDisplay(staysAt: "1 passwords")
    }

    /// The bar above the keyboard has the system's Paste for the clipboard, and More beside it.
    @MainActor
    func testPasswordsAreInMoreAboveTheKeyboard() {
        let app = connect()
        app.showInputPanel("System Keyboard")
        app.openPasswordsInMore()
        app.pasteItem(.login).tap()
        app.typeLoginPassword()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 passwords"), "\(app.remoteDisplay.value ?? "")")

        // The password field borrows the keyboard, and System Keyboard is still on after it.
        app.openPasswordsInMore()
        app.pasteItem(.other).tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "no keyboard focus"))
        app.buttons["password-entry-cancel"].tapAtRest()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "has keyboard focus"))
        XCTAssertTrue(app.wait(5) { app.isOpen(.keyboard) })
    }

    /// With sharing off MiniBook watches no clipboard, so the menu has to look as it opens. More's Paste looks
    /// when it is chosen, and sends nothing if there is nothing.
    @MainActor
    func testPasteFollowsTheClipboardWithSharingOff() {
        UIPasteboard.general.items = []
        let app = connect(extra: ["-MiniBookClipboardMode", "off"])
        let isOnToolbar = app.buttons["paste-menu"].exists
        let paste = app.openPaste(.clipboard)
        guard isOnToolbar else {
            paste.tap()
            XCTAssertTrue(paste.waitForNonExistence(timeout: 5))
            app.expectRemoteDisplay(staysAt: "0 clipboard sends")
            XCTAssertTrue(app.openPaste(.login).isEnabled)
            return
        }
        XCTAssertFalse(app.pasteItem(.clipboard).isEnabled)
        XCTAssertTrue(app.pasteItem(.clipboard).label.contains("No text on the clipboard"), app.pasteItem(.clipboard).label)
        XCTAssertTrue(app.pasteItem(.login).isEnabled)
        app.closeMore()
        UIPasteboard.general.string = "typed"
        app.openPaste(.clipboard)
        XCTAssertTrue(app.pasteItem(.clipboard).isEnabled)
        XCTAssertFalse(app.pasteItem(.clipboard).label.contains("No text"))
    }
}
