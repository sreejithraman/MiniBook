// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

public import RemoteDesktopInteraction

/// Where each workspace's card is on the laptop deck's map, and the windows on it.
///
/// All the cards are always in view, so that a window can be dragged to any of them: up to six in a
/// row, more in two. The current workspace has the widest card, with its windows side by side.
/// Everyone else's are stacked.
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
        /// The place of the button for the windows that do not fit.
        public var more: ViewRect?
    }

    public private(set) var cards: [Card] = []

    public static let spacing = 8.0
    /// The least height worth showing the map at.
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

    public init(workspaces: [Int], current: Int?, in size: ViewSize) {
        guard !workspaces.isEmpty, size.width > 0, size.height > 0 else { return }
        let rowCount = workspaces.count > Self.longestRow ? 2 : 1
        let perRow = (workspaces.count + rowCount - 1) / rowCount
        let height = (size.height - Self.spacing * Double(rowCount - 1)) / Double(rowCount)
        for row in 0..<rowCount {
            let numbers = workspaces.dropFirst(row * perRow).prefix(perRow)
            let weights = numbers.map { $0 == current ? Self.currentWidth : 1 }
            let unit = (size.width - Self.spacing * Double(numbers.count - 1)) / weights.reduce(0, +)
            var x = 0.0
            for (number, weight) in zip(numbers, weights) {
                let frame = ViewRect(x: x, y: Double(row) * (height + Self.spacing), width: unit * weight, height: height)
                cards.append(Card(workspace: number, frame: frame))
                x += unit * weight + Self.spacing
            }
        }
    }

    /// The workspace a window let go of here goes to: the gaps between cards belong to nobody.
    public func workspace(at point: ViewPoint) -> Int? {
        cards.first { $0.frame.contains(point) }?.workspace
    }

    public static func tiles(for count: Int, in card: ViewSize, isCurrent: Bool) -> Tiles {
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
        let more = count > places ? frames.removeLast() : nil
        return Tiles(frames: frames, more: more)
    }
}
