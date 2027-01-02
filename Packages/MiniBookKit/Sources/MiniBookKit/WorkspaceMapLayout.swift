// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

public import RemoteDesktopInteraction

/// Where each workspace's card is on the laptop deck's map, and the windows on it.
///
/// All the cards are always in view, in the order of their numbers, so that a window can be dragged to any
/// of them: up to six in a row where there is width for them, otherwise in two. The workspaces with windows
/// have the room, the current one the most with its windows side by side, and an empty one is only as large
/// as a finger needs it. Full View held upright has more rows instead of narrow cards.
public struct WorkspaceMapLayout: Sendable, Hashable {
    public struct Card: Sendable, Hashable, Identifiable {
        public var workspace: Int
        public var frame: ViewRect
        public var id: Int { workspace }
    }

    /// Where a card's windows are, in the card's own coordinates.
    public struct Tiles: Sendable, Hashable {
        /// One for each window shown, in order.
        public var frames: [ViewRect]
        /// The place of the button for the windows that do not fit: the last one, or beside the
        /// card's number where there is only one.
        public var more: ViewRect?
    }

    public private(set) var cards: [Card] = []

    public static let spacing = 8.0
    /// Between the cards, the buttons under them and the trackpad.
    public static let rowSpacing = 6.0
    /// The buttons under the cards.
    public static let actionsHeight = 44.0
    /// The least trackpad to leave under the buttons.
    static let minimumTrackpad = 96.0
    /// Two rows of cards, each with room for one window above another.
    static let mostHeight = 214.0
    /// Two rows of cards whose windows can each be tapped, one in each.
    static let leastWorkspaces = 2 * (headerHeight + 44 + padding) + spacing
    /// Under the workspaces the trackpad has this much, or down to ``DeckLayout/minimumPadHeight`` where the cards need it.
    static let workspacesTrackpad = 80.0
    /// The least height worth showing a Mac's apps at.
    public static let minimumHeight = 150.0
    /// The row of a card with its number.
    public static let headerHeight = 30.0
    static let padding = 5.0
    static let tileSpacing = 4.0
    static let longestRow = 6
    /// The current workspace's width, as a multiple of the others'.
    static let currentWidth = 1.9
    /// The least size that can be tapped and dragged, and still show a name.
    static let minimumTile = ViewSize(width: 64, height: 32)
    /// The size of an empty card, except beside those with windows and with other empty ones, whose height or width it
    /// has: enough to tap, and to drop a window on.
    public static let emptySide = 44.0
    /// How wide a card can use its room: the current one with two windows beside each other, and another's name.
    private static let usefulWidth = (current: 240.0, other: 120.0)
    /// The rows are as long as each other unless the workspaces with windows get this much more room from others.
    private static let worthMoving = 1.3
    /// The room a card's header keeps for its number.
    public static let numberWidth = 36.0
    /// The least width of the button for more windows in the header.
    static let moreWidth = 28.0
    /// The room for the sign of a workspace's layout after its number.
    public static let layoutWidth = 14.0

    /// The upper limit before adding any spare height below the desktop.
    static let highestInADeck = leastWorkspaces + DeckLayout.minimumPadHeight + rowSpacing

    /// The height of an Omarchy desktop's workspaces on a deck this tall. On a short one they and their buttons have all of
    /// it, without a trackpad. `nil` where not even those fit.
    public static func workspacesHeight(inDeckOf height: Double) -> Double? {
        let room = height - actionsHeight - rowSpacing
        guard room >= leastWorkspaces else { return nil }
        let beside = room - rowSpacing
        guard beside - DeckLayout.minimumPadHeight >= leastWorkspaces else { return room }
        return min(mostHeight, max(leastWorkspaces, beside - workspacesTrackpad))
    }

    /// The same on a deck that is `spare` taller than it has to be. The trackpad has that, or the workspaces where there is none:
    /// under them it would be too low to use, and come and go as the desktop is zoomed.
    public static func workspacesHeight(inDeckOf height: Double, spare: Double) -> Double? {
        workspacesHeight(inDeckOf: height).map { $0 + actionsHeight + rowSpacing < height ? $0 : $0 + spare }
    }

    /// The height of a Mac's apps on a deck this tall, or `nil` where there is no room for them with
    /// their buttons and a trackpad.
    public static func cardsHeight(inDeckOf height: Double) -> Double? {
        height >= minimumDeckHeight ? min(mostHeight, height - belowCards) : nil
    }

    static let minimumDeckHeight = minimumHeight + belowCards
    private static let belowCards = actionsHeight + minimumTrackpad + 2 * rowSpacing

    /// - Parameter empty: Those without windows. The current one is as large as if it had some: it is lit, and may have the
    ///   button for the windows put away.
    public init(workspaces: [Int], current: Int?, empty: Set<Int> = [], in size: ViewSize, inDeck: Bool = false) {
        guard !workspaces.isEmpty, size.width > 0, size.height > 0 else { return }
        if !inDeck, size.height > Self.highestInADeck, size.height > size.width, let rows = Self.tallRows(of: workspaces, empty: empty, in: size) {
            cards = Self.cards(in: rows, widest: nil, small: empty, of: size)
            return
        }
        // Room for a window's name in every card.
        let least = Self.minimumTile.width + 2 * Self.padding
        let equal = (size.width - Self.spacing * Double(workspaces.count - 1)) / (Double(workspaces.count - 1) + Self.currentWidth)
        let widest = current.flatMap { empty.contains($0) ? nil : $0 }
        // Alone with their like they share the room.
        let small = workspaces.allSatisfy(empty.contains) ? [] : empty.subtracting([current].compactMap(\.self))
        func arranged(_ first: Int) -> [Card] {
            Self.cards(in: [workspaces.prefix(first), workspaces.dropFirst(first)].filter { !$0.isEmpty }, widest: widest, small: small, of: size)
        }
        if workspaces.count == 1 || workspaces.count <= Self.longestRow && equal >= least {
            cards = arranged(workspaces.count)
            return
        }
        let half = (workspaces.count + 1) / 2
        cards = arranged(half)
        guard !small.isEmpty else { return }
        func room(_ cards: [Card]) -> Double {
            cards.filter { !small.contains($0.workspace) }.reduce(0) {
                $0 + min($1.frame.width, $1.workspace == widest ? Self.usefulWidth.current : Self.usefulWidth.other) * $1.frame.height
            }
        }
        var most = room(cards) * Self.worthMoving
        // From the middle outwards: of two as good, the one that moves less.
        for first in (1..<workspaces.count).sorted(by: { abs($0 - half) < abs($1 - half) }) {
            let longest = Double(max(first, workspaces.count - first))
            guard longest * (Self.emptySide + Self.spacing) - Self.spacing <= size.width else { continue }
            let other = arranged(first)
            if room(other) > most + 0.01 { (cards, most) = (other, room(other)) }
        }
    }

    /// The workspaces with windows above each other, or from four on two in a row, as large as each other whichever is
    /// current. The empty ones are in low rows between them, or a single one is beside others that would otherwise need a row more.
    /// `nil` where it is too low for that, or there are no windows.
    private static func tallRows(of workspaces: [Int], empty: Set<Int>, in size: ViewSize) -> [ArraySlice<Int>]? {
        let count = workspaces.count { !empty.contains($0) }
        guard count > 0 else { return nil }
        /// How many rows have windows, how many empty cards are in those, and how many rows there are: the fewer the better.
        typealias Cost = (full: Int, beside: Int, rows: Int)
        func cost(of row: ArraySlice<Int>, most: Int) -> Cost? {
            let small = row.count(where: empty.contains), full = row.count - small
            let room = size.width - spacing * Double(row.count - 1)
            if full == 0 {
                // Any of them can become current and need the button for windows put away.
                return room / Double(small) >= numberWidth + awayWidth ? (0, 0, 1) : nil
            }
            return full <= most && small <= 1 && (room - emptySide * Double(small)) / Double(full) >= minimumTile.width + 2 * padding ? (1, small, 1) : nil
        }
        var fallback: [ArraySlice<Int>]?
        for most in (count < 4 ? 1 : 2)...max(2, count) {
            // Keep the best arrangement at each height. A preferred prefix with separate empty rows
            // can leave too little room for the last workspaces.
            typealias Plan = (cost: Cost, rows: [ArraySlice<Int>])
            var best: [[Double: Plan]] = [[0: ((0, 0, 0), [])]]
            for end in 1...workspaces.count {
                var choices: [Double: Plan] = [:]
                for start in 0..<end {
                    let numbers = workspaces[start..<end]
                    guard let row = cost(of: numbers, most: most) else { continue }
                    let height = row.full == 0 ? emptySide : headerHeight + 44 + padding
                    for (used, before) in best[start] {
                        let total = used + (start == 0 ? 0 : spacing) + height
                        let sum = (before.cost.full + row.full, before.cost.beside + row.beside, before.cost.rows + 1)
                        if let existing = choices[total], existing.cost < sum { continue }
                        choices[total] = (sum, before.rows + [numbers])
                    }
                }
                best.append(choices)
            }
            let plans = best[workspaces.count]
            guard let preferred = plans.min(by: { $0.value.cost < $1.value.cost }) else { continue }
            if preferred.key <= size.height { return preferred.value.rows }
            // Preserve the usual rows whenever they fit, even if that means trying more cards across.
            if fallback == nil {
                fallback = plans.filter { $0.key <= size.height }.values.min { $0.cost < $1.cost }?.rows
            }
        }
        return fallback
    }

    private static func cards(in rows: [ArraySlice<Int>], widest: Int?, small: Set<Int>, of size: ViewSize) -> [Card] {
        let height = size.height - spacing * Double(rows.count - 1)
        let areSmall = rows.map { $0.allSatisfy(small.contains) }
        let low = min(emptySide, height / Double(rows.count)), rest = height - low * Double(areSmall.count { $0 })
        var cards: [Card] = [], y = 0.0
        for (numbers, isSmall) in zip(rows, areSmall) {
            let height = isSmall ? low : rest / Double(areSmall.count { !$0 })
            let gap = min(spacing, size.width / (2 * Double(numbers.count)))
            var x = 0.0
            for (number, width) in zip(numbers, widths(of: numbers, widest: widest, small: small, in: size.width - gap * Double(numbers.count - 1))) {
                cards.append(Card(workspace: number, frame: ViewRect(x: x, y: y, width: width, height: height)))
                x += width + gap
            }
            y += height + spacing
        }
        return cards
    }

    private static func widths(of numbers: ArraySlice<Int>, widest: Int?, small: Set<Int>, in width: Double) -> [Double] {
        let full = numbers.filter { !small.contains($0) }
        // Alone with their like, empty cards share the row.
        let equal = width / Double(numbers.count)
        guard !full.isEmpty, equal > emptySide else { return numbers.map { _ in equal } }
        let rest = width - emptySide * Double(numbers.count - full.count)
        let others = Double(full.filter { $0 != widest }.count)
        // Where it is narrow, only what the others can spare.
        let currentWidth = min(max((rest - minimumTile.width * others) / minimumTile.width, 1), currentWidth)
        let each = rest / (others + (full.contains { $0 == widest } ? currentWidth : 0))
        return numbers.map { small.contains($0) ? emptySide : $0 == widest ? each * currentWidth : each }
    }

    /// The workspace a window on its way over the map goes to. A small card is reached from the gaps around it too, which
    /// otherwise belong to nobody.
    public func dropTarget(at point: ViewPoint) -> Int? {
        workspace(at: point) ?? cards.first {
            let frame = $0.frame, reach = Self.spacing / 2
            return min(frame.width, frame.height) <= Self.emptySide && point.x >= frame.minX - reach && point.x <= frame.maxX + reach
                && point.y >= frame.minY - reach && point.y <= frame.maxY + reach
        }?.workspace
    }

    /// The workspace whose card is here.
    public func workspace(at point: ViewPoint) -> Int? {
        cards.first { $0.frame.contains(point) }?.workspace
    }

    /// Whether a card this wide has room for its layout's sign, beside the button for more windows.
    public static func hasRoomForLayout(in width: Double, windows: Int, headerReserve: Double = 0) -> Bool {
        width - numberWidth - headerReserve - layoutWidth >= (windows > 1 ? moreWidth : 0)
    }

    /// Where a card has the button for the windows put away.
    public enum AwayPlace: Sendable {
        /// Beside the number, as long as both have room.
        case header
        /// Under the windows.
        case bottom
        /// Beside the number, as small as it can be: a window would have no room above it.
        case tightHeader
    }

    public static func awayPlace(in card: ViewSize, windows: Int) -> AwayPlace {
        if card.width >= numberWidth + awayWidth { return .header }
        return windows == 0 || card.height - 2 * headerHeight - padding >= minimumTile.height ? .bottom : .tightHeader
    }

    /// The room in the header for the button for the windows put away.
    public static let awayWidth = 44.0
    /// The room for a number of two digits beside the smallest such button.
    public static let tightNumberWidth = 26.0

    /// What a card has for its windows.
    static func tileArea(in card: ViewSize) -> ViewRect {
        ViewRect(x: padding, y: headerHeight, width: max(0, card.width - 2 * padding), height: max(0, card.height - headerHeight - padding))
    }

    /// Windows spread evenly. ``WorkspaceTiles`` has them where they are.
    /// - Parameters:
    ///   - headerReserve: What the card's header has at its end.
    ///   - numberWidth: What it has at its start.
    public static func tiles(for count: Int, in card: ViewSize, isCurrent: Bool, headerReserve: Double = 0, numberWidth: Double = numberWidth) -> Tiles {
        let area = tileArea(in: card)
        func fitting(_ length: Double, _ minimum: Double) -> Int { max(1, Int((length + tileSpacing) / (minimum + tileSpacing))) }
        let mostRows = fitting(area.height, minimumTile.height)
        // The others' are above each other, by name, for as long as they all fit that way.
        let fittingColumns = fitting(area.width, minimumTile.width)
        let mostColumns = isCurrent ? fittingColumns : min(fittingColumns, max(1, (count + mostRows - 1) / mostRows))
        let places = min(count, mostRows * mostColumns)
        guard places > 0 else { return Tiles(frames: []) }
        // Side by side first, as Hyprland tiles them.
        let columns = min(places, mostColumns)
        let rows = (places + columns - 1) / columns
        let height = (area.height - tileSpacing * Double(rows - 1)) / Double(rows)
        var frames = (0..<places).map { index in
            let row = index / columns
            let inRow = min(columns, places - row * columns)
            let width = (area.width - tileSpacing * Double(inRow - 1)) / Double(inRow)
            return ViewRect(
                x: area.x + Double(index % columns) * (width + tileSpacing), y: area.y + Double(row) * (height + tileSpacing),
                width: width, height: height
            )
        }
        // Rather one window and a count than only a count.
        let headerRoom = card.width - numberWidth - headerReserve
        if places == 1, count > 1, headerRoom >= moreWidth {
            return Tiles(frames: frames, more: ViewRect(x: numberWidth, y: 0, width: min(headerRoom, 36), height: headerHeight))
        }
        let more = count > places ? frames.removeLast() : nil
        return Tiles(frames: frames, more: more)
    }
}
