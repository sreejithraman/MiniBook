// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit
import XCTest

/// What Paste says where there is no text to paste, and a copy that takes its time.
final class PasteNoticeTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    private func paste(_ extra: [String]) -> XCUIApplication {
        let app = XCUIApplication.minibook(autoConnect: true, extra: ["-MiniBookClipboardMode", "off"] + extra)
        app.buttons["paste-menu"].waitToExist(30).tap()
        return app
    }

    @MainActor
    private func notice(_ title: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    /// Only a read that iOS refused is put down to the setting.
    @MainActor
    func testThereIsAReasonForEveryPasteWithoutText() {
        UIPasteboard.general.items = []
        for (read, title, hasSettings) in [(nil, "Nothing to Paste", false), ("refused", "Pasting Is Off", true), ("failed", "Couldn’t Paste", true)] as [(String?, String, Bool)] {
            let app = paste(read.map { ["-MiniBookClipboardRead", $0] } ?? [])
            notice(title, in: app).waitToExist()
            XCTAssertEqual(app.buttons["banner-settings"].exists, hasSettings, title)
            app.expectRemoteDisplay(staysAt: "typed “”")
            app.terminate()
        }
    }

    /// Paste is pressed again before the copy is there.
    @MainActor
    func testASlowCopyIsPastedOnce() {
        let app = paste(["-MiniBookClipboardRead", "slow"])
        app.buttons["paste-menu"].tap()
        app.expectRemoteDisplay(staysAt: "typed “Copied elsewhere”", for: 2)
    }

    /// Over TailRemote a copy that takes its time is pasted once, from the Paste button and with ⌘V.
    @MainActor
    func testATailRemoteSessionIsPastedInto() throws {
        // Omarchy gets Control in place of the ⌘ that is held.
        for (scenario, name, hardwarePresses) in [("tailremote-mac", "Studio Mac", 2), ("tailremote", "Omarchy", 3)] {
            let app = XCUIApplication.minibook(scenario: scenario, extra: ["-MiniBookClipboardMode", "explicit", "-MiniBookClipboardRead", "slow"])
            let computer = app.buttons["computer-\(name)"]
            computer.waitToExist(30).tap()
            app.remoteDisplay.waitToExist()
            app.disconnectSession()
            computer.waitToExist().tap()
            app.buttons["Use TailRemote"].waitToExist().tap()
            app.buttons["paste-menu"].waitToExist(30).tap()
            app.expectRemoteDisplay(staysAt: "2 key presses")
            XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 clipboard sends"), "\(app.remoteDisplay.value ?? "")")
            try app.requireHardwareKeys()
            app.typeFirstHardwareKey()
            XCTAssertTrue(app.waitForRemoteDisplay(containing: "3 key presses"), "\(app.remoteDisplay.value ?? "")")
            app.typeKey("v", modifierFlags: .command)
            // The simulator loses a hardware key now and then. Pressed again only if nothing at all arrived.
            if !app.waitForRemoteDisplay(containing: "2 clipboard sends", timeout: 5),
               (app.remoteDisplay.value as? String ?? "").contains("3 key presses") {
                app.typeKey("v", modifierFlags: .command)
            }
            XCTAssertTrue(app.waitForRemoteDisplay(containing: "2 clipboard sends"), "\(app.remoteDisplay.value ?? "")")
            app.expectRemoteDisplay(staysAt: "\(3 + hardwarePresses) key presses")
            app.terminate()
        }
    }
}
