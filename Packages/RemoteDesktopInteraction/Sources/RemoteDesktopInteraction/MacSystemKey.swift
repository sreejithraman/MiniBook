// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation
public import RemoteDesktopCore

/// A key of a MacBook's top row that the Mac acts on itself, rather than an F-key, and that a Mac's
/// Screen Sharing passes on. With fn it is the F-key in its place (``functionKey``).
///
/// Only keys a Mac acts on through Screen Sharing are here. Its agent posts no system-defined
/// events, so brightness, volume and the media keys never reach the Mac's own handling: those
/// places keep their F-keys (Docs/protocol/apple-screen-sharing.md, "System keys").
public enum MacSystemKey: String, Sendable, Hashable, CaseIterable {
    case missionControl
    case spotlight

    /// The F-key in the key's place on a MacBook, which fn turns it back into.
    public var functionKey: KeyCode {
        switch self {
        case .missionControl: .f3
        case .spotlight: .f4
        }
    }

    public var title: String {
        switch self {
        case .missionControl: String(localized: "Mission Control", bundle: #bundle)
        case .spotlight: String(localized: "Spotlight", bundle: #bundle)
        }
    }

    /// The SF Symbol drawn on the key, after the legend printed on a MacBook's.
    public var systemImage: String {
        switch self {
        case .missionControl: "rectangle.3.group"
        case .spotlight: "magnifyingglass"
        }
    }

    /// The shortcut that does what the key does, for a key the Mac has no key of its own for over
    /// Screen Sharing. `nil` for a key sent as itself.
    public var shortcut: Shortcut? {
        switch self {
        case .missionControl: nil
        // There is no Spotlight key on the wire; ⌘Space opens it.
        case .spotlight: ShortcutCatalog.shortcut(withID: "system.spotlight")
        }
    }

    /// The key sent for it, for one sent as itself.
    public var key: KeyCode? {
        switch self {
        case .missionControl: .missionControl
        case .spotlight: nil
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
}
