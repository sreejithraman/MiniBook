// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import SwiftUI

/// The keyboard and the trackpad, always in this order. A tap shows one and, again, hides it. Held, or slid
/// along, it opens to the desktop's own page too, and the finger takes the one it lifts from. Away from the
/// switch it takes none.
struct PanelSwitch: View {
    let session: SessionModel
    var vertical = false
    /// On the row above the iOS keyboard the trackpad takes the keyboard's place, and nothing else moves.
    var isAboveKeyboard = false
    @Binding var isPressed: Bool
    /// Told which page before a choice moves the toolbar from under the finger, and whether by a tap, and
    /// says whether it may.
    let willChange: (DeckPage, Bool) -> Bool

    @State private var isOpen = false
    @State private var target: DeckPage?
    @State private var size = CGSize.zero
    @Environment(\.layoutDirection) private var layoutDirection

    private static let space = NamedCoordinateSpace.named("panel-switch")

    private static let pages: [DeckPage] = [.keyboard, .trackpad]

    var body: some View {
        PanelSwitchFace(session: session, pages: Self.pages, vertical: vertical, choose: choose)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .coordinateSpace(Self.space)
            .pressAndSlide(PressAndSlide(space: Self.space, isPressed: $isPressed, onChange: follow))
            .sensoryFeedback(.impact(weight: .medium), trigger: isOpen) { _, new in new }
            .sensoryFeedback(.selection, trigger: target) { old, new in old != nil && new != nil }
            .overlay(alignment: vertical ? .bottom : .trailing) {
                if isOpen {
                    OpenPanelSwitch(session: session, target: target, vertical: vertical)
                        .frame(width: vertical ? size.width : openLength, height: vertical ? openLength : size.height)
                }
            }
            .onDisappear {
                isPressed = false
                isOpen = false
                target = nil
            }
    }

    /// As long as its buttons are here, with one more for the desktop's page.
    private var openLength: CGFloat {
        (vertical ? size.height : size.width) / CGFloat(Self.pages.count) * CGFloat(session.slidePages.count)
    }

    private func follow(_ phase: PressAndSlide.Phase, _ location: CGPoint) {
        let isReversed = layoutDirection == .rightToLeft
        func page(of pages: [DeckPage]) -> DeckPage? {
            // The open switch ends where this one does.
            let isLong = pages.count > Self.pages.count, extra = openLength - (vertical ? size.height : size.width)
            let point = CGPoint(x: location.x + (isLong && !vertical && !isReversed ? extra : 0), y: location.y + (isLong && vertical ? extra : 0))
            let extent = isLong ? CGSize(width: vertical ? size.width : openLength, height: vertical ? openLength : size.height) : size
            return PanelSwitchFace.page(at: point, in: extent, of: pages, vertical: vertical, isReversed: isReversed)
        }
        switch phase {
        case .tapped:
            if let page = page(of: Self.pages), willChange(page, true) { choose(page) }
        case .opened:
            isOpen = true
            target = page(of: session.slidePages)
        case .moved:
            target = page(of: session.slidePages)
        case .lifted:
            let page = page(of: session.slidePages)
            isOpen = false
            target = nil
            if let page, page != session.visiblePage, willChange(page, false) {
                if isAboveKeyboard { PanelHoldTip.slid(to: page, in: session) }
                choose(page)
            }
        case .cancelled:
            isOpen = false
            target = nil
        }
    }

    private func choose(_ page: DeckPage) {
        if page == session.visiblePage {
            session.setInputPanel(.hidden)
        } else if isAboveKeyboard, page == .trackpad {
            session.setTrackpadInKeyboard(true)
        } else {
            session.setDeckPage(page)
        }
    }
}

/// The switch under a finger, over the buttons before it.
private struct OpenPanelSwitch: View {
    let session: SessionModel
    let target: DeckPage?
    var vertical = false

    var body: some View {
        PanelSwitchFace(session: session, pages: session.slidePages, target: target, isSliding: true, vertical: vertical) { _ in }
            .background(Color(white: 0.17), in: .rect(cornerRadius: KeyTone.cornerRadius + 4))
            .overlay { RoundedRectangle(cornerRadius: KeyTone.cornerRadius + 4).strokeBorder(.white.opacity(0.18)) }
            .environment(\.colorScheme, .dark)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// What the switch looks like, also while it is open over the row of keys.
struct PanelSwitchFace: View {
    let session: SessionModel
    let pages: [DeckPage]
    /// The one under a sliding finger.
    var target: DeckPage?
    /// It is a copy over the switch, not the one that the toolbar's motion goes by.
    var isSliding = false
    var vertical = false
    let choose: (DeckPage) -> Void
    @Environment(\.sessionAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let segment: CGFloat = 44

    var body: some View {
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        let shown = session.visiblePage
        // One tile, which moves to the page that is shown or under the finger.
        let marked = target ?? shown.flatMap { pages.contains($0) ? $0 : nil }
        // Folded like a laptop one of them always shows.
        let isDocked = session.uiState.isDeckDocked
        layout {
            ForEach(pages, id: \.self) { page in
                let isShown = page == shown
                page.glyph
                    .toolbarSlot(vertical: vertical)
                    .overlay(alignment: .bottom) { if isShown, target != nil, page != target { ToolbarDot() } }
                    .accessibilityElement(children: .ignore)
                    .accessibilityAddTraits(isShown ? [.isButton, .isSelected] : .isButton)
                    .accessibilityLabel(page.title(isDocked: isDocked))
                    .accessibilityHint(!isShown ? Text("Shows this panel") : isDocked ? Text(verbatim: "") : Text("Hides this panel"))
                    .accessibilityAction { choose(page) }
                    .accessibilityShowsLargeContentViewer { Label { Text(page.title(isDocked: isDocked)) } icon: { page.glyph } }
                    .accessibilityIdentifier(isDocked ? page.dockedIdentifier : page.controlIdentifier)
                    .toolbarPosition(isSliding ? .nothing : .page(page))
            }
        }
        .overlay {
            if let index = marked.flatMap(pages.firstIndex) {
                // Over the symbols, with its own copy of them: each changes colour just where the tile's edge is.
                GeometryReader { proxy in
                    ZStack(alignment: .topLeading) {
                        sliding(ToolbarTile(fill: target == nil ? accent.tile : .white), to: index, in: proxy.size)
                        layout { ForEach(pages, id: \.self) { $0.glyph.toolbarSlot(vertical: vertical) } }
                            .frame(width: proxy.size.width, height: proxy.size.height)
                            .foregroundStyle(target == nil ? accent.glyph : .black)
                            .mask(alignment: .topLeading) { sliding(ToolbarTile(fill: .black), to: index, in: proxy.size) }
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .transition(.opacity)
            }
        }
        .contentShape(.rect)
    }

    /// The buttons are narrower where the toolbar has little room.
    private func sliding(_ tile: ToolbarTile, to index: Int, in size: CGSize) -> some View {
        let count = CGFloat(pages.count)
        let button = CGSize(width: vertical ? size.width : size.width / count, height: vertical ? size.height / count : size.height)
        let distance = CGFloat(index) * (vertical ? button.height : button.width)
        // Only the way there takes time: halfway between their colours, the tile and its symbol would be one.
        return tile.frame(width: button.width, height: button.height)
            .animation(reduceMotion ? nil : .snappy(duration: 0.22)) {
                $0.offset(x: vertical ? 0 : distance, y: vertical ? distance : 0)
            }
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

/// The switch folded into one button, for the row above the iOS keyboard: a tap swaps the keyboard for a
/// trackpad in its place, or back, and nothing else moves. Held or slid, the whole switch opens where the
/// toolbar has it the rest of the time, and the finger takes the one it lifts from.
struct PanelButton: View {
    let session: SessionModel
    @State private var isPressed = false
    @State private var isOpen = false
    @State private var target: DeckPage?
    @Environment(\.layoutDirection) private var layoutDirection

    private static let space = NamedCoordinateSpace.named("panel-button")

    var body: some View {
        let page: DeckPage = session.uiState.isTrackpadInKeyboard ? .keyboard : .trackpad
        page.glyph
            .contentTransition(.opacity)
            .opacity(isPressed && !isOpen ? 0.6 : 1)
            .contentShape(.rect)
            .coordinateSpace(Self.space)
            .pressAndSlide(PressAndSlide(space: Self.space, isPressed: $isPressed, onChange: follow))
            // A firm tap as it opens, then a light one for each panel the finger comes to.
            .sensoryFeedback(.impact(weight: .medium), trigger: isOpen) { _, new in new }
            .sensoryFeedback(.selection, trigger: target) { old, new in old != nil && new != nil }
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(page.title)
            .accessibilityHint("Swaps the keyboard and the trackpad")
            .accessibilityAction { swap() }
            .accessibilityActions {
                if let other = session.desktopPage { Button(other.title) { session.setDeckPage(other) } }
            }
            .accessibilityShowsLargeContentViewer { Label { Text(page.title) } icon: { page.glyph } }
            .accessibilityIdentifier(page.controlIdentifier)
            .overlay(alignment: .trailing) {
                if isOpen {
                    PanelSwitchFace(session: session, pages: session.slidePages, target: target, isSliding: true) { _ in }
                        .background(Color(white: 0.17), in: .rect(cornerRadius: KeyTone.cornerRadius + 4))
                        .overlay { RoundedRectangle(cornerRadius: KeyTone.cornerRadius + 4).strokeBorder(.white.opacity(0.18)) }
                        .environment(\.colorScheme, .dark)
                        .fixedSize()
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .transition(.scale(scale: 0.4, anchor: .trailing).combined(with: .opacity))
                }
            }
            .animation(.snappy(duration: 0.15), value: isOpen)
    }

    /// The keyboard and the trackpad are each in the other's place. The map and the apps have a panel.
    private func choose(_ page: DeckPage) {
        if page == .trackpad { session.setTrackpadInKeyboard(true) } else { session.setDeckPage(page) }
    }

    private func swap() { session.setTrackpadInKeyboard(!session.uiState.isTrackpadInKeyboard) }

    private func follow(_ phase: PressAndSlide.Phase, _ location: CGPoint) {
        let pages = session.slidePages
        let width = PanelSwitchFace.segment * CGFloat(pages.count)
        let isReversed = layoutDirection == .rightToLeft
        // The open switch ends where the button does.
        let point = CGPoint(x: location.x + (isReversed ? 0 : width - PanelSwitchFace.segment), y: location.y)
        let page = PanelSwitchFace.page(
            at: point, in: CGSize(width: width, height: PanelSwitchFace.segment), of: pages, vertical: false, isReversed: isReversed
        )
        switch phase {
        case .tapped:
            swap()
        case .opened:
            isOpen = true
            target = page
        case .moved:
            target = page
        case .lifted, .cancelled:
            isOpen = false
            target = nil
            if phase == .lifted, let page {
                PanelHoldTip.slid(to: page, in: session)
                choose(page)
            }
        }
    }
}

private extension PanelHoldTip {
    /// The way to the desktop's own page from the keyboard's row is known once a finger has taken it.
    @MainActor static func slid(to page: DeckPage, in session: SessionModel) {
        if page == session.desktopPage { PanelHoldTip(page: page).invalidate(reason: .actionPerformed) }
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
