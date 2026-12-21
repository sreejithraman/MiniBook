// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation
public import RemoteDesktopCore

/// A key of a MacBook's top row that the Mac acts on itself, rather than an F-key, and that a Mac's
/// Screen Sharing passes on. With fn it is the F-key in its place (``functionKey``).
///
/// Only keys a Mac acts on through Screen Sharing are here, as checked on a Mac (macOS 27.3). Its
/// agent posts no system-defined events, so brightness, volume and the media keys never reach the
/// Mac's own handling: those places keep their F-keys
/// (Docs/protocol/apple-screen-sharing.md, "System keys").
public enum MacSystemKey: String, Sendable, Hashable, CaseIterable {
    case missionControl
    case spotlight
    /// Dictation and Do Not Disturb go as the Mac keyboard's own key codes, which only sealed input
    /// carries.
    case dictation
    case doNotDisturb

    /// The F-key in the key's place on a MacBook, which fn turns it back into.
    public var functionKey: KeyCode {
        switch self {
        case .missionControl: .f3
        case .spotlight: .f4
        case .dictation: .f5
        case .doNotDisturb: .f6
        }
    }

    public var title: String {
        switch self {
        case .missionControl: String(localized: "Mission Control", bundle: #bundle)
        case .spotlight: String(localized: "Spotlight", bundle: #bundle)
        case .dictation: String(localized: "Dictation", bundle: #bundle)
        case .doNotDisturb: String(localized: "Do Not Disturb", bundle: #bundle)
        }
    }

    /// The SF Symbol drawn on the key, after the legend printed on a MacBook's.
    public var systemImage: String {
        switch self {
        case .missionControl: "rectangle.3.group"
        case .spotlight: "magnifyingglass"
        case .dictation: "mic"
        case .doNotDisturb: "moon"
        }
    }

    /// The shortcut that does what the key does, for a key the Mac has no key of its own for over
    /// Screen Sharing. `nil` for a key sent as itself.
    public var shortcut: Shortcut? {
        switch self {
        case .missionControl, .dictation, .doNotDisturb: nil
        // Spotlight's key code does nothing over Screen Sharing; ⌘Space opens it.
        case .spotlight: ShortcutCatalog.shortcut(withID: "system.spotlight")
        }
    }

    /// The key sent for it, for one sent as itself.
    public var key: KeyCode? {
        switch self {
        case .missionControl: .missionControl
        case .spotlight: nil
        case .dictation: .dictation
        case .doNotDisturb: .doNotDisturb
        }
    }

    /// What one press of the key sends, with `modifiers` already held: a stroke of its own key,
    /// or its shortcut in one burst.
    public func events(modifiers: KeyModifiers) -> [InputEvent] {
        if let key {
            let held = modifiers.subtracting(.function)
            return [.key(KeyEvent(key: key, modifiers: held, phase: .down)), .key(KeyEvent(key: key, modifiers: held, phase: .up))]
        }
        guard let shortcut else { return [] }
        let chord = shortcut.chord(holding: modifiers)
        return chord.press + chord.release
    }

    /// The keys a session can send: those sent as the Mac's own key codes only where it takes them.
    public static func available(takingMacKeyCodes: Bool) -> Set<MacSystemKey> {
        Set(allCases.filter { takingMacKeyCodes || $0.key?.macKeyCode == nil })
    }
}
