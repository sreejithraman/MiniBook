// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit
import XCTest

/// On an iPhone held sideways with the keyboard up a list shows a row or two at a time. Every control still scrolls
/// wholly into view, and takes a tap there.
final class LandscapeReachTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    override func tearDown() { XCUIDevice.shared.orientation = .portrait }

    @MainActor
    func testBothPasswordsInMoreAboveTheKeyboard() throws {
        let app = try launchOnItsSide()
        app.showInputPanel("System Keyboard")
        app.openMoreRows()
        app.tapMoreRow(app.buttons["paste-password-menu"])
        let back = app.buttons["more-back"].waitToExist()
        let page = app.element("more-panel").collectionViews.firstMatch.waitToExist()
        for item in [XCUIApplication.PasteItem.other, .login] { reveal(app.pasteItem(item), in: page, under: back, of: app) }
        app.pasteItem(.login).tap()
        app.buttons["login-password-type"].tapAtRest()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "1 passwords"), "\(app.remoteDisplay.value ?? "")")
    }

    @MainActor
    private func launchOnItsSide() throws -> XCUIApplication {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad, "an iPad has room for more rows")
        let app = XCUIApplication.minibook(autoConnect: true)
        app.remoteDisplay.waitToExist(30)
        XCTAssertTrue(app.turnToLandscape())
        return app
    }

    /// Drags slowly, by less than what is in view, until all of the control is between the title bar and
    /// the home indicator. A row out of sight may not exist: it is looked for further down.
    @MainActor @discardableResult
    private func reveal(_ control: XCUIElement, in list: XCUIElement, under title: XCUIElement,
                        of app: XCUIApplication, line: UInt = #line) -> XCUIElement {
        var places: [Int] = []
        for _ in 0..<40 {
            let window = app.windowFrame, frame = list.waitToExist(line: line).frame.intersection(window)
            // The title bar can go while a list scrolls down.
            let top = title.exists ? max(frame.minY, title.frame.maxY) : frame.minY
            let bottom = min(frame.maxY, window.maxY - 21)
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
