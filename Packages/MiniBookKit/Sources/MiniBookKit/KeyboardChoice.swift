// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

public import Foundation
public import RemoteDesktopInteraction

/// What the keyboard button brings up on a screen with room for MiniBook's own keyboard.
public enum KeyboardChoice: String, Sendable, Hashable, CaseIterable {
    case keyboard
    case keyboardAndTrackpad
    /// iOS's, which also composes text in other languages.
    case system

    public var title: String {
        switch self {
        case .keyboard: String(localized: "Keyboard", bundle: #bundle)
        case .keyboardAndTrackpad: String(localized: "Keyboard and Trackpad", bundle: #bundle)
        case .system: String(localized: "iOS Keyboard", bundle: #bundle)
        }
    }
}

/// A screen with room for MiniBook's own keyboard. Each remembers its own ``KeyboardChoice``.
public enum LargeScreen: String, Sendable, Hashable, CaseIterable {
    /// An open iPhone Duo. Shut, it is an iPhone.
    case duo
    case pad

    /// `nil` on an iPhone, and in an iPad's window that is too small for the keys.
    public init?(size: CGSize, isPad: Bool) {
        guard min(size.width, size.height) >= (isPad ? 480 : 600), size.width >= 600 else { return nil }
        self = isPad ? .pad : .duo
    }

    static let preferencePrefix = "session.keyboard."
    var switchPreferenceKey: String { preferenceKey + ".switchTimes" }
    var preferenceKey: String { Self.preferencePrefix + rawValue }
}

extension DeckLayout {
    /// Where the trackpad that shares the deck with MiniBook's own keyboard goes.
    public enum KeyboardTrackpad: Sendable, Hashable {
        case none, below, beside
    }

    private static let margin = 8.0
    /// The home indicator is thinner than what the system keeps free for it.
    public static func bottomMargin(_ inset: Double) -> Double { max(0, inset - 14) }
    /// Of the trackpad below the keys, with the gap above it.
    static let padBelowKeys = 92.0
    /// What the keyboard may take of a screen that is wider than high.
    static let sidewaysShare = 0.422

    /// Beside the keys where the screen is wider than high: below them it would leave the desktop too little.
    public static func trackpad(for choice: KeyboardChoice, in window: ViewSize) -> KeyboardTrackpad {
        guard choice == .keyboardAndTrackpad else { return .none }
        return window.width > window.height ? .beside : .below
    }

    /// How far up MiniBook's own keyboard goes: a row for the workspaces or the function keys and five of keys, as
    /// high as they are wide on an upright screen.
    public static func keyboardReach(in window: ViewSize, bottomInset: Double, choice: KeyboardChoice) -> Double {
        let fixed = 2 * margin + bottomMargin(bottomInset) + 50 + 4 * keySpacing
        let isUpright = window.height >= window.width
        let key = isUpright ? (window.width - 2 * margin + keySpacing) / MacKeyboardLayout.ansi.unitWidth
            : (window.height * sidewaysShare - fixed) / 5
        let keys = fixed + 5 * min(max(key, 24), maximumRowHeight)
        return (keys + (trackpad(for: choice, in: window) == .below ? padBelowKeys : 0)).rounded()
    }

    /// The keys of MiniBook's own keyboard, all of them whatever the height, and the trackpad the person chose with them.
    /// - Parameter functionRow: Off where the row of workspaces has its place.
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
        self.init(keyboard: keyboard, keys: keys, trackpadRegions: regions)
    }
}

extension SessionUIState {
    /// What the keyboard button brings up here.
    public var keyboardChoice: KeyboardChoice { largeScreen.map { keyboardChoices[$0] ?? .keyboard } ?? .system }

    /// The keyboard button brings up MiniBook's own keyboard. The laptop fold has one in a pane of its own.
    public var hasOwnKeyboard: Bool { !isDeckDocked && keyboardChoice != .system }

    /// A hardware keyboard does without one on the screen, as with iOS's, until the person asks for it.
    var isKeyboardUnasked: Bool {
        hasHardwareKeyboard && hasOwnKeyboard && inputPanel == .systemKeyboard && !hasAskedForKeyboard
    }
}

extension SessionModel {
    /// Reported by the view layer: the device was opened, shut or turned, or its window has another size.
    public func setLargeScreen(_ screen: LargeScreen?) {
        guard uiState.largeScreen != screen else { return }
        let hadOwn = uiState.hasOwnKeyboard
        uiState.largeScreen = screen
        if hadOwn != uiState.hasOwnKeyboard { keyboardChanged() }
        putKeyboardAwayIfUnasked()
    }

    /// The person chose what the keyboard button brings up on this kind of screen, and it comes up. Choosing anywhere but on
    /// the switch (`isOnSwitch`) they have found the menu, and need no switch.
    public func setKeyboardChoice(_ choice: KeyboardChoice, isOnSwitch: Bool = false) {
        guard let screen = uiState.largeScreen, offersInput else { return }
        if !isOnSwitch { endKeyboardSwitch() }
        if uiState.keyboardChoice != choice {
            uiState.keyboardChoices[screen] = choice
            savedDefaults?.set(choice.rawValue, forKey: screen.preferenceKey)
            keyboardChanged()
        }
        uiState.hasAskedForKeyboard = true
        setDeckPage(.keyboard)
    }

    private func keyboardChanged() {
        cancelGestures()
        commitMarkedText()
        uiState.keyboardHeight = nil
    }

    func setHardwareKeyboard(_ isAttached: Bool) {
        guard uiState.hasHardwareKeyboard != isAttached else { return }
        uiState.hasHardwareKeyboard = isAttached
        uiState.hasAskedForKeyboard = false
        if isAttached {
            putKeyboardAwayIfUnasked()
        } else if uiState.isKeyboardPutAway {
            uiState.applyPanel { setInputPanel(.systemKeyboard) }
        }
    }

    /// It stays what the next session opens with, as in ``keyboardWentAway()``.
    func putKeyboardAwayIfUnasked() {
        guard uiState.isKeyboardUnasked else { return }
        if uiState.panelContext == .standard { uiState.panelStore.hold(.systemKeyboard) }
        uiState.applyPanel { setInputPanel(.hidden) }
        uiState.isKeyboardPutAway = true
    }
}

/// The switch between MiniBook's keyboard and iOS's beside the toolbar, the first time a keyboard opens on each kind of screen.
extension SessionModel {
    /// Once more after a keyboard that was closed without an answer.
    private static let keyboardSwitchTimes = 2

    public var showsKeyboardSwitch: Bool {
        mayShowKeyboardSwitch && uiState.keyboardSwitch != nil && uiState.keyboardSwitch == uiState.largeScreen
    }

    /// A keyboard is open that the person can choose. Changes are for ``updateKeyboardSwitch()``.
    public var mayShowKeyboardSwitch: Bool {
        uiState.largeScreen != nil && !uiState.isDeckDocked && !uiState.hasHardwareKeyboard && offersInput && uiState.inputPanel == .systemKeyboard
    }

    /// Reported by the view layer: ``mayShowKeyboardSwitch``, the open panel or the screen changed.
    public func updateKeyboardSwitch() {
        // Shut or folded with the keyboard open, the Duo has the same switch once it is open again.
        if uiState.inputPanel != .systemKeyboard { uiState.keyboardSwitch = nil }
        guard mayShowKeyboardSwitch, let screen = uiState.largeScreen, uiState.keyboardSwitch != screen else { return }
        let times = keyboardSwitchTimes(on: screen)
        guard times < Self.keyboardSwitchTimes else { return }
        setKeyboardSwitchTimes(times + 1, on: screen)
        uiState.keyboardSwitch = screen
    }

    /// The keyboard is about to go and the person need not have closed it. Then this time does not count.
    func keepKeyboardSwitch() {
        guard showsKeyboardSwitch, let screen = uiState.largeScreen else { return }
        setKeyboardSwitchTimes(max(0, keyboardSwitchTimes(on: screen) - 1), on: screen)
    }

    /// Done, or a choice made elsewhere: it does not come back on this kind of screen.
    public func endKeyboardSwitch() {
        guard let screen = uiState.largeScreen else { return }
        setKeyboardSwitchTimes(Self.keyboardSwitchTimes, on: screen)
        uiState.keyboardSwitch = nil
    }

    private func keyboardSwitchTimes(on screen: LargeScreen) -> Int {
        // Another session may have shown it since.
        savedDefaults?.integer(forKey: screen.switchPreferenceKey) ?? uiState.keyboardSwitchTimes[screen] ?? 0
    }

    private func setKeyboardSwitchTimes(_ times: Int, on screen: LargeScreen) {
        uiState.keyboardSwitchTimes[screen] = times
        savedDefaults?.set(times, forKey: screen.switchPreferenceKey)
    }
}
