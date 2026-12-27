// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import SwiftUI
import UIKit

/// An app's own icon, or the start of its name until there is one.
struct WindowIcon: View {
    let window: HyprlandState.Window
    let image: UIImage?
    var side: CGFloat = 32

    var body: some View {
        Group {
            if window.isMessage {
                Image(systemName: "exclamationmark.bubble").font(.system(size: side * 0.6))
            } else {
                MacAppIcon(name: (window.app ?? window.title).uppercased(), image: image)
            }
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }
}

extension EnvironmentValues {
    /// The user's own text size. The map holds its own back, as its cards cannot grow, but a list can.
    @Entry var windowListTextSize = DynamicTypeSize.large
}

/// Opens a list of windows. A system menu is too narrow for their titles and has no room for icons.
struct WindowListButton<Label: View, Rows: View>: View {
    /// The finger on the button opened another list.
    let isHeld: () -> Bool
    @ViewBuilder let rows: Rows
    @ViewBuilder let label: Label
    @State private var isOpen = false

    var body: some View {
        Button { if !isHeld() { isOpen = true } } label: { label }
            .buttonStyle(StripButtonStyle())
            .windowList(isPresented: $isOpen) { rows }
    }
}

private struct WindowListPopover<Rows: View>: ViewModifier {
    @Binding var isPresented: Bool
    @ViewBuilder let rows: () -> Rows
    @Environment(\.windowListTextSize) private var textSize
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    /// As laid out. A narrow screen wraps titles, which the list's own idea of its height does not count on.
    @State private var height: CGFloat?

    func body(content: Content) -> some View {
        content.popover(isPresented: $isPresented) {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) { rows() }
                    .padding(8)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(minWidth: 280, idealWidth: 540, maxWidth: 540, idealHeight: height)
            .background(Color(uiColor: .systemBackground).opacity(reduceTransparency ? 1 : contrast == .increased ? 0.55 : 0.32))
            .dynamicTypeSize(textSize)
            .presentationCompactAdaptation(.popover)
        }
    }
}

extension View {
    /// Shows a list of windows that points at this view.
    func windowList(isPresented: Binding<Bool>, @ViewBuilder rows: @escaping () -> some View) -> some View {
        modifier(WindowListPopover(isPresented: isPresented, rows: rows))
    }
}

/// Follows the finger that held a card open onto the rows of its list, as in a system menu: the window it is
/// let go on is chosen. Lifted anywhere else, it leaves the list open for a tap.
@MainActor
@Observable
final class WindowListSlide {
    private(set) var highlighted: HyprlandState.Window.ID?
    /// From when the finger has been held until just after it lifts, so whatever is under it does not act too.
    @ObservationIgnored private(set) var isHolding = false
    @ObservationIgnored private var start = CGPoint.zero
    @ObservationIgnored private var last = CGPoint.zero
    @ObservationIgnored private var hasMoved = false
    @ObservationIgnored fileprivate var rows: [HyprlandState.Window.ID: WeakView] = [:]

    fileprivate struct WeakView {
        weak var view: UIView?
    }

    /// - Parameter point: in the window, as every point here.
    fileprivate func begin(at point: CGPoint) {
        (isHolding, start, last, hasMoved, highlighted) = (true, point, point, false, nil)
    }

    fileprivate func move(to point: CGPoint) {
        // The rows can change under a finger that rests. It stays with the one it came to.
        guard isHolding, point != last else { return }
        last = point
        // The list can open right under a finger that has not chosen anything.
        hasMoved = hasMoved || hypot(point.x - start.x, point.y - start.y) > 12
        let row = hasMoved ? rows.first { $0.value.view.map { Self.visibleFrame(of: $0).contains(point) } ?? false }?.key : nil
        if row != highlighted { highlighted = row }
    }

    /// The window the finger was on.
    fileprivate func end() -> HyprlandState.Window.ID? {
        defer { highlighted = nil }
        Task {
            try? await Task.sleep(for: .milliseconds(60))
            isHolding = false
        }
        return highlighted
    }

    /// Without what is scrolled out of the list.
    private static func visibleFrame(of view: UIView) -> CGRect {
        guard let window = view.window else { return .null }
        var frame = view.convert(view.bounds, to: window)
        var parent = view.superview
        while let next = parent {
            if next is UIScrollView { frame = frame.intersection(next.convert(next.bounds, to: window)) }
            parent = next.superview
        }
        return frame
    }
}

/// Tells a ``WindowListSlide`` where a row is.
private struct SlideTarget: UIViewRepresentable {
    let id: HyprlandState.Window.ID
    let slide: WindowListSlide

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { slide.rows[id] = .init(view: view) }
}

/// A finger held in place, wherever in the view it is, and where it goes from there. It takes the finger from
/// nobody.
struct Holding: UIGestureRecognizerRepresentable {
    let slide: WindowListSlide
    /// Whether there is a list to open.
    let onHold: () -> Bool
    let onChoose: (HyprlandState.Window.ID) -> Void

    final class Recognizer: UILongPressGestureRecognizer {
        override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
        override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
    }

    func makeUIGestureRecognizer(context: Context) -> Recognizer { Recognizer() }

    func handleUIGestureRecognizerAction(_ recognizer: Recognizer, context: Context) {
        // Named, or the point is as if the device had not been turned.
        let point = recognizer.location(in: recognizer.view?.window)
        switch recognizer.state {
        case .began: if onHold() { slide.begin(at: point) }
        case .changed: slide.move(to: point)
        case .ended:
            slide.move(to: point)
            if slide.isHolding, let window = slide.end() { onChoose(window) }
        case .cancelled, .failed: _ = slide.end()
        default: break
        }
    }
}

/// A click with the other mouse button, which opens a list as holding does.
struct SecondaryClick: UIGestureRecognizerRepresentable {
    let action: () -> Void

    func makeUIGestureRecognizer(context: Context) -> UITapGestureRecognizer {
        let recognizer = UITapGestureRecognizer()
        recognizer.buttonMaskRequired = .secondary
        recognizer.allowedTouchTypes = [UITouch.TouchType.indirectPointer.rawValue as NSNumber]
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: UITapGestureRecognizer, context: Context) {
        if recognizer.state == .ended { action() }
    }
}

/// The name of a group of windows in the list.
struct WindowListTitle: View {
    let title: LocalizedStringKey

    var body: some View {
        Text(title)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.primary.opacity(0.86))
            .padding(.horizontal, 10)
            .padding(.top, 8)
            .padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
    }
}

/// The button at the end of a row, with what else can be done with its window.
struct WindowListMenu<Items: View>: View {
    let title: LocalizedStringKey
    let systemImage: String
    /// Given what closes the list, which goes with everything that is done from it.
    @ViewBuilder let items: (DismissAction) -> Items
    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .callout) private var symbolSize = 16

    var body: some View {
        Menu { items(dismiss) } label: {
            Image(systemName: systemImage)
                .font(.system(size: min(symbolSize, 28)))
                .foregroundStyle(.primary.opacity(0.7))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
        .menuOrder(.fixed)
        .tint(.primary)
        .accessibilityLabel(title)
    }
}

/// Something to do with all windows of a list, under them.
struct WindowListButtonRow: View {
    let title: LocalizedStringKey
    let systemImage: String
    var role: ButtonRole?
    let action: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Button(role: role) {
            dismiss()
            action()
        } label: {
            Label(title, systemImage: systemImage)
                .foregroundStyle(role == .destructive ? Color.red.mix(with: .primary, by: 0.5) : .accentColor)
                .frame(minHeight: 44)
                .contentShape(.rect)
        }
        .font(.callout)
        .padding(.horizontal, 10)
    }
}

/// A window in the list: a tap goes to it.
struct WindowListRow<Accessory: View>: View {
    let window: HyprlandState.Window
    let image: UIImage?
    var isFocused = false
    var slide: WindowListSlide?
    /// Said by VoiceOver before the row is chosen, where that does more than go to the window.
    var hint: LocalizedStringKey = ""
    let choose: () -> Void
    @ViewBuilder let accessory: Accessory
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        HStack(spacing: 0) {
            Button {
                dismiss()
                choose()
            } label: {
                HStack(spacing: 12) {
                    WindowIcon(window: window, image: image)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: Self.title(of: window))
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(textSize.isAccessibilitySize ? 4 : 2)
                        if let app = window.app {
                            Text(verbatim: app).font(.caption).foregroundStyle(.primary.opacity(0.86)).lineLimit(1)
                        }
                    }
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if isFocused {
                        Image(systemName: "checkmark")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.green)
                            .accessibilityHidden(true)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(minHeight: 48)
                .contentShape(.rect)
            }
            .buttonStyle(StripButtonStyle())
            .accessibilityLabel(Text(verbatim: [window.title, window.app].compactMap(\.self).joined(separator: ", ")))
            .accessibilityHint(hint)
            .accessibilityAddTraits(isFocused ? .isSelected : [])
            .accessibilityIdentifier("listed-window-\(window.id)")
            accessory
        }
        .background(slide?.highlighted == window.id ? Color(uiColor: .secondarySystemFill) : .clear, in: .rect(cornerRadius: KeyTone.cornerRadius))
        .background { if let slide { SlideTarget(id: window.id, slide: slide) } }
    }

    /// Browsers and editors end every title with their own name, which is right under it here.
    static func title(of window: HyprlandState.Window) -> String {
        func plain(_ text: some StringProtocol) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }
        guard let app = window.app,
              let end = window.title.ranges(of: /\s[-–—]\s/).last,
              plain(window.title[end.upperBound...]) == plain(app) else { return window.title }
        return String(window.title[..<end.lowerBound])
    }
}
