// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

/// Which of the title bar's panels is open, from its opening until it has gone from the screen, and what was
/// chosen in it meanwhile.
///
/// A panel closes for many reasons, and the system reports them in no fixed order: a tap outside, a choice, or
/// the control it hangs from going away. Whatever comes first, nothing is left behind. That a panel has gone can
/// be told seconds later, when the same one is open again, so each opening is counted for itself.
public struct TitlePanelState<Choice: Sendable>: Sendable {
    private struct Opening: Sendable {
        let number: Int
        let action: SessionTitleAction
        var hasAppeared = false
        var closedAt: ContinuousClock.Instant?
    }

    /// The last may be open. The others are closed, but possibly still on screen.
    private var openings: [Opening] = []
    private var count = 0
    /// Done once the panel has gone: nothing can be presented over it.
    private var choice: (number: Int, choice: Choice)?
    /// A panel that has not said that it has gone after this long never will.
    static var patience: Duration { .seconds(3) }

    public init() {}

    /// The panel to show.
    public var shown: SessionTitleAction? { openings.last.flatMap { $0.closedAt == nil ? $0.action : nil } }

    /// A panel is on screen, opening and closing included.
    public var isPresented: Bool { !openings.isEmpty }

    public mutating func open(_ action: SessionTitleAction) {
        guard shown != action else { return }
        close()
        choice = nil
        count += 1
        openings.append(Opening(number: count, action: action))
    }

    public mutating func close(choosing choice: Choice? = nil, at now: ContinuousClock.Instant = .now) {
        guard shown != nil, let last = openings.indices.last else { return }
        openings[last].closedAt = now
        self.choice = choice.map { (openings[last].number, $0) }
    }

    /// A tap beside the panel. One that was closed long ago and never said that it has gone is given up.
    public mutating func dismiss(at now: ContinuousClock.Instant = .now) {
        if shown == nil {
            openings.removeAll { $0.closedAt.map { now - $0 > Self.patience } ?? false }
        } else {
            close(at: now)
        }
    }

    /// The panel is on screen. Returns the opening's number, for ``hasGone(_:opening:)``.
    public mutating func hasAppeared(_ action: SessionTitleAction) -> Int? {
        guard let index = openings.lastIndex(where: { $0.action == action }) else { return nil }
        openings[index].hasAppeared = true
        return openings[index].number
    }

    /// The panel has gone from the screen. Returns what was chosen in it, once.
    public mutating func hasGone(_ action: SessionTitleAction, opening number: Int?) -> Choice? {
        // One that closed before it came up says nothing for itself: it was on screen in the one that has gone now.
        let gone = openings.filter { $0.number == number || $0.action == action && !$0.hasAppeared && $0.closedAt != nil }.map(\.number)
        openings.removeAll { gone.contains($0.number) }
        guard shown == nil, let choice, choice.number == number || gone.contains(choice.number) else { return nil }
        self.choice = nil
        return choice.choice
    }

    /// Only these still have a control. The panel of any other goes with it, and so does what was chosen there.
    public mutating func keepOnly(_ actions: Set<SessionTitleAction>) {
        let lost = openings.filter { !actions.contains($0.action) }.map(\.number)
        openings.removeAll { lost.contains($0.number) }
        if let choice, lost.contains(choice.number) { self.choice = nil }
    }
}
