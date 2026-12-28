// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import Observation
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
    let taps: TitlePanelTaps
    let onClose: (FilesMenu.Choice?) -> Void
    @State private var opening: Int?

    func body(content: Content) -> some View {
        content
            .onAppear {
                opening = panels.hasAppeared(action)
                taps.hasComeUp(action, shown: panels.shown)
            }
            .onDisappear { onClose(panels.hasGone(action, opening: opening)) }
    }
}

/// What UIKit does with the title bar's panels that ``TitlePanelState`` cannot tell.
///
/// One that is closed before it has come up stays presented without being seen, and then neither a key nor another panel
/// gets through. So it comes up first.
///
/// A tap on another title's control closes the panel. UIKit presses that control a moment later, or not at all if a key comes
/// in between. Until then no panel is on screen, and a key would go to the computer. So the next opens as the last closes.
@MainActor @Observable
final class TitlePanelTaps {
    private struct Control { weak var view: UIView? }
    @ObservationIgnored private var controls: [SessionTitleAction: Control] = [:]
    @ObservationIgnored private weak var watcher: TouchWatcher?
    private(set) var comingUp: SessionTitleAction?

    func open(_ action: SessionTitleAction) {
        watcher?.end = nil
        if comingUp == nil { comingUp = action }
    }

    func hasComeUp(_ action: SessionTitleAction, shown: SessionTitleAction?) {
        guard comingUp == action else { return }
        comingUp = shown == action ? nil : shown
    }

    func giveUp() { comingUp = nil }

    /// A panel whose control has gone does not come up with the control's return.
    func keepOnly(_ actions: Set<SessionTitleAction>) {
        if let comingUp, !actions.contains(comingUp) { giveUp() }
    }

    func presents(_ action: SessionTitleAction, shown: SessionTitleAction?) -> Bool { (comingUp ?? shown) == action }

    fileprivate func add(_ view: UIView, for action: SessionTitleAction) {
        controls[action] = Control(view: view)
        guard let window = view.window, watcher?.view !== window else { return }
        watcher.map { $0.view?.removeGestureRecognizer($0) }
        let watcher = TouchWatcher()
        window.addGestureRecognizer(watcher)
        self.watcher = watcher
    }

    /// The window outlives the session and its title bar.
    fileprivate func remove(_ view: UIView, for action: SessionTitleAction) {
        if controls[action]?.view === view { controls[action] = nil }
        guard !controls.values.contains(where: { $0.view?.window != nil }) else { return }
        watcher.map { $0.view?.removeGestureRecognizer($0) }
        watcher = nil
    }

    /// Asked once for each tap. The app answers it from here on: UIKit's own press of the control does not follow.
    fileprivate func takeControl() -> SessionTitleAction? {
        guard let watcher, let point = watcher.end else { return nil }
        watcher.end = nil
        let tapped = controls.first { _, control in
            guard let view = control.view, view.window === watcher.view else { return false }
            let frame = view.convert(view.bounds, to: nil)
            // As far as a finger reaches a small control.
            return frame.insetBy(dx: min(0, (frame.width - 44) / 2), dy: min(0, (frame.height - 44) / 2)).contains(point)
        }?.key
        if let tapped, let view = controls[tapped]?.view {
            watcher.cancelPress(of: view, apartFrom: controls.filter { $0.key != tapped }.compactMap(\.value.view))
        }
        return tapped
    }

    /// Sees where a touch beside what is presented ends, and leaves it to whoever else wants it.
    fileprivate final class TouchWatcher: UIGestureRecognizer {
        var end: CGPoint?
        /// What the touch could still become.
        private let recognizers = NSHashTable<UIGestureRecognizer>.weakObjects()

        init() {
            super.init(target: nil, action: nil)
            cancelsTouchesInView = false
            delaysTouchesEnded = false
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            end = nil
            recognizers.removeAllObjects()
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
            if let point = touches.first?.location(in: nil), event.allTouches?.count == 1, !isOnPanel(point) {
                end = point
                for recognizer in touches.first?.gestureRecognizers ?? [] where recognizer !== self { recognizers.add(recognizer) }
            }
            state = .failed
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = .failed }
        override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
        override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }

        /// The control's recognizer has seen the tap, and can still be waiting for the panel to go before it presses. Only its
        /// own: one that also serves another control, the window or the desktop is left alone.
        func cancelPress(of control: UIView, apartFrom others: [UIView]) {
            for recognizer in recognizers.allObjects where recognizer.isEnabled && recognizer.state == .ended {
                guard let view = recognizer.view, control.isDescendant(of: view), !others.contains(where: { $0.isDescendant(of: view) }) else { continue }
                recognizer.isEnabled = false
                recognizer.isEnabled = true
            }
            recognizers.removeAllObjects()
        }

        /// Displays and Files cover the middle title.
        private func isOnPanel(_ point: CGPoint) -> Bool {
            guard let first = (view as? UIWindow)?.rootViewController else { return false }
            let top = sequence(first: first, next: \.presentedViewController).reduce(first) { $1 }
            return top.view.convert(top.view.bounds, to: nil).contains(point)
        }
    }
}

private struct TitleControlProbe: UIViewRepresentable {
    let action: SessionTitleAction
    let taps: TitlePanelTaps

    final class Probe: UIView {
        var moved: (UIView) -> Void = { _ in }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            moved(self)
        }
    }

    func makeUIView(context: Context) -> Probe {
        let view = Probe()
        view.isUserInteractionEnabled = false
        view.moved = { [taps, action] in
            if $0.window == nil { taps.remove($0, for: action) } else { taps.add($0, for: action) }
        }
        return view
    }

    func updateUIView(_ view: Probe, context: Context) {}
}

extension View {
    /// Opens one of the title bar's panels from its control, unless ``SwiftUI/View/titlePanelSheet`` does. `onSwitch`: the
    /// tap that closed it was on another one's control.
    func titlePanel(
        _ action: SessionTitleAction, in panels: Binding<TitlePanelState<FilesMenu.Choice>>, isSheet: Bool, taps: TitlePanelTaps,
        onSwitch: @escaping (SessionTitleAction) -> Void, onClose: @escaping (FilesMenu.Choice?) -> Void,
        @ViewBuilder content: @escaping () -> some View
    ) -> some View {
        background { TitleControlProbe(action: action, taps: taps) }
        .popover(isPresented: Binding(get: { !isSheet && taps.presents(action, shown: panels.wrappedValue.shown) }, set: { isShown in
            guard !isShown, panels.wrappedValue.shown == action else { return }
            panels.wrappedValue.close()
            // A tap on its own control only closes it.
            if let tapped = taps.takeControl(), tapped != action { onSwitch(tapped) }
        })) {
            ScrollIfNeeded { content() }
                .frame(width: 320)
                .presentationCompactAdaptation(.popover)
                .sessionPanelBackground()
                .modifier(PanelPresence(action: action, panels: panels, taps: taps, onClose: onClose))
        }
    }

    /// The panels as sheets, for text too large for a popover on a small screen. Decided for the whole screen: the
    /// bar limits the text size, so its controls cannot tell.
    func titlePanelSheet(
        in panels: Binding<TitlePanelState<FilesMenu.Choice>>, isSheet: Bool, taps: TitlePanelTaps, onClose: @escaping (FilesMenu.Choice?) -> Void,
        @ViewBuilder content: @escaping (SessionTitleAction) -> some View
    ) -> some View {
        sheet(item: Binding(get: { isSheet ? taps.comingUp ?? panels.wrappedValue.shown : nil }, set: { if $0 == nil { panels.wrappedValue.close() } })) { action in
            ScrollView { content(action).padding(.top, 16) }
                .sessionPanelBackground()
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .modifier(PanelPresence(action: action, panels: panels, taps: taps, onClose: onClose))
        }
    }
}
