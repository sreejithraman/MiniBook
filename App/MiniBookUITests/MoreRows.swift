// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// Finding, reading and choosing More's tiles.
///
/// A tile that is scrolled out of the panel still exists and can count as hittable, so only its frame says whether it
/// can be tapped.
@MainActor
extension XCUIApplication {
    /// Opens More from the toolbar, or leaves it open and goes back to its tiles.
    func openMoreRows(file: StaticString = #filePath, line: UInt = #line) {
        // One that is closing is still there for a moment.
        let panel = element("more-panel")
        if panel.exists, !panel.waitForNonExistence(timeout: 1) {
            if buttons["more-back"].exists { buttons["more-back"].tap() }
        } else {
            if !wait(5, until: { self.lookAtToolbar().has("more-menu") }) { showControls() }
            waitForToolbarAboveKeyboard(file: file, line: line)
            buttons["more-menu"].tapAtRest(file: file, line: line)
        }
        buttons["disconnect"].waitToExist(file: file, line: line)
        _ = settledTiles(file: file, line: line)
    }

    /// The toolbar follows iOS's keyboard a moment after that is in sight, and until then stands as still as at the end.
    private func waitForToolbarAboveKeyboard(file: StaticString, line: UInt) {
        let keyboard = keyboards.firstMatch
        guard keyboard.exists, keyboard.frame.width >= windowFrame.width - 1 else { return }
        let top = keyboard.frame.minY
        element("control-strip").waitForFrame("above the keyboard", file: file, line: line) { $0.maxY <= top + 1 }
    }

    /// Scrolls all of a tile into view.
    @discardableResult
    func moreRow(_ row: XCUIElement, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        var places: [Int] = []
        for _ in 0...40 {
            let area = settledTiles(file: file, line: line), frame = row.exists ? row.frame : nil
            if let frame, area.holds(frame) { return row }
            places.append(Int(frame?.minY ?? -1))
            drag(by: frame.map { area.midY - $0.midY } ?? -area.height, in: area)
        }
        XCTFail("\(row) is not among More's tiles: \(row.exists ? "\(row.frame)" : "it does not exist"), after drags at \(places)", file: file, line: line)
        return row
    }

    /// Nothing is tapped unless all of it is in view.
    func tapMoreRow(_ row: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        moreRow(row, file: file, line: line).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    /// Taps a tile that cannot be used, for what More says about it.
    func whyUnavailable(_ row: XCUIElement, file: StaticString = #filePath, line: UInt = #line) -> String {
        tapMoreRow(row, file: file, line: line)
        return element("more-reason").waitToExist(file: file, line: line).label
    }

    /// Scrolls towards the first tile (`true`) or the last one, by most of what is in view.
    func scrollMoreRows(back: Bool, file: StaticString = #filePath, line: UInt = #line) {
        let area = settledTiles(file: file, line: line)
        drag(by: back ? area.height : -area.height, in: area)
        _ = settledTiles(file: file, line: line)
    }

    /// Where a tile can be seen, once More has stopped opening or scrolling.
    private func settledTiles(file: StaticString, line: UInt) -> CGRect {
        var last: [CGRect] = []
        let deadline = Date().addingTimeInterval(15)
        repeat {
            let list = scrollViews["more-commands"].firstMatch
            if let look = try? list.snapshot() {
                let now = [look.frame] + look.children.flatMap { [$0.frame] + $0.children.map(\.frame) }
                if now == last { return look.frame }
                last = now
            }
            Thread.sleep(forTimeInterval: 0.15)
        } while Date() < deadline
        XCTFail("More is not open, or does not stay in place: \(last)", file: file, line: line)
        return .zero
    }

    /// Down for a positive `travel`, which goes back to the tiles before. Holds at the end to avoid coasting.
    private func drag(by travel: CGFloat, in area: CGRect) {
        guard area.height > 0 else { return }
        let most = area.height * 0.7, length = min(max(abs(travel), min(48, most)), most) * (travel < 0 ? -1 : 1)
        let start = scrollViews["more-commands"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(CGVector(dx: 0, dy: -length / 2))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: length)), withVelocity: .slow, thenHoldForDuration: 0.1)
    }
}

extension CGRect {
    /// All of `frame` is in here, but for rounding.
    fileprivate func holds(_ frame: CGRect) -> Bool {
        !frame.isEmpty && insetBy(dx: -1, dy: -1).contains(frame)
    }
}
