// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import RemoteDesktopInteraction
import MiniBookKit
import SwiftUI

/// Keep common Mac shortcuts in thumb reach. These operate on the Mac's selection and clipboard.
/// In particular ⌘V has a different job from the system Paste control on the floating strip.
struct TrackpadTools: View {
    let session: SessionModel
    let commands: [SessionCommand]

    private static let gap: CGFloat = 6

    /// What there is room for. With the workspace strip above the trackpad, which has an esc of its own,
    /// it is an Omarchy desktop: it copies and pastes with the same keys, but its other shortcuts are not a
    /// Mac's (⌘T floats a window), and the strip has the ones worth a button.
    static func commands(for session: SessionModel, width: CGFloat, hasStrip: Bool) -> [SessionCommand] {
        let slots = Int((width + gap) / (44 + gap))
        var ids = ["editing.copy", "editing.paste"]
        if !session.showsWorkspaceStrip {
            if slots >= 6 { ids.insert("editing.undo", at: 0) }
            let more = [(4, "system.appSwitcher"), (5, "system.spotlight"), (8, "system.missionControl"), (9, "windows.newTab"), (10, "windows.cycle")]
            ids += more.filter { slots >= $0.0 }.map(\.1)
        }
        return (slots >= 7 && !hasStrip ? [.key(.escape)] : [])
            + ids.compactMap(ShortcutCatalog.shortcut(withID:)).map(SessionCommand.shortcut) + [.composeText]
    }

    var body: some View {
        HStack(spacing: Self.gap) {
            ForEach(commands, id: \.self) { button($0) }
        }
        .font(.system(.callout, design: .rounded).weight(.medium))
        .lineLimit(1)
        .minimumScaleFactor(0.65)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .buttonStyle(KeyCapButtonStyle())
        .frame(height: 44)
    }

    @ViewBuilder
    private func button(_ command: SessionCommand) -> some View {
        switch command {
        case .shortcut(let shortcut): button(shortcut)
        case .composeText:
            Button {
                session.setPresentedTool(.composeText)
            } label: {
                Image(systemName: "square.and.pencil")
            }
            .disabled(!session.canPresent(.composeText))
            .accessibilityLabel("Compose Text")
            .accessibilityHint("Review typed or dictated text before sending it")
            .accessibilityIdentifier("quick-compose")
        default:
            Button { session.pressKey(.escape) } label: { Text("esc") }
                .accessibilityLabel("Escape")
                .accessibilityIdentifier("quick-escape")
        }
    }

    private func button(_ shortcut: Shortcut) -> some View {
        Button {
            session.perform(shortcut)
        } label: {
            if let icon = icon(for: shortcut.id) {
                Image(systemName: icon)
            } else {
                Text(verbatim: shortcut.symbols)
            }
        }
        .accessibilityLabel(shortcut.title)
        .accessibilityHint(hint(for: shortcut.id))
        .accessibilityShowsLargeContentViewer { Text(shortcut.title) }
        .accessibilityIdentifier("quick-\(shortcut.id)")
    }

    private func icon(for id: String) -> String? {
        switch id {
        case "system.appSwitcher": "rectangle.on.rectangle"
        case "system.spotlight": "magnifyingglass"
        case "system.missionControl": "rectangle.3.group"
        default: nil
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
