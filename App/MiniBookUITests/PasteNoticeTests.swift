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
            XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “”"), "\(app.remoteDisplay.value ?? "")")
            app.terminate()
        }
    }

    /// Paste is pressed again before the copy is there.
    @MainActor
    func testASlowCopyIsPastedOnce() {
        let app = paste(["-MiniBookClipboardRead", "slow"])
        app.buttons["paste-menu"].tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “Copied elsewhere”"), "\(app.remoteDisplay.value ?? "")")
        Thread.sleep(forTimeInterval: 2)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "typed “Copied elsewhere”"), "\(app.remoteDisplay.value ?? "")")
    }
}
