// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import SwiftUI
import UIKit

/// The colours that mark what is on in a session's controls: those the computer was given or its theme has, or else
/// of the app icon for that kind of computer, a lit screen in a dark body. One treatment does for the toolbar and the
/// flat keys alike: a deep tile with the symbol on it lit, which Increase Contrast turns into a bright tile with a dark symbol.
struct SessionAccent: Equatable {
    /// Behind ``glyph``. Opaque, so that they keep their contrast on glass over any picture.
    let tile: Color
    /// The top of the icon's screen. Only on a ``tile``: with Increase Contrast it is dark.
    let glyph: Color
    /// The bottom of it, for faint washes.
    let solid: Color
    /// The lit colour at any contrast, for a dot or an outline that is on the deck or the picture and not on a ``tile``.
    let mark: Color
    /// What ``mark`` is lit on, also at any contrast.
    let body: Color
    /// Marks one thing on a ``tile`` that is lit as a whole, such as a window of the current workspace.
    var highlight: Color { glyph.opacity(0.18) }

    /// What the colours are made from. Those that follow the contrast setting never equal each other.
    private let source: [Color]

    init(tile: Color, glyph: Color, solid: Color) {
        source = [tile, glyph, solid]
        self.tile = tile.highContrast(glyph)
        self.glyph = glyph.highContrast(tile)
        self.solid = solid
        mark = glyph
        body = tile
    }

    static func == (one: Self, other: Self) -> Bool { one.source == other.source }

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
    /// For a computer that is not known to be either and told of no colour.
    static let neutral = SessionAccent(
        tile: Color(white: 0.28), glyph: Color(white: 0.96), solid: Color(white: 0.56)
    )
}

extension SessionAccent {
    /// As light and as strong as our own, whatever the theme's colour is.
    init(_ color: DesktopColor) {
        self = color == .macBlue ? .mac : SessionAccent(tile: Color(color.accentTile), glyph: Color(color.accentGlyph), solid: Color(color.accentSolid))
    }

    /// `color` is what the person chose, or else what the computer told of.
    init(color: DesktopColor?, kind: ComputerKind?) {
        self = color.map(SessionAccent.init) ?? kind.map { $0 == .omarchy ? .omarchy : .mac } ?? .neutral
    }
}

extension SessionModel {
    var accent: SessionAccent { SessionAccent(color: computer.chosenColor?.color ?? desktopAccent, kind: shownKind) }
}

extension EnvironmentValues {
    @Entry var sessionAccent = SessionAccent.neutral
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
        Circle().fill(accent.mark).frame(width: 4, height: 4).padding(.bottom, 3)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
