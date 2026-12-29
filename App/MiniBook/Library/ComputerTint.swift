// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import SwiftUI

/// The colours a computer is recognised by outside a session: its symbol, and the tile or empty preview behind it.
/// Neutral for one that is neither known nor told of a colour.
struct ComputerTint {
    let tile: Color
    let symbol: Color

    /// `color` is what the person chose, or else what the computer told of.
    init(color: DesktopColor? = nil, kind: ComputerKind?) {
        guard let color = color ?? DesktopColor.automatic(for: kind) else {
            tile = Color(uiColor: .secondarySystemFill)
            symbol = .primary
            return
        }
        // In dark appearance as in its session.
        let accent = SessionAccent(color: color == .automatic(for: kind) ? nil : color, kind: kind)
        tile = Color(light: Color(color.wash), dark: accent.body)
        symbol = Color(light: Color(color.ink), dark: accent.mark).highContrast(.primary)
    }
}
