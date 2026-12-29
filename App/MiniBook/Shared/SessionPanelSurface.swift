// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// What a panel that opens over the remote desktop stands on: dark whatever the desktop shows, so that its small
/// grey words can be read over a white window too, and opaque with Reduce Transparency.
private struct SessionPanelSurface: View {
    @Environment(\.accessibilityReduceTransparency) private var isOpaque

    var body: some View {
        if isOpaque {
            Color(white: 0.13)
        } else {
            Rectangle().fill(.thickMaterial).overlay(.black.opacity(0.3))
        }
    }
}

extension View {
    /// For the content of a popover or sheet over a session.
    func sessionPanelBackground() -> some View {
        presentationBackground { SessionPanelSurface().environment(\.colorScheme, .dark) }
    }
}
