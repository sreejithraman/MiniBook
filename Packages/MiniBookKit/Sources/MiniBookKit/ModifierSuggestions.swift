// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Foundation
public import RemoteDesktopCore
public import RemoteDesktopInteraction

/// A shortcut offered while the modifiers it starts with are on.
public struct ModifierSuggestion: Sendable, Hashable, Identifiable {
    public var shortcut: Shortcut
    /// The Omarchy action, which can go to the window over SSH instead of as keys.
    public var omarchy: OmarchyShortcut?

    public var id: String { shortcut.id }
    public var title: String { shortcut.title }
    /// The key still to press.
    public var keyLabel: String { shortcut.key.shortcutSymbol }

    init(_ shortcut: Shortcut, omarchy: OmarchyShortcut? = nil) {
        self.shortcut = shortcut
        self.omarchy = omarchy
    }

    /// The most common next keys for these modifiers. None on a computer whose shortcuts are not known, and on Omarchy
    /// only the desktop's own: what Ctrl does is up to the app in front, and in a terminal Ctrl-C stops a command.
    public static func suggestions(for modifiers: KeyModifiers, on desktop: DesktopKind) -> [ModifierSuggestion] {
        let (command, control, option, shift) = (modifiers.hasCommand, modifiers.hasControl, modifiers.hasOption, modifiers.hasShift)
        guard !modifiers.contains(.function) else { return [] }
        switch (desktop, command, control, option, shift) {
        case (.mac, true, false, false, false):
            return ["editing.copy", "editing.paste", "editing.undo", "editing.selectAll", "editing.find"]
                .compactMap(ShortcutCatalog.shortcut(withID:)).map { ModifierSuggestion($0) }
        case (.mac, true, false, false, true):
            return [
                selecting("lineStart", String(localized: "Line Start", bundle: #bundle), .leftCommand, .leftArrow),
                selecting("lineEnd", String(localized: "Line End", bundle: #bundle), .leftCommand, .rightArrow),
                selecting("top", String(localized: "Top", bundle: #bundle), .leftCommand, .upArrow),
                selecting("bottom", String(localized: "Bottom", bundle: #bundle), .leftCommand, .downArrow),
            ]
        case (.mac, false, false, true, true):
            return [
                selecting("previousWord", String(localized: "Previous Word", bundle: #bundle), .leftOption, .leftArrow),
                selecting("nextWord", String(localized: "Next Word", bundle: #bundle), .leftOption, .rightArrow),
            ]
        case (.omarchy, true, false, false, false):
            return [OmarchyShortcut.terminal, .menu, .fullScreen, .close].map { ModifierSuggestion($0.shortcut, omarchy: $0) }
        default: return []
        }
    }

    private static func selecting(_ id: String, _ title: String, _ modifier: KeyModifiers, _ key: KeyCode) -> ModifierSuggestion {
        ModifierSuggestion(Shortcut(id: "selection.\(id)", title: title, category: .editing, modifiers: modifier.union(.leftShift), key: key))
    }
}

extension SessionModel {
    /// What to offer for the modifiers that are on, while a panel is there to press them on and until the person points.
    public var modifierSuggestions: [ModifierSuggestion] {
        let ui = uiState
        guard acceptsInput, !ui.areSuggestionsDismissed, !ui.isArrowPadShown, !ui.modifiers.isEmpty, !ui.isPasswordEntryPresented,
              ui.isDeckDocked || ui.isKeyboardRequested || ui.deckSurface != nil else { return [] }
        return ModifierSuggestion.suggestions(for: ui.modifiers.activeModifiers, on: desktopKind)
    }

    public func perform(_ suggestion: ModifierSuggestion) {
        if let omarchy = suggestion.omarchy { perform(omarchy) } else { perform(suggestion.shortcut) }
        // A locked modifier is still on, and so is what it offers.
    }
}

extension SessionModel {
    /// Runs a step of this person's own pointing. If it moves the pointer, that says what the modifiers are for, and
    /// what is attached no longer changes the panel. A pointer that glides on or that someone moves at the computer
    /// says neither.
    public func pointing<Result>(_ step: () -> Result) -> Result {
        let (before, display) = (uiState.pointer, uiState.pointerDisplay)
        defer {
            if uiState.pointer != before || uiState.pointerDisplay != display {
                uiState.isOpeningUndecided = false
                if !uiState.areSuggestionsDismissed, !uiState.modifiers.isEmpty { uiState.areSuggestionsDismissed = true }
            }
        }
        return step()
    }
}

extension ModifierLatch {
    /// Shift is worth pressing next: something else is on and it is not.
    public var invitesShift: Bool { !isActive(.shift) && [.control, .option, .command].contains(where: isActive) }
}
