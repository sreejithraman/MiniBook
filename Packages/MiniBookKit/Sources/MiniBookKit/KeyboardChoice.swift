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

    /// What the person chose, whether or not a hardware keyboard has its place for now.
    var chosenPanel: InputPanel { uiState.isKeyboardPutAway ? .systemKeyboard : uiState.inputPanel }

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
    /// How often the person closes a keyboard that has the switch before it stays away: it comes back once.
    private static let keyboardSwitchTimes = 2

    /// A keyboard is open that the person can choose, and they have not done so yet.
    public var showsKeyboardSwitch: Bool {
        guard let screen = uiState.largeScreen, !uiState.isDeckDocked, !uiState.hasHardwareKeyboard, offersInput, uiState.inputPanel == .systemKeyboard else { return false }
        return keyboardSwitchTimes(on: screen) < Self.keyboardSwitchTimes
    }

    /// Before another panel takes its place. What iOS, a fold or a hardware keyboard does to it is not the person's answer.
    func keyboardClosed() {
        guard !uiState.isApplyingPanel, showsKeyboardSwitch, let screen = uiState.largeScreen else { return }
        setKeyboardSwitchTimes(keyboardSwitchTimes(on: screen) + 1, on: screen)
    }

    /// Done, or a choice made elsewhere: it does not come back on this kind of screen.
    public func endKeyboardSwitch() {
        guard let screen = uiState.largeScreen else { return }
        setKeyboardSwitchTimes(Self.keyboardSwitchTimes, on: screen)
    }

    private func keyboardSwitchTimes(on screen: LargeScreen) -> Int {
        // Observed, unlike what is saved, which another session may have changed since.
        let own = uiState.keyboardSwitchTimes[screen] ?? 0
        return savedDefaults?.integer(forKey: screen.switchPreferenceKey) ?? own
    }

    private func setKeyboardSwitchTimes(_ times: Int, on screen: LargeScreen) {
        savedDefaults?.set(times, forKey: screen.switchPreferenceKey)
        uiState.keyboardSwitchTimes[screen] = times
    }
}
