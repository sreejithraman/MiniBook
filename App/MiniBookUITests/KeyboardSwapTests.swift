// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import GameController
import XCTest

/// Where the toolbar, Shift and Paste are as an iPhone held upright goes from the trackpad to the keyboard. Each
/// launch is a first one, with no keyboard measured yet.
final class KeyboardSwapTests: XCTestCase {
    private static let kept = ["toolbar", "modifier-shift", "shared-paste"]
    /// In this test, so that from then on a missing one is a failure.
    private var hasHadKeyboard = false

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
        let app = XCUIApplication.minibook(autoConnect: true, extra: ["-session.inputPanel", "trackpad"] + extra + ["-MiniBookLateKeyboardReport", "-MiniBookDesktopPath"])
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
    /// The toolbar's place is its button for the trackpad, on the strip and on the keyboard's bar, side by side with the
    /// keyboard's. Only a bar with keys to scroll through has one button for both, by either name. Says what is missing or
    /// there twice.
    @MainActor
    private func look(_ app: XCUIApplication, for kept: [String]) throws -> (frames: [String: CGRect], panels: [CGRect], problem: String?) {
        let bar = "keyboard-accessory", panels = ["show-trackpad", "show-system-keyboard"]
        let all = try matches(app, Set(["modifier-shift", "shared-paste", "remote-picture", "control-strip", "keyboard-key-scroll", bar] + panels))
        let isOnBar = !(all[bar] ?? []).isEmpty
        let hasOneButton = isOnBar && (all["keyboard-key-scroll"] ?? []).contains { $0.ancestors.contains(bar) }
        var frames: [String: CGRect] = [:], buttons: [CGRect] = [], problems: [String] = []
        for name in kept + ["remote-picture"] {
            let candidates: [Match]
            if name == "toolbar" {
                let found = panels.map { id in (all[id] ?? []).filter { $0.ancestors.contains(isOnBar ? bar : "control-strip") } }
                let (pad, keys) = (found[0], found[1])
                if hasOneButton {
                    candidates = pad + keys
                } else {
                    // Each once, in a row that touches and does not overlap.
                    guard pad.count == 1, keys.count == 1, abs(pad[0].frame.minY - keys[0].frame.minY) <= 0.5,
                          abs(max(pad[0].frame.minX, keys[0].frame.minX) - min(pad[0].frame.maxX, keys[0].frame.maxX)) <= 1 else {
                        problems.append("the panels' two buttons: \(found)")
                        continue
                    }
                    candidates = pad
                }
                buttons = (pad + keys).map(\.frame)
            } else {
                candidates = (all[name] ?? []).filter { !$0.ancestors.contains(bar) }
            }
            if candidates.count == 1 { frames[name] = candidates[0].frame } else { problems.append("\(name): \(candidates)") }
        }
        return (frames, buttons, problems.isEmpty ? nil : problems.joined(separator: "; "))
    }

    /// The tops of what is to stay, once three looks in a row find them in the same place and each just once, and the
    /// desktop's own top and width, which is its zoom.
    @MainActor
    private func places(_ app: XCUIApplication, of kept: [String] = kept) throws -> [String: CGFloat] {
        var last: [String: CGRect] = [:], lastPanels: [CGRect] = [], same = 0, looks = 0, problem: String?
        // One look can take seconds on a busy simulator, so there are at least a few.
        let deadline = Date().addingTimeInterval(20)
        while looks < 8 || Date() < deadline {
            looks += 1
            let now = try look(app, for: kept)
            problem = now.problem
            same = problem == nil && now.frames == last && now.panels == lastPanels ? same + 1 : 0
            (last, lastPanels) = (now.frames, now.panels)
            if same == 2 {
                for name in kept where name != "toolbar" {
                    XCTAssertGreaterThanOrEqual(min(last[name]!.width, last[name]!.height), 43.9, "\(name) is too small to tap")
                }
                let least = now.panels.contains { $0.width < 43.9 } ? try leastToolbarWidth(app) : 43.9
                for button in now.panels {
                    XCTAssertGreaterThanOrEqual(button.height, 43.9, "the panels' buttons are too low to tap: \(now.panels)")
                    XCTAssertGreaterThanOrEqual(button.width, least, "the panels' buttons are too narrow to tap: \(now.panels)")
                }
                return Self.tops(last)
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        }
        XCTFail("not at rest after \(looks) looks: \(last). \(problem ?? "")")
        return Self.tops(last)
    }

    /// The strip and the keyboard's bar make their buttons narrower, down to 36 points, before they give up a modifier.
    /// Only where all would not fit with 44, with 8 points at the ends together and 9 between each two of the three groups.
    @MainActor
    private func leastToolbarWidth(_ app: XCUIApplication) throws -> CGFloat {
        let isOnBar = app.element("keyboard-accessory").exists
        // Clear at both sides together.
        let safe = try safeWindow(app)
        let margin: CGFloat = isOnBar ? 6 : 12
        let room = safe.width - 2 * margin
        var controls: [CGRect] = []
        func walk(_ element: any XCUIElementSnapshot) {
            if element.elementType == .button || element.identifier == "desktop-zone" { controls.append(element.frame) } else { element.children.forEach(walk) }
        }
        let row = try app.element(isOnBar ? "keyboard-accessory" : "control-strip").snapshot()
        XCTAssertEqual(row.frame.minX, safe.left + margin, accuracy: 1)
        XCTAssertEqual(row.frame.width, room, accuracy: 1)
        walk(row)
        // Not what is only around others, as the panels' two buttons have.
        controls = controls.filter { control in !controls.contains { $0 != control && control.insetBy(dx: -0.5, dy: -0.5).contains($0) } }
        let needed = controls.reduce(8 + 2 * 9) { $0 + max(44, $1.width) }
        print("KEYBOARD-SWAP \(isOnBar ? "bar" : "strip"): \(controls.count) controls need \(needed.formatted()) of \(room.formatted()), are \(controls.map { $0.width.formatted() }.joined(separator: " "))")
        for control in controls { XCTAssertGreaterThanOrEqual(control.width, 35.9, "\(controls)") }
        return needed > room ? 36 : 43.9
    }

    private static func tops(_ frames: [String: CGRect]) -> [String: CGFloat] {
        var tops = frames.mapValues(\.minY)
        let picture = tops.removeValue(forKey: "remote-picture")
        (tops["desktop-top"], tops["desktop-width"]) = (picture, frames["remote-picture"]?.width)
        return tops
    }

    private func dimensions(_ text: Substring) throws -> (CGFloat, CGFloat, CGFloat) {
        let fields = text.split(separator: "x")
        let values = try fields.map { try XCTUnwrap(Double($0)) }
        return try XCTUnwrap(values.count == 3 ? (values[0], values[1], values[2]) : nil, "Bad geometry: \(text)")
    }

    /// The window, independently of the toolbar and picture being checked. A camera column can occupy one side.
    @MainActor
    private func safeWindow(_ app: XCUIApplication) throws -> (left: CGFloat, width: CGFloat, bottom: Int) {
        let value = try XCTUnwrap(app.remoteDisplay.value as? String)
        let field = try XCTUnwrap(value.components(separatedBy: ", ").first { $0.hasPrefix("safe window ") })
        let (left, width, bottom) = try dimensions(field.dropFirst("safe window ".count))
        XCTAssertGreaterThan(width, 0)
        XCTAssertLessThanOrEqual(left + width, app.windowFrame.width + 1)
        return (left, width, Int(bottom.rounded()))
    }

    private struct Place {
        let top, width, room: CGFloat
    }

    /// The desktop's position, width and available height on each change, including intermediate frames.
    @MainActor
    private func path(_ app: XCUIApplication) throws -> [Place] {
        let value = try XCTUnwrap(app.remoteDisplay.value as? String)
        let start = try XCTUnwrap(value.range(of: "desktop path "), value)
        let path = try value[start.upperBound...].split(separator: " ").map { place in
            let (top, width, room) = try dimensions(place)
            return Place(top: top, width: width, room: room)
        }
        XCTAssertFalse(path.isEmpty, value)
        return path
    }

    /// Since it had been to `count` places, it was meant to be nowhere else and at no other scale, not even for a moment.
    /// This is what the app asks for at each refresh of the screen. What is drawn is for a recording to show.
    @MainActor
    private func checkWay(_ name: String, _ app: XCUIApplication, since count: Int, within limit: CGFloat) throws {
        let way = try path(app).dropFirst(count - 1), start = try XCTUnwrap(way.first)
        let most = way.map { abs($0.top - start.top) }.max() ?? 0
        print("KEYBOARD-SWAP \(name) on the way: desktop at most \(most.formatted()) off, \(way.map { "\($0.top.formatted())x\($0.width.formatted())" }.joined(separator: " "))")
        XCTAssertLessThanOrEqual(most, limit, "\(name): the desktop jumps on the way: \(way)")
        for place in way { XCTAssertEqual(place.width, start.width, accuracy: 1, "\(name): the desktop's scale on the way") }
    }

    /// It goes from one place to another without turning back or overshooting.
    @MainActor
    private func checkMove(_ name: String, _ app: XCUIApplication, since count: Int, dismissing: Bool) throws {
        let way = try path(app).dropFirst(count - 1), start = try XCTUnwrap(way.first), end = try XCTUnwrap(way.last)
        print("KEYBOARD-SWAP \(name) on the way: \(way.map { "\($0.top.formatted())x\($0.width.formatted())" }.joined(separator: " "))")
        let isDown = end.top >= start.top
        for (one, next) in zip(way, way.dropFirst()) {
            XCTAssertTrue(isDown ? next.top >= one.top - 1 : next.top <= one.top + 1, "\(name): the desktop turns back on the way: \(way)")
        }
        // Only deliberately hiding the panel or opening it from Hidden exposes a different Fit area.
        // The default simulated display is 2560 × 1600. Its width is limited by whichever edge fits first.
        let width = try safeWindow(app).width
        XCTAssertEqual(dismissing ? end.width : start.width, width, accuracy: 1, name)
        for place in way {
            XCTAssertEqual(place.width, min(width, place.room * 2560 / 1600), accuracy: 1, "\(name): Fit on the way")
            if abs(start.width - end.width) <= 1 {
                XCTAssertEqual(place.width, start.width, accuracy: 1, "\(name): the desktop's scale on the way")
            }
        }
        for (one, next) in zip(way, way.dropFirst()) {
            XCTAssertTrue(dismissing ? next.width >= one.width - 1 : next.width <= one.width + 1, "\(name): scale turns back: \(way)")
        }
    }

    /// A test is of no use without the software keyboard, which a hardware one can keep away. Then the bar is at the
    /// bottom of the screen, by itself. If instead there is room under the bar, or if this test has already had a
    /// keyboard, it is the app or iOS that failed to show one.
    @MainActor
    private func requireKeyboard(_ app: XCUIApplication, _ name: String) throws {
        let keyboard = app.keyboards.firstMatch
        // With a hardware keyboard there can be one below the screen.
        let isShown = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            MainActor.assumeIsolated { keyboard.exists && keyboard.frame.intersection(app.windowFrame).height > 100 }
        }, object: nil)
        if XCTWaiter().wait(for: [isShown], timeout: 15) == .completed { return hasHadKeyboard = true }
        let bar = app.element("keyboard-accessory"), room = bar.exists ? app.windowFrame.maxY - bar.frame.maxY : .infinity
        let isKnownToBeSoftware = ProcessInfo.processInfo.environment["MINIBOOK_SOFTWARE_KEYBOARD"] == "1"
        let hasHardware = GCKeyboard.coalesced != nil && room < 100
        guard !hasHadKeyboard, !isKnownToBeSoftware, hasHardware else {
            XCTFail("\(name): no software keyboard came; the bar \(bar.exists ? "has \(Int(room)) points under it" : "is gone")")
            throw KeyboardIsMissing()
        }
        throw XCTSkip("GAP \(name): a hardware keyboard is connected and the bar is alone: Simulator › I/O › Keyboard")
    }

    private struct KeyboardIsMissing: Error {}

    @MainActor
    private func showKeyboard(_ app: XCUIApplication, _ name: String, from old: [String: CGFloat], within limit: CGFloat = 1) throws {
        let count = try path(app).count
        app.buttons["show-system-keyboard"].waitToExist().tap()
        app.buttons["accessory-dismiss"].waitToExist()
        try requireKeyboard(app, name)
        _ = try places(app, of: old.keys.filter { !$0.hasPrefix("desktop-") })
        try checkWay(name, app, since: count, within: limit)
    }

    @MainActor
    private func showTrackpad(_ app: XCUIApplication, _ name: String = "back") throws {
        var count = try path(app).count
        app.buttons["accessory-dismiss"].waitToExist().tap()
        XCTAssertTrue(app.buttons["accessory-dismiss"].waitForNonExistence(timeout: 5))
        app.buttons["show-trackpad"].waitToExist()
        try checkMove("\(name), keyboard dismissed", app, since: count, dismissing: true)
        count = try path(app).count
        app.buttons["show-trackpad"].tap()
        app.element("deck-trackpad").waitToExist()
        _ = try places(app)
        try checkMove("\(name), trackpad opened", app, since: count, dismissing: false)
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
        try showTrackpad(app)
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
        try showTrackpad(app)

        // Another session, which has only what this one kept in the app's own preferences.
        app.disconnectSession()
        app.buttons["computer-Studio Mac"].waitToExist().tap()
        app.remoteDisplay.waitToExist(30)
        let reopened = try places(app)
        try showKeyboard(app, "reopened", from: reopened, within: 1)
        try check("reopened", app, from: reopened, within: 1)

        // As the next launch reads it. A test's launch forgets, so that it is given the height.
        let window = app.windowFrame, shift = try XCTUnwrap(pad["modifier-shift"])
        let bottom = try safeWindow(app).bottom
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

    @MainActor
    func testTheKeyboardKeepsTheUsersZoom() throws {
        let app = try launch()
        try requireUpright(app)
        app.buttons["show-trackpad"].tap()
        XCTAssertTrue(app.element("deck-trackpad").waitForNonExistence(timeout: 5))
        let picture = app.element("remote-picture")
        let width = try safeWindow(app).width
        app.remoteDisplay.pinch(withScale: 2.5, velocity: 2)
        picture.waitForFrame("zoomed in") { $0.width > width + 1 }
        let zoomed = picture.frame.width
        XCTAssertGreaterThan(zoomed, width + 1)
        let count = try path(app).count
        app.buttons["show-system-keyboard"].waitToExist().tap()
        app.buttons["accessory-dismiss"].waitToExist()
        try requireKeyboard(app, "zoomed")
        _ = try places(app)
        XCTAssertEqual(picture.frame.width, zoomed, accuracy: 0.5)
        for place in try path(app).dropFirst(count - 1) {
            XCTAssertEqual(place.width, zoomed, accuracy: 1)
        }
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "0 key presses, 0 clicks"))
    }

    /// A session that opens with the keyboard asks iOS for it once. Asked again on the way, as when the keys above it
    /// change after all, iOS can give up on it. Here it is asked before the view has its size, when that can happen.
    @MainActor
    func testAKeyboardThatIsThereFromTheStartIsAskedForOnce() throws {
        let app = XCUIApplication.minibook(autoConnect: true, extra: ["-session.inputPanel", "systemKeyboard", "-MiniBookEarlyKeyboard", "-MiniBookDesktopPath"])
        app.remoteDisplay.waitToExist(30)
        try requireUpright(app)
        for name in ["restored", "restored again"] {
            app.buttons["accessory-dismiss"].waitToExist(20)
            try requireKeyboard(app, name)
            let value = try XCTUnwrap(app.remoteDisplay.value as? String)
            print("KEYBOARD-SWAP \(name): \(value.components(separatedBy: ", ").first { $0.hasSuffix(" reloads") } ?? value)")
            XCTAssertTrue(value.contains(", 0 reloads"), "\(name): \(value)")
            guard name == "restored" else { break }
            app.disconnectSession()
            app.buttons["computer-Studio Mac"].waitToExist().tap()
            app.remoteDisplay.waitToExist(30)
        }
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
        try showTrackpad(app)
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
        try showTrackpad(app)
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
        // The full map needs 150 points for the cards, 44 for actions, 96 for the pad and two 6-point gaps.
        let deck = app.element("input-deck").frame.height - CGFloat(try safeWindow(app).bottom) - 14
        let full = app.buttons["full-page"]
        XCTAssertEqual(full.exists, deck < 150 + 44 + 96 + 12, "only where the whole page does not fit")
        if full.exists {
            XCTAssertTrue(full.isHittable)
            full.tap()
            app.element("full-page-content").waitToExist()
            app.buttons["full-page-done"].waitToExist().tap()
            XCTAssertTrue(app.element("full-page-content").waitForNonExistence(timeout: 5))
            XCTAssertTrue(full.wait(for: \.isHittable, toEqual: true, timeout: 5))
        }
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
