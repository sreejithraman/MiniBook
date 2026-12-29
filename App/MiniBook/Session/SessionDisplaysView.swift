// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import RemoteDesktopCore
import SwiftUI

/// The remote displays, and what an attached monitor or another window shows. Zoom and quality are elsewhere.
struct SessionDisplaysView: View {
    let session: SessionModel
    /// A choice was made.
    var onChoose: () -> Void = {}

    @Environment(\.openWindow) private var openWindow

    private var outputs: ExternalDisplayController { .shared }

    var body: some View {
        let displays = session.layout.displays
        let modes = session.availableExternalDisplayModes
        VStack(alignment: .leading, spacing: 0) {
            if displays.count > 1 {
                if !modes.isEmpty { heading("Remote Displays") }
                ForEach(displays) { display in
                    let number = session.number(of: display.id) ?? 1
                    MenuRow(title: display.name, detail: display.resolution, isChosen: display.id == session.selectedDisplay?.id) {
                        NumberedDisplay(number: number)
                    } action: {
                        session.selectDisplay(display.id)
                        onChoose()
                    }
                    .accessibilityIdentifier("display-\(number)")
                }
            }
            if displays.count > 1, modes.isEmpty, outputs.offersDisplayWindow, let other = displays.first(where: { $0.id != session.selectedDisplay?.id }) {
                Divider().padding(.vertical, 4)
                MenuRow(title: String(localized: "Open “\(other.name)” in New Window")) {
                    Image(systemName: "macwindow.badge.plus")
                } action: {
                    openWindow(id: "session", value: SessionWindowID(sessionID: session.id, displayID: other.id.rawValue))
                    onChoose()
                }
                .accessibilityIdentifier("open-display-window")
            }
            if !modes.isEmpty {
                if displays.count > 1 { Divider().padding(.vertical, 4) }
                heading(outputs.isWindow ? "Other Window" : "External Display")
                ForEach(modes, id: \.self) { mode in
                    MenuRow(title: outputs.isWindow ? mode.windowTitle : mode.title, detail: explanation(of: mode), isChosen: mode == session.externalDisplayMode) {
                        Image(systemName: mode.symbolName)
                    } action: {
                        session.setExternalDisplayMode(mode)
                        onChoose()
                    }
                    .accessibilityIdentifier("external-mode-\(mode.rawValue)")
                }
            }
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("session-displays")
    }

    private func heading(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Color.supportingText)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .accessibilityAddTraits(.isHeader)
    }

    private func explanation(of mode: ExternalDisplayMode) -> String {
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        switch mode {
        case .mirror: return String(localized: "Show the same desktop on both.")
        case .externalOnly:
            if outputs.isWindow { return String(localized: "Use this window for input.") }
            return isPad ? String(localized: "Use this iPad for input.") : String(localized: "Use this iPhone for input.")
        case .dual:
            let here = session.number(of: session.selectedDisplay?.id) ?? 1
            let there = session.number(of: session.layout.displays.first { $0.id != session.selectedDisplay?.id }?.id) ?? 2
            return outputs.isWindow
                ? String(localized: "Display \(here) here, Display \(there) in the other window.")
                : String(localized: "Display \(here) here, Display \(there) on the monitor.")
        }
    }
}

/// A display with its number on its screen.
struct NumberedDisplay: View {
    let number: Int
    @ScaledMetric(relativeTo: .body) private var digit: CGFloat = 9

    var body: some View {
        Image(systemName: "display")
            .overlay(alignment: .top) {
                Text(number, format: .number)
                    .font(.system(size: digit, weight: .bold))
                    .padding(.top, digit * 0.3)
            }
            .accessibilityHidden(true)
    }
}

/// A row of the title bar's popovers.
struct MenuRow<Icon: View>: View {
    let title: String
    var detail: String?
    var isChosen: Bool?
    @ViewBuilder let icon: Icon
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.rowFinger) private var finger

    init(title: String, detail: String? = nil, isChosen: Bool? = nil, @ViewBuilder icon: () -> Icon, action: @escaping () -> Void) {
        self.title = title
        self.detail = detail
        self.isChosen = isChosen
        self.icon = icon()
        self.action = action
    }

    var body: some View {
        Button { if finger?.isDragging != true { action() } } label: {
            Group {
                // Large text needs the whole width for its words.
                if textSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 12) {
                            symbol
                            checkmark
                        }
                        words
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    HStack(spacing: 12) {
                        symbol
                        words
                        Spacer(minLength: 0)
                        checkmark
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(minHeight: 48)
            .contentShape(.rect)
        }
        .buttonStyle(MenuRowStyle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isChosen == true ? .isSelected : [])
    }

    private var symbol: some View { icon.font(.body.weight(.medium)).frame(minWidth: 32) }

    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: title)
            if let detail {
                Text(verbatim: detail).font(.footnote).foregroundStyle(Color.supportingText)
            }
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var checkmark: some View {
        if isChosen == true { Image(systemName: "checkmark").font(.body.weight(.semibold)) }
    }
}

private struct MenuRowStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(.primary.opacity(configuration.isPressed ? 0.12 : 0))
            .hoverEffect(.highlight)
            .opacity(isEnabled ? 1 : 0.4)
    }
}
