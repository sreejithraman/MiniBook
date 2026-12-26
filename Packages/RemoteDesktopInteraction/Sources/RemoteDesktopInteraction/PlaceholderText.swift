// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// The text the system keyboard is told is before the cursor.
///
/// Nobody knows what is there on the other computer, but the keyboard repeats a held Delete only while there
/// is text it can delete. So there is a placeholder: the same letters before the cursor at all times. What is
/// typed only moves the end of it along, so that the keyboard finds its own place again when dictation goes
/// back over what it typed. Offsets count characters from the start.
public struct PlaceholderText: Sendable {
    /// What to do on the other computer: delete backwards so many times, then type.
    public struct Edit: Equatable, Sendable {
        public var deletions = 0
        public var text = ""
    }

    /// More than a keyboard looks back over.
    static let length = 400
    /// Of the placeholder's words. A Delete held for long goes by words.
    static let wordLength = 4

    /// Positions from another cursor are never valid here, even at the same offset.
    public let id = UUID()
    /// The last input from this keyboard. Any other input may move the cursor.
    public var revision: Int?

    public mutating func synchronize(at revision: Int?) {
        guard self.revision != revision else { return }
        self = Self()
        self.revision = revision
    }

    private var typedCount = 0
    /// What an input method is still composing. It is sent once it is settled.
    private var marked = ""
    private var selected: Range<Int>?
    /// The length of the word that came whole, by sliding over its letters, if that was the last thing typed,
    /// and whether it brought the space before it.
    private var slidWord: (length: Int, hasSpace: Bool)?

    public init() {}

    /// Where what is settled ends. What is being composed comes after it.
    private var end: Int { Self.length + typedCount }
    public var count: Int { end + marked.count }
    public var selection: Range<Int> { selected ?? count..<count }
    public var markedRange: Range<Int>? { marked.isEmpty ? nil : end..<count }

    /// By the distance from the cursor. Right before it is always a letter: after a space, the keyboard would
    /// make a full stop of a second one.
    public func text(in range: Range<Int>) -> String {
        String(range.clamped(to: 0..<count).map { (count - 1 - $0) % (Self.wordLength + 1) == Self.wordLength ? " " : "x" })
    }

    /// Only what is right before the cursor can be selected, as the one on the other computer does not move,
    /// or anything in what is being composed, which is still here.
    public mutating func select(_ range: Range<Int>) {
        slidWord = nil
        let range = range.clamped(to: 0..<count)
        let isComposed = !marked.isEmpty && range.lowerBound >= end
        selected = isComposed || !range.isEmpty && range.upperBound == count ? range : nil
    }

    /// Never in place of a selection, which nobody can see.
    public mutating func insert(_ text: String) -> Edit {
        slidWord = marked.isEmpty && text.count > 1 && Self.isWord(text) ? (text.count, text.first == " ") : nil
        (marked, selected) = ("", nil)
        typedCount += text.count
        return Edit(text: text)
    }

    public mutating func delete() -> Edit {
        guard marked.isEmpty else {
            let range = selection.clamped(to: end..<count)
            let from = range.isEmpty ? max(end, range.lowerBound - 1) : range.lowerBound
            let start = marked.index(marked.startIndex, offsetBy: from - end)
            marked.removeSubrange(start..<marked.index(start, offsetBy: range.upperBound - from))
            mark(marked, selecting: from - end..<from - end)
            return Edit()
        }
        defer { (selected, slidWord) = (nil, nil) }
        return remove(selected?.count ?? 1)
    }

    /// Nil where it cannot be done: with something behind it, or in place of what was not typed here. What is
    /// being composed is replaced as a whole.
    ///
    /// After a slid word the keyboard offers others like it. It looks for the word before the cursor, does not
    /// find it, and puts the chosen one behind it. `corrects` says that such a word goes in its place.
    public mutating func replace(_ range: Range<Int>, with text: String, corrects: Bool = false) -> Edit? {
        var range = range
        if corrects, range.isEmpty, range.upperBound == end, let slidWord, Self.isWord(text), slidWord.hasSpace == (text.first == " ") {
            range = end - slidWord.length..<end
        }
        if range == markedRange { return insert(text) }
        guard marked.isEmpty, range.upperBound == end, range.lowerBound >= (text.isEmpty ? 0 : Self.length) else { return nil }
        let deletions = remove(range.count).deletions
        return Edit(deletions: deletions, text: insert(text).text)
    }

    /// `selection` counts from the start of the text. Without one, the cursor is at its end.
    public mutating func mark(_ text: String, selecting selection: Range<Int>? = nil) {
        (marked, slidWord) = (text, nil)
        selected = text.isEmpty ? nil : selection.map { end + $0.lowerBound..<end + $0.upperBound }
    }

    /// The composed text is as it should be.
    public mutating func unmark() -> Edit {
        marked.isEmpty ? Edit() : insert(marked)
    }

    /// With or without the space before it that sliding adds.
    private static func isWord(_ text: String) -> Bool {
        let word = text.first == " " ? text.dropFirst() : text[...]
        return !word.isEmpty && word.allSatisfy { $0.isLetter || $0 == "'" || $0 == "’" || $0 == "-" }
    }

    private mutating func remove(_ count: Int) -> Edit {
        typedCount = max(0, typedCount - count)
        return Edit(deletions: count)
    }
}
