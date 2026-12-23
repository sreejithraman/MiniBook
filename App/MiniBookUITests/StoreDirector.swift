// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// Not a test: takes direction from `Scripts/store-assets.sh direct`, one line at a time, so that a
/// person or a script can bring the real app to a picture against a real computer without building
/// again for each. Opt-in: skips itself unless `MINIBOOK_STORE_STAGE` names a folder.
///
/// The folder holds `cue` (the next line, removed once taken) and `reply` (what came of it). Both
/// begin with the cue's number. Passwords come from the runner's environment and never pass through
/// the folder.
final class StoreDirector: XCTestCase {
    @MainActor
    func testDirect() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let stage = environment["MINIBOOK_STORE_STAGE"] else { throw XCTSkip("run through Scripts/store-assets.sh direct") }
        continueAfterFailure = true
        let app = XCUIApplication()
        let folder = URL(fileURLWithPath: stage)
        let cue = folder.appending(path: "cue"), reply = folder.appending(path: "reply")
        func answer(_ number: String, _ text: String) {
            try? "\(number)\t\(Self.redacted(text, environment))".write(to: reply, atomically: true, encoding: .utf8)
        }
        var idle = Date(), last: String?
        while last == nil, Date().timeIntervalSince(idle) < 1800 {
            guard let line = try? String(contentsOf: cue, encoding: .utf8) else {
                Thread.sleep(forTimeInterval: 0.1)
                continue
            }
            try? FileManager.default.removeItem(at: cue)
            idle = Date()
            let words = line.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard words.count > 1 else { continue }
            if words[1] == "end" {
                last = words[0]
            } else {
                answer(words[0], perform(Array(words.dropFirst()), app, environment))
            }
        }
        XCUIDevice.shared.orientation = .portrait
        app.terminate()
        if let last { answer(last, "ended") }
    }

    private static let secrets = ["MINIBOOK_TEST_PASSWORD", "MINIBOOK_TEST_HOST", "MINIBOOK_TEST_USER"]

    /// What the app shows can have the computer's address and account in it.
    private static func redacted(_ answer: String, _ environment: [String: String]) -> String {
        secrets.compactMap { environment[$0] }.filter { !$0.isEmpty }.sorted { $0.count > $1.count }
            .reduce(answer) { $0.replacingOccurrences(of: $1, with: "•••") }
    }

    private enum Number: String { case fraction, seconds, scale, place }

    /// Whether a cue begins with a name, and the numbers that follow. A last one can be left out where
    /// it says so. The other cues take any words.
    private static let forms: [String: (named: Bool, numbers: [Number], canOmitLast: Bool)] = [
        "tap": (true, [], false), "hold": (true, [.seconds], true), "slide": (true, [.fraction, .fraction, .seconds], false),
        "secret": (true, [], false), "field": (true, [.place], true), "panel": (true, [], false), "more": (true, [], false),
        "turn": (true, [], false), "await": (true, [.seconds], true), "value": (true, [], false),
        "point": (false, [.fraction, .fraction], false), "display": (false, [.fraction, .fraction], false),
        "drag": (false, [.fraction, .fraction, .fraction, .fraction], false), "pinch": (false, [.scale], false),
        "wait": (false, [.seconds], true), "front": (false, [], false), "tree": (false, [], false),
    ]

    private static func number(_ text: String, _ kind: Number) -> Double? {
        guard let value = Double(text) else { return nil }
        let fits = switch kind {
        case .fraction: (0...1).contains(value)
        case .seconds: (0...600).contains(value)
        case .scale: (0.1...10).contains(value)
        case .place: (0...100).contains(value) && value == value.rounded()
        }
        return fits ? value : nil
    }

    @MainActor
    private func perform(_ words: [String], _ app: XCUIApplication, _ environment: [String: String]) -> String {
        let command = words[0], rest = Array(words.dropFirst())
        var name = "", numbers: [Double] = []
        // XCTest ends the run over an argument it can't use.
        if let form = Self.forms[command] {
            if form.named {
                guard let first = rest.first, !first.isEmpty else { return "\(command) needs a name" }
                name = first
            }
            let given = rest.dropFirst(form.named ? 1 : 0)
            numbers = zip(given, form.numbers).compactMap { Self.number($0, $1) }
            let isWhole = given.count == form.numbers.count || form.canOmitLast && given.count == form.numbers.count - 1
            guard isWhole, numbers.count == given.count else { return "\(command) takes \(form.numbers.isEmpty ? "no numbers" : form.numbers.map(\.rawValue).joined(separator: ", "))" }
        }
        func find(_ name: String) -> XCUIElement {
            let byIdentifier = app.element(name)
            return byIdentifier.exists ? byIdentifier : app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", name)).firstMatch
        }
        // The app's own frame can keep another scene's size, so fractions are of its window. Some of
        // its windows can be empty.
        func point(_ x: Double, _ y: Double, in element: XCUIElement? = nil) -> XCUICoordinate {
            let window = app.windows.allElementsBoundByIndex.first { !$0.frame.isEmpty } ?? app.windows.firstMatch
            return (element ?? window).coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
        }
        // Typing with nothing focused ends the run, so say so instead.
        func type(_ text: String, secretly: Bool = false) -> String {
            let focused = app.descendants(matching: .any).matching(NSPredicate(format: "hasKeyboardFocus == true")).firstMatch
            guard focused.waitForExistence(timeout: 3) else { return "nothing focused" }
            guard !secretly || focused.elementType == .secureTextField else { return "not a password field" }
            focused.typeText(text)
            return "done"
        }
        switch command {
        case "launch":
            app.launchArguments = rest
            app.launch()
        case "front": app.activate()
        case "tap":
            let element = find(name)
            guard element.waitForExistence(timeout: 10) else { return "missing \(name)" }
            element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        case "hold":
            let element = find(name)
            guard element.waitForExistence(timeout: 10) else { return "missing \(name)" }
            element.press(forDuration: numbers.first ?? 1)
        case "slide":
            // From one element to a point, and the finger stays there: the picture is taken meanwhile.
            let element = find(name)
            guard element.waitForExistence(timeout: 10) else { return "missing \(name)" }
            element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(forDuration: 0.4, thenDragTo: point(numbers[0], numbers[1]), withVelocity: .slow, thenHoldForDuration: numbers[2])
        case "point": point(numbers[0], numbers[1]).tap()
        case "display": point(numbers[0], numbers[1], in: app.remoteDisplay).tap()
        case "drag":
            point(numbers[0], numbers[1]).press(forDuration: 0.1, thenDragTo: point(numbers[2], numbers[3]))
        case "pinch":
            // Above 1 zooms in. The desktop's own zoom keeps what is in the middle there.
            app.remoteDisplay.pinch(withScale: numbers[0], velocity: numbers[0] > 1 ? 0.5 : -0.5)
        case "type": return type(rest.joined(separator: "\t"))
        case "secret":
            guard Self.secrets.contains(name), let secret = environment[name], !secret.isEmpty else { return "no \(name)" }
            return type(secret, secretly: name == "MINIBOOK_TEST_PASSWORD")
        case "field":
            // A text field by its label, the last one of that name unless a place is given.
            let fields = app.descendants(matching: .any).matching(NSPredicate(
                format: "label == %@ AND (elementType == %d OR elementType == %d)", name,
                XCUIElement.ElementType.textField.rawValue, XCUIElement.ElementType.secureTextField.rawValue
            ))
            let field = fields.element(boundBy: numbers.first.map { Int($0) } ?? max(fields.count - 1, 0))
            guard field.exists else { return "missing \(name)" }
            field.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)).tap()
        case "panel":
            guard ["System Keyboard", "Trackpad", "Hidden"].contains(name) else { return "unknown panel \(name)" }
            app.showInputPanel(name)
        case "more":
            app.showControls()
            app.buttons["more-menu"].tap()
            // Its test helper fails the test when the item isn't there. Here that is only an answer.
            let options = XCTExpectedFailure.Options()
            options.isStrict = false
            let item = XCTExpectFailure("an item to look for", options: options) { app.menuItem(name) }
            guard item.exists, item.isHittable else { return "missing \(name)" }
            item.tap()
        case "turn":
            let ways: [String: UIDeviceOrientation] = ["portrait": .portrait, "landscape": .landscapeLeft, "right": .landscapeRight]
            guard let way = ways[name] else { return "turn takes portrait, landscape or right" }
            XCUIDevice.shared.orientation = way
        case "wait": Thread.sleep(forTimeInterval: numbers.first ?? 1)
        case "await":
            guard find(name).waitForExistence(timeout: numbers.first ?? 30) else { return "missing \(name)" }
        case "tree": return app.debugDescription
        case "value":
            let element = find(name)
            return element.exists ? "\(element.value ?? "")" : "missing \(name)"
        default: return "unknown \(command)"
        }
        return "done"
    }
}
