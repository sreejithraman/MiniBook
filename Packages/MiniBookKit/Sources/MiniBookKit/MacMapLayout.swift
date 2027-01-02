// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

public import RemoteDesktopInteraction

/// How the cards of a Mac's Spaces share the one row they have on the Apps page, and where on a card its windows
/// can be tapped.
///
/// All of them are in view while they are wide enough to read. Beyond that they are on pages beside each other,
/// with the edge of the next in view.
public struct MacMapLayout: Sendable, Hashable {
    /// Of a page.
    public var columns: Int
    public var card: ViewSize
    public var pages: Int
    public var pageWidth: Double

    public static let spacing = WorkspaceMapLayout.spacing
    public static let rowSpacing = WorkspaceMapLayout.rowSpacing
    /// The least size of anything to tap.
    public static let target = 44.0
    /// The least that shows which windows are on a Space.
    public static let minimumCard = ViewSize(width: 104, height: 64)
    /// The row, where there is room: a card with a window's target above its foot.
    public static let rowHeight = 2 * target
    /// The least in view of the page beside this one.
    public static let peek = 20.0

    public init(spaces count: Int, in size: ViewSize) {
        let count = max(1, count), height = max(1, size.height)
        func card(_ columns: Int, in width: Double) -> ViewSize {
            let width = max(1, (width - Self.spacing * Double(columns - 1)) / Double(columns))
            return ViewSize(width: min(width, height * 1.8), height: min(height, width / 1.1))
        }
        // By the room for each: a low row has narrow cards however few there are.
        if count == 1 || (size.width + Self.spacing) / Double(count) - Self.spacing >= Self.minimumCard.width {
            (columns, self.card, pages, pageWidth) = (count, card(count, in: size.width), 1, size.width)
            return
        }
        let width = max(1, size.width - Self.peek - Self.spacing)
        columns = max(1, Int((width + Self.spacing) / (Self.minimumCard.width + Self.spacing)))
        pages = (count + columns - 1) / columns
        self.card = card(columns, in: width)
        // No wider than its cards, which would keep the next page's out of view.
        pageWidth = self.card.width * Double(columns) + Self.spacing * Double(columns - 1)
    }

    /// The places of the Spaces on a page.
    public func places(onPage page: Int, spaces count: Int) -> Range<Int> {
        min(page * columns, count)..<min((page + 1) * columns, count)
    }

    public func page(of place: Int) -> Int { place / columns }

    /// The height of the Spaces, and of the apps with their names under them where there is room for a few rows, above
    /// the page's keys in a deck this tall. The trackpad has the rest. `nil` where no Space would be big enough to tap.
    public static func height(inDeckOf deck: Double) -> Double? {
        let below = WorkspaceMapLayout.actionsHeight + rowSpacing
        let room = deck - WorkspaceMapLayout.minimumTrackpad - rowSpacing - below
        guard room >= target else { return nil }
        let withApps = min(room, deck * 0.62 - below)
        return withApps > 300 ? min(withApps, rowHeight + rowSpacing + mostApps) : min(room, rowHeight)
    }

    /// Three rows of them.
    private static let mostApps = 234.0

    /// Of that height, what the apps have.
    public static func appsHeight(of height: Double) -> Double { max(0, height - rowHeight - rowSpacing) }

    /// Where a card's windows can be tapped, as squares ``target`` points wide.
    public struct Targets: Sendable, Hashable {
        /// The top left of one for each of the first windows, in order.
        public var origins: [ViewPoint] = []
        /// That of the button for the rest.
        public var more: ViewPoint?

        public init() {}
    }

    /// As near the middle of their windows as they can be without touching. None on a card too small
    /// for them, where the whole card is the Space's. The foot of a card always is.
    public static func targets(for windows: [ViewRect], on display: ViewSize, in card: ViewSize) -> Targets {
        let columns = Int(card.width / target), rows = Int((card.height - target) / target)
        guard columns > 0, rows > 0, !windows.isEmpty, display.width > 0, display.height > 0 else { return Targets() }
        let cell = ViewSize(width: card.width / Double(columns), height: (card.height - target) / Double(rows))
        var spots = (0..<(columns * rows)).map { ViewPoint(x: Double($0 % columns) * cell.width, y: Double($0 / columns) * cell.height) }
        let more = windows.count > spots.count ? spots.removeLast() : nil
        let centres = windows.prefix(spots.count).map { ViewPoint(x: $0.midX / display.width * card.width, y: $0.midY / display.height * card.height) }
        func distance(_ index: Int, _ spot: ViewPoint) -> Double {
            let x = spot.x + cell.width / 2 - centres[index].x, y = spot.y + cell.height / 2 - centres[index].y
            return x * x + y * y
        }
        // Any of them, then swapped for as long as that brings targets nearer. Each swap does, so it ends.
        var isNearer = true
        while isNearer {
            isNearer = false
            for a in centres.indices {
                for b in spots.indices where b != a {
                    let other = b < centres.count
                    let now = distance(a, spots[a]) + (other ? distance(b, spots[b]) : 0)
                    if distance(a, spots[b]) + (other ? distance(b, spots[a]) : 0) < now - 0.01 {
                        spots.swapAt(a, b)
                        isNearer = true
                    }
                }
            }
        }
        var targets = Targets()
        targets.more = more
        targets.origins = centres.indices.map { index in
            let spot = spots[index], centre = centres[index]
            return ViewPoint(
                x: min(max(centre.x - target / 2, spot.x), spot.x + cell.width - target),
                y: min(max(centre.y - target / 2, spot.y), spot.y + cell.height - target)
            )
        }
        return targets
    }
}

/// The page of the map with the Space on screen, and when the map turns to it by itself.
public struct MacMapPaging: Sendable, Hashable {
    /// The Space shown on the display that the map follows.
    public var space: MacMap.Space.ID?
    public var layout: MacMapLayout
    public var page: Int

    public init(space: MacMap.Space.ID?, layout: MacMapLayout, page: Int) {
        self.space = space
        self.layout = layout
        self.page = page
    }

    public enum Turn: Sendable, Hashable {
        case now(isAnimated: Bool)
        case afterScrolling
    }

    /// `nil` where the page stays. Under a finger, or on its way from one, it does whatever the Mac shows by
    /// then: somebody is looking for another Space. So it does once they turned to it, until another Space is
    /// on screen: one more on another display is no reason. Pages of another size have to be lined up again.
    public func turn(from old: Self, isScrolling: Bool, isTurnedByHand: Bool) -> Turn? {
        let isSameSize = old.layout.card == layout.card && old.layout.columns == layout.columns
        if isScrolling { return isSameSize ? nil : .afterScrolling }
        if isTurnedByHand, isSameSize, old.space == space { return nil }
        return .now(isAnimated: old != self && old.layout == layout)
    }
}
