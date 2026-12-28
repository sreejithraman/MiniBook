// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import RemoteDesktopCore
import SwiftUI

/// The computer's name and how the connection is. A tap tells the rest.
struct SessionTitle: View {
    let session: SessionModel
    let action: () -> Void

    var body: some View {
        let warns = session.phase == .connected && session.protection == .notSecure
        Button(action: action) {
            VStack(spacing: 1) {
                HStack(spacing: 4) {
                    Text(verbatim: session.title)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 4) {
                    if warns { Image(systemName: "lock.open.fill") }
                    Text(verbatim: session.titleStatus).lineLimit(1)
                }
                .font(.caption)
                .foregroundStyle(warns ? AnyShapeStyle(.yellow) : AnyShapeStyle(.secondary))
            }
            .padding(.horizontal, 8)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(StripButtonStyle())
        // A bar cannot grow with the text.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(session.title)
        .accessibilityValue(session.titleStatus)
        .accessibilityHint("Shows connection details")
        .accessibilityAddTraits([.isButton, .isHeader])
        .accessibilityShowsLargeContentViewer {
            Label { Text(verbatim: "\(session.title), \(session.titleStatus)") } icon: { Image(kind: session.shownKind) }
        }
        .accessibilityIdentifier(SessionTitleAction.connection.identifier)
    }
}

/// The number of the display on screen, where there are several.
struct DisplaysTitleButton: View {
    let session: SessionModel
    let action: () -> Void

    private var number: Int? {
        session.layout.displays.count > 1 ? session.number(of: session.selectedDisplay?.id) : nil
    }

    var body: some View {
        Button(action: action) {
            Group {
                if let number {
                    NumberedDisplay(number: number)
                } else {
                    Image(systemName: "display")
                }
            }
            .font(.system(size: 17, weight: .medium))
            .dynamicTypeSize(.large)
            .contentShape(.rect)
        }
        .accessibilityLabel("Displays")
        .accessibilityValue(number.map { String(localized: "Display \($0) selected") } ?? "")
        .accessibilityShowsLargeContentViewer { Label("Displays", systemImage: "display") }
        .accessibilityIdentifier(SessionTitleAction.displays.identifier)
    }
}

/// Over the desktop and its controls while one of the title bar's panels is open: the tap that closes the
/// panel would click on the computer. Keys are kept here by ``SessionModel/setLocalPanelOpen(_:onEscape:)``.
struct TitlePanelShield: View {
    let close: () -> Void

    var body: some View {
        Color.clear.contentShape(.rect).onTapGesture(perform: close).accessibilityHidden(true)
    }
}

/// Tells `panels` when this panel is on screen and when it has gone.
private struct PanelPresence: ViewModifier {
    let action: SessionTitleAction
    @Binding var panels: TitlePanelState<FilesMenu.Choice>
    let onClose: (FilesMenu.Choice?) -> Void
    @State private var opening: Int?

    func body(content: Content) -> some View {
        content
            .onAppear { opening = panels.hasAppeared(action) }
            .onDisappear { onClose(panels.hasGone(action, opening: opening)) }
    }
}

extension View {
    /// Opens one of the title bar's panels from its control, unless ``SwiftUI/View/titlePanelSheet`` does.
    func titlePanel(
        _ action: SessionTitleAction, in panels: Binding<TitlePanelState<FilesMenu.Choice>>, isSheet: Bool, onClose: @escaping (FilesMenu.Choice?) -> Void,
        @ViewBuilder content: @escaping () -> some View
    ) -> some View {
        popover(isPresented: Binding(get: { !isSheet && panels.wrappedValue.shown == action }, set: { if !$0, panels.wrappedValue.shown == action { panels.wrappedValue.close() } })) {
            ScrollIfNeeded { content() }
                .frame(width: 320)
                .presentationCompactAdaptation(.popover)
                .sessionPanelBackground()
                .modifier(PanelPresence(action: action, panels: panels, onClose: onClose))
        }
    }

    /// The panels as sheets, for text too large for a popover on a small screen. Decided for the whole screen: the
    /// bar limits the text size, so its controls cannot tell.
    func titlePanelSheet(
        in panels: Binding<TitlePanelState<FilesMenu.Choice>>, isSheet: Bool, onClose: @escaping (FilesMenu.Choice?) -> Void,
        @ViewBuilder content: @escaping (SessionTitleAction) -> some View
    ) -> some View {
        sheet(item: Binding(get: { isSheet ? panels.wrappedValue.shown : nil }, set: { if $0 == nil { panels.wrappedValue.close() } })) { action in
            ScrollView { content(action).padding(.top, 16) }
                .sessionPanelBackground()
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .modifier(PanelPresence(action: action, panels: panels, onClose: onClose))
        }
    }
}
