// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// Finding, reading and choosing More's rows, in a phone's sheet and in an iPad's popover.
///
/// The rows run on under More's title and under its footer, where they still exist and count as hittable, and
/// where a tap lands on Disconnect instead. So only a row's frame says whether it can be tapped. The list is dragged
/// by coordinates of what is on screen: in a popover XCTest finds no visible part of the scroll view, and does not
/// swipe it.
@MainActor
extension XCUIApplication {
    /// Opens More from the toolbar, or leaves it open and goes back to its first page.
    func openMoreRows(file: StaticString = #filePath, line: UInt = #line) {
        if element("more-sheet").exists, !buttons["disconnect"].exists {
            buttons["BackButton"].firstMatch.waitToExist(file: file, line: line).tap()
        } else if !buttons["disconnect"].exists {
            if !buttons["more-menu"].waitForExistence(timeout: 5) { showControls() }
            buttons["more-menu"].waitToExist(file: file, line: line).tap()
        }
        buttons["disconnect"].waitToExist(file: file, line: line)
        _ = settledMoreArea(file: file, line: line)
    }

    /// Scrolls all of a row between More's title and its footer. A dimmed row can be read here too: whether it can be
    /// used is for the test to say.
    @discardableResult
    func moreRow(_ row: XCUIElement, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        var places: [Int] = []
        for attempt in 0...40 {
            // A drag can open the sheet to its full height or scroll, so what there is room for is read again.
            let layout = settledMoreArea(file: file, line: line)
            let area = layout.visible
            let frame = row.exists ? row.settledFrame() : nil
            if let frame, area.holds(frame) { return row }
            places.append(Int(frame?.minY ?? -1))
            // A phone folded like a laptop has room for a row or two, which takes more drags.
            guard attempt < (area.height < 320 ? 40 : 12) else { break }
            let travel: CGFloat = if let frame, frame.minY < area.minY {
                // Just into view: any further, and a sheet at its top would come down with the finger.
                area.minY - frame.minY + 24
            } else if let frame {
                area.midY - frame.midY
            } else {
                -area.height
            }
            // On a short laptop pane a flick can carry the row past both edges on alternating drags.
            dragMoreRows(by: travel, in: layout, precise: area.height < 320 && frame != nil)
        }
        XCTFail("\(row) is not between More's title and its footer: \(row.exists ? "\(row.frame)" : "it does not exist"), after drags at \(places)", file: file, line: line)
        return row
    }

    /// Chooses a row, or the `control` in it. Nothing is tapped unless all of it is in view and it can be used.
    func tapMoreRow(_ row: XCUIElement, control: XCUIElement? = nil, file: StaticString = #filePath, line: UInt = #line) {
        moreRow(row, file: file, line: line)
        let target = control ?? row
        let area = settledMoreArea(file: file, line: line).visible
        guard target.exists, target.isEnabled, area.holds(target.frame) else {
            XCTFail("\(target) cannot be tapped in \(area): \(target.exists ? "\(target.frame)" : "it does not exist")", file: file, line: line)
            return
        }
        target.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    /// Scrolls towards the first row (`true`) or the last one, by most of what is in view.
    func scrollMoreRows(back: Bool, file: StaticString = #filePath, line: UInt = #line) {
        let layout = settledMoreArea(file: file, line: line)
        dragMoreRows(by: back ? layout.visible.height : -layout.visible.height, in: layout)
        _ = settledMoreArea(file: file, line: line)
    }

    private struct MoreArea: Equatable {
        let visible: CGRect
        let list: CGRect
        let footer: CGRect
        let close: CGRect
    }

    /// Where a row can be seen and tapped: in the list, under the title bar and above Disconnect.
    private func moreArea() -> MoreArea? {
        // One look, so that all the frames are of the same moment.
        guard let more = try? element("more-sheet").snapshot() else { return nil }
        func first(_ isIt: (XCUIElementSnapshot) -> Bool, in part: XCUIElementSnapshot) -> XCUIElementSnapshot? {
            if isIt(part) { return part }
            for child in part.children { if let found = first(isIt, in: child) { return found } }
            return nil
        }
        guard let list = first({ $0.identifier == "more-commands" }, in: more)?.frame,
              let title = first({ $0.identifier == "close-more" }, in: more)?.frame,
              let footer = first({ $0.identifier == "disconnect" }, in: more)?.frame else { return nil }
        let bar = first({ $0.elementType == .navigationBar }, in: more)?.frame
        let top = max(list.minY, title.maxY, bar?.maxY ?? 0)
        let area = CGRect(x: list.minX, y: top, width: list.width, height: min(list.maxY, footer.minY) - top)
        guard area.height > 0, area.width > 0 else { return nil }
        return MoreArea(visible: area, list: list, footer: footer, close: title)
    }

    /// Once More has stopped opening, growing or scrolling.
    private func settledMoreArea(file: StaticString, line: UInt) -> MoreArea {
        var last: MoreArea?
        var attempts = 0
        var needsConfirmation: Bool
        let deadline = Date().addingTimeInterval(10)
        repeat {
            attempts += 1
            let now = moreArea()
            if let now, now == last { return now }
            // A single snapshot can take the entire wait. Give the first usable area one comparison.
            needsConfirmation = last == nil && now != nil
            last = now
            Thread.sleep(forTimeInterval: 0.15)
        } while attempts < 2 || needsConfirmation || Date() < deadline
        XCTFail("More is not open, or does not stay in place: \(last.map { "\($0)" } ?? "none")", file: file, line: line)
        return MoreArea(visible: .zero, list: .zero, footer: .zero, close: .zero)
    }

    /// Down for a positive `travel`, which goes back to the rows before. Hold at the end to avoid coasting.
    private func dragMoreRows(by travel: CGFloat, in layout: MoreArea, precise: Bool = false) {
        let area = layout.visible
        guard area.height > 0 else { return }
        let most = area.height * (precise ? 0.5 : 0.7)
        let length = min(max(abs(travel), min(48, most)), most) * (travel < 0 ? -1 : 1)
        // Measure from More itself because a sideways Duo can report an upright app frame.
        // The list can include a popover's arrow. Disconnect shares the cards' 16 pt inset.
        // Start halfway through that padding so a slow drag cannot activate a row.
        let origin = layout.close.origin
        let x = max(area.minX + 8, layout.footer.minX - 8)
        let from = CGPoint(x: x, y: area.midY - length / 2)
        XCTContext.runActivity(named: "More drag: list \(layout.list), footer \(layout.footer), close \(origin), from \(from), dy \(length)") { _ in }
        let start = buttons["close-more"].coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: from.x - origin.x, dy: from.y - origin.y))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: length)),
                    withVelocity: precise ? .slow : .default, thenHoldForDuration: 0.1)
    }
}

@MainActor
extension XCUIElement {
    /// Its frame once two looks agree, or the last one.
    fileprivate func settledFrame() -> CGRect {
        var last = frame
        for _ in 0..<20 {
            Thread.sleep(forTimeInterval: 0.1)
            let now = frame
            if now == last { return now }
            last = now
        }
        return last
    }
}

extension CGRect {
    /// All of `frame` is in here, but for rounding.
    fileprivate func holds(_ frame: CGRect) -> Bool {
        !frame.isEmpty && insetBy(dx: -1, dy: -1).contains(frame)
    }
}
