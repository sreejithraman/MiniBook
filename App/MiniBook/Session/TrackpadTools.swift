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

/// Sliding one thumb anywhere on the strip zooms about the pointer. The logarithmic range gives
/// the same amount of travel to each doubling, even for a very large desktop.
struct TrackpadZoom: View {
    let session: SessionModel
    @GestureState private var start: Double?

    var body: some View {
        let viewport = session.uiState.viewport
        let range = log(viewport.maximumScale / viewport.fitScale)
        let fraction = min(1, max(0, log(viewport.scale / viewport.fitScale) / range))
        let percent = viewport.magnification.formatted(.percent.precision(.fractionLength(0)))
        GeometryReader { rail in
            let end: CGFloat = 44
            let radius: CGFloat = 9
            let travel = max(1, rail.size.height - 2 * (end + radius))
            let progress = travel * fraction
            let zoom = { (position: Double) in
                session.zoomFromTrackpad(to: viewport.fitScale * exp(min(1, max(0, position)) * range))
            }
            let tap = { (point: CGPoint, count: Int) in
                if point.y <= end {
                    let scale = max(viewport.fitScale, viewport.scale)
                    session.zoomFromTrackpad(to: scale * pow(1.25, Double(count)))
                } else if count == 2 || point.y >= rail.size.height - end {
                    session.setScaleToFit(true)
                } else {
                    zoom(1 - (point.y - end - radius) / travel)
                }
            }
            VStack(spacing: 0) {
                Image(systemName: "plus.magnifyingglass")
                    .frame(height: end)
                Capsule().fill(.quaternary)
                    .overlay(alignment: .bottom) {
                        Capsule().fill(.tint).frame(height: progress)
                    }
                    .frame(width: 4)
                    .padding(.vertical, radius)
                    .overlay(alignment: .bottom) {
                        Circle().fill(.primary)
                            .frame(width: radius * 2, height: radius * 2)
                            .shadow(color: .black.opacity(0.22), radius: 2, y: 1)
                            .offset(y: -progress)
                    }
                Text(viewport.mode == .fit ? String(localized: "Fit") : percent)
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                    .frame(height: end)
            }
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 3)
                    .updating($start) { _, initial, _ in
                        if initial == nil { initial = fraction }
                    }
                    .onChanged { drag in
                        zoom((start ?? fraction) - drag.translation.height / travel)
                    }
            )
            .onTapGesture(count: 2) { point in tap(point, 2) }
            .onTapGesture { point in tap(point, 1) }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .frame(width: 44)
        .background(.quaternary, in: .capsule)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Pointer Zoom")
        .accessibilityValue(percent)
        .accessibilityHint("Slide up or down to zoom at the pointer. Double-tap to fit the desktop.")
        .accessibilityAdjustableAction { direction in
            session.zoomFromTrackpad(to: viewport.scale * (direction == .increment ? 1.25 : 0.8))
        }
        .accessibilityAction { session.setScaleToFit(true) }
        .accessibilityIdentifier("trackpad-zoom")
    }
}
