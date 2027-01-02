// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// The map of a Mac's Spaces on the Apps page, and what stands in for it.
///
/// `TEST_RUNNER_MINIBOOK_WITHOUT_SPACES=1` is for an app built without the undocumented calls, which
/// shows what is on screen whatever the Mac tells.
final class MacSpacesTests: XCTestCase {
    static let hasSpaces = ProcessInfo.processInfo.environment["MINIBOOK_WITHOUT_SPACES"] != "1"

    override func setUp() {
        continueAfterFailure = false
    }

    /// The simulated Mac follows Control-Left and Control-Right, so a card is marked only once it did.
    @MainActor
    func testASpaceIsGoneToAndAWindowIsPicked() throws {
        try XCTSkipUnless(Self.hasSpaces)
        let app = openSpaces("mac-apps")
        let first = app.buttons["space-1"], third = app.buttons["space-3"]
        let map = app.scrollViews.containing(.button, identifier: "space-1").firstMatch
        func reveal(_ card: XCUIElement) {
            let visible = map.frame.insetBy(dx: -1, dy: -1)
            func isWhole(_ frame: CGRect) -> Bool { !frame.isEmpty && visible.contains(frame) }
            for _ in 0..<4 {
                let frame = card.frame
                if isWhole(frame) { break }
                if frame.midX > visible.midX { map.swipeLeft(velocity: .slow) } else { map.swipeRight(velocity: .slow) }
            }
            card.waitForFrame("fully visible in \(visible)", where: isWhole)
        }
        XCTAssertTrue(first.isSelected)
        XCTAssertEqual(app.buttons["space-2"].label, "Music")
        reveal(third)
        tapFoot(of: third)
        // Control, and an arrow for each of two Spaces.
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 3 key presses"), "\(app.remoteDisplay.value ?? "")")
        XCTAssertTrue(third.wait(for: \.isSelected, toEqual: true, timeout: 10) && !first.isSelected)

        // Mail is only there, so the Mac goes to it by itself.
        reveal(first)
        pick("com.apple.mail", window: "window-12", on: first, in: app)
        XCTAssertTrue(first.wait(for: \.isSelected, toEqual: true, timeout: 10))
        app.expectRemoteDisplay(staysAt: " 3 key presses")
    }

    /// On an iPad the page stays beside Shortcuts, and iOS gives its cards the tap that closes the popover.
    @MainActor
    func testTheTapThatClosesShortcutsLeavesTheSpacesAlone() throws {
        try XCTSkipUnless(Self.hasSpaces)
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Shortcuts is a popover beside the page on an iPad")
        // Leave pins behind Shortcuts even on the widest iPad.
        let pins = (4..<24).map { "\"recorded.option+command.\($0)\"" }.joined(separator: ", ")
        let app = openSpaces("mac-apps", extra: ["-toolbar.pinned.mac", "(\(pins))"])
        let first = app.buttons["space-1"], cards = [4, 3, 2].map { (presses: $0, card: app.buttons["space-\($0)"]) }
        XCTAssertTrue(first.isSelected)
        app.toolbarKey("pinned-keys").tap()
        let edit = app.buttons["edit-from-shortcuts"].waitToExist()
        let grid = edit.frame.union(app.element("shortcut-pages").waitToExist().frame).insetBy(dx: -16, dy: -16)
        let map = app.scrollViews.containing(.button, identifier: "space-1").firstMatch
        let viewport = map.frame.intersection(app.windowFrame)
        // The bottom 44 points select the Space even when the card has window buttons.
        func visibleFoot(_ frame: CGRect, in viewport: CGRect) -> CGRect {
            let foot = CGRect(x: frame.minX, y: frame.maxY - 44, width: frame.width, height: 44)
            return foot.intersection(frame).intersection(viewport).insetBy(dx: 8, dy: 8)
        }
        let candidates = cards.map { entry in
            let frame = entry.card.frame
            let point = CGPoint(x: frame.midX, y: frame.maxY - 22)
            return (entry.presses, entry.card, frame: frame, point: point)
        }
        let (presses, card, _, point) = try XCTUnwrap(candidates.first {
            visibleFoot($0.frame, in: viewport).contains($0.point) && !grid.contains($0.point)
        }, "No Space clear of Shortcuts \(grid) in \(viewport), cards \(candidates.map { $0.frame })")
        let origin = app.frame.origin
        let target = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: point.x - origin.x, dy: point.y - origin.y))

        target.tap()
        XCTAssertTrue(edit.waitForNonExistence(timeout: 5))
        // As long as the Mac takes to follow a card.
        Thread.sleep(forTimeInterval: 2)
        app.expectRemoteDisplay(staysAt: " 0 key presses, 0 clicks", timeout: 5)
        XCTAssertTrue(first.isSelected && !card.isSelected)

        let foot = visibleFoot(card.frame, in: map.frame.intersection(app.windowFrame))
        guard foot.contains(point) else { return XCTFail("The Space's foot \(foot) no longer contains \(point)") }
        target.tap()
        app.expectRemoteDisplay(staysAt: " \(presses) key presses, 0 clicks", timeout: 10)
        XCTAssertTrue(card.wait(for: \.isSelected, toEqual: true, timeout: 5))
    }

    /// On an iPad they may all fit.
    @MainActor
    func testManySpacesAreTurnedByThePageAboveTheApps() throws {
        try XCTSkipUnless(Self.hasSpaces)
        let app = openSpaces("mac-spaces-eight")
        let map = app.scrollViews.containing(.button, identifier: "space-1").firstMatch, cards = (1...8).map { app.buttons["space-\($0)"] }
        let mail = app.macApp("com.apple.mail").waitToExist()
        /// Whether a card is whole, with a point to spare.
        func isWhole(_ card: XCUIElement) -> Bool { map.frame.insetBy(dx: -1, dy: -1).contains(card.frame) }
        // Opens at the Space on screen, and cuts no row off.
        XCTAssertTrue(isWhole(cards[0]), "\(cards[0].frame) in \(map.frame)")
        for card in cards { XCTAssertTrue(card.frame.maxY <= map.frame.maxY + 1, "\(card.identifier) at \(card.frame) in \(map.frame)") }
        let first = cards.filter(isWhole)
        if first.count < cards.count {
            XCTAssertTrue(cards[first.count].frame.minX < map.frame.maxX - 10, "the next page does not show")
            // One page for a swipe, which begins on a card and neither taps nor holds it.
            cards[1].swipeLeft(velocity: .fast)
            XCTAssertTrue(cards[first.count].wait(for: \.isHittable, toEqual: true, timeout: 5))
            Thread.sleep(forTimeInterval: 1)
            XCTAssertTrue(isWhole(cards[first.count]) && !isWhole(cards[0]) && cards[0].isSelected)
            XCTAssertFalse(app.remoteDisplay.waitForValue(containing: " 2 key presses", timeout: 1))
        }
        for _ in 0..<4 where !isWhole(cards[7]) { map.swipeLeft(velocity: .slow) }
        XCTAssertTrue(cards[7].isHittable && mail.isHittable)
        tapFoot(of: cards[7])
        XCTAssertTrue(cards[7].wait(for: \.isSelected, toEqual: true, timeout: 5))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 8 key presses"), "\(app.remoteDisplay.value ?? "")")
        // Turns to the Space the Mac goes to by itself.
        app.macApp("com.apple.Music").tap()
        XCTAssertTrue(cards[1].wait(for: \.isSelected, toEqual: true, timeout: 10))
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(isWhole(cards[1]), "\(cards[1].frame) in \(map.frame)")
    }

    /// Spaces 1 to 4 are the built-in display's, and 5 to 8 the other's. On an iPad they may all fit.
    @MainActor
    func testTheMapFollowsTheDisplayTheSessionShows() throws {
        try XCTSkipUnless(Self.hasSpaces)
        let app = openSpaces("mac-spaces-displays")
        let map = app.scrollViews.containing(.button, identifier: "space-1").firstMatch, first = app.buttons["space-1"], last = app.buttons["space-8"]
        func isWhole(_ card: XCUIElement) -> Bool { map.frame.insetBy(dx: -1, dy: -1).contains(card.frame) }
        func show(_ display: String) {
            app.openDisplays()
            app.displayRow(display).waitToExist().tap()
            XCTAssertTrue(app.element("session-displays").waitForNonExistence(timeout: 5))
            Thread.sleep(forTimeInterval: 1)
        }
        XCTAssertTrue(first.isSelected && app.buttons["space-5"].isSelected && isWhole(first))
        // A Space of the display not shown leaves the page that was turned to by hand.
        for _ in 0..<4 where !isWhole(last) { map.swipeLeft(velocity: .slow) }
        tapFoot(of: last)
        XCTAssertTrue(last.wait(for: \.isSelected, toEqual: true, timeout: 5))
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 4 key presses"), "\(app.remoteDisplay.value ?? "")")
        Thread.sleep(forTimeInterval: 3)
        XCTAssertTrue(isWhole(last) && first.isSelected && last.isSelected, "\(last.frame) in \(map.frame)")

        show("Studio Display")
        XCTAssertTrue(isWhole(last), "\(last.frame) in \(map.frame)")
        keepPicture("spaces-studio-display", of: app)
        show("Built-in Retina Display")
        XCTAssertTrue(isWhole(first), "\(first.frame) in \(map.frame)")
        keepPicture("spaces-built-in-display", of: app)
    }

    /// Where the Mac's undocumented calls fail: what is on screen, and steps to the rest.
    @MainActor
    func testWithoutEverySpaceThePageStepsBetweenThem() {
        let app = openSpaces("mac-spaces-backup")
        XCTAssertTrue(app.buttons["space--1"].isSelected)
        app.buttons["space-next"].tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 2 key presses"), "\(app.remoteDisplay.value ?? "")")
        XCTAssertTrue(app.buttons["space--1"].waitForValue(containing: "Music", timeout: 10))
        // On another Space now.
        app.macApp("com.apple.Safari").firstMatch.tap()
        XCTAssertTrue(app.buttons["space--1"].waitForValue(containing: "Safari", timeout: 10))
    }

    @MainActor
    func testThePageIsAccessible() throws {
        let app = openSpaces("mac-apps")
        let window = app.windowFrame
        let buttons = app.element("mac-apps").buttons.allElementsBoundByIndex.filter(\.isHittable)
        XCTAssertGreaterThan(buttons.count, 5)
        for button in buttons {
            let frame = button.frame
            XCTAssertTrue(frame.width >= 43.5 && frame.height >= 43.5, "\(button.identifier) is \(frame.size)")
            XCTAssertTrue(window.contains(frame) || app.scrollViews.containing(.button, identifier: button.identifier).firstMatch.exists, "\(button.identifier) at \(frame)")
        }
        // The remote picture's own colours, and text on it, are the Mac's.
        try app.performAccessibilityAudit(for: [.hitRegion, .sufficientElementDescription, .trait]) { issue in
            guard let element = issue.element, element.exists else { return true }
            return !element.identifier.hasPrefix("space") && !element.identifier.hasPrefix("window-") && !element.identifier.hasPrefix("app-")
        }
    }

    // MARK: Steps

    @MainActor
    private func openSpaces(_ scenario: String, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication.minibook(scenario: scenario, autoConnect: true, extra: extra)
        app.press(.desktop)
        app.buttons["apps-show"].tapAtRest()
        app.buttons["Trust"].firstMatch.waitToExist().tap()
        let card = app.buttons[Self.hasSpaces && scenario != "mac-spaces-backup" ? "space-1" : "space-next"].waitToExist()
        XCTAssertTrue(card.wait(for: \.isHittable, toEqual: true, timeout: 5))
        return app
    }

    @MainActor
    private func keepPicture(_ name: String, of app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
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
