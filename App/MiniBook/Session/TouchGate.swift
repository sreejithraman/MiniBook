// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import SwiftUI
import UIKit

/// A clear view over the whole window that handles touches in the places of a ``PanelMove``.
struct TouchGate: UIViewRepresentable {
    /// For UI tests, which present iOS's keyboard at a controlled pace.
    static let isKeyboardSlow: Bool = {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-MiniBookKeyboardIsSlow")
        #else
        false
        #endif
    }()

    let move: PanelMove?

    func makeUIView(context: Context) -> Gate { Gate() }
    func updateUIView(_ view: Gate, context: Context) { view.panelMove = move }

    final class Gate: UIView {
        var panelMove: PanelMove?

        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            // By the event's own time.
            panelMove?.refuses(point, at: event?.timestamp ?? ProcessInfo.processInfo.systemUptime) == true ? self : nil
        }
    }
}
