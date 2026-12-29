// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

public import RemoteDesktopInteraction

/// The row of keys above a phone's keyboard: Escape, Tab, the direction key, Shift and Paste. The trackpad that
/// takes the keyboard's place keeps the last two exactly where they were and has the rest of the row.
public struct SharedKeyLayout: Sendable, Hashable {
    public var escape: ViewRect
    public var tab: ViewRect
    public var direction: ViewRect
    public var shift: ViewRect
    public var paste: ViewRect
    public let showsPaste: Bool

    public static let height = 44.0
    public static let gap = 5.0
    /// Around the row, and around the trackpad in its place.
    public static let sideMargin = 8.0
    public static let topMargin = 6.0
    /// Wider than this the keys would only be further from the thumb.
    static let maximumWidth = 400.0
    /// The narrowest trackpad that has room for the two keys and a finger beside them.
    public static let minimumPadWidth = 240.0

    public init(width: Double) {
        self.init(width: width, originX: 0)
    }

    public init(width: Double, originX: Double, showsPaste: Bool = true) {
        self.showsPaste = showsPaste
        let row = min(max(width, 0), Self.maximumWidth)
        let weights = [1, 1, 1.45, 1.13, 1.0]
        let unit = max(1, (row - Self.gap * Double(weights.count - 1)) / weights.reduce(0, +))
        var x = originX + max(0, width) - row
        let frames = weights.map { weight in
            defer { x += unit * weight + Self.gap }
            return ViewRect(x: x, y: 0, width: unit * weight, height: Self.height)
        }
        (escape, tab, direction, shift, paste) = (frames[0], frames[1], frames[2], frames[3], frames[4])
    }

    private var lastKey: ViewRect { showsPaste ? paste : shift }

    /// Up to where the keys stand in a trackpad's corner, with a gap around them.
    public var notch: ViewSize {
        ViewSize(width: lastKey.maxX - shift.minX + Self.gap, height: Self.height + Self.gap)
    }

    /// When the pad extends past the keys there is usable surface on both sides of the keys.
    public func notch(in padWidth: Double) -> ViewRect {
        let left = max(0, shift.minX - Self.gap)
        let right = min(padWidth, lastKey.maxX + Self.gap)
        return ViewRect(x: left, y: 0, width: max(0, right - left), height: notch.height)
    }

    /// The Shift that both panels have, which is the remote computer's.
    public static let shiftKey = MacKeyboardLayout.ansi.rows.flatMap(\.keys).first { $0.key == .leftShift }!
}

extension DeckLayout {
    /// The trackpad alone, with Shift and Paste in its corner. Shift is read as the keyboard's keys are, so a stroke
    /// across it moves the pointer. Paste is the system's own control and reads its own touches.
    public init(sharedKeysIn size: ViewSize) {
        self.init(sharedKeysIn: size, row: SharedKeyLayout(width: size.width))
    }

    public init(sharedKeysIn size: ViewSize, row: SharedKeyLayout) {
        self.init(in: size, mapHeight: 0)
        let notch = row.notch(in: size.width), top = notch.height
        keys = row.shift
        keyFrames = [KeyFrame(key: SharedKeyLayout.shiftKey, frame: row.shift)]
        // The first is what assistive technologies find.
        trackpadRegions = [
            ViewRect(x: 0, y: top, width: size.width, height: max(0, size.height - top)),
            ViewRect(x: 0, y: 0, width: notch.minX, height: top),
        ]
        if notch.maxX < size.width {
            trackpadRegions.append(ViewRect(x: notch.maxX, y: 0, width: size.width - notch.maxX, height: top))
        }
    }
}
