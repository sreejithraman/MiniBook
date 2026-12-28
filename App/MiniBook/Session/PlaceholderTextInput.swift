// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import RemoteDesktopInteraction
import UIKit

/// What the system keyboard asks a view with text for, answered from ``PlaceholderText``. Without it a held
/// Delete deletes once. Nothing of the placeholder is drawn, so no place on screen has text.
extension InputCaptureView: UITextInput {
    private final class Position: UITextPosition {
        let offset: Int
        let document: UUID
        init(_ offset: Int, in document: UUID) { self.offset = offset; self.document = document }
    }

    private final class Span: UITextRange {
        let range: Range<Int>
        let document: UUID
        init(_ range: Range<Int>, in document: UUID) { self.range = range; self.document = document }
        override var start: UITextPosition { Position(range.lowerBound, in: document) }
        override var end: UITextPosition { Position(range.upperBound, in: document) }
        override var isEmpty: Bool { range.isEmpty }
    }

    private func offset(_ position: UITextPosition) -> Int { (position as? Position)?.offset ?? placeholder.count }

    private func current(_ range: UITextRange?) -> Range<Int>? {
        guard let span = range as? Span, span.document == placeholder.id else { return nil }
        return span.range
    }

    func text(in range: UITextRange) -> String? {
        current(range).map { placeholder.text(in: $0) }
    }

    func replace(_ range: UITextRange, withText text: String) {
        guard !refusesKeys, let range = current(range) else { return }
        let completes = range == placeholder.markedRange
        // Dictation adds words, and never swaps the last one without saying which.
        guard let edit = placeholder.replace(range, with: text, corrects: textInputMode?.primaryLanguage != "dictation") else { return }
        send(edit, completingComposition: completes)
    }

    var selectedTextRange: UITextRange? {
        get { Span(placeholder.selection, in: placeholder.id) }
        set { if let range = current(newValue) { placeholder.select(range) } }
    }

    var markedTextRange: UITextRange? { placeholder.markedRange.map { Span($0, in: placeholder.id) } }
    var markedTextStyle: [NSAttributedString.Key: Any]? {
        get { nil }
        set {}
    }
    func setMarkedText(_ markedText: String?, selectedRange: NSRange) {
        guard !refusesKeys else { return }
        let text = markedText ?? ""
        if !text.isEmpty { session?.beginComposingText() }
        let selection = Range(selectedRange, in: text).map { text.distance(from: text.startIndex, to: $0.lowerBound)..<text.distance(from: text.startIndex, to: $0.upperBound) }
        placeholder.mark(text, selecting: selection)
    }

    func unmarkText() { send(placeholder.unmark(), completingComposition: true) }

    var beginningOfDocument: UITextPosition { Position(0, in: placeholder.id) }
    var endOfDocument: UITextPosition { Position(placeholder.count, in: placeholder.id) }

    func textRange(from fromPosition: UITextPosition, to toPosition: UITextPosition) -> UITextRange? {
        guard (fromPosition as? Position)?.document == placeholder.id, (toPosition as? Position)?.document == placeholder.id else { return nil }
        let (from, to) = (offset(fromPosition), offset(toPosition))
        return Span(min(from, to)..<max(from, to), in: placeholder.id)
    }

    func position(from position: UITextPosition, offset distance: Int) -> UITextPosition? {
        guard (position as? Position)?.document == placeholder.id else { return nil }
        let (target, overflow) = offset(position).addingReportingOverflow(distance)
        return !overflow && (0...placeholder.count).contains(target) ? Position(target, in: placeholder.id) : nil
    }

    func position(from position: UITextPosition, in direction: UITextLayoutDirection, offset distance: Int) -> UITextPosition? {
        guard distance != .min else { return nil }
        return self.position(from: position, offset: direction == .left || direction == .up ? -distance : distance)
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
