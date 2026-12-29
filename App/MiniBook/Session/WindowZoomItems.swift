// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import SwiftUI

/// Whole Window and Window Width, for a menu of zoom options. Nothing where the computer has no front window to ask
/// for. The Mac is asked as the menu opens, and again when one is chosen.
struct WindowZoomItems: View {
    let session: SessionModel
    /// Neither was possible after all, with what to say about it.
    var onUnavailable: (String) -> Void

    var body: some View {
        if session.offersWindowZoom {
            Group {
                Button("Whole Window", systemImage: "macwindow") { session.startZoom(to: .whole, onUnavailable: onUnavailable) }
                    .accessibilityIdentifier("zoom-whole-window")
                Button("Window Width", systemImage: "arrow.left.and.right.square") { session.startZoom(to: .width, onUnavailable: onUnavailable) }
                    .accessibilityIdentifier("zoom-window-width")
            }
            .disabled(session.windowZoomState != .available)
            .task { await session.checkWindowZoom() }
        }
    }
}

extension SessionModel {
    /// Outlives the menu it was chosen in, by three seconds at most.
    func startZoom(to zoom: WindowZoom, onUnavailable: @escaping (String) -> Void) {
        Task {
            guard await self.zoom(to: zoom) == .unavailable else { return }
            onUnavailable(String(localized: "The computer didn’t say where its front window is, or it’s on another display. The zoom didn’t change."))
        }
    }
}

/// The same two for assistive technologies, on the zoom control. Asked for while the control has their focus.
struct WindowZoomActions: ViewModifier {
    let session: SessionModel
    @AccessibilityFocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        content
            .accessibilityActions {
                if session.windowZoomState == .available {
                    Button("Whole Window") { start(.whole) }
                    Button("Window Width") { start(.width) }
                }
            }
            .accessibilityFocused($isFocused)
            .task(id: isFocused) {
                while isFocused, !Task.isCancelled {
                    await session.checkWindowZoom()
                    try? await Task.sleep(for: .seconds(3))
                }
            }
    }

    private func start(_ zoom: SessionModel.WindowZoom) {
        session.startZoom(to: zoom) { AccessibilityNotification.Announcement($0).post() }
    }
}
