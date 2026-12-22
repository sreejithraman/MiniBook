// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation
public import RemoteDesktopCore

/// A key of a MacBook's top row that the Mac acts on itself, rather than an F-key, and that a Mac's
/// Screen Sharing passes on. With fn it is the F-key in its place (``functionKey``).
///
/// Only keys a Mac acts on through Screen Sharing are here, as checked on Macs. Its agent posts no
/// system-defined events, so volume and the media keys never reach the Mac's own handling, and
/// those places keep their F-keys (Docs/protocol/apple-screen-sharing.md, "System keys").
public enum MacSystemKey: Sendable, Hashable, CaseIterable {
    /// Brightness, Dictation and Do Not Disturb go as the Mac keyboard's own key codes, which only
    /// sealed input carries. A press is one step of brightness.
    case brightnessDown
    case brightnessUp
    case missionControl
    case spotlight
    case dictation
    case doNotDisturb

    /// The F-key in the key's place on a MacBook, which fn turns it back into.
    public var functionKey: KeyCode {
        switch self {
        case .brightnessDown: .f1
        case .brightnessUp: .f2
        case .missionControl: .f3
        case .spotlight: .f4
        case .dictation: .f5
        case .doNotDisturb: .f6
        }
    }

    public var title: String {
        switch self {
        case .brightnessDown: String(localized: "Brightness Down", bundle: #bundle)
        case .brightnessUp: String(localized: "Brightness Up", bundle: #bundle)
        case .missionControl: String(localized: "Mission Control", bundle: #bundle)
        case .spotlight: String(localized: "Spotlight", bundle: #bundle)
        case .dictation: String(localized: "Dictation", bundle: #bundle)
        case .doNotDisturb: String(localized: "Do Not Disturb", bundle: #bundle)
        }
    }

    /// The SF Symbol drawn on the key, after the legend printed on a MacBook's.
    public var systemImage: String {
        switch self {
        case .brightnessDown: "sun.min"
        case .brightnessUp: "sun.max"
        case .missionControl: "rectangle.3.group"
        case .spotlight: "magnifyingglass"
        case .dictation: "mic"
        case .doNotDisturb: "moon"
        }
    }

    /// What one press of the key sends: its own key, without modifiers of its own. Spotlight is
    /// ⌘Space instead, which works on any Mac session; its own key code works too, but only where
    /// input is sealed.
    public var shortcut: Shortcut {
        switch self {
        case .brightnessDown: own(.brightnessDown)
        case .brightnessUp: own(.brightnessUp)
        case .missionControl: own(.missionControl)
        case .spotlight: ShortcutCatalog.spotlight
        case .dictation: own(.dictation)
        case .doNotDisturb: own(.doNotDisturb)
        }
    }

    private func own(_ key: KeyCode) -> Shortcut {
        Shortcut(id: "macBook.\(self)", title: title, category: .system, modifiers: [], key: key)
    }

    /// The keys a session can send: those sent as the Mac's own key codes only where it takes them.
    public static func available(takingMacKeyCodes: Bool) -> Set<MacSystemKey> {
        Set(allCases.filter { takingMacKeyCodes || $0.shortcut.key.macKeyCode == nil })
    }
}
