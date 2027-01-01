// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

/// How wide the workspaces are in the row above the keys or the trackpad, and where the row rests when they do not
/// all fit. Offsets are from the row's leading edge.
public struct WorkspaceRowLayout: Sendable, Hashable {
    /// Of the workspace on screen, which shows its windows, and of each of the others.
    public let current, other: Double
    /// They do not all fit. Then every width is a whole number of ``step``s less a gap, and about half a step more than
    /// a whole number of them is in view: wherever the row rests, part of the next workspace shows that there is more.
    public let scrolls: Bool

    /// Between two of them, as between two keys.
    public static let spacing = DeckLayout.keySpacing
    /// Between the row and what is below it, more than between two rows of keys.
    public static let gapBelow = 11.0
    public static let leastWidth = 44.0
    /// The narrowest that still says which window is there beside the number, and for several windows.
    static let leastCurrent = 112.0, leastCurrentForSeveral = 140.0
    /// While there is room, the current one is this much wider than the others.
    static let currentShare = 1.7

    /// In the current workspace: its number with the padding beside it, and the menu of the windows that have no button.
    public static let label = 32.0, more = 40.0
    static let window = 68.0

    /// How many of the current workspace's windows have a button of their own. The others are in the menu, and all of them
    /// where not even one button fits beside it.
    public static func windowButtons(for windows: Int, in width: Double) -> Int {
        let room = width - label - 6
        guard windows > 1, Double(windows) * window > room else { return windows }
        // The least that the menu has always left for one.
        return room - more < leastWindow ? 0 : max(1, Int((room - more) / window))
    }
    static let leastWindow = 44.0

    private let width: Double
    private let count: Int
    private let currentIndex: Int?
    /// From one workspace to the next, and how many of these the current one takes.
    private let step: Double
    private let span: Int
    /// The part of a step in view beyond the whole ones, and how many whole ones there are.
    private let part: Double
    private let shown: Int

    /// `currentIndex`: `nil` while it is not known, or is not one of these. `windows`: how many are on it.
    public init(width: Double, count: Int, currentIndex: Int?, windows: Int = 1) {
        let gap = Self.spacing, others = Double(count - (currentIndex == nil ? 0 : 1))
        self.width = width
        self.count = count
        self.currentIndex = currentIndex
        let rest = width - gap * Double(count - 1)
        let least = currentIndex == nil ? 0 : windows > 1 ? Self.leastCurrentForSeveral : Self.leastCurrent
        if rest - least >= others * Self.leastWidth {
            let share = rest / (others + Self.currentShare)
            // A name for each window, as far as the others can spare it.
            let wanted = max(Self.currentShare * share, 40 + 96 * Double(windows), least)
            current = currentIndex == nil ? 0 : others == 0 ? rest : min(wanted, rest - others * Self.leastWidth)
            other = others == 0 ? 0 : (rest - current) / others
            scrolls = false
            step = 0
            span = 0
            part = 0
            shown = 0
        } else {
            func fitted(leastPart: Double) -> (shown: Int, part: Double, step: Double, span: Int) {
                let steps = width / (Self.leastWidth + gap), shown = max(1, Int(steps - leastPart))
                let part = min(0.5, max(leastPart, steps - Double(shown))), step = width / (Double(shown) + part)
                // Several windows need the room more than the numbers beside them do.
                let most = windows > 1 ? shown : max(min(2, shown), shown - 1)
                return (shown, part, step, currentIndex == nil ? 1 : min(Int(((Self.leastCurrentForSeveral + gap) / step).rounded(.up)), most))
            }
            var fit = fitted(leastPart: 1.0 / 3)
            // Each side then has only half of that part.
            if fit.span == fit.shown { fit = fitted(leastPart: 0.5) }
            (shown, part, step, span) = fit
            other = step - gap
            current = currentIndex == nil ? 0 : Double(span) * step - gap
            scrolls = true
        }
    }

    /// The last offset, with the end of the row in view.
    public var end: Double {
        scrolls ? max(0, Double(count - 1 + span) * step - Self.spacing - width) : 0
    }

    /// The nearest offset to `offset` with part of a workspace at each edge that has more behind it.
    public func rest(near offset: Double) -> Double {
        guard scrolls, offset > 0, offset < end else { return min(max(0, offset), end) }
        // As much of one at both edges: most of it, or little where the current one needs the room.
        let first = (span < shown ? (1 - part) / 2 : 1 - part / 2) * step - Self.spacing / 2
        let inside = first + ((offset - first) / step).rounded() * step
        return [0, inside, end].filter { (0...end).contains($0) }.min { abs($0 - offset) < abs($1 - offset) } ?? 0
    }

    /// Where the current workspace is all in view, as near the middle as the ends allow.
    public var offsetOfCurrent: Double? {
        guard scrolls, let currentIndex else { return nil }
        let start = Double(currentIndex) * step
        let rest = rest(near: start + current / 2 - width / 2)
        // Between an end and the first place inside, the nearest may cut it off.
        return [rest, self.rest(near: rest - step), self.rest(near: rest + step)]
            .first { $0 <= start + 0.01 && start + current <= $0 + width + 0.01 } ?? min(max(0, start + current / 2 - width / 2), end)
    }
}
