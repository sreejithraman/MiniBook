// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

public import RemoteDesktopInteraction

/// How far up from the bottom of a phone's screen its keyboard goes with the bar and the row of keys above it, for
/// the last few sizes of the window. The trackpad is made as tall, so that the toolbar stays where it is.
public struct KeyboardReaches: Sendable, Hashable {
    private struct Entry: Sendable, Hashable {
        /// The window's width and height, and the home indicator's margin.
        var place: [Int]
        var reach: Double
    }

    /// The last one measured is last.
    private var entries: [Entry] = []
    static let most = 8

    public init() {}

    private static func place(_ window: ViewSize, _ bottomInset: Double) -> [Int] {
        [window.width, window.height, bottomInset].map { $0.isFinite ? Int(min(max($0, 0), 10_000).rounded()) : 0 }
    }

    /// What was measured in a window like this. `nil`: nothing yet.
    public func measured(in window: ViewSize, bottomInset: Double) -> Double? {
        let place = Self.place(window, bottomInset)
        return entries.first { $0.place == place }?.reach
    }

    /// What was measured, or else ``estimate(in:bottomInset:)``.
    public func reach(in window: ViewSize, bottomInset: Double) -> Double {
        measured(in: window, bottomInset: bottomInset) ?? Self.estimate(in: window, bottomInset: bottomInset)
    }

    /// A keyboard's own height and the keys above it, measured on iOS 27. The Duo's outer display has a
    /// shorter keyboard than other wide phones. Use that measurement only for the window it came from.
    public static func estimate(in window: ViewSize, bottomInset: Double) -> Double {
        if window == ViewSize(width: 466, height: 678), bottomInset == 34 { return keysAbove + 265 }
        return keysAbove + (bottomInset <= 0 ? 233 : window.width >= 414 ? 320 : 301)
    }

    /// The bar and the row of keys.
    static let keysAbove = 58 + SharedKeyLayout.topMargin + SharedKeyLayout.height

    /// Says whether that is news. A height no keyboard has is not kept.
    @discardableResult
    mutating func note(_ reach: Double, in window: ViewSize, bottomInset: Double) -> Bool {
        guard Self.isKeyboard(reach, in: window.height) else { return false }
        let place = Self.place(window, bottomInset)
        if let last = entries.last, last.place == place, abs(last.reach - reach) < 0.5 { return false }
        entries.removeAll { $0.place == place }
        entries.append(Entry(place: place, reach: reach))
        entries.removeFirst(max(0, entries.count - Self.most))
        return true
    }

    private static func isKeyboard(_ reach: Double, in height: Double) -> Bool {
        reach.isFinite && height.isFinite && reach >= keysAbove + 160 && reach <= height * 0.8
    }

    /// As the preferences keep it: four numbers for each window.
    var saved: [[Double]] { entries.map { $0.place.map(Double.init) + [$0.reach] } }

    init(saved: [[Double]]) {
        for entry in saved.suffix(Self.most) where entry.count == 4 {
            note(entry[3], in: ViewSize(width: entry[0], height: entry[1]), bottomInset: entry[2])
        }
    }
}

extension SharedKeyLayout {
    /// From the top of the keyboard's bar to where a panel starts whose toolbar floats at the same height.
    static let toolbarRise = 56.0
    /// The toolbar keeps the desktop this much further away than the top of the keyboard's bar would.
    public static let toolbarClearance = 2.0

    /// A phone held upright, which has the row of keys. In a wider window every key fits on the bar.
    public static func isCompact(width: Double) -> Bool { width > 0 && width < 492 }
}

extension DeckLayout {
    /// The trackpad's height on a phone held upright, above the home indicator: up to where the keyboard would go. With
    /// a Mac's apps above it, that needs room for both, or it has its usual height. Workspaces need none: where their
    /// map does not fit, their strip does.
    public static func panelHeight(asKeyboardUpTo reach: Double, bottomInset: Double, availableHeight: Double, showsApps: Bool) -> Double {
        let height = min(reach - SharedKeyLayout.toolbarRise - bottomInset, max(0, availableHeight) * 0.62)
        if showsApps { return compactAppsHeight(inDeckOf: height - verticalMargin) == nil ? panelHeight(availableHeight: availableHeight, showsMap: true) : height }
        return height >= 200 ? height : min(200, panelHeight(availableHeight: availableHeight))
    }

    /// The button that opens the whole page, where only a short one fits.
    public static let fullPageButton = ViewSize(width: 112, height: MacMapLayout.target)

    /// In the upper right corner of the trackpad under the page, which goes around it.
    public static func fullPageButton(in trackpad: ViewRect) -> ViewRect {
        ViewRect(x: trackpad.maxX - fullPageButton.width, y: trackpad.y, width: fullPageButton.width, height: fullPageButton.height)
    }

    public static var fullPageNotch: ViewSize {
        ViewSize(width: fullPageButton.width + WorkspaceMapLayout.rowSpacing, height: fullPageButton.height + WorkspaceMapLayout.rowSpacing)
    }

    /// What is left for a Mac's Spaces and apps above the page's keys and the least trackpad: for a row of each, big
    /// enough to tap. `nil` where it is not.
    public static func compactAppsHeight(inDeckOf height: Double) -> Double? {
        let cards = height - WorkspaceMapLayout.actionsHeight - WorkspaceMapLayout.minimumTrackpad - 2 * WorkspaceMapLayout.rowSpacing
        return cards >= MacMapLayout.target + WorkspaceMapLayout.rowSpacing + MacMapLayout.appsHeight(of: 0) ? cards : nil
    }
}

extension SessionModel {
    /// iOS took the keyboard away. Nobody has to have chosen that: iOS does it by itself, and an iPad's own Hide key looks
    /// the same. It is gone, and its button is off to match, but it stays what the next session opens with until something
    /// else is chosen.
    public func keyboardWentAway() {
        guard uiState.isKeyboardRequested else { return }
        if uiState.panelContext == .standard { uiState.panelStore.hold(.systemKeyboard) }
        uiState.applyPanel { setInputPanel(.hidden) }
    }

    /// The keyboard has come to rest in a window of this size, a phone's held upright.
    public func noteKeyboardReach(_ reach: Double, in window: ViewSize, bottomInset: Double) {
        var reaches = uiState.keyboardReaches
        guard reaches.note(reach, in: window, bottomInset: bottomInset) else { return }
        uiState.keyboardReaches = reaches
        uiState.panelStore.keep(reaches)
    }

    /// How high the panel of a phone held upright is, shown or not. Zero without such a panel.
    public func setUprightPanel(height: Double) {
        guard height > 0 else { return uiState.panelChanged = nil }
        // With the panel, not once the views have followed: for a frame the desktop would make way for the toolbar and
        // for the panel's old size, or for the panel and not yet for the toolbar.
        uiState.panelChanged = { [weak self] panel in
            guard let self, !uiState.isDeckDocked else { return }
            if panel != .systemKeyboard || uiState.panelReserve > 0 { reservePanel(panel == .trackpad ? height : 0, isForKeyboard: panel == .systemKeyboard) }
        }
    }

    /// The panel on a phone held upright stands where its keyboard will. What it keeps free of the desktop stays free
    /// as it goes to make room for the keyboard, which takes a moment to say how far up it reaches: else the desktop
    /// would drop and come back up. Zero without such a panel. `isForKeyboard`: it goes for the keyboard.
    public func reservePanel(_ height: Double, isForKeyboard: Bool) {
        uiState.panelReserve = max(0, height)
        if height > 0 || !isForKeyboard { setKeyboardOverlap(height) }
    }
}
