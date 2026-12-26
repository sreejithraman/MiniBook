// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

import Testing
@testable import RemoteDesktopInteraction

struct TypedTextTests {
    @Test func thereIsAlwaysTextToDelete() {
        var text = TypedText()
        for _ in 0..<500 { #expect(text.delete() == .init(deletions: 1)) }
        #expect(!text.text(in: 0..<text.count).isEmpty && text.selection == text.count..<text.count)
    }

    @Test func aSelectedWordIsDeletedByItsLength() {
        var text = TypedText()
        #expect(text.insert("ls foo") == .init(text: "ls foo"))
        text.select(text.count - 3..<text.count)
        #expect(text.delete() == .init(deletions: 3))
        #expect(text.text(in: text.count - 3..<text.count) == "lsx")
        text.select(0..<0)
        #expect(text.selection == text.count..<text.count)
    }

    @Test func dictationCanGoBackOverWhatItTyped() {
        var text = TypedText()
        _ = text.insert("their dog")
        let start = text.count - 9
        #expect(text.replace(start..<start + 5, with: "there") == .init(deletions: 9, text: "there dog"))
        #expect(text.text(in: start..<text.count) == "there dog")
    }

    @Test func whatIsMadeUpIsNeverTyped() {
        var text = TypedText()
        _ = text.insert("a")
        #expect(text.replace(0..<3, with: "b") == nil)
        text.select(0..<text.count)
        #expect(text.insert("c") == .init(text: "c"))
    }

    /// Or the keyboard types a full stop for two spaces.
    @Test func spacesAtTheEndAreNotSeen() {
        var text = TypedText()
        _ = text.insert("cd  ")
        #expect(text.text(in: text.count - 4..<text.count) == "cdxx")
    }

    @Test func composedTextIsSentOnceItIsSettled() {
        var text = TypedText()
        text.mark("ni")
        #expect(text.markedRange == text.count - 2..<text.count)
        #expect(text.delete() == .init())
        #expect(text.unmark() == .init(text: "n") && text.markedRange == nil)
        text.mark("hao")
        #expect(text.insert("好") == .init(text: "好") && text.unmark() == .init())
    }
}
