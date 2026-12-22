// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import SwiftUI

/// The keyboard, the trackpad and, on an Omarchy desktop, the map of its workspaces or, on a Mac, its
/// apps, always in this order. A tap shows one and, again, hides it. A finger that slides along the
/// switch takes the one it lifts from.
struct PanelSwitch: View {
    let session: SessionModel
    /// Without the desktop's own where the Desktop zone has to do for it.
    let pages: [DeckPage]
    var vertical = false
    @Binding var isPressed: Bool
    /// Told before a choice moves the toolbar from under the finger.
    var willChange: () -> Void = {}

    @State private var target: DeckPage?
    @State private var size = CGSize.zero
    @State private var taps = SecondTap()
    @Environment(\.layoutDirection) private var layoutDirection

    private static let space = NamedCoordinateSpace.named("panel-switch")

    var body: some View {
        PanelSwitchFace(session: session, pages: pages, target: target, vertical: vertical, choose: choose)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .coordinateSpace(Self.space)
            .gesture(PressAndSlide(space: Self.space, isPressed: $isPressed) { phase, location in
                let page = PanelSwitchFace.page(
                    at: location, in: size, of: pages, vertical: vertical, isReversed: layoutDirection == .rightToLeft
                )
                switch phase {
                case .tapped:
                    if let page, !taps.undoesTheFirst(on: page, in: session) { choose(page) }
                case .opened, .moved:
                    target = page
                case .lifted:
                    target = nil
                    if let page, page != session.deckPage { choose(page) }
                case .cancelled:
                    target = nil
                }
            })
            .sensoryFeedback(.selection, trigger: target) { _, new in new != nil }
            .onDisappear { isPressed = false }
    }

    private func choose(_ page: DeckPage) {
        willChange()
        if page == session.deckPage { session.setInputPanel(.hidden) } else { session.setDeckPage(page) }
    }
}

/// Tells the second of two quick taps on a control that shows or hides a panel, which moves the
/// toolbar. It can land before the toolbar has moved, and would undo what the first one did.
struct SecondTap {
    private var last: (page: DeckPage, shows: Bool, time: ContinuousClock.Instant)?

    @MainActor mutating func undoesTheFirst(on page: DeckPage, in session: SessionModel) -> Bool {
        // The laptop row stays where it is.
        guard !session.uiState.isDeckDocked else { return false }
        let now = ContinuousClock.now, shows = page != session.deckPage
        if let last, last.page == page, last.shows != shows, now - last.time < .milliseconds(400) { return true }
        last = (page, shows, now)
        return false
    }
}

/// What the switch looks like, also while it is open over the row of keys.
struct PanelSwitchFace: View {
    let session: SessionModel
    let pages: [DeckPage]
    /// The one under a sliding finger.
    var target: DeckPage?
    var vertical = false
    let choose: (DeckPage) -> Void

    static let segment: CGFloat = 44

    var body: some View {
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        let shown = session.deckPage
        // Folded like a laptop one of them always shows.
        let isDocked = session.uiState.isDeckDocked
        layout {
            ForEach(pages, id: \.self) { page in
                let isShown = page == shown
                page.glyph
                    .foregroundStyle(page == target ? Color.black : .primary)
                    .background {
                        if page == target {
                            Circle().fill(.white).padding(4)
                        } else if isShown {
                            Circle().fill(target == nil ? Color.prominentFill : .white.opacity(0.22)).padding(4)
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityAddTraits(isShown ? [.isButton, .isSelected] : .isButton)
                    .accessibilityLabel(page.title(isDocked: isDocked))
                    .accessibilityHint(!isShown ? Text("Shows this panel") : isDocked ? Text(verbatim: "") : Text("Hides this panel"))
                    .accessibilityAction { choose(page) }
                    .accessibilityShowsLargeContentViewer { Label { Text(page.title(isDocked: isDocked)) } icon: { page.glyph } }
                    .accessibilityIdentifier(isDocked ? page.dockedIdentifier : page.controlIdentifier)
            }
        }
        .background(.black.opacity(0.22), in: .capsule)
        .contentShape(.rect)
    }

    /// The page under a finger. Well away from the switch is none, to change one's mind.
    static func page(at point: CGPoint, in size: CGSize, of pages: [DeckPage], vertical: Bool, isReversed: Bool) -> DeckPage? {
        let slack = segment
        guard !pages.isEmpty, size.width > 0, size.height > 0,
              CGRect(origin: .zero, size: size).insetBy(dx: -slack, dy: -slack).contains(point) else { return nil }
        let fraction = vertical ? point.y / size.height : point.x / size.width
        let index = min(max(Int((fraction * CGFloat(pages.count)).rounded(.down)), 0), pages.count - 1)
        return pages[!vertical && isReversed ? pages.count - 1 - index : index]
    }
}

/// The switch folded into one button, for the row above the iOS keyboard: a tap shows the trackpad
/// or the map, whichever was used last. Held or slid, the whole switch opens where the toolbar has
/// it the rest of the time, and the finger takes the one it lifts from.
struct PanelButton: View {
    let session: SessionModel
    @State private var isPressed = false
    @State private var isOpen = false
    @State private var target: DeckPage?
    @Environment(\.layoutDirection) private var layoutDirection

    private static let space = NamedCoordinateSpace.named("panel-button")

    var body: some View {
        let page = session.trackpadPage
        page.glyph
            .opacity(isPressed && !isOpen ? 0.6 : 1)
            .contentShape(.rect)
            .coordinateSpace(Self.space)
            .gesture(PressAndSlide(space: Self.space, isPressed: $isPressed, onChange: follow))
            .sensoryFeedback(.selection, trigger: target) { _, new in new != nil }
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(page.title)
            .accessibilityHint("Shows this panel")
            .accessibilityAction { session.setDeckPage(page) }
            .accessibilityActions {
                ForEach(session.deckPages.filter { $0 != .keyboard && $0 != page }, id: \.self) { other in
                    Button(other.title) { session.setDeckPage(other) }
                }
            }
            .accessibilityShowsLargeContentViewer { Label { Text(page.title) } icon: { page.glyph } }
            .accessibilityIdentifier(page.controlIdentifier)
            .overlay(alignment: .trailing) {
                if isOpen {
                    PanelSwitchFace(session: session, pages: session.deckPages, target: target) { _ in }
                        .background(Color(white: 0.17), in: .capsule)
                        .overlay { Capsule().strokeBorder(.white.opacity(0.18)) }
                        .environment(\.colorScheme, .dark)
                        .fixedSize()
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .transition(.scale(scale: 0.4, anchor: .trailing).combined(with: .opacity))
                }
            }
            .animation(.snappy(duration: 0.15), value: isOpen)
    }

    private func follow(_ phase: PressAndSlide.Phase, _ location: CGPoint) {
        let pages = session.deckPages
        let width = PanelSwitchFace.segment * CGFloat(pages.count)
        let isReversed = layoutDirection == .rightToLeft
        // The open switch ends where the button does.
        let point = CGPoint(x: location.x + (isReversed ? 0 : width - PanelSwitchFace.segment), y: location.y)
        let page = PanelSwitchFace.page(
            at: point, in: CGSize(width: width, height: PanelSwitchFace.segment), of: pages, vertical: false, isReversed: isReversed
        )
        switch phase {
        case .tapped:
            session.setDeckPage(session.trackpadPage)
        case .opened:
            isOpen = true
            target = page
        case .moved:
            target = page
        case .lifted, .cancelled:
            isOpen = false
            target = nil
            if phase == .lifted, let page { session.setDeckPage(page) }
        }
    }
}

@MainActor extension DeckPage {
    /// Unfolded, the keyboard is iOS's own.
    var title: String {
        switch self {
        case .keyboard: InputPanel.systemKeyboard.title
        case .trackpad: InputPanel.trackpad.title
        case .workspaces: String(localized: "Workspaces")
        case .apps: String(localized: "Apps")
        }
    }

    /// Folded like a laptop the keyboard is a Mac's.
    func title(isDocked: Bool) -> String { isDocked && self == .keyboard ? InputPanel.deckKeyboard.title : title }

    @ViewBuilder var glyph: some View {
        switch self {
        case .keyboard: ControlStripGlyph(systemImage: "keyboard")
        case .trackpad: Image(.trackpad).controlStripTarget()
        case .workspaces: ControlStripGlyph(systemImage: "rectangle.split.3x1")
        case .apps: ControlStripGlyph(systemImage: "square.grid.2x2")
        }
    }

    var controlIdentifier: String {
        switch self {
        case .keyboard: "show-system-keyboard"
        case .trackpad: "show-trackpad"
        case .workspaces: "show-workspaces"
        case .apps: "show-apps"
        }
    }
    var dockedIdentifier: String {
        switch self {
        case .keyboard: "show-mac-keyboard"
        case .trackpad: "expand-trackpad"
        case .workspaces, .apps: controlIdentifier
        }
    }
}
