// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit
import XCTest

/// On an iPhone held sideways a list shows a few rows at a time. Every control still scrolls wholly into view, and
/// takes a tap there.
final class LandscapeReachTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    override func tearDown() { XCUIDevice.shared.orientation = .portrait }

    @MainActor
    func testKeyClicksAndResetInSettings() throws {
        // Reset is dimmed while everything is at its default.
        let app = try launchOnItsSide(extra: ["-MiniBookClipboardMode", "off"])
        app.buttons["computer-Studio Mac"].waitToExist()
        if !app.buttons["Settings"].exists { app.buttons["More"].firstMatch.tap() }
        app.buttons["Settings"].waitToExist().tap()
        let done = app.buttons["Done"].waitToExist(), list = app.collectionViews.firstMatch

        let clicks = reveal(app.switches["keyboard-clicks"], in: list, under: done, of: app)
        let before = try XCTUnwrap(clicks.value as? String)
        clicks.switches.firstMatch.tap()
        XCTAssertTrue(clicks.waitForValue(before == "1" ? "0" : "1"))
        // It stays for the next launch.
        clicks.switches.firstMatch.tap()
        XCTAssertTrue(clicks.waitForValue(before))

        reveal(app.buttons["reset-settings"], in: list, under: done, of: app).tap()
        let alert = app.alerts["Reset MiniBook’s Settings?"].waitToExist()
        alert.buttons["Cancel"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
    }

    @MainActor
    func testShareClipboardInTheComputerEditor() throws {
        let app = try launchOnItsSide()
        app.buttons["computer-Studio Mac"].waitToExist().press(forDuration: 1.5)
        app.buttons["Edit"].waitToExist().tap()
        app.textFields["address"].waitToExist()
        let cancel = app.buttons["Cancel"].waitToExist(), form = app.collectionViews.firstMatch

        reveal(app.buttons["Audio and Clipboard"], in: form, under: cancel, of: app).tap()
        let share = reveal(app.switches["share-clipboard"], in: form, under: cancel, of: app)
        XCTAssertEqual(share.value as? String, "1")
        share.switches.firstMatch.tap()
        XCTAssertTrue(share.waitForValue("0"))
    }

    @MainActor
    func testBothPasswordsInMoreAboveTheKeyboard() throws {
        let app = try launchOnItsSide(autoConnect: true)
        app.showInputPanel("System Keyboard")
        func choose(_ item: XCUIApplication.PasteItem) {
            app.openMoreRows()
            reveal(app.buttons["paste-password-menu"], in: app.scrollViews["more-commands"], under: app.buttons["close-more"],
                   above: app.buttons["disconnect"], of: app).tap()
            let back = app.buttons["BackButton"].firstMatch.waitToExist()
            let page = app.element("more-sheet").collectionViews.firstMatch.waitToExist()
            for each in [XCUIApplication.PasteItem.login, .other] { reveal(app.pasteItem(each), in: page, under: back, of: app) }
            reveal(app.pasteItem(item), in: page, under: back, of: app).tap()
        }
        choose(.login)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 passwords"), "\(app.remoteDisplay.value ?? "")")
        choose(.other)
        app.secureTextFields["password-entry-field"].waitToExist()
    }

    @MainActor
    private func launchOnItsSide(autoConnect: Bool = false, extra: [String] = []) throws -> XCUIApplication {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad, "an iPad has room for more rows")
        let app = XCUIApplication.minibook(autoConnect: autoConnect, extra: extra)
        if autoConnect { app.remoteDisplay.waitToExist(30) }
        XCTAssertTrue(app.turnToLandscape())
        return app
    }

    /// Drags slowly, by less than what is in view, until all of the control is between the title bar and the footer or
    /// the home indicator. A row out of sight may not exist: it is looked for further down.
    @MainActor @discardableResult
    private func reveal(_ control: XCUIElement, in list: XCUIElement, under title: XCUIElement, above footer: XCUIElement? = nil,
                        of app: XCUIApplication, line: UInt = #line) -> XCUIElement {
        var places: [Int] = []
        for _ in 0..<40 {
            let window = app.windowFrame, frame = list.waitToExist(line: line).frame.intersection(window)
            // The title bar can go while a list scrolls down.
            let top = title.exists ? max(frame.minY, title.frame.maxY) : frame.minY
            let bottom = min(frame.maxY, footer?.frame.minY ?? window.maxY - 21)
            let place = control.exists ? control.frame : .zero
            if !place.isEmpty, place.minY >= top - 1, place.maxY <= bottom + 1, place.minX >= frame.minX - 1, place.maxX <= frame.maxX + 1 {
                XCTAssertTrue(control.isEnabled && control.isHittable, "\(control) is in view at \(place) but takes no tap", line: line)
                return control
            }
            places.append(place.isEmpty ? -1 : Int(place.minY))
            let most = (bottom - top) / 2
            let travel = place.isEmpty ? -most : place.minY < top ? top - place.minY + 16 : bottom - place.maxY - 16
            let length = min(max(travel, -most), most)
            // Beside the rows, where a drag presses nothing.
            let x = frame.width > 600 ? 80.0 : 8
            let start = list.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: x, dy: (top + bottom - length) / 2 - list.frame.minY))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: length)), withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        XCTFail("\(control) does not come wholly into view, after drags at \(places)", line: line)
        return control
    }
}
