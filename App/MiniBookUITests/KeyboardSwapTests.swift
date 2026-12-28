// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// Where the toolbar, Shift and Paste are as an iPhone held upright goes from the trackpad to the keyboard. Each
/// launch is a first one, with no keyboard measured yet.
final class KeyboardSwapTests: XCTestCase {
    private static let kept = ["toolbar", "modifier-shift", "shared-paste"]

    /// The most that the first keyboard may be off by. Its height is only estimated, from what was measured with iOS 27
    /// on iPhones of these sizes.
    @MainActor
    private func slack(_ app: XCUIApplication) -> CGFloat {
        guard #available(iOS 27, *) else { return 12 }
        let size = app.windowFrame.size
        return [CGSize(width: 375, height: 667), CGSize(width: 393, height: 852), CGSize(width: 402, height: 874), CGSize(width: 440, height: 956)].contains(size) ? 1 : 12
    }

    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    override func tearDown() { XCUIDevice.shared.orientation = .portrait }

    @MainActor
    private func launch(_ extra: [String] = []) throws -> XCUIApplication {
        let app = XCUIApplication.minibook(autoConnect: true, extra: ["-session.inputPanel", "trackpad"] + extra + ["-MiniBookDesktopPath"])
        app.remoteDisplay.waitToExist(30)
        return app
    }

    @MainActor
    private func requireUpright(_ app: XCUIApplication) throws {
        let size = app.windowFrame.size
        try XCTSkipUnless(size.width < 492 && size.height > size.width, "only on an iPhone held upright")
        app.element("shared-paste").waitToExist()
    }

    private struct Match {
        var frame: CGRect
        var ancestors: [String]
    }

    /// Every element with one of these identifiers in a single picture of the app, so that all were there at once.
    @MainActor
    private func matches(_ app: XCUIApplication, _ identifiers: Set<String>) throws -> [String: [Match]] {
        var found: [String: [Match]] = [:]
        func walk(_ element: any XCUIElementSnapshot, _ ancestors: [String]) {
            let id = element.identifier
            // SwiftUI can give a control's identifier to what is in it as well.
            if identifiers.contains(id), !ancestors.contains(id) { found[id, default: []].append(Match(frame: element.frame, ancestors: ancestors)) }
            for child in element.children { walk(child, id.isEmpty ? ancestors : ancestors + [id]) }
        }
        walk(try app.snapshot(), [])
        return found
    }

    /// Where things are now. Shift and Paste are those of the row of keys or of the trackpad, never the bar's own Shift.
    /// The toolbar's place is its button for the panels, which goes by what it brings: on the bar there is one, with
    /// either name. Says what is missing or there twice.
    @MainActor
    private func look(_ app: XCUIApplication, for kept: [String]) throws -> (frames: [String: CGRect], problem: String?) {
        let bar = "keyboard-accessory", panels = ["show-trackpad", "show-system-keyboard"]
        let all = try matches(app, Set(["modifier-shift", "shared-paste", "remote-picture", "control-strip", bar] + panels))
        let isOnBar = !(all[bar] ?? []).isEmpty
        var frames: [String: CGRect] = [:], problems: [String] = []
        for name in kept + ["remote-picture"] {
            let candidates = switch name {
            case "toolbar" where isOnBar: panels.flatMap { all[$0] ?? [] }.filter { $0.ancestors.contains(bar) }
            case "toolbar": (all["show-trackpad"] ?? []).filter { $0.ancestors.contains("control-strip") }
            default: (all[name] ?? []).filter { !$0.ancestors.contains(bar) }
            }
            if candidates.count == 1 { frames[name] = candidates[0].frame } else { problems.append("\(name): \(candidates)") }
        }
        return (frames, problems.isEmpty ? nil : problems.joined(separator: "; "))
    }

    /// The tops of what is to stay, once three looks in a row find them in the same place and each just once, and the
    /// desktop's own top and width, which is its zoom.
    @MainActor
    private func places(_ app: XCUIApplication, of kept: [String] = kept) throws -> [String: CGFloat] {
        var last: [String: CGRect] = [:], same = 0, looks = 0, problem: String?
        // One look can take seconds on a busy simulator, so there are at least a few.
        let deadline = Date().addingTimeInterval(20)
        while looks < 8 || Date() < deadline {
            looks += 1
            let now = try look(app, for: kept)
            problem = now.problem
            same = problem == nil && now.frames == last ? same + 1 : 0
            last = now.frames
            if same == 2 {
                for name in kept { XCTAssertGreaterThanOrEqual(min(last[name]!.width, last[name]!.height), 43.9, "\(name) is too small to tap") }
                return Self.tops(last)
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        }
        XCTFail("not at rest after \(looks) looks: \(last). \(problem ?? "")")
        return Self.tops(last)
    }

    private static func tops(_ frames: [String: CGRect]) -> [String: CGFloat] {
        var tops = frames.mapValues(\.minY)
        let picture = tops.removeValue(forKey: "remote-picture")
        (tops["desktop-top"], tops["desktop-width"]) = (picture, frames["remote-picture"]?.width)
        return tops
    }

    /// Every place the desktop has had on the screen, and its width there. XCTest looks only once the app is at rest, so
    /// the app keeps them. The last one is where it is.
    @MainActor
    private func path(_ app: XCUIApplication) throws -> [(top: CGFloat, width: CGFloat)] {
        let value = try XCTUnwrap(app.remoteDisplay.value as? String)
        let start = try XCTUnwrap(value.range(of: "desktop path "), value)
        let path = value[start.upperBound...].split(separator: " ").compactMap { place -> (top: CGFloat, width: CGFloat)? in
            let numbers = place.split(separator: "x").compactMap { Double($0) }
            return numbers.count == 2 ? (numbers[0], numbers[1]) : nil
        }
        XCTAssertFalse(path.isEmpty, value)
        return path
    }

    /// Since it had been to `count` places, it was nowhere else and had no other scale, not even for a moment.
    @MainActor
    private func checkWay(_ name: String, _ app: XCUIApplication, since count: Int, within limit: CGFloat) throws {
        let way = try path(app).dropFirst(count - 1), start = try XCTUnwrap(way.first)
        let most = way.map { abs($0.top - start.top) }.max() ?? 0
        print("KEYBOARD-SWAP \(name) on the way: desktop at most \(most.formatted()) off, \(way.map { "\($0.top.formatted())x\($0.width.formatted())" }.joined(separator: " "))")
        XCTAssertLessThanOrEqual(most, limit, "\(name): the desktop jumps on the way: \(way)")
        for place in way { XCTAssertEqual(place.width, start.width, accuracy: 1, "\(name): the desktop's scale on the way") }
    }

    @MainActor
    private func showKeyboard(_ app: XCUIApplication, _ name: String, from old: [String: CGFloat], within limit: CGFloat = 1) throws {
        let count = try path(app).count
        app.buttons["show-system-keyboard"].waitToExist().tap()
        app.buttons["accessory-dismiss"].waitToExist()
        try XCTSkipUnless(app.keyboards.firstMatch.waitForExistence(timeout: 5) && app.keyboards.firstMatch.frame.height > 100,
                          "a hardware keyboard is connected: Simulator › I/O › Keyboard")
        _ = try places(app, of: old.keys.filter { !$0.hasPrefix("desktop-") })
        try checkWay(name, app, since: count, within: limit)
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
        try showKeyboard(app, "first", from: first, within: slack(app))
        try check("first", app, from: first, within: slack(app))
        let keyboard = try places(app)
        showTrackpad(app)
        try check("back", app, from: keyboard, within: 1)
        let pad = try places(app)
        try showKeyboard(app, "again", from: pad, within: 1)
        try check("again", app, from: pad, within: 1)
        // The trackpad in the keyboard's own place too, where the button for it is now the keyboard's.
        let count = try path(app).count
        app.buttons["show-trackpad"].tap()
        app.element("deck-trackpad").waitToExist()
        app.buttons["show-system-keyboard"].waitToExist()
        try check("in-keyboard", app, from: pad, within: 1)
        try checkWay("in-keyboard", app, since: count, within: 1)
        showTrackpad(app)

        // Another session, which has only what this one kept in the app's own preferences.
        app.disconnectSession()
        app.buttons["computer-Studio Mac"].waitToExist().tap()
        app.remoteDisplay.waitToExist(30)
        let reopened = try places(app)
        try showKeyboard(app, "reopened", from: reopened, within: 1)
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
        try showKeyboard(next, "next-session", from: start, within: 1)
        try check("next-session", next, from: start, within: 1)
    }

    /// iOS can report a hardware keyboard with the one on the screen up all the same.
    @MainActor
    func testWithAHardwareKeyboardReportedToo() throws {
        let app = try launch(["-MiniBookAccessories", "keyboard"])
        try requireUpright(app)
        let first = try places(app)
        try showKeyboard(app, "reported-first", from: first, within: slack(app))
        try check("reported-first", app, from: first, within: slack(app))
        let keyboard = try places(app)
        showTrackpad(app)
        try showKeyboard(app, "reported-again", from: keyboard, within: 1)
        try check("reported-again", app, from: keyboard, within: 1)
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
        try showKeyboard(app, "first-after-turn", from: first, within: slack(app))
        try check("first-after-turn", app, from: first, within: slack(app))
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
        let first = try places(app, of: ["toolbar"])
        try showKeyboard(app, "\(name)-first", from: first, within: slack(app))
        try check("\(name)-first", app, from: first, within: slack(app))
        let keyboard = try places(app, of: ["toolbar"])
        app.buttons["accessory-dismiss"].tap()
        XCTAssertTrue(app.buttons["accessory-dismiss"].waitForNonExistence(timeout: 5))
        app.element("desktop-zone").waitToExist().tap()
        app.element(page).waitToExist()
        try check("\(name)-back", app, from: keyboard, within: 1)
        try showKeyboard(app, "\(name)-again", from: keyboard, within: 1)
        try check("\(name)-again", app, from: keyboard, within: 1)
    }

    @MainActor
    func testThePanelWithAppsAboveTheTrackpad() throws {
        let app = XCUIApplication.minibook(scenario: "mac-spaces-displays", autoConnect: true, extra: ["-MiniBookDesktopPath"])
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
        let app = XCUIApplication.minibook(scenario: "omarchy", autoConnect: true, extra: ["-MiniBookDesktopPath"])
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
