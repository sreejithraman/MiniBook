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

    /// The tops of what is to stay, at rest.
    @MainActor
    private func tops(_ app: XCUIApplication) -> [String: CGFloat] {
        var last: [String: CGFloat] = [:]
        for _ in 0..<30 {
            let now = Dictionary(uniqueKeysWithValues: Self.kept.map { ($0, app.element($0).waitToExist().frame.minY) })
            if now == last { break }
            last = now
            Thread.sleep(forTimeInterval: 0.3)
        }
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

    /// Notes how far each moved, for the estimate, and holds that to a limit.
    @MainActor
    private func check(_ name: String, _ app: XCUIApplication, from old: [String: CGFloat], within limit: CGFloat) {
        let new = tops(app), size = app.windowFrame.size
        let moves = Self.kept.map { "\($0) \(((new[$0] ?? 0) - (old[$0] ?? 0)).formatted())" }.joined(separator: ", ")
        let text = "KEYBOARD-SWAP \(name) \(Int(size.width))x\(Int(size.height)) shift top \((new["modifier-shift"] ?? 0).formatted()): \(moves)"
        print(text)
        let note = XCTAttachment(string: text)
        note.name = "keyboard-swap-\(name)"
        note.lifetime = .keepAlways
        add(note)
        for id in Self.kept { XCTAssertEqual(new[id] ?? 0, old[id] ?? 999, accuracy: limit, "\(name): \(id)") }
    }

    /// The first keyboard on a device goes by an estimate. From then on nothing moves.
    @MainActor
    func testTheFirstKeyboardAndEveryLaterOne() throws {
        let app = try launch()
        try requireUpright(app)
        let first = tops(app)
        try showKeyboard(app)
        check("first", app, from: first, within: Self.slack)
        let keyboard = tops(app)
        showTrackpad(app)
        check("back", app, from: keyboard, within: 1)
        let pad = tops(app)
        try showKeyboard(app)
        check("again", app, from: pad, within: 1)
        // The trackpad in the keyboard's own place too.
        app.buttons["show-trackpad"].tap()
        app.element("deck-trackpad").waitToExist()
        check("in-keyboard", app, from: pad, within: 1)
        showTrackpad(app)

        // Another session, which has only what this one kept in the app's own preferences.
        app.disconnectSession()
        app.buttons["computer-Studio Mac"].waitToExist().tap()
        app.remoteDisplay.waitToExist(30)
        let reopened = tops(app)
        try showKeyboard(app)
        check("reopened", app, from: reopened, within: 1)

        // As the next launch reads it. A test's launch forgets, so that it is given the height.
        let window = app.windowFrame, shift = try XCTUnwrap(pad["modifier-shift"])
        // Only an iPhone with a Home button is lower.
        let bottom = window.height > 700 ? 34 : 0
        app.terminate()
        let saved = "((\(Int(window.width)),\(Int(window.height)),\(bottom),\(Double(window.maxY - shift) + 64)))"
        let next = try launch(["-session.keyboardReaches", saved])
        try requireUpright(next)
        let start = tops(next)
        try showKeyboard(next)
        check("next-session", next, from: start, within: 1)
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
        let first = tops(app)
        try showKeyboard(app)
        check("first-after-turn", app, from: first, within: Self.slack)
        let keyboard = tops(app)
        // Shown there as well, which measures another height.
        XCTAssertTrue(app.turnToLandscape())
        app.buttons["accessory-dismiss"].waitToExist()
        XCUIDevice.shared.orientation = .portrait
        app.remoteDisplay.waitForFrame("upright") { $0.height > $0.width }
        check("turned-back", app, from: keyboard, within: 1)
        showTrackpad(app)
        check("trackpad-after-turn", app, from: keyboard, within: 1)
    }

    /// With a Mac's apps above it, the panel is as tall wherever both fit.
    @MainActor
    func testThePanelWithAppsAboveTheTrackpad() throws {
        let app = XCUIApplication.minibook(scenario: "mac-spaces-displays", autoConnect: true)
        app.element("desktop-zone").waitToExist(30).tap()
        app.element("mac-apps").waitToExist()
        let size = app.windowFrame.size
        try XCTSkipUnless(size.width < 492 && size.height > 800, "only on an iPhone held upright with room for both")
        let toolbar = app.buttons["show-trackpad"].waitToExist().frame.minY
        try showKeyboard(app)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(app.buttons["show-trackpad"].waitToExist().frame.minY, toolbar, accuracy: Self.slack)
    }
}
