// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

public import RemoteDesktopInteraction

/// Where each workspace's card is on the laptop deck's map, and the windows on it.
///
/// All the cards are always in view, so that a window can be dragged to any of them: up to six in a
/// row where there is width for them, otherwise in two. The current workspace has the widest card,
/// with its windows side by side, and everyone else's are stacked. Where that leaves the others too
/// narrow, empty workspaces give up width to those with windows first.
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
    /// The least width of an empty card: enough to tap, and to drop a window on.
    static let emptyWidth = 44.0
    /// The room a card's header keeps for its number.
    public static let numberWidth = 36.0
    /// The least width of the button for more windows in the header.
    static let moreWidth = 28.0
    /// The room for the sign of a workspace's layout after its number.
    public static let layoutWidth = 14.0

    /// The height of an Omarchy desktop's workspaces on a deck this tall. On a short one they and their buttons have all of
    /// it, without a trackpad. `nil` where not even those fit.
    public static func workspacesHeight(inDeckOf height: Double) -> Double? {
        let room = height - actionsHeight - rowSpacing
        guard room >= leastWorkspaces else { return nil }
        let beside = room - rowSpacing
        guard beside - DeckLayout.minimumPadHeight >= leastWorkspaces else { return room }
        return min(mostHeight, max(leastWorkspaces, beside - workspacesTrackpad))
    }

    /// The height of a Mac's apps on a deck this tall, or `nil` where there is no room for them with
    /// their buttons and a trackpad.
    public static func cardsHeight(inDeckOf height: Double) -> Double? {
        height >= minimumDeckHeight ? min(mostHeight, height - belowCards) : nil
    }

    static let minimumDeckHeight = minimumHeight + belowCards
    private static let belowCards = actionsHeight + minimumTrackpad + 2 * rowSpacing

    public init(workspaces: [Int], current: Int?, empty: Set<Int> = [], in size: ViewSize) {
        guard !workspaces.isEmpty, size.width > 0, size.height > 0 else { return }
        func unit(of count: Int, widest: Double) -> Double {
            (size.width - Self.spacing * Double(count - 1)) / (Double(count - 1) + widest)
        }
        // Room for a window's name in every card.
        let least = Self.minimumTile.width + 2 * Self.padding
        let fitsInARow = workspaces.count <= Self.longestRow && unit(of: workspaces.count, widest: Self.currentWidth) >= least
        let rowCount = fitsInARow || workspaces.count == 1 ? 1 : 2
        let perRow = (workspaces.count + rowCount - 1) / rowCount
        let isNarrow = unit(of: perRow, widest: Self.currentWidth) < least
        let height = (size.height - Self.spacing * Double(rowCount - 1)) / Double(rowCount)
        for row in 0..<rowCount {
            let numbers = workspaces.dropFirst(row * perRow).prefix(perRow)
            let gap = min(Self.spacing, size.width / (2 * Double(numbers.count)))
            let width = size.width - gap * Double(numbers.count - 1)
            var x = 0.0
            for (number, width) in zip(numbers, Self.widths(of: numbers, current: current, empty: isNarrow ? empty : [], isNarrow: isNarrow, in: width)) {
                let frame = ViewRect(x: x, y: Double(row) * (height + Self.spacing), width: width, height: height)
                cards.append(Card(workspace: number, frame: frame))
                x += width + gap
            }
        }
    }

    private static func widths(of numbers: ArraySlice<Int>, current: Int?, empty: Set<Int>, isNarrow: Bool, in width: Double) -> [Double] {
        let full = numbers.filter { $0 == current || !empty.contains($0) }
        // Alone with their like, empty cards share the row.
        let equal = width / Double(numbers.count)
        guard !full.isEmpty, equal > emptyWidth else { return numbers.map { _ in equal } }
        let rest = width - emptyWidth * Double(numbers.count - full.count)
        let others = Double(full.filter { $0 != current }.count)
        // Where it is narrow, only what the others can spare.
        let spare = (rest - minimumTile.width * others) / minimumTile.width
        let currentWidth = isNarrow ? min(max(spare, 1), currentWidth) : currentWidth
        let each = rest / (others + (full.contains { $0 == current } ? currentWidth : 0))
        return numbers.map { $0 == current ? each * currentWidth : empty.contains($0) ? emptyWidth : each }
    }

    /// The workspace a window let go of here goes to: the gaps between cards belong to nobody.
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

    /// - Parameters:
    ///   - headerReserve: What the card's header has at its end.
    ///   - numberWidth: What it has at its start.
    public static func tiles(for count: Int, in card: ViewSize, isCurrent: Bool, headerReserve: Double = 0, numberWidth: Double = numberWidth) -> Tiles {
        let area = ViewRect(
            x: padding, y: headerHeight,
            width: max(0, card.width - 2 * padding), height: max(0, card.height - headerHeight - padding)
        )
        func fitting(_ length: Double, _ minimum: Double) -> Int { max(1, Int((length + tileSpacing) / (minimum + tileSpacing))) }
        let mostRows = fitting(area.height, minimumTile.height)
        let mostColumns = isCurrent ? fitting(area.width, minimumTile.width) : 1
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
