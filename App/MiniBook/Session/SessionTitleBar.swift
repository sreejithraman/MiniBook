// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import RemoteDesktopCore
import SwiftUI
import UIKit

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
/// panel would click on the computer, and keys pressed meanwhile would be typed there.
struct TitlePanelShield: View {
    /// Off while the software keyboard is up, which would leave with the focus.
    let holdsKeyboard: Bool
    let close: () -> Void

    var body: some View {
        ZStack {
            Color.clear.contentShape(.rect).onTapGesture(perform: close)
            if holdsKeyboard { KeyboardHold(close: close).frame(width: 0, height: 0) }
        }
        .accessibilityHidden(true)
    }
}

/// Has the hardware keyboard until it goes, and then gives it back to whoever had it.
private struct KeyboardHold: UIViewRepresentable {
    let close: () -> Void

    func makeUIView(context: Context) -> HoldView { HoldView() }
    func updateUIView(_ view: HoldView, context: Context) { view.close = close }
    static func dismantleUIView(_ view: HoldView, coordinator: ()) { view.letGo() }

    final class HoldView: UIView {
        var close: () -> Void = {}
        private var isHolding = false
        private weak var previous: UIResponder?

        override var canBecomeFirstResponder: Bool { true }
        // The desktop asks for the keyboard again whenever its view is updated.
        override var canResignFirstResponder: Bool { !isHolding }
        // No software keyboard, nor a bar of its own.
        override var inputView: UIView? { UIView(frame: .zero) }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil, !isHolding else { return }
            previous = window?.currentFirstResponder
            isHolding = becomeFirstResponder()
        }

        func letGo() {
            guard isHolding else { return }
            isHolding = false
            guard isFirstResponder else { return }
            if previous?.becomeFirstResponder() != true { resignFirstResponder() }
        }

        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            if presses.contains(where: { $0.key?.keyCode == .keyboardEscape }) { close() }
        }
    }
}

private extension UIView {
    var currentFirstResponder: UIResponder? {
        if isFirstResponder { return self }
        for view in subviews {
            if let found = view.currentFirstResponder { return found }
        }
        return nil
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

extension EnvironmentValues {
    /// One of the title bar's panels, or the file picker it led to, is on screen or on its way there or back.
    /// Until it has gone, new keys, text and clicks are this device's. The software keyboard may stay.
    @Entry var isLocalPanelPresented = false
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
                .presentationBackground(.thickMaterial)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .modifier(PanelPresence(action: action, panels: panels, onClose: onClose))
        }
    }
}
