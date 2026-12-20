// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import RemoteDesktopInteraction
import MiniBookKit
import SwiftUI

/// Keep common Mac shortcuts in thumb reach. These operate on the Mac's selection and clipboard.
/// In particular ⌘V has a different job from the system Paste control on the floating strip.
struct TrackpadTools: View {
    let session: SessionModel
    /// The workspace strip is above the trackpad, with an esc of its own.
    var hasStrip = false

    var body: some View {
        GeometryReader { proxy in
            let gap: CGFloat = 6
            let slots = Int((proxy.size.width + gap) / (44 + gap))
            HStack(spacing: gap) {
                if slots >= 7, !hasStrip {
                    Button { session.pressKey(.escape) } label: { Text("esc") }
                        .accessibilityLabel("Escape")
                        .accessibilityIdentifier("quick-escape")
                }
                if session.showsWorkspaceStrip {
                    // Omarchy copies and pastes with the same keys. Its other shortcuts are not a
                    // Mac's (⌘T floats a window), and the strip has the ones worth a button.
                    shortcut("editing.copy")
                    shortcut("editing.paste")
                } else {
                    macShortcuts(slots: slots)
                }
                Button {
                    session.setPresentedTool(.composeText)
                } label: {
                    Image(systemName: "square.and.pencil")
                }
                .disabled(!session.canPresent(.composeText))
                .accessibilityLabel("Compose Text")
                .accessibilityHint("Review typed or dictated text before sending it")
                .accessibilityIdentifier("quick-compose")
            }
            .font(.system(.callout, design: .rounded).weight(.medium))
            .lineLimit(1)
            .minimumScaleFactor(0.65)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .buttonStyle(KeyCapButtonStyle())
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
        }
        .frame(height: 44)
    }

    @ViewBuilder
    private func macShortcuts(slots: Int) -> some View {
        if slots >= 6 { shortcut("editing.undo") }
        shortcut("editing.copy")
        shortcut("editing.paste")
        if slots >= 4 { shortcut("system.appSwitcher", icon: "rectangle.on.rectangle") }
        if slots >= 5 { shortcut("system.spotlight", icon: "magnifyingglass") }
        if slots >= 8 { shortcut("system.missionControl", icon: "rectangle.3.group") }
        if slots >= 9 { shortcut("windows.newTab") }
        if slots >= 10 { shortcut("windows.cycle") }
    }

    @ViewBuilder
    private func shortcut(_ id: String, icon: String? = nil) -> some View {
        if let shortcut = ShortcutCatalog.shortcut(withID: id) {
            Button {
                session.perform(shortcut)
            } label: {
                if let icon {
                    Image(systemName: icon)
                } else {
                    Text(verbatim: shortcut.symbols)
                }
            }
            .accessibilityLabel(shortcut.title)
            .accessibilityHint(hint(for: id))
            .accessibilityShowsLargeContentViewer { Text(shortcut.title) }
            .accessibilityIdentifier("quick-\(id)")
        }
    }

    private func hint(for id: String) -> Text {
        switch id {
        case "editing.copy": Text("Copies the selection on \(session.title)")
        case "editing.paste": Text("Pastes from the clipboard on \(session.title)")
        default: Text("")
        }
    }
}
