// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import SwiftUI

/// The colours that mark what is on in a session's controls: those of the computer's theme, or else of the app
/// icon for that kind of computer, a lit screen in a dark body. One treatment does for the toolbar and the flat keys alike: a deep
/// tile with the symbol on it lit.
struct SessionAccent: Equatable {
    /// Behind ``glyph``. Opaque, so that they keep their contrast on glass over any picture.
    let tile: Color
    /// The top of the icon's screen.
    let glyph: Color
    /// The bottom of it, for faint washes.
    let solid: Color
    /// Marks one thing on a ``tile`` that is lit as a whole, such as a window of the current workspace.
    var highlight: Color { glyph.opacity(0.18) }

    /// From `AppIcon`'s `ScreenDark.svg`.
    static let mac = SessionAccent(
        tile: Color(red: 0.165, green: 0.267, blue: 0.392), glyph: Color(red: 0.659, green: 0.902, blue: 1),
        solid: Color(red: 0.184, green: 0.545, blue: 1)
    )
    /// From `AppIconOmarchy`'s `Screen.svg`.
    static let omarchy = SessionAccent(
        tile: Color(red: 0.165, green: 0.337, blue: 0.212), glyph: Color(red: 0.824, green: 1, blue: 0.604),
        solid: Color(red: 0.224, green: 0.839, blue: 0.353)
    )
}

extension SessionAccent {
    /// As light and as strong as our own, whatever the theme's colour is.
    init(_ color: DesktopColor) {
        self = color == .macBlue ? .mac : SessionAccent(tile: Color(color.accentTile), glyph: Color(color.accentGlyph), solid: Color(color.accentSolid))
    }
}

private extension Color {
    init(_ color: DesktopColor) { self.init(red: color.red, green: color.green, blue: color.blue) }
}

extension SessionModel {
    var accent: SessionAccent { desktopAccent.map(SessionAccent.init) ?? (shownKind == .omarchy ? .omarchy : .mac) }
}

extension EnvironmentValues {
    @Entry var sessionAccent = SessionAccent.mac
}

/// Marks a control on the toolbar with a tile like the deck's keys.
struct ToolbarTile: View {
    let fill: Color

    var body: some View {
        RoundedRectangle(cornerRadius: KeyTone.cornerRadius).fill(fill).flatOutline().padding(4)
    }
}

/// Under the symbol of a control that is on, beside one that a ``ToolbarTile`` marks as chosen.
struct ToolbarDot: View {
    @Environment(\.sessionAccent) private var accent

    var body: some View {
        Circle().fill(accent.glyph).frame(width: 4, height: 4).padding(.bottom, 3)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
