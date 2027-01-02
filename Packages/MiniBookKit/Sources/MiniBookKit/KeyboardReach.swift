// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

public import Foundation
public import RemoteDesktopInteraction

/// How far up from the bottom of the screen the system keyboard goes, for the last few sizes of the window. The other
/// panels go as far, so that the toolbar stays where it is as they change.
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

    /// Measured on iOS 27, for the first time that a panel opens in a window of this kind.
    public static func estimate(in window: ViewSize, bottomInset: Double) -> Double {
        let isUpright = window.height >= window.width
        let known: [ViewSize: Double] = [
            // An iPhone Duo open and shut, each way round.
            ViewSize(width: 669, height: 951): 311, ViewSize(width: 951, height: 669): 227,
            ViewSize(width: 466, height: 678): 262, ViewSize(width: 678, height: 466): 193,
        ]
        if let height = known[window] { return height }
        let height: Double = if min(window.width, window.height) >= 700 {
            isUpright ? (window.width < 800 ? 302 : 320) : 402
        } else if isUpright {
            bottomInset <= 0 ? 216 : window.width >= 414 ? 306 : 301
        } else {
            bottomInset <= 0 ? 162 : 209
        }
        return min(height, max(0, window.height) * 0.6)
    }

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
        reach.isFinite && height.isFinite && reach >= 150 && reach <= height * 0.8
    }

    /// As the preferences keep it: four numbers for each window.
    var saved: [[Double]] { entries.map { $0.place.map(Double.init) + [$0.reach] } }

    init(saved: [[Double]]) {
        for entry in saved.suffix(Self.most) where entry.count == 4 {
            note(entry[3], in: ViewSize(width: entry[0], height: entry[1]), bottomInset: entry[2])
        }
    }
}

extension DeckLayout {
    /// The button that opens the whole page, where only a short one fits.
    public static let fullPageButton = ViewSize(width: 112, height: MacMapLayout.target)

    /// In the upper right corner of the trackpad under the page, which goes around it. Beside a low one it is as high.
    public static func fullPageButton(in trackpad: ViewRect) -> ViewRect {
        let height = trackpad.height < leastAroundButton ? trackpad.height : fullPageButton.height
        return ViewRect(x: trackpad.maxX - fullPageButton.width, y: trackpad.y, width: fullPageButton.width, height: height)
    }

    /// Lower, a trackpad has too little under the button to be worth going around it.
    public static let leastAroundButton = 90.0

    public static var fullPageNotch: ViewSize {
        ViewSize(width: fullPageButton.width + WorkspaceMapLayout.rowSpacing, height: fullPageButton.height + WorkspaceMapLayout.rowSpacing)
    }

    /// What is left for a Mac's apps, or for what there is to say instead, above the page's keys and the least trackpad. `nil`
    /// where nothing would be big enough to tap. The trackpad gives way where that makes room for two rows.
    public static func compactAppsHeight(inDeckOf height: Double) -> Double? {
        let room = height - WorkspaceMapLayout.actionsHeight - 2 * WorkspaceMapLayout.rowSpacing, cards = room - WorkspaceMapLayout.minimumTrackpad
        let twoRows = 2 * MacMapLayout.minimumCard.height + MacMapLayout.rowSpacing
        if cards < twoRows, room - minimumPadHeight >= twoRows { return twoRows }
        return cards >= MacMapLayout.target ? cards : nil
    }
}

/// What iOS's report of the system keyboard means for a view that fills the window.
public enum KeyboardReport: Sendable, Equatable {
    /// Docked, and this far up from the bottom of the view.
    case up(Double)
    /// An iPad's, over the desktop.
    case floating
    case gone
    /// Left from before the screen was turned, opened or shut, or come before the view has its new size. While turning, iOS
    /// takes the keyboard away with such a report and does not always say that it is back.
    case outdated

    /// Lower than a button, a keyboard is still on its way up or down. How far it gets is not always reported.
    public static let least = 44.0

    /// Both in the screen's coordinates.
    public init(frame: ViewRect, isHide: Bool, view: ViewRect, screen: ViewSize, canFloat: Bool) {
        let isFullWidth = abs(frame.width - screen.width) <= 1
        // As narrow as an iPhone's. The one from before a turn, which iOS can shrink to the new width, is wider on any iPad.
        let isSmall = canFloat && frame.width <= 450
        if view.width > screen.width + 1 || view.height > screen.height + 1 {
            self = .outdated
        } else if isHide || frame.height <= 0 || frame.y >= screen.height - 1 {
            self = frame.width <= 0 || isSmall || isFullWidth && frame.y >= screen.height - 1 ? .gone : .outdated
        } else if frame.height < Self.least {
            self = .outdated
        } else if isFullWidth, frame.maxY >= screen.height - 1 {
            self = frame.y >= view.maxY - 1 ? .gone : .up(view.maxY - max(frame.y, view.y))
        } else {
            // One that is undocked is as wide as the screen. The old one ends where the screen did.
            self = isSmall || canFloat && isFullWidth && abs(frame.maxY - screen.width) > 1 ? .floating : .outdated
        }
    }
}

/// Tracks the system keyboard’s coverage independently of panel layout.
public struct KeyboardCover: Sendable, Equatable {
    private enum Phase: Sendable, Equatable { case coming(until: TimeInterval), there, leaving(until: TimeInterval), away(since: TimeInterval) }

    private var phase = Phase.away(since: 0)
    private var reach = 0.0, window = ViewSize(width: 0, height: 0)
    /// When iOS said that it had arrived, or floats. `nil` while it is on its way.
    public private(set) var arrivedAt: TimeInterval?

    /// A field of ours asks for it. It may never come.
    mutating func ask(for reach: Double, in window: ViewSize, at time: TimeInterval, limit: TimeInterval = 1) {
        guard phase != .there else { return }
        (phase, self.reach, self.window, arrivedAt) = (.coming(until: time + limit), reach, window, nil)
    }

    /// Nothing of ours uses it any more. iOS may never say that it has gone.
    mutating func release(at time: TimeInterval) {
        switch phase {
        case .coming, .there: phase = .leaving(until: time + 1)
        case .leaving, .away: break
        }
    }

    /// - Parameter isUsed: By the panel or the password field. Anything else's is not waited for either.
    mutating func note(_ report: KeyboardReport, in window: ViewSize, isAtRest: Bool, isUsed: Bool, at time: TimeInterval) {
        switch (report, phase) {
        case (.up(let reach), _):
            (phase, self.reach, self.window) = (isUsed ? .there : .leaving(until: time + 1), reach, window)
            if isAtRest { arrivedAt = time }
        case (.floating, _): (phase, arrivedAt) = (.away(since: time), time)
        // The last one's.
        case (_, .coming), (_, .away): break
        default: phase = isAtRest ? .away(since: time) : .leaving(until: time + 1)
        }
    }

    /// Whether this height was inside the covered region at `time`.
    public func refuses(_ height: Double, in window: ViewSize, at time: TimeInterval) -> Bool {
        let isCovered = switch phase {
        case .there: true
        case .coming(let end), .leaving(let end), .away(let end): time < end
        }
        return isCovered && height < reach && window.isSame(as: self.window)
    }
}

private extension ViewSize {
    func isSame(as other: ViewSize) -> Bool { abs(width - other.width) < 1 && abs(height - other.height) < 1 }
}

extension SessionUIState {
    /// `nil` too where the last report is from before the device was turned, opened or shut: that one says nothing here.
    public func keyboardHeight(in window: ViewSize) -> Double? {
        guard let keyboardHeight, keyboardHeight > 0 else { return keyboardHeight }
        return window.isSame(as: keyboardWindow) ? keyboardHeight : nil
    }

    /// It is asked for by the panel or the password field. With a hardware keyboard there may be none, and iOS does not say.
    public var usesSystemKeyboard: Bool { (isKeyboardRequested || isPasswordEntryPresented) && !hasHardwareKeyboard }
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

    public func systemKeyboardUseChanged(in window: ViewSize, bottomInset: Double, at time: TimeInterval, limit: TimeInterval = 1) {
        guard uiState.usesSystemKeyboard else { return uiState.keyboardCover.release(at: time) }
        uiState.keyboardCover.ask(for: uiState.keyboardReaches.reach(in: window, bottomInset: bottomInset), in: window, at: time, limit: limit)
    }

    /// iOS types somewhere else now, or nowhere.
    public func noteKeyboardLeft(at time: TimeInterval) { if !uiState.isPasswordEntryPresented { uiState.keyboardCover.release(at: time) } }

    public func noteKeyboard(_ report: KeyboardReport, in window: ViewSize, isAtRest: Bool, at time: TimeInterval) {
        uiState.keyboardCover.note(report, in: window, isAtRest: isAtRest, isUsed: uiState.usesSystemKeyboard, at: time)
    }

    /// The keyboard has come to rest in a window of this size.
    public func noteKeyboardReach(_ reach: Double, in window: ViewSize, bottomInset: Double) {
        var reaches = uiState.keyboardReaches
        guard reaches.note(reach, in: window, bottomInset: bottomInset) else { return }
        uiState.keyboardReaches = reaches
        uiState.panelStore.keep(reaches)
    }

    /// How far up the system keyboard goes now. None with a hardware keyboard, or while it floats.
    public func setKeyboardHeight(_ height: Double, in window: ViewSize) {
        if uiState.keyboardWindow != window { uiState.keyboardWindow = window }
        if uiState.keyboardHeight != max(0, height) { uiState.keyboardHeight = max(0, height) }
    }

    /// The computer tells which workspaces or apps it has, for the row of them at the top of every panel. It keeps its
    /// place while a Mac is being asked.
    public var hasAppRow: Bool {
        if showsWorkspaceStrip { return true }
        return showsAppsPage && showsWindows && (macDesk.state != nil || !macDesk.hasReplied)
    }

    /// What the last layout chose, for the next to go by.
    public func keepTopRow(_ row: SessionLayout.TopRow?) {
        if let row, uiState.topRow != row { uiState.topRow = row }
    }

    /// The toolbar or the row of apps gave way to the keyboard, or came back. Where the person put the toolbar stays as it is.
    public func keepYielded(_ yielded: SessionLayout.Yielded?) {
        if uiState.yieldedToKeyboard != yielded { uiState.yieldedToKeyboard = yielded }
    }
}
