// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// Not a test: takes direction from `Scripts/store-assets.sh direct`, one line at a time, so that a
/// person or a script can bring the real app to a picture against a real computer without building
/// again for each. Opt-in: skips itself unless `MINIBOOK_STORE_STAGE` names a folder.
///
/// The folder holds `cue` (the next line, removed once taken) and `reply` (what came of it).
/// Passwords come from the runner's environment and never pass through the folder.
final class StoreDirector: XCTestCase {
    @MainActor
    func testDirect() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let stage = environment["MINIBOOK_STORE_STAGE"] else { throw XCTSkip("run through Scripts/store-assets.sh direct") }
        continueAfterFailure = true
        let app = XCUIApplication()
        let folder = URL(fileURLWithPath: stage)
        let cue = folder.appending(path: "cue"), reply = folder.appending(path: "reply")
        try? "ready".write(to: reply, atomically: true, encoding: .utf8)
        var idle = Date()
        while Date().timeIntervalSince(idle) < 1800 {
            guard let line = try? String(contentsOf: cue, encoding: .utf8) else {
                Thread.sleep(forTimeInterval: 0.1)
                continue
            }
            try? FileManager.default.removeItem(at: cue)
            idle = Date()
            let words = line.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            if words.first == "end" { break }
            let answer = perform(words, app, environment)
            try? answer.write(to: reply, atomically: true, encoding: .utf8)
        }
        XCUIDevice.shared.orientation = .portrait
        app.terminate()
        try? "ended".write(to: reply, atomically: true, encoding: .utf8)
    }

    @MainActor
    private func perform(_ line: [String], _ app: XCUIApplication, _ environment: [String: String]) -> String {
        let command = line.first ?? "", rest = Array(line.dropFirst())
        let numbers = rest.compactMap(Double.init)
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
        func type(_ text: String) -> String {
            let focused = app.descendants(matching: .any).matching(NSPredicate(format: "hasKeyboardFocus == true")).firstMatch
            guard focused.waitForExistence(timeout: 3) else { return "nothing focused" }
            app.typeText(text)
            return "done"
        }
        // What is missing would end the run.
        let words = ["tap": 1, "hold": 1, "slide": 1, "secret": 1, "field": 1, "panel": 1, "more": 1, "turn": 1, "await": 1, "value": 1]
        let places = ["slide": 3, "point": 2, "display": 2, "drag": 4, "pinch": 1]
        guard rest.count >= words[command] ?? 0, numbers.count >= places[command] ?? 0 else { return "\(command) needs more" }
        switch command {
        case "launch":
            app.launchArguments = rest
            app.launch()
        case "front": app.activate()
        case "tap":
            let element = find(rest[0])
            guard element.waitForExistence(timeout: 10) else { return "missing \(rest[0])" }
            element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        case "hold":
            let element = find(rest[0])
            guard element.waitForExistence(timeout: 10) else { return "missing \(rest[0])" }
            element.press(forDuration: numbers.last ?? 1)
        case "slide":
            // From one element to a point, and the finger stays there: the picture is taken meanwhile.
            let element = find(rest[0])
            guard element.waitForExistence(timeout: 10) else { return "missing \(rest[0])" }
            element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(forDuration: 0.4, thenDragTo: point(numbers[0], numbers[1]), withVelocity: .slow, thenHoldForDuration: numbers[2])
        case "point":
            point(numbers[0], numbers[1]).tap()
        case "display": point(numbers[0], numbers[1], in: app.remoteDisplay).tap()
        case "drag":
            point(numbers[0], numbers[1]).press(forDuration: 0.1, thenDragTo: point(numbers[2], numbers[3]))
        case "pinch":
            // Above 1 zooms in. The desktop's own zoom keeps what is in the middle there.
            app.remoteDisplay.pinch(withScale: numbers[0], velocity: numbers[0] > 1 ? 0.5 : -0.5)
        case "type": return type(rest.joined(separator: "\t"))
        case "secret": return type(environment[rest[0]] ?? "")
        case "field":
            // A text field by its label, the last one of that name unless a place is given.
            let fields = app.descendants(matching: .any).matching(NSPredicate(
                format: "label == %@ AND (elementType == %d OR elementType == %d)", rest[0],
                XCUIElement.ElementType.textField.rawValue, XCUIElement.ElementType.secureTextField.rawValue
            ))
            let field = fields.element(boundBy: numbers.last.map(Int.init) ?? max(fields.count - 1, 0))
            guard field.exists else { return "missing \(rest[0])" }
            field.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)).tap()
        case "panel": app.showInputPanel(rest[0])
        case "more":
            app.showControls()
            app.buttons["more-menu"].tap()
            let item = app.menuItem(rest[0])
            guard item.waitForExistence(timeout: 5) else { return "missing \(rest[0])" }
            item.tap()
        case "turn": XCUIDevice.shared.orientation = rest[0] == "landscape" ? .landscapeLeft : rest[0] == "right" ? .landscapeRight : .portrait
        case "wait": Thread.sleep(forTimeInterval: numbers.first ?? 1)
        case "await":
            guard find(rest[0]).waitForExistence(timeout: numbers.first ?? 30) else { return "missing \(rest[0])" }
        case "tree": return app.debugDescription
        case "value":
            let element = find(rest[0])
            return element.exists ? "\(element.value ?? "")" : "missing \(rest[0])"
        default: return "unknown \(command)"
        }
        return "done"
    }
}
