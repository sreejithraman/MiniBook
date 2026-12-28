// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Testing
@testable import MiniBookKit

@Suite struct TitlePanelStateTests {
    private typealias State = TitlePanelState<String>
    private static let all: Set<SessionTitleAction> = [.displays, .connection, .files]

    /// A panel on screen, and its number.
    private func opened(_ action: SessionTitleAction) -> (State, Int?) {
        var state = State()
        state.open(action)
        let number = state.hasAppeared(action)
        return (state, number)
    }

    @Test func aChoiceIsMadeOnceThePanelHasGone() {
        var (state, number) = opened(.files)
        state.close(choosing: "browse")
        #expect(state.shown == nil && state.isPresented, "still on its way out")
        #expect(state.hasGone(.files, opening: number) == "browse")
        #expect(!state.isPresented && state.hasGone(.files, opening: number) == nil)
    }

    /// The panel's control goes, and the system may say so before, after, or not at all.
    @Test(arguments: SessionTitleAction.allCases, [0, 1, 2])
    func nothingIsLeftWhenTheDesktopIsLost(action: SessionTitleAction, order: Int) {
        var (state, number) = opened(action)
        if order == 1 { #expect(state.hasGone(action, opening: number) == nil) }
        state.keepOnly([])
        #expect(!state.isPresented && state.shown == nil)
        if order == 2 { #expect(state.hasGone(action, opening: number) == nil) }
        state.keepOnly(Self.all)
        #expect(!state.isPresented && state.shown == nil, "it does not come back with the desktop")
    }

    @Test func whatWasChosenIsForgottenWhenTheDesktopIsLost() {
        var (state, number) = opened(.files)
        state.close(choosing: "send")
        state.keepOnly([])
        #expect(state.hasGone(.files, opening: number) == nil && !state.isPresented)
    }

    @Test func onlyThePanelOfALostDisplayGoes() {
        var (displays, _) = opened(.displays), (files, _) = opened(.files)
        displays.keepOnly([.connection, .files])
        files.keepOnly([.connection, .files])
        #expect(!displays.isPresented && files.shown == .files)
    }

    /// From one panel to another: the first goes after the second was opened.
    @Test func anotherPanelStaysOpenWhenTheFirstHasGone() {
        var (state, first) = opened(.files)
        state.close(choosing: "send")
        state.open(.connection)
        let second = state.hasAppeared(.connection)
        #expect(state.hasGone(.files, opening: first) == nil, "the later tap counts")
        #expect(state.shown == .connection && state.isPresented)
        state.close()
        #expect(state.hasGone(.connection, opening: second) == nil && !state.isPresented)
    }

    /// Under load the system tells seconds late that a panel has gone. The same one is open again by then.
    @Test func lateNewsOfAnEarlierOpeningLeavesTheNewOneAlone() {
        var (state, first) = opened(.files)
        state.close()
        state.open(.files)
        let second = state.hasAppeared(.files)
        #expect(first != second)
        #expect(state.hasGone(.files, opening: first) == nil)
        #expect(state.shown == .files && state.isPresented)
        state.close(choosing: "browse")
        #expect(state.hasGone(.files, opening: first) == nil && state.isPresented, "told twice")
        #expect(state.hasGone(.files, opening: second) == "browse" && !state.isPresented)
    }

    /// Both are closed before the first is told to have gone.
    @Test func aPanelIsPresentedUntilEveryOpeningHasGone() {
        var (state, first) = opened(.files)
        state.close()
        state.open(.files)
        let second = state.hasAppeared(.files)
        state.close(choosing: "browse")
        #expect(state.hasGone(.files, opening: first) == nil && state.isPresented)
        #expect(state.hasGone(.files, opening: second) == "browse" && !state.isPresented)
    }

    /// Opened again before it left, the system may keep the panel it has and tell of only one.
    @Test func anOpeningThatNeverCameUpGoesWithTheOneOnScreen() {
        var (state, first) = opened(.files)
        state.close()
        state.open(.files)
        state.close(choosing: "browse")
        #expect(state.hasGone(.files, opening: first) == "browse")
        #expect(!state.isPresented)
    }

    /// A tap beside always gets the desktop back in the end, but not while the panel is only slow to go. What was
    /// chosen there is given up with it, whatever becomes of the desktop before the late news.
    @Test(arguments: [nil, "send"] as [String?], [0, 1, 2])
    func aTapGivesUpAPanelThatNeverSaidItWent(choice: String?, losses: Int) {
        var (state, number) = opened(.files)
        let start = ContinuousClock.now
        if let choice { state.close(choosing: choice, at: start) } else { state.dismiss(at: start) }
        #expect(state.shown == nil && state.isPresented)
        state.dismiss(at: start + .milliseconds(1600))
        #expect(state.isPresented, "still on screen")
        var slow = state
        #expect(slow.hasGone(.files, opening: number) == choice && slow.hasGone(.files, opening: number) == nil, "in time")

        state.dismiss(at: start + .seconds(4))
        #expect(!state.isPresented)
        if losses > 0 { state.keepOnly([]) }
        if losses > 1 { state.keepOnly(Self.all) }
        #expect(state.hasGone(.files, opening: number) == nil && !state.isPresented)

        // A later choice counts, also where the system tells only of the panel that was given up.
        state.open(.files)
        state.close(choosing: "browse", at: start + .seconds(4))
        #expect(state.hasGone(.files, opening: number) == "browse" && state.hasGone(.files, opening: number) == nil)
    }

    @Test func aPanelThatGoesByItselfIsClosed() {
        var (state, number) = opened(.connection)
        #expect(state.hasGone(.connection, opening: number) == nil)
        #expect(!state.isPresented && state.shown == nil)
    }
}
