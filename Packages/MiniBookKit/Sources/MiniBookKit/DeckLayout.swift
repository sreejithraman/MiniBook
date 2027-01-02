// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0
// Modified 2026-12-12. Size the keys and trackpad for the available pane.

public import RemoteDesktopInteraction

/// Where the Mac keyboard sits on the input deck, and which parts of the deck beside the keys are
/// big enough to work as a trackpad.
///
/// A laptop has a single, uninterrupted trackpad below the space bar. Keep roughly a third of
/// the height for it where the rows still fit. On a short, wide display, put it beside the keys.
///
/// All rectangles are in the coordinates of the deck's surface (the deck less its margin), in
/// points, origin top-left. The trackpad alone is the whole surface.
public struct DeckLayout: Sendable, Hashable {
    /// The rows of keys that fit: without the function row on a short deck.
    public var keyboard: MacKeyboardLayout
    /// The keys, or the map that has their place.
    public var keys: ViewRect
    /// None on the map. Each key and where it is: the keyboard drawn and the touches read with the same geometry.
    public var keyFrames: [KeyFrame]
    /// The width of a key one unit wide, with the gap after it, in points.
    public var keyUnit: Double

    public struct KeyFrame: Sendable, Hashable {
        public var key: MacKeyboardLayout.Key
        public var frame: ViewRect
    }
    /// The available trackpad surface beside the keys, empty if only the keys fit.
    public var trackpadRegions: [ViewRect]

    /// The tallest a row of keys is drawn; a row of the function keys is ``MacKeyboardLayout/Row/heightFactor`` of it.
    public static let maximumRowHeight = 54.0
    /// The gap between neighbouring keys, and between the keys and a trackpad region.
    public static let keySpacing = 4.0
    /// The least height the keys need to keep the function row.
    static let functionRowMinimumHeight = 250.0
    /// The smallest useful area for a two-finger stroke.
    static let minimumPadHeight = 64.0
    /// The narrowest column worth touching.
    static let minimumColumn = 120.0
    /// Rows at this fraction of full height or less count as squeezed.
    static let squeezedRows = 0.92
    /// How much wider than tall a key's cell has to be before a column is taken from the keys' width.
    static let wideKeyRatio = 1.25
    /// The width of a key's cell, as a multiple of its height, that a column leaves the keys with.
    static let columnKeyRatio = 1.1

    /// The part of a column at the screen's edge, `height` tall, that the camera and the clock leave free for a toolbar:
    /// the longest one between `occluded`. `nil` if there is not room for the shortest toolbar.
    public static func freeSpan(height: Double, occluded: [Range<Double>]) -> Range<Double>? {
        let least = 220.0
        var spans: [Range<Double>] = [], y = 0.0
        for region in occluded.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if region.lowerBound > y { spans.append(y..<region.lowerBound) }
            y = max(y, region.upperBound)
        }
        if height > y { spans.append(y..<height) }
        return spans.max { $0.upperBound - $0.lowerBound < $1.upperBound - $1.lowerBound }
            .flatMap { $0.upperBound - $0.lowerBound >= least ? $0 : nil }
    }

    /// `functionRow`: whether the keys may include esc and F1 to F12. Not where something above the
    /// keys stands in for that row. `systemKeys`: these keys of a MacBook's top row, which a Mac acts
    /// on itself, take their F-keys' places (``MacKeyboardLayout/ansi(systemKeys:)``).
    public init(in size: ViewSize, docked: Bool = false, functionRow: Bool = true, systemKeys: Set<MacSystemKey> = []) {
        let gap = Self.keySpacing
        let whole = ViewRect(size: ViewSize(width: max(0, size.width), height: max(0, size.height)))
        // On a short lower pane, drop the function row before sacrificing the trackpad.
        let minimumRow = docked ? 30.0 : 38.0
        let ansi = MacKeyboardLayout.ansi
        let fullRows = ansi.unitHeight * minimumRow + Double(ansi.rows.count) * gap
        let functionRowHeight = docked ? fullRows + Self.minimumPadHeight : Self.functionRowMinimumHeight
        let full = MacKeyboardLayout.ansi(systemKeys: systemKeys)
        let keyboard = functionRow && whole.height >= functionRowHeight ? full : .ansiCompact
        let weights = keyboard.unitHeight
        let gaps = gap * Double(keyboard.rows.count - 1)
        let fullHeight = Self.maximumRowHeight * weights + gaps
        self.keyboard = keyboard

        let minimumKeys = minimumRow * weights + gaps
        if whole.height >= minimumKeys + gap + Self.minimumPadHeight {
            let padHeight = max(Self.minimumPadHeight, (whole.height * 0.30).rounded())
            let height = min(fullHeight, max(minimumKeys, whole.height - padHeight - gap))
            keys = ViewRect(x: 0, y: 0, width: whole.width, height: height)
            trackpadRegions = [ViewRect(x: 0, y: height + gap, width: whole.width, height: whole.height - height - gap)]
        } else {
            keys = whole
            trackpadRegions = []
            let rowUnit = (whole.height - gaps) / weights
            let keyUnit = (whole.width + gap) / keyboard.unitWidth
            if rowUnit > 0, rowUnit <= Self.maximumRowHeight * Self.squeezedRows, keyUnit / rowUnit > Self.wideKeyRatio {
                let keysWidth = max(whole.width * 0.68, rowUnit * Self.columnKeyRatio * keyboard.unitWidth - gap).rounded()
                let column = whole.width - keysWidth - gap
                if column >= Self.minimumColumn {
                    keys.width = keysWidth
                    trackpadRegions = [ViewRect(x: keys.maxX + gap, y: 0, width: column, height: whole.height)]
                }
            }
        }

        (keyFrames, keyUnit) = Self.frames(of: keyboard, in: keys)
    }

    /// The keys of MiniBook's own keyboard, all of them whatever the height, and the trackpad the person chose with them.
    /// - Parameter functionRow: Off where the row of workspaces or apps has its place.
    public init(keysIn size: ViewSize, trackpad: KeyboardTrackpad, functionRow: Bool, systemKeys: Set<MacSystemKey> = []) {
        let whole = ViewRect(size: ViewSize(width: max(0, size.width), height: max(0, size.height)))
        let keyboard = functionRow ? MacKeyboardLayout.ansi(systemKeys: systemKeys) : .ansiCompact
        var keys = whole, regions: [ViewRect] = []
        switch trackpad {
        case .none: break
        case .below:
            keys.height = max(0, whole.height - Self.padBelowKeys)
            regions = [ViewRect(x: 0, y: keys.height + 2 * Self.keySpacing, width: whole.width, height: max(0, whole.height - keys.height - 2 * Self.keySpacing))]
        case .beside:
            let row = (whole.height - Self.keySpacing * Double(keyboard.rows.count - 1)) / keyboard.unitHeight
            let least = min(row, Self.maximumRowHeight) * Self.columnKeyRatio * keyboard.unitWidth - Self.keySpacing
            keys.width = min(max(whole.width * 0.68, least), whole.width - Self.minimumColumn - 2 * Self.keySpacing).rounded()
            let x = keys.width + 2 * Self.keySpacing
            regions = [ViewRect(x: x, y: 0, width: whole.width - x, height: whole.height)]
        }
        self.keyboard = keyboard
        self.keys = keys
        trackpadRegions = regions
        (keyFrames, keyUnit) = Self.frames(of: keyboard, in: keys)
    }

    static let inlineActionsGap = 1.0
    static let leastInlineHeight = WorkspaceMapLayout.actionsHeight + inlineActionsGap + minimumPadHeight

    /// The map of workspaces in place of the keys, `mapHeight` tall, with the trackpad below it if that leaves room for one.
    public init(in size: ViewSize, mapHeight: Double, inlineActions: Bool = false) {
        let whole = ViewRect(size: ViewSize(width: max(0, size.width), height: max(0, size.height)))
        let top = min(max(0, mapHeight), whole.height)
        let pad = min(top + (inlineActions ? Self.inlineActionsGap : WorkspaceMapLayout.rowSpacing), whole.height)
        keyboard = .ansiCompact
        keys = ViewRect(x: 0, y: 0, width: whole.width, height: top)
        keyFrames = []
        keyUnit = 0
        let remaining = whole.height - pad
        trackpadRegions = remaining > 0 && (!inlineActions || remaining >= Self.minimumPadHeight)
            ? [ViewRect(x: 0, y: pad, width: whole.width, height: remaining)] : []
    }

    /// Rows as tall as the height allows up to ``maximumRowHeight``, keys as wide as the width
    /// allows, both centred in `rect` with ``keySpacing`` between them.
    private static func frames(of keyboard: MacKeyboardLayout, in rect: ViewRect) -> ([KeyFrame], Double) {
        let gap = keySpacing
        let unit = max(1, (rect.width + gap) / keyboard.unitWidth)
        let weights = keyboard.unitHeight
        let rowUnit = max(1, (rect.height - gap * Double(keyboard.rows.count - 1)) / weights)
        let heights = keyboard.rows.map { min(maximumRowHeight, rowUnit * $0.heightFactor) }
        var y = rect.y + (rect.height - (heights.reduce(0, +) + gap * Double(heights.count - 1))) / 2
        var frames: [KeyFrame] = []
        for (row, height) in zip(keyboard.rows, heights) {
            let width = unit * row.keys.reduce(0) { $0 + $1.width } - gap
            var x = rect.x + (rect.width - width) / 2
            for key in row.keys {
                let keyWidth = max(1, unit * key.width - gap)
                frames.append(KeyFrame(key: key, frame: ViewRect(x: x, y: y, width: keyWidth, height: height)))
                x += keyWidth + gap
            }
            y += height + gap
        }
        return (frames, unit)
    }
}
