// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// Where the toolbar, Shift and Paste are as an iPhone held upright goes from the trackpad to the keyboard. Each
/// launch is a first one, with no keyboard measured yet.
final class KeyboardSwapTests: XCTestCase {
    private static let kept = ["modifier-shift", "shared-paste", "show-trackpad"]
    /// The most that a height only estimated may be off by.
    private static let slack: CGFloat = 12

    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    override func tearDown() { XCUIDevice.shared.orientation = .portrait }

    @MainActor
    private func launch(_ extra: [String] = []) throws -> XCUIApplication {
        let app = XCUIApplication.minibook(autoConnect: true, extra: ["-session.inputPanel", "trackpad"] + extra)
        app.remoteDisplay.waitToExist(30)
        return app
    }

    @MainActor
    private func requireUpright(_ app: XCUIApplication) throws {
        let size = app.windowFrame.size
        try XCTSkipUnless(size.width < 492 && size.height > size.width, "only on an iPhone held upright")
        app.element("shared-paste").waitToExist()
    }

    /// The tops of what is to stay, once three looks in a row find them in the same place, and the desktop's own top and
    /// width, which is its zoom.
    @MainActor
    private func places(_ app: XCUIApplication, of kept: [String] = kept) throws -> [String: CGFloat] {
        for id in kept + ["remote-picture"] { app.element(id).waitToExist() }
        var last: [String: CGFloat] = [:], same = 0
        // One look can take seconds on a busy simulator, so there are at least a few.
        let deadline = Date().addingTimeInterval(10)
        var looks = 0
        while looks < 8 || Date() < deadline {
            looks += 1
            let picture = app.element("remote-picture").frame
            var now = Dictionary(uniqueKeysWithValues: kept.map { ($0, app.element($0).frame.minY) })
            (now["desktop-top"], now["desktop-width"]) = (picture.minY, picture.width)
            same = now == last ? same + 1 : 0
            if same == 2 { return now }
            last = now
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        }
        XCTFail("still moving after \(looks) looks: \(last)")
        return last
    }

    @MainActor
    private func showKeyboard(_ app: XCUIApplication) throws {
        app.buttons["show-system-keyboard"].waitToExist().tap()
        app.buttons["accessory-dismiss"].waitToExist()
        try XCTSkipUnless(app.keyboards.firstMatch.waitForExistence(timeout: 5) && app.keyboards.firstMatch.frame.height > 100,
                          "a hardware keyboard is connected: Simulator › I/O › Keyboard")
    }

    @MainActor
    private func showTrackpad(_ app: XCUIApplication) {
        app.buttons["accessory-dismiss"].waitToExist().tap()
        XCTAssertTrue(app.buttons["accessory-dismiss"].waitForNonExistence(timeout: 5))
        app.buttons["show-trackpad"].waitToExist().tap()
        app.element("deck-trackpad").waitToExist()
    }

    /// Notes how far each moved, for the estimate, and holds that to a limit. The desktop's scale never changes.
    @MainActor
    private func check(_ name: String, _ app: XCUIApplication, from old: [String: CGFloat], within limit: CGFloat) throws {
        let kept = old.keys.filter { !$0.hasPrefix("desktop-") }.sorted()
        let new = try places(app, of: kept), size = app.windowFrame.size
        let moves = (kept + ["desktop-top", "desktop-width"]).map { "\($0) \(((new[$0] ?? 0) - (old[$0] ?? 0)).formatted())" }.joined(separator: ", ")
        let text = "KEYBOARD-SWAP \(name) \(Int(size.width))x\(Int(size.height)) \(moves); at \(new.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value.formatted())" }.joined(separator: ", "))"
        print(text)
        let note = XCTAttachment(string: text)
        note.name = "keyboard-swap-\(name)"
        note.lifetime = .keepAlways
        add(note)
        for id in kept + ["desktop-top"] { XCTAssertEqual(try XCTUnwrap(new[id]), try XCTUnwrap(old[id]), accuracy: limit, "\(name): \(id)") }
        XCTAssertEqual(try XCTUnwrap(new["desktop-width"]), try XCTUnwrap(old["desktop-width"]), accuracy: 0.5, "\(name): the desktop's scale")
    }

    /// The first keyboard on a device goes by an estimate. From then on nothing moves.
    @MainActor
    func testTheFirstKeyboardAndEveryLaterOne() throws {
        let app = try launch()
        try requireUpright(app)
        let first = try places(app)
        try showKeyboard(app)
        try check("first", app, from: first, within: Self.slack)
        let keyboard = try places(app)
        showTrackpad(app)
        try check("back", app, from: keyboard, within: 1)
        let pad = try places(app)
        try showKeyboard(app)
        try check("again", app, from: pad, within: 1)
        // The trackpad in the keyboard's own place too, where the button for it is now the keyboard's.
        app.buttons["show-trackpad"].tap()
        app.element("deck-trackpad").waitToExist()
        app.buttons["show-system-keyboard"].waitToExist()
        try check("in-keyboard", app, from: pad.filter { $0.key != "show-trackpad" }, within: 1)
        showTrackpad(app)

        // Another session, which has only what this one kept in the app's own preferences.
        app.disconnectSession()
        app.buttons["computer-Studio Mac"].waitToExist().tap()
        app.remoteDisplay.waitToExist(30)
        let reopened = try places(app)
        try showKeyboard(app)
        try check("reopened", app, from: reopened, within: 1)

        // As the next launch reads it. A test's launch forgets, so that it is given the height.
        let window = app.windowFrame, shift = try XCTUnwrap(pad["modifier-shift"])
        // Only an iPhone with a Home button is lower.
        let bottom = window.height > 700 ? 34 : 0
        app.terminate()
        // Not the height it would have by itself, so that it shows which one it goes by.
        let kept = Double(window.maxY - shift) + 64
        let other = try launch(.keyboardReach(kept - 24, in: window.size, bottom: bottom))
        try requireUpright(other)
        XCTAssertEqual(try places(other)["modifier-shift"] ?? 0, shift + 24, accuracy: 1, "the saved height is not used")
        other.terminate()
        let next = try launch(.keyboardReach(kept, in: window.size, bottom: bottom))
        try requireUpright(next)
        let start = try places(next)
        try showKeyboard(next)
        try check("next-session", next, from: start, within: 1)
    }

    /// The first keyboard after the session began on its side, and once more after a turn there and back.
    @MainActor
    func testTurningThePhone() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = try launch()
        try XCTSkipUnless(app.turnToLandscape(), "the interface did not rotate to landscape on this device")
        XCUIDevice.shared.orientation = .portrait
        app.remoteDisplay.waitForFrame("upright") { $0.height > $0.width }
        try requireUpright(app)
        let first = try places(app)
        try showKeyboard(app)
        try check("first-after-turn", app, from: first, within: Self.slack)
        let keyboard = try places(app)
        // Shown there as well, which measures another height.
        XCTAssertTrue(app.turnToLandscape())
        app.buttons["accessory-dismiss"].waitToExist()
        XCUIDevice.shared.orientation = .portrait
        app.remoteDisplay.waitForFrame("upright") { $0.height > $0.width }
        try check("turned-back", app, from: keyboard, within: 1)
        showTrackpad(app)
        try check("trackpad-after-turn", app, from: keyboard, within: 1)
    }

    /// The page above the trackpad leaves everything where the keyboard has it, on the smallest phone too, and all of it
    /// can be used. Goes from the page to the keyboard, back, and to the keyboard again.
    @MainActor
    private func checkPage(_ name: String, _ app: XCUIApplication, showing page: String) throws {
        let first = try places(app, of: ["show-trackpad"])
        try showKeyboard(app)
        try check("\(name)-first", app, from: first, within: Self.slack)
        let keyboard = try places(app, of: ["show-trackpad"])
        app.buttons["accessory-dismiss"].tap()
        XCTAssertTrue(app.buttons["accessory-dismiss"].waitForNonExistence(timeout: 5))
        app.element("desktop-zone").waitToExist().tap()
        app.element(page).waitToExist()
        try check("\(name)-back", app, from: keyboard, within: 1)
        try showKeyboard(app)
        try check("\(name)-again", app, from: keyboard, within: 1)
    }

    @MainActor
    func testThePanelWithAppsAboveTheTrackpad() throws {
        let app = XCUIApplication.minibook(scenario: "mac-spaces-displays", autoConnect: true)
        app.element("desktop-zone").waitToExist(30).tap()
        app.element("mac-apps").waitToExist()
        let size = app.windowFrame.size
        try XCTSkipUnless(size.width < 492 && size.height > size.width, "only on an iPhone held upright")
        XCTAssertTrue(app.buttons["apps-show"].waitToExist().isHittable)
        app.buttons["apps-show"].tap()
        app.buttons["Trust"].firstMatch.waitToExist().tap()
        let space = app.buttons["space-1"].waitToExist()
        for (id, element) in [("space-1", space), ("mail", app.buttons["app-com.apple.mail"].waitToExist()), ("spotlight", app.buttons["mac-apps-spotlight"].waitToExist())] {
            XCTAssertTrue(element.wait(for: \.isHittable, toEqual: true, timeout: 5), id)
            XCTAssertGreaterThanOrEqual(min(element.frame.width, element.frame.height), 43.9, id)
        }
        XCTAssertGreaterThanOrEqual(app.element("deck-trackpad").frame.height, 95.9)
        XCTAssertEqual(app.buttons["full-page"].exists, size.height < 700, "only where the whole page does not fit")
        // Every Space can be reached, a page at a time.
        let map = app.scrollViews.containing(.button, identifier: "space-1").firstMatch, last = app.buttons["space-8"]
        for _ in 0..<8 where !(last.exists && map.frame.insetBy(dx: -1, dy: -1).contains(last.frame)) { map.swipeLeft(velocity: .slow) }
        XCTAssertTrue(last.isHittable)
        try checkPage("apps", app, showing: "mac-spaces")
    }

    /// Their map, or their strip where the map does not fit.
    @MainActor
    func testThePanelWithWorkspacesAboveTheTrackpad() throws {
        let app = XCUIApplication.minibook(scenario: "omarchy", autoConnect: true)
        app.element("desktop-zone").waitToExist(30).tap()
        let workspace = app.buttons["workspace-2"].waitToExist()
        let size = app.windowFrame.size
        try XCTSkipUnless(size.width < 492 && size.height > size.width, "only on an iPhone held upright")
        XCTAssertTrue(workspace.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertGreaterThanOrEqual(app.element("deck-trackpad").frame.height, 95.9)
        try checkPage("workspaces", app, showing: app.element("workspace-map").exists ? "workspace-map" : "workspace-strip")
    }
}

extension [String] {
    /// Launches with a keyboard's height saved for this window. As XML it has numbers, which the other form of a
    /// property list has not.
    static func keyboardReach(_ reach: Double, in window: CGSize, bottom: Int) -> [String] {
        let numbers = [Double(window.width), Double(window.height), Double(bottom), reach].map { "<real>\($0)</real>" }.joined()
        return ["-session.keyboardReaches", "<array><array>\(numbers)</array></array>"]
    }
}
