// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

import Testing
@testable import RemoteDesktopInteraction

struct PlaceholderTextTests {
    @Test func thereIsAlwaysTextToDelete() {
        var text = PlaceholderText()
        for _ in 0..<500 { #expect(text.delete() == .init(deletions: 1)) }
        #expect(text.count == PlaceholderText.length && text.selection == text.count..<text.count)
        #expect(text.text(in: text.count - 9..<text.count) == "xxxx xxxx")
    }

    /// Whatever has been typed, deleted or composed.
    @Test func theTextBeforeTheCursorIsAlwaysTheSame() {
        var text = PlaceholderText()
        func before(_ count: Int) -> String { text.text(in: text.count - count..<text.count) }
        let start = before(300)
        for typed in ["p", "word 1", "  ", "é", "👨‍👩‍👧", "日本", "\n"] {
            #expect(text.insert(typed) == .init(text: typed))
            #expect(before(300) == start)
        }
        _ = text.delete()
        #expect(before(300) == start)
        text.mark("nihao")
        #expect(before(300) == start)
        _ = text.unmark()
        #expect(before(300) == start && Set(text.text(in: 0..<text.count)) == ["x", " "])
    }

    @Test func aSelectedWordIsDeletedByItsLength() {
        var text = PlaceholderText()
        text.select(text.count - 4..<text.count)
        #expect(text.delete() == .init(deletions: 4))
        // Away from the cursor there is nothing to select.
        text.select(0..<5)
        #expect(text.selection == text.count..<text.count && text.delete() == .init(deletions: 1))
        // What is typed never goes in its place.
        text.select(0..<text.count)
        #expect(text.insert("a") == .init(text: "a") && text.delete() == .init(deletions: 1))
    }

    @Test func onlyTypingAtTheSameCursorCanBeReplacedOrDeletedAsASelection() {
        var text = PlaceholderText()
        text.synchronize(at: 1)
        let original = text.id
        _ = text.insert("first")
        text.revision = 2
        text.select(text.count - 5..<text.count)
        text.synchronize(at: 2)
        #expect(text.id == original && text.selection.count == 5)
        text.synchronize(at: 3)
        #expect(text.id != original && text.selection.isEmpty)
        #expect(text.delete() == .init(deletions: 1))
        _ = text.insert("x")
        #expect(text.replace(text.count - 2..<text.count, with: "y") == nil)
        text.mark("かな")
        text.synchronize(at: 4)
        #expect(text.markedRange == nil && text.unmark() == .init())
    }

    @Test func dictationCanGoBackOverWhatItTyped() {
        var text = PlaceholderText()
        let start = text.count
        _ = text.insert("their dog")
        #expect(text.replace(start..<text.count, with: "there, dog") == .init(deletions: 9, text: "there, dog"))
        #expect(text.count == start + 10)
        #expect(text.replace(text.count - 4..<text.count, with: "") == .init(deletions: 4))
        #expect(text.replace(text.count..<text.count, with: "!") == .init(text: "!"))
        // With something behind it, or in place of what was not typed here.
        #expect(text.replace(start..<start + 5, with: "their") == nil && text.replace(start - 1..<text.count, with: "a") == nil)
    }

    @Test func anotherWordGoesInPlaceOfTheSlidOne() {
        var text = PlaceholderText()
        func choose(_ word: String) -> PlaceholderText.Edit? {
            text.replace(text.count..<text.count, with: word, corrects: true)
        }
        _ = text.insert(" put")
        #expect(choose(" pot") == .init(deletions: 4, text: " pot"))
        #expect(choose(" pout") == .init(deletions: 4, text: " pout"))
        _ = text.insert(" ")
        #expect(choose(" pit") == .init(text: " pit"))
        // The first word has no space before it, and another behind it would have.
        _ = text.insert("put")
        #expect(choose(" pot") == .init(text: " pot"))
        _ = text.insert("put")
        #expect(choose("pot") == .init(deletions: 3, text: "pot"))
        // Nor was it slid if it was composed, is one letter or several words, or after a Delete.
        text.mark("nihao")
        _ = text.insert("你好")
        #expect(choose("吗") == .init(text: "吗"))
        for typed in ["a", "two words", "\n"] {
            _ = text.insert(typed)
            #expect(choose(" pot") == .init(text: " pot"))
        }
        _ = text.delete()
        #expect(choose(" pot") == .init(text: " pot"))
        #expect(text.replace(text.count..<text.count, with: " more") == .init(text: " more"))
    }

    @Test func composedTextIsSentOnceItIsSettled() {
        var text = PlaceholderText()
        text.mark("ni")
        #expect(text.markedRange == text.count - 2..<text.count)
        #expect(text.delete() == .init())
        #expect(text.unmark() == .init(text: "n") && text.markedRange == nil)
        text.mark("hao")
        #expect(text.insert("好") == .init(text: "好") && text.unmark() == .init())
        // Changed where its own cursor is, or as a whole.
        text.mark("abc", selecting: 1..<1)
        #expect(text.selection == text.count - 2..<text.count - 2)
        #expect(text.delete() == .init() && text.unmark() == .init(text: "bc"))
        text.mark("abcd", selecting: 1..<3)
        #expect(text.delete() == .init() && text.unmark() == .init(text: "ad"))
        text.mark("abcd", selecting: 2..<2)
        #expect(text.delete() == .init() && text.selection == text.count - 2..<text.count - 2)
        #expect(text.delete() == .init() && text.unmark() == .init(text: "cd"))
        text.mark("abc")
        text.select(text.count - 3..<text.count - 2)
        #expect(text.delete() == .init() && text.unmark() == .init(text: "bc"))
        text.mark("nihao")
        #expect(text.markedRange.flatMap { text.replace($0, with: "你好") } == .init(text: "你好") && text.unmark() == .init())
        text.mark("a")
        text.mark("")
        #expect(text.markedRange == nil && text.unmark() == .init())
    }
}
