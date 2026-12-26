// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

/// The text the system keyboard is told is before the cursor.
///
/// Nobody knows what is there on the other computer, but the keyboard repeats a held Delete only while it can
/// read text to delete, and dictation goes back to what it typed. So there is something made up, which is never
/// sent, and after it what was typed here. Offsets count characters from the start of the made-up text.
public struct TypedText: Sendable {
    /// What to do on the other computer: delete backwards so many times, then type.
    public struct Edit: Equatable, Sendable {
        public var deletions = 0
        public var text = ""

        public init(deletions: Int = 0, text: String = "") {
            (self.deletions, self.text) = (deletions, text)
        }
    }

    /// Short words, since a Delete held for long goes by words.
    static let madeUp = Array(String(repeating: " xxxx", count: 80))
    /// More than dictation goes back over at once.
    static let limit = 2000

    private var typed: [Character] = []
    /// What an input method is still composing. It is sent once it is settled.
    private var marked: [Character] = []
    private var selected: Range<Int>?

    public init() {}

    public var count: Int { Self.madeUp.count + typed.count + marked.count }
    public var selection: Range<Int> { selected ?? count..<count }
    public var markedRange: Range<Int>? { marked.isEmpty ? nil : count - marked.count..<count }

    /// Spaces at the end read as a letter: the keyboard makes a full stop of a second space after a word.
    public func text(in range: Range<Int>) -> String {
        let all = Self.madeUp + typed + marked
        let end = all.lastIndex { $0 != " " }.map { $0 + 1 } ?? 0
        return String(range.clamped(to: 0..<all.count).map { $0 < end ? all[$0] : "x" })
    }

    /// A cursor elsewhere is not taken up, as the one on the other computer does not move.
    public mutating func select(_ range: Range<Int>) {
        let range = range.clamped(to: 0..<count)
        selected = range.isEmpty ? nil : range
    }

    public mutating func insert(_ text: String) -> Edit {
        marked = []
        defer { selected = nil }
        if let selected, let edit = replace(selected, with: text) { return edit }
        if typed.count > Self.limit { typed = [] }
        typed += Array(text)
        return Edit(text: text)
    }

    public mutating func delete() -> Edit {
        defer { selected = nil }
        if !marked.isEmpty {
            marked.removeLast()
            return Edit()
        }
        return replace(selected ?? count - 1..<count, with: "") ?? Edit(deletions: 1)
    }

    /// Nil where it would have to type again what was made up, or put something else in its place.
    public mutating func replace(_ range: Range<Int>, with text: String) -> Edit? {
        let known = Self.madeUp.count, end = known + typed.count
        let range = range.clamped(to: 0..<end)
        guard range.lowerBound >= known || (text.isEmpty && range.upperBound == end) else { return nil }
        let rest = range.upperBound < end ? Array(typed[(range.upperBound - known)...]) : []
        typed = Array(typed.prefix(max(0, range.lowerBound - known))) + Array(text) + rest
        return Edit(deletions: end - range.lowerBound, text: text + String(rest))
    }

    public mutating func mark(_ text: String) {
        marked = Array(text)
        selected = nil
    }

    /// The composed text is as it should be.
    public mutating func unmark() -> Edit {
        let text = String(marked)
        return text.isEmpty ? Edit() : insert(text)
    }
}
