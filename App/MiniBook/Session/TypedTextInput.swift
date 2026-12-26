// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import RemoteDesktopInteraction
import UIKit

/// What the system keyboard asks a view with text for, answered from ``TypedText``. Without it a held Delete
/// deletes once. Nothing of it is drawn, so no place on screen has text.
extension InputCaptureView: UITextInput {
    private final class Position: UITextPosition {
        let offset: Int
        init(_ offset: Int) { self.offset = offset }
    }

    private final class Span: UITextRange {
        let range: Range<Int>
        init(_ range: Range<Int>) { self.range = range }
        override var start: UITextPosition { Position(range.lowerBound) }
        override var end: UITextPosition { Position(range.upperBound) }
        override var isEmpty: Bool { range.isEmpty }
    }

    private func offset(_ position: UITextPosition) -> Int { (position as? Position)?.offset ?? typedText.count }

    func text(in range: UITextRange) -> String? {
        (range as? Span).map { typedText.text(in: $0.range) }
    }

    func replace(_ range: UITextRange, withText text: String) {
        guard let range = (range as? Span)?.range, let edit = typedText.replace(range, with: text) else { return }
        send(edit)
    }

    var selectedTextRange: UITextRange? {
        get { Span(typedText.selection) }
        set { if let range = (newValue as? Span)?.range { typedText.select(range) } }
    }

    var markedTextRange: UITextRange? { typedText.markedRange.map(Span.init) }
    var markedTextStyle: [NSAttributedString.Key: Any]? {
        get { nil }
        set {}
    }
    func setMarkedText(_ markedText: String?, selectedRange: NSRange) { typedText.mark(markedText ?? "") }
    func unmarkText() { send(typedText.unmark()) }

    var beginningOfDocument: UITextPosition { Position(0) }
    var endOfDocument: UITextPosition { Position(typedText.count) }

    func textRange(from fromPosition: UITextPosition, to toPosition: UITextPosition) -> UITextRange? {
        let (from, to) = (offset(fromPosition), offset(toPosition))
        return Span(min(from, to)..<max(from, to))
    }

    func position(from position: UITextPosition, offset distance: Int) -> UITextPosition? {
        let target = offset(position) + distance
        return (0...typedText.count).contains(target) ? Position(target) : nil
    }

    func position(from position: UITextPosition, in direction: UITextLayoutDirection, offset distance: Int) -> UITextPosition? {
        self.position(from: position, offset: direction == .left || direction == .up ? -distance : distance)
    }

    func compare(_ position: UITextPosition, to other: UITextPosition) -> ComparisonResult {
        let (one, two) = (offset(position), offset(other))
        return one < two ? .orderedAscending : one > two ? .orderedDescending : .orderedSame
    }

    func offset(from: UITextPosition, to toPosition: UITextPosition) -> Int { offset(toPosition) - offset(from) }

    func position(within range: UITextRange, farthestIn direction: UITextLayoutDirection) -> UITextPosition? {
        direction == .left || direction == .up ? range.start : range.end
    }

    func characterRange(byExtending position: UITextPosition, in direction: UITextLayoutDirection) -> UITextRange? {
        self.position(from: position, in: direction, offset: 1).flatMap { textRange(from: position, to: $0) }
    }

    func baseWritingDirection(for position: UITextPosition, in direction: UITextStorageDirection) -> NSWritingDirection { .natural }
    func setBaseWritingDirection(_ writingDirection: NSWritingDirection, for range: UITextRange) {}
    func firstRect(for range: UITextRange) -> CGRect { .zero }
    func caretRect(for position: UITextPosition) -> CGRect { .zero }
    func selectionRects(for range: UITextRange) -> [UITextSelectionRect] { [] }
    func closestPosition(to point: CGPoint) -> UITextPosition? { endOfDocument }
    func closestPosition(to point: CGPoint, within range: UITextRange) -> UITextPosition? { range.end }
    func characterRange(at point: CGPoint) -> UITextRange? { nil }
}

/// A view with text takes the Pencil's strokes for handwriting. Here they are for the desktop.
extension InputCaptureView: UIScribbleInteractionDelegate {
    func scribbleInteraction(_ interaction: UIScribbleInteraction, shouldBeginAt location: CGPoint) -> Bool { false }
}
