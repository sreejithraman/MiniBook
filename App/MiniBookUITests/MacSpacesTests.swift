// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// The map of a Mac's Spaces on the Apps page, and what stands in for it.
final class MacSpacesTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// The simulated Mac follows Control-Left and Control-Right, so a card is marked only once it did.
    @MainActor
    func testASpaceIsGoneToAndAWindowIsPicked() {
        let app = openSpaces("mac-apps")
        let first = app.buttons["space-1"], third = app.buttons["space-3"]
        XCTAssertTrue(first.isSelected)
        XCTAssertEqual(app.buttons["space-2"].label, "Music")
        tapFoot(of: third)
        // Control and an arrow, for each of two Spaces.
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 4 key presses"), "\(app.remoteDisplay.value ?? "")")
        let zone = app.element("desktop-zone")
        XCTAssertTrue(zone.waitForValue(containing: "Xcode", timeout: 10), "got “\(zone.value as? String ?? "")”")
        XCTAssertTrue(third.isSelected && !first.isSelected)

        // Mail is only there, so the Mac goes to it by itself.
        pick("com.apple.mail", window: "window-12", on: first, in: app)
        XCTAssertTrue(zone.waitForValue(containing: "Mail", timeout: 10), "got “\(zone.value as? String ?? "")”")
        XCTAssertTrue(first.wait(for: \.isSelected, toEqual: true, timeout: 5))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 4 key presses"), "\(app.remoteDisplay.value ?? "")")
    }

    @MainActor
    func testManySpacesScrollAboveTheApps() {
        let app = openSpaces("mac-spaces-eight")
        let last = app.buttons["space-8"].waitToExist(), map = app.scrollViews.containing(.button, identifier: "space-1").firstMatch
        let mail = app.buttons["app-com.apple.mail"].waitToExist()
        for _ in 0..<4 where !map.frame.contains(last.frame) { map.swipeUp(velocity: .slow) }
        XCTAssertTrue(last.isHittable && mail.isHittable)
        tapFoot(of: last)
        XCTAssertTrue(last.wait(for: \.isSelected, toEqual: true, timeout: 5))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 14 key presses"), "\(app.remoteDisplay.value ?? "")")
    }

    /// Where the Mac's undocumented calls fail: what is on screen, and steps to the rest.
    @MainActor
    func testWithoutEverySpaceThePageStepsBetweenThem() {
        let app = openSpaces("mac-spaces-backup", waitingFor: "space-next")
        XCTAssertTrue(app.buttons["space--1"].isSelected)
        app.buttons["space-next"].tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 2 key presses"), "\(app.remoteDisplay.value ?? "")")
        XCTAssertTrue(app.buttons["space--1"].waitForValue(containing: "Music", timeout: 10))
        // On another Space now.
        app.buttons["app-com.apple.Safari"].firstMatch.tap()
        XCTAssertTrue(app.buttons["space--1"].waitForValue(containing: "Safari", timeout: 10))
    }

    @MainActor
    func testEverythingOnThePageIsBigEnoughToTap() {
        for scenario in ["mac-apps", "mac-spaces-one", "mac-spaces-eight", "mac-spaces-displays", "mac-spaces-backup"] {
            let app = openSpaces(scenario, waitingFor: scenario == "mac-spaces-backup" ? "space-next" : "space-1")
            let window = app.windows.firstMatch.frame
            for button in app.element("mac-apps").buttons.allElementsBoundByIndex where button.isHittable {
                let frame = button.frame
                XCTAssertTrue(frame.width >= 43.5 && frame.height >= 43.5, "\(scenario): \(button.identifier) is \(frame.size)")
                XCTAssertTrue(window.contains(frame) || app.scrollViews.containing(.button, identifier: button.identifier).firstMatch.exists, "\(scenario): \(button.identifier) at \(frame)")
            }
            app.terminate()
        }
    }

    @MainActor
    func testThePageIsAccessible() throws {
        let app = openSpaces("mac-apps")
        // The remote picture's own colours, and text on it, are the Mac's.
        try app.performAccessibilityAudit(for: [.hitRegion, .sufficientElementDescription, .trait]) { issue in
            guard let element = issue.element, element.exists else { return true }
            return !element.identifier.hasPrefix("space") && !element.identifier.hasPrefix("window-") && !element.identifier.hasPrefix("app-")
        }
    }

    // MARK: Steps

    @MainActor
    private func openSpaces(_ scenario: String, waitingFor card: String = "space-1") -> XCUIApplication {
        let app = XCUIApplication.minibook(scenario: scenario, autoConnect: true)
        app.element("desktop-zone").waitToExist(30).tap()
        app.buttons["apps-show"].waitToExist().tap()
        app.buttons["Trust"].firstMatch.waitToExist().tap()
        app.buttons[card].waitToExist()
        // The page has grown to make room.
        Thread.sleep(forTimeInterval: 0.8)
        return app
    }

    /// Never a window's.
    @MainActor
    private func tapFoot(of card: XCUIElement) {
        card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()
    }

    /// In place on a card with room, otherwise from the list that holding the card shows.
    @MainActor
    private func pick(_ name: String, window: String, on card: XCUIElement, in app: XCUIApplication) {
        if app.buttons[window].exists { return app.buttons[window].tap() }
        card.press(forDuration: 1.2)
        app.buttons["listed-app-\(name)"].waitToExist().tap()
    }
}
