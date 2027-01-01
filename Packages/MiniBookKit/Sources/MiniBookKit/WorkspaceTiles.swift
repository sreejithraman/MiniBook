// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

public import RemoteDesktopInteraction

/// The windows on a workspace's card, each where it is on its monitor and with its share of it. One whose place is not
/// known is never given one: it is in the list with the others that have no tile.
public struct WorkspaceTiles: Sendable, Hashable {
    public enum Edge: Sendable, Hashable, CaseIterable {
        case left, right, top, bottom
    }

    public struct Tile: Sendable, Hashable, Identifiable {
        public var window: HyprlandState.Window
        /// In the card's own coordinates, as far as it is in view.
        public var frame: ViewRect
        /// Where a finger finds it: ``frame``, and around a small one what its neighbours can spare. Never any of
        /// another small one.
        public var target: ViewRect
        /// Those further up cover the others.
        public var level = 0
        /// How many windows share this place as tabs.
        public var tabs = 1
        /// Where the window goes on past the card.
        public var cut: Set<Edge> = []
        public var isFloating = false
        public var id: HyprlandState.Window.ID { window.id }

        /// On a smaller one a finger would as often hit another, so there a tap goes to the workspace and not to what is
        /// beside or under it. The list of a held card has them all.
        public var canBeTapped: Bool { min(target.width, target.height) >= WorkspaceTiles.leastTarget }
    }

    /// In reading order.
    public var tiles: [Tile] = []
    /// The windows without a tile: those a scrolling layout has out of view or a full-screen window hides, and those
    /// whose place is not known.
    public var rest: [HyprlandState.Window] = []
    /// The place of the button for ``rest``: beside the card's number, or that of the tiles where there are none. `nil`
    /// where there is no room beside the number. No tile makes way for it: the list of the held card has them too.
    public var more: ViewRect?
    /// Where a scrolling layout goes on.
    public var continues: Set<Edge> = []

    /// The window that a tap here goes to. `nil` is for the workspace.
    func window(at point: ViewPoint) -> HyprlandState.Window? {
        tiles.filter { $0.target.contains(point) }.max { $0.level < $1.level }.flatMap { $0.canBeTapped ? $0.window : nil }
    }

    static let target = 44.0, leastTarget = 24.0
    /// Less of a window than this share of the screen is out of view.
    private static let leastInView = 0.01

    /// - Parameters:
    ///   - headerReserve: What the card's header has at its end.
    ///   - numberWidth: What it has at its start.
    public init(for windows: [HyprlandState.Window], focused: HyprlandState.Window.ID?, in card: ViewSize,
                headerReserve: Double = 0, numberWidth: Double = WorkspaceMapLayout.numberWidth) {
        var shown: [(window: HyprlandState.Window, place: HyprlandState.Place, tabs: Int)] = []
        let groups = Dictionary(grouping: windows.filter { $0.group != nil }, by: \.group)
        for window in windows {
            guard let place = window.place, !place.isConcealed else { continue }
            if let group = window.group, let tabs = groups[group] {
                let front = tabs.first { $0.id == focused } ?? tabs.first(where: \.isFrontTab)
                guard window.id == front?.id else { continue }
                shown.append((window, place, tabs.count))
            } else {
                shown.append((window, place, 1))
            }
        }
        let screen = ViewRect(x: 0, y: 0, width: 1, height: 1)
        let cover = shown.filter { $0.place.coversMonitor }.max { $0.place.level < $1.place.level }?.window.id
        func isInView(_ place: HyprlandState.Place) -> Bool { place.frame.overlap(with: screen).map { min($0.width, $0.height) >= Self.leastInView } ?? false }
        let tiled = shown.filter { $0.window.id == cover || (cover == nil || $0.place.isOverFullScreen) && isInView($0.place) }
        if cover == nil { for item in shown where !item.place.isFloating && !isInView(item.place) { continues.formUnion(Self.edges(past: item.place)) } }
        let area = WorkspaceMapLayout.tileArea(in: card)
        let floating = tiled.map(\.place).filter(\.isFloating)
        for (window, place, tabs) in tiled {
            // Tile spacing can show a gap where the actual windows overlap.
            let higher = floating.filter { $0.level > place.level }
            if !higher.isEmpty, let visible = place.frame.overlap(with: screen), visible.isCovered(by: higher.map(\.frame)) { continue }
            if window.id == cover {
                tiles.append(Tile(window: window, frame: area, target: area, level: place.level, tabs: tabs))
                continue
            }
            let tile = Self.tile(of: place, in: area, of: card)
            if !place.isFloating { continues.formUnion(tile.cut) }
            tiles.append(Tile(window: window, frame: tile.frame, target: tile.frame, level: place.level, tabs: tabs, cut: tile.cut, isFloating: place.isFloating))
        }
        // A covered window must not acquire a target outside the windows that hide it.
        let floats = tiles.filter(\.isFloating)
        tiles.removeAll { tile in
            tile.frame.isCovered(by: floats.filter { $0.level > tile.level }.map(\.frame))
        }
        var represented = Set<HyprlandState.Window.ID>()
        for tile in tiles {
            if let group = tile.window.group, let tabs = groups[group] {
                represented.formUnion(tabs.map(\.id))
            } else {
                represented.insert(tile.id)
            }
        }
        rest = windows.filter { !represented.contains($0.id) }
        if !rest.isEmpty {
            let room = card.width - numberWidth - headerReserve
            if tiles.isEmpty {
                let available = card.height - area.y
                if min(card.width, available) >= Self.leastTarget {
                    let width = max(area.width, Self.leastTarget)
                    more = ViewRect(x: (card.width - width) / 2, y: area.y, width: width, height: max(area.height, Self.leastTarget))
                }
            } else if room >= WorkspaceMapLayout.moreWidth {
                more = ViewRect(x: numberWidth, y: 0, width: min(room, 36), height: WorkspaceMapLayout.headerHeight)
            }
        }
        // Tiled windows don't cover each other, so a small one's target goes over its neighbours'.
        let order = tiles.indices.sorted { a, b in
            let (a, b) = (tiles[a], tiles[b])
            if a.isFloating != b.isFloating { return b.isFloating }
            return a.isFloating || cover != nil ? a.level < b.level : a.frame.area > b.frame.area
        }
        for (level, index) in order.enumerated() { tiles[index].level = level }
        // Account for the targets in front before allocating any more space.
        for index in order.reversed() where tiles[index].frame.isSmall {
            let target = Self.target(of: tiles[index], among: tiles, in: card)
            if min(target.width, target.height) >= Self.leastTarget { tiles[index].target = target }
        }
    }

    /// Full windows fill the area, and those side by side are as far apart as any tiles. One that goes on past the
    /// screen does so to the card's edge, though never over its number.
    private static func tile(of place: HyprlandState.Place, in area: ViewRect, of card: ViewSize) -> (frame: ViewRect, cut: Set<Edge>) {
        let gap = WorkspaceMapLayout.tileSpacing, unit = place.frame
        let width = area.width + gap, height = area.height + gap
        let x = area.x - gap / 2 + unit.x * width, y = area.y - gap / 2 + unit.y * height
        var left = x + gap / 2, right = x + unit.width * width - gap / 2, top = y + gap / 2, bottom = y + unit.height * height - gap / 2
        let cut = edges(past: place)
        left = cut.contains(.left) ? max(left, 0) : max(left, area.minX)
        right = cut.contains(.right) ? min(right, card.width) : min(right, area.maxX)
        top = max(top, area.minY)
        bottom = cut.contains(.bottom) ? min(bottom, card.height) : min(bottom, area.maxY)
        // However small, it is there.
        return (ViewRect(x: left, y: top, width: max(3, right - left), height: max(3, bottom - top)), cut)
    }

    private static func edges(past place: HyprlandState.Place) -> Set<Edge> {
        var edges: Set<Edge> = [], unit = place.frame
        // Full screen is over the desktop's bar too, and goes on nowhere for that.
        if place.isFullScreen {
            if unit.minX <= 0, unit.maxX >= 1 { (unit.x, unit.width) = (0, 1) }
            if unit.minY <= 0, unit.maxY >= 1 { (unit.y, unit.height) = (0, 1) }
        }
        if unit.minX < -leastInView { edges.insert(.left) }
        if unit.maxX > 1 + leastInView { edges.insert(.right) }
        if unit.minY < -leastInView { edges.insert(.top) }
        if unit.maxY > 1 + leastInView { edges.insert(.bottom) }
        return edges
    }

    /// Up to ``target`` points each way: into what is free, and into a neighbour only where that keeps as much itself.
    private static func target(of tile: Tile, among tiles: [Tile], in card: ViewSize) -> ViewRect {
        let frame = tile.frame
        // Never enlarge the part of a small neighbour that this tile already covers.
        var x = (0.0, card.width), y = (WorkspaceMapLayout.headerHeight, card.height)
        var others: [ViewRect] = []
        for other in tiles where other.id != tile.id {
            let neighbour = other.frame
            guard neighbour.overlap(with: frame) != nil else { others.append(neighbour); continue }
            guard neighbour.isSmall else { continue }
            if neighbour.minX < frame.minX { x.0 = frame.minX }
            if neighbour.maxX > frame.maxX { x.1 = frame.maxX }
            if neighbour.minY < frame.minY { y.0 = frame.minY }
            if neighbour.maxY > frame.maxY { y.1 = frame.maxY }
        }
        func grown(_ low: Double, _ high: Double, within bounds: (low: Double, high: Double), past spans: [(low: Double, high: Double, isSmall: Bool)]) -> (Double, Double) {
            let missing = target - (high - low)
            guard missing > 0 else { return (low, high) }
            var least = bounds.low, most = bounds.high
            for span in spans {
                let spare = span.isSmall ? 0 : max(0, (span.high - span.low - target) / 2)
                if span.high <= low + 0.01 { least = max(least, (span.high + low) / 2 - spare) }
                if span.low >= high - 0.01 { most = min(most, (span.low + high) / 2 + spare) }
            }
            let before = max(0, low - least), after = max(0, most - high)
            // Evenly, and the rest from the side that has more.
            let first = min(before, max(missing / 2, missing - after))
            return (low - first, high + min(after, missing - first))
        }
        let beside = others.filter { $0.minY < frame.maxY && $0.maxY > frame.minY }
        func expanded(x: (Double, Double), y: (Double, Double)) -> ViewRect {
            let (left, right) = grown(frame.minX, frame.maxX, within: x, past: beside.map { ($0.minX, $0.maxX, $0.isSmall) })
            // Also those that it has just become wide enough to meet.
            let above = others.filter { $0.minX < right && $0.maxX > left && !($0.minY < frame.maxY && $0.maxY > frame.minY) }
            let (top, bottom) = grown(frame.minY, frame.maxY, within: y, past: above.map { ($0.minY, $0.maxY, $0.isSmall) })
            return ViewRect(x: left, y: top, width: right - left, height: bottom - top)
        }
        func keepsNeighboursReachable(_ candidate: ViewRect) -> Bool {
            for other in tiles where other.level < tile.level && !other.frame.isSmall && candidate.overlap(with: other.frame) != nil {
                let above = tiles.filter { $0.level > other.level && $0.id != tile.id }.map(\.target)
                if !other.frame.hasRoomForTouch(under: above + [candidate]) && other.frame.hasRoomForTouch(under: above + [frame]) {
                    return false
                }
            }
            return true
        }
        let centered = expanded(x: x, y: y)
        if keepsNeighboursReachable(centered) { return centered }
        // Grow away from the last usable part of a window underneath.
        var best = frame
        for vertical in [y, (frame.minY, y.1), (y.0, frame.maxY)] {
            for horizontal in [x, (frame.minX, x.1), (x.0, frame.maxX)] {
                let candidate = expanded(x: horizontal, y: vertical)
                guard min(candidate.width, candidate.height) >= leastTarget, keepsNeighboursReachable(candidate) else { continue }
                if candidate.width >= target - 0.01 && candidate.height >= target - 0.01 { return candidate }
                if candidate.area > best.area { best = candidate }
            }
        }
        return best
    }
}

private extension ViewRect {
    var area: Double { width * height }
    /// For a finger, one way or the other: it has nothing to spare.
    var isSmall: Bool { min(width, height) < WorkspaceTiles.target }

    /// A free square can slide left until it meets the edge of the window or a covering target.
    func hasRoomForTouch(under targets: [ViewRect]) -> Bool {
        let side = WorkspaceTiles.leastTarget
        let covers = targets.compactMap { overlap(with: $0) }.sorted { $0.minY < $1.minY }
        for left in [minX] + covers.map(\.maxX) where left + side <= maxX {
            var top = minY
            for cover in covers where cover.minX < left + side && cover.maxX > left {
                if cover.minY >= top + side { return true }
                top = max(top, cover.maxY)
            }
            if top + side <= maxY { return true }
        }
        return false
    }

    /// Between consecutive vertical edges the same windows are on top. Together they must cover each strip from top to bottom.
    func isCovered(by frames: [ViewRect]) -> Bool {
        let covers = frames.compactMap { overlap(with: $0) }.sorted { $0.minY < $1.minY }
        guard !covers.isEmpty else { return false }
        let edges = Set(covers.flatMap { [$0.minX, $0.maxX] } + [minX, maxX]).sorted()
        for x in edges.dropLast() {
            var bottom = minY
            for cover in covers where cover.minX <= x && x < cover.maxX {
                if cover.minY > bottom { return false }
                bottom = max(bottom, cover.maxY)
            }
            if bottom < maxY { return false }
        }
        return true
    }

    func overlap(with other: ViewRect) -> ViewRect? {
        let left = max(minX, other.minX), right = min(maxX, other.maxX), top = max(minY, other.minY), bottom = min(maxY, other.maxY)
        return right > left && bottom > top ? ViewRect(x: left, y: top, width: right - left, height: bottom - top) : nil
    }
}
