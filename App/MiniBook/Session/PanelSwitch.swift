// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import SwiftUI
import TipKit

/// The toolbar's first section: the desktop's own page, the keyboard and the trackpad, always in this order. A tap shows
/// one and, again, hides it. Where there is little room they share one button.
struct ToolbarPanels: View {
    let session: SessionModel
    let isFolded: Bool
    let vertical: Bool
    @Binding var list: PanelList?
    /// Where the list of them goes, beside a button on the stage.
    let listFrame: (CGRect) -> CGRect
    /// Told where the button is that was pressed.
    let choose: (DeckPage, CGRect) -> Void

    var body: some View {
        if session.offersInput {
            if isFolded {
                FoldedPanels(session: session, list: $list, listFrame: listFrame, choose: choose)
            } else {
                ToolbarStack(vertical: vertical) {
                    ForEach(session.panelPages, id: \.self) { PanelButton(session: session, page: $0, choose: choose) }
                }
            }
        }
    }
}

/// One panel's own button.
struct PanelButton: View {
    let session: SessionModel
    let page: DeckPage
    let choose: (DeckPage, CGRect) -> Void
    @State private var frame = CGRect.zero

    var body: some View {
        let isShown = page == session.shownPage
        // Folded like a laptop one of them always shows.
        let isDocked = session.uiState.isDeckDocked
        let title = session.title(of: page), hasChoice = page == .keyboard && session.offersKeyboardChoice
        Button { choose(page, frame) } label: { PanelGlyph(page: page, isShown: isShown) }
            .buttonStyle(StripButtonStyle())
            .disabled(!session.acceptsInput)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: ControlStrip.stage) } action: { frame = $0 }
            .anchorPreference(key: KeyboardPlace.self, value: .bounds) { hasChoice ? $0 : nil }
            .accessibilityLabel(title)
            .accessibilityAddTraits(isShown ? .isSelected : [])
            .accessibilityHint(!isShown ? Text("Shows this panel") : isDocked ? Text(verbatim: "") : Text("Hides this panel"))
            .accessibilityActions { if hasChoice { KeyboardChoices(session: session) } }
            .accessibilityShowsLargeContentViewer { Label { Text(title) } icon: { page.glyph } }
            .accessibilityIdentifier(isDocked || page == .keyboard && session.uiState.hasOwnKeyboard ? page.dockedIdentifier : page.controlIdentifier)
    }
}

private struct KeyboardPlace: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}

extension View {
    /// What is pressed at the keyboard's own ``PanelButton`` where there is a choice of keyboards. Over the glass and not in
    /// it, as ``pasteButton(of:isShown:)`` is, for its menu to grow out of the button alone.
    func keyboardButton(of session: SessionModel, isShown: Bool, choose: @escaping (DeckPage, CGRect) -> Void) -> some View {
        overlayPreferenceValue(KeyboardPlace.self) { place in
            GeometryReader { proxy in
                if let place, isShown {
                    let frame = proxy[place], bar = proxy.frame(in: ControlStrip.stage)
                    KeyboardMenuButton(session: session) { choose(.keyboard, frame.offsetBy(dx: bar.minX, dy: bar.minY)) }
                        .frame(width: frame.width, height: frame.height)
                        .takesInput(of: session)
                        .position(x: frame.midX, y: frame.midY)
                }
            }
            // The place is from the left, and `position` would count from the right.
            .environment(\.layoutDirection, .leftToRight)
            .accessibilityHidden(true)
        }
    }
}

/// Tapped, the keyboard's button. Held, a menu of what it brings up.
private struct KeyboardMenuButton: UIViewRepresentable {
    let session: SessionModel
    let press: () -> Void

    @MainActor final class Coordinator {
        weak var session: SessionModel?
        var press: () -> Void = {}
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIButton {
        let coordinator = context.coordinator
        let button = UIButton(configuration: .plain(), primaryAction: UIAction { [weak coordinator] _ in coordinator?.press() })
        button.menu = UIMenu(options: .singleSelection, children: [UIDeferredMenuElement.uncached { [weak coordinator] completion in
            guard let session = coordinator?.session else { return completion([]) }
            completion(KeyboardChoice.allCases.map { choice in
                let action = UIAction(title: choice.title, state: session.uiState.keyboardChoice == choice ? .on : .off) { [weak session] _ in
                    session?.setKeyboardChoice(choice)
                }
                action.accessibilityIdentifier = choice.identifier
                return action
            })
        }])
        // Not turned round where it opens upwards.
        button.preferredMenuElementOrder = .fixed
        // The picture of the button is the toolbar's.
        button.configurationUpdateHandler = { $0.configuration?.background.backgroundColor = $0.isHighlighted ? .black.withAlphaComponent(0.15) : .clear }
        button.configuration?.background.cornerRadius = ToolbarPlan.button / 2
        return button
    }

    func updateUIView(_ button: UIButton, context: Context) {
        context.coordinator.session = session
        context.coordinator.press = press
        button.isEnabled = context.environment.isEnabled
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIButton, context: Context) -> CGSize? {
        CGSize(width: ToolbarPlan.button, height: ToolbarPlan.button)
    }
}

/// What the keyboard button can bring up, one button for each.
struct KeyboardChoices: View {
    let session: SessionModel

    var body: some View {
        ForEach(KeyboardChoice.allCases, id: \.self) { choice in Button(choice.title) { session.setKeyboardChoice(choice) } }
    }
}

extension KeyboardChoice {
    var identifier: String { "keyboard-choice-\(rawValue)" }
}

/// All of them in one button, with a corner that says there are more. A tap opens the one used last, or closes the open
/// one. Held, it lists them, and the finger takes the one it lifts from.
private struct FoldedPanels: View {
    let session: SessionModel
    @Binding var list: PanelList?
    let listFrame: (CGRect) -> CGRect
    let choose: (DeckPage, CGRect) -> Void
    @State private var frame = CGRect.zero
    @State private var isPressed = false

    var body: some View {
        let page = session.panelsButtonPage, isShown = session.shownPage != nil
        let title = session.title(of: page)
        PanelGlyph(page: page, isShown: isShown, isFolded: true)
            .opacity(!session.acceptsInput ? 0.35 : isPressed && list == nil ? 0.6 : 1)
            .pressAndSlide(PressAndSlide(space: ControlStrip.stage, isPressed: $isPressed, onChange: follow))
            .allowsHitTesting(session.acceptsInput)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: ControlStrip.stage) } action: { frame = $0 }
            .sensoryFeedback(.impact(weight: .medium), trigger: list != nil) { _, new in new }
            .sensoryFeedback(.selection, trigger: list?.target) { old, new in old != nil && new != nil }
            .onDisappear {
                isPressed = false
                list = nil
            }
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(isShown ? [.isButton, .isSelected] : .isButton)
            .accessibilityLabel(title)
            .accessibilityHint(isShown ? "Hides this panel" : "Shows this panel")
            .accessibilityAction { choose(page, frame) }
            .accessibilityActions {
                ForEach(session.panelPages.filter { $0 != page }, id: \.self) { page in Button(session.title(of: page)) { choose(page, frame) } }
            }
            .accessibilityShowsLargeContentViewer { Label { Text(title) } icon: { page.glyph } }
            .accessibilityIdentifier("panels")
            .disabled(!session.acceptsInput)
    }

    private func follow(_ phase: PressAndSlide.Phase, _ location: CGPoint) {
        switch phase {
        case .tapped:
            choose(session.panelsButtonPage, frame)
            PanelHoldTip.hasTapped = true
        case .opened:
            list = PanelList(pages: session.panelPages, frame: listFrame(frame), target: session.panelsButtonPage)
        case .moved:
            // On its way to the list the finger is still on the page it began with.
            if let page = list?.page(at: location) { list?.target = page } else if !frame.insetBy(dx: -24, dy: -24).contains(location) { list?.target = nil }
        case .lifted:
            let page = list?.target
            list = nil
            PanelHoldTip().invalidate(reason: .actionPerformed)
            if let page, page != session.shownPage { choose(page, frame) }
        case .cancelled:
            list = nil
        }
    }
}

/// The panels by name, under a finger that is held on their one button.
struct PanelList: Equatable {
    var pages: [DeckPage]
    var frame: CGRect
    var target: DeckPage?

    static let row: CGFloat = 46
    private static let padding: CGFloat = 6

    static func size(for count: Int) -> CGSize { CGSize(width: 190, height: CGFloat(count) * row + 2 * padding) }

    func page(at point: CGPoint) -> DeckPage? {
        guard frame.insetBy(dx: -30, dy: -20).contains(point) else { return nil }
        return pages[min(max(Int((point.y - frame.minY - Self.padding) / Self.row), 0), pages.count - 1)]
    }
}

struct PanelChoices: View {
    let session: SessionModel
    let list: PanelList

    var body: some View {
        VStack(spacing: 0) {
            ForEach(list.pages, id: \.self) { page in
                let isTarget = page == list.target
                HStack(spacing: 4) {
                    page.glyph
                    Text(session.title(of: page)).font(.body.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
                    Spacer(minLength: 0)
                }
                .padding(.trailing, 12)
                .foregroundStyle(isTarget ? .black : .white)
                .frame(height: PanelList.row)
                .background(.white.opacity(isTarget ? 0.95 : 0), in: .capsule)
            }
        }
        .padding(6)
        .frame(width: list.frame.width, height: list.frame.height)
        .modifier(FloatingPanel(cornerRadius: 28))
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .position(x: list.frame.midX, y: list.frame.midY)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A panel's symbol, on a round fill while it is open.
private struct PanelGlyph: View {
    let page: DeckPage
    let isShown: Bool
    var isFolded = false

    var body: some View {
        page.glyph
            .overlay(alignment: .bottomTrailing) {
                if isFolded { HoldMark() }
            }
            .foregroundStyle(isShown ? ToolbarFill.symbol(isStrong: true) : .primary)
            .background { if isShown { ToolbarFill() } }
    }
}

/// Points out the list once the panels' one button has been used.
struct PanelHoldTip: Tip {
    @Parameter static var hasTapped: Bool = false

    var title: Text { Text("Hold to switch panels") }
    var message: Text? { Text("Touch and hold this button, slide to a panel, then let go.") }

    var rules: [Rule] {
        #Rule(Self.$hasTapped) { $0 }
    }
}

@MainActor extension SessionModel {
    /// The keyboard is iOS's, MiniBook's own or, folded like a laptop, a Mac's.
    func title(of page: DeckPage) -> String {
        page == .keyboard && uiState.hasOwnKeyboard ? KeyboardChoice.keyboard.title : page.title(isDocked: uiState.isDeckDocked)
    }

    /// The screen has room for either keyboard.
    var offersKeyboardChoice: Bool { uiState.largeScreen != nil && !uiState.isDeckDocked && offersInput }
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
    fileprivate func title(isDocked: Bool) -> String { isDocked && self == .keyboard ? InputPanel.deckKeyboard.title : title }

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

/// In a button's corner: held, it has more to choose from.
struct HoldMark: View {
    static let path = Path { path in
        path.move(to: CGPoint(x: 6, y: 0))
        path.addLine(to: CGPoint(x: 6, y: 6))
        path.addLine(to: CGPoint(x: 0, y: 6))
    }

    var body: some View { Self.path.frame(width: 6, height: 6).padding(8) }
}
