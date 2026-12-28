// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later
// Modified 2026-12-13 for MiniBook.

import RemoteDesktopCore
import RemoteDesktopInteraction
import SwiftUI
import UIKit
import MiniBookKit

/// The bar above the system keyboard: the keys a Mac needs that the system keyboard lacks.
///
/// Its keys and modifiers are tapped and held by the Mac keyboard's rules
/// (``SessionModel/touchAccessoryKey(_:_:)``), and scrolling the bar cancels them.
struct KeyboardAccessoryBar: View {
    let session: SessionModel
    /// Escape, Tab, the arrows, Shift and Paste have a row of their own under this one. A phone's bar then has the
    /// session's own controls and the modifiers in place of the keys it would scroll through.
    var hasSharedKeys = false
    @State private var isPanelSwitchPressed = false
    @State private var isDesktopPressed = false
    @State private var workspaces: WorkspaceSlide?
    @Environment(\.dynamicTypeSize) private var textSize

    /// From here on there is room for the keys and the controls side by side.
    private static let wide: CGFloat = 700

    var body: some View {
        GeometryReader { proxy in
            Group {
                if hasSharedKeys, proxy.size.width < Self.wide { controls(width: proxy.size.width) } else { keys(proxy) }
            }
            .frame(height: 48)
        }
        .frame(height: 48)
        .clipShape(.rect(cornerRadius: 22))
        .modifier(AccessorySurface())
        .overlay(alignment: .topLeading) {
            if workspaces != nil {
                DesktopSlidePanel(session: session, workspaces: workspaces, room: 360).alignmentGuide(.top) { $0.height + 10 }.allowsHitTesting(false)
            }
        }
        .padding(.horizontal, 6)
        .padding(.bottom, 4)
        // Fixed height, like the keyboard under it: keys stop growing at the largest
        // non-accessibility size.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("keyboard-accessory")
        // UIKit hosts this, outside the session's views.
        .environment(\.sessionAccent, session.accent)
        .coordinateSpace(name: "session-stage")
    }

    private var hideButton: some View {
        Button("Hide Keyboard", systemImage: "keyboard.chevron.compact.down") { session.setInputPanel(.hidden) }
            .labelStyle(.iconOnly)
            .font(.body.weight(.medium))
            .foregroundStyle(.primary)
            .frame(maxWidth: 44)
            .frame(height: 44)
            .contentShape(.rect)
            .accessibilityShowsLargeContentViewer { Label("Hide Keyboard", systemImage: "keyboard.chevron.compact.down") }
            .accessibilityIdentifier("accessory-dismiss")
    }

    /// The toolbar's own controls where the toolbar has them, so that they stay under the finger as the panels change.
    private func controls(width: CGFloat) -> some View {
        var context = session.commandContext
        context.commandsBelow.formUnion(SessionCommandCatalog.sharedKeys(withTrackpad: session.uiState.isTrackpadInKeyboard))
        var contents = barContents
        contents.pinnedCount = SessionCommandCatalog.pinnedCommands(in: context).count
        let plan = ToolbarPlan.fitting(width, contents: contents)
        return HStack(spacing: 0) {
            desktopZone(contents, plan)
            SessionMoreMenu(session: session, onKeysRow: SessionCommandCatalog.commandsOnSharedRow(
                plan, withTrackpad: session.uiState.isTrackpadInKeyboard, in: session.commandContext)).toolbarSlot(vertical: false)
            Spacer(minLength: 0)
            ForEach(SessionCommandCatalog.pinnedCommands(in: context).prefix(plan.pinnedCount), id: \.self) { command in
                PinnedKeyButton(session: session, command: command, isEnabled: SessionCommandCatalog.isEnabled(command, in: context))
                    .toolbarSlot(vertical: false)
            }
            if plan.showsModifiers {
                ForEach(ToolbarModifier.all, id: \.self) { ToolbarModifierButton(session: session, modifier: $0).toolbarSlot(vertical: false) }
            }
            if plan.showsKeys { shortcutsButton(plan, in: context).toolbarSlot(vertical: false) }
            Spacer(minLength: 0)
            panels
            hideButton.toolbarSlot(vertical: false)
        }
        .padding(.horizontal, ToolbarPlan.padding / 2)
        .frame(width: width)
        .environment(\.toolbarButtonLength, plan.buttonLength)
    }

    private var barContents: ToolbarContents {
        var contents = session.toolbarContents(textSize: textSize)
        contents.hasPaste = false
        contents.isTransferring = false
        return contents
    }

    private var panels: some View {
        PanelSwitch(session: session, isAboveKeyboard: true, isPressed: $isPanelSwitchPressed) { _, _ in true }
    }

    private func shortcutsButton(_ plan: ToolbarPlan, in context: SessionCommandContext) -> some View {
        PinnedKeysButton(session: session, commands: SessionCommandCatalog.foldedCommands(plan, in: context),
                         offersModifiers: !plan.showsModifiers, isEnabled: session.acceptsInput)
    }

    @ViewBuilder
    private func desktopZone(_ contents: ToolbarContents, _ plan: ToolbarPlan) -> some View {
        if contents.desktopLength != nil {
            DesktopZone(session: session, contents: contents, plan: plan, vertical: false, isPressed: $isDesktopPressed, workspaces: $workspaces,
                        willSlide: {}) { _ in true }
                .disabled(!session.acceptsInput)
        }
    }

    private func keys(_ proxy: GeometryProxy) -> some View {
        Group {
            let isWide = proxy.size.width >= Self.wide
            let hasPins = isWide && !SessionCommandCatalog.pinnedCommands(in: session.commandContext).isEmpty
            let desktop: CGFloat = isWide && barContents.desktopLength != nil ? 52 : 0
            let fixedButtons = 3 + [isWide, hasPins].count { $0 }
            let scrollingWidth = max(0, proxy.size.width - CGFloat(fixedButtons * 44) - desktop - 12)
            let more = SessionMoreMenu(session: session, onKeysRow: SessionCommandCatalog.commandsOnKeysRow(
                session.uiState.accessoryPage, compact: isPaged(scrollingWidth), hasShortcuts: hasPins, in: session.commandContext))
            // More, the trackpad and Hide stay put even while the user scrolls through function or keypad keys.
            HStack(spacing: 0) {
                if isWide {
                    desktopZone(barContents, .collapsed)
                    more.frame(width: 44)
                }
                scrollingKeys(width: scrollingWidth)
                    .frame(width: scrollingWidth, height: 38)
                    // Keep the keys inside the glass, including during a bounce. The fixed buttons
                    // sit outside both the scroll view's drawing area and its gesture region.
                    .clipShape(.rect(topLeadingRadius: 16, bottomLeadingRadius: 16,
                                     bottomTrailingRadius: 6, topTrailingRadius: 6))
                    .padding(.horizontal, 6)
                    .scrollIndicators(.hidden)
                    .scrollBounceBehavior(.basedOnSize)
                    .scrollDisabled(session.uiState.isAccessoryModifierHeld)
                    .disabled(!session.acceptsInput)
                    .accessibilityIdentifier("keyboard-key-scroll")
                    .id(session.uiState.accessoryPage)

                if hasPins { shortcutsButton(.collapsed, in: session.commandContext).frame(width: 44) }
                if isWide {
                    panels
                } else {
                    more.frame(width: 44)
                    // Over the keys and More while it is open.
                    PanelButton(session: session)
                        .frame(width: 44)
                        .zIndex(1)
                }
                hideButton.frame(width: 44)
            }
        }
    }

    private func isPaged(_ width: CGFloat) -> Bool { width < 492 }

    /// On phones, stop at a whole group of keys. A sideways swipe never leaves part of a
    /// button at the rounded edge. Wider keyboards keep their natural key widths.
    @ViewBuilder
    private func scrollingKeys(width: CGFloat) -> some View {
        if isPaged(width) {
            // Escape, Tab, Command and the arrows on one page, at about the width of a letter.
            let gap: CGFloat = width < 234 ? 2 : 4
            let count = max(1, min(7, Int((width + gap) / (29 + gap))))
            ScrollView(.horizontal) {
                Group(subviews: keyContent(compact: true)) { keys in
                    HStack(spacing: 0) {
                        ForEach(Array(stride(from: 0, to: keys.count, by: count)), id: \.self) { start in
                            HStack(spacing: gap) {
                                ForEach(keys[start..<min(start + count, keys.count)]) { key in
                                    key.frame(maxWidth: 60)
                                }
                            }
                            .frame(width: width)
                        }
                    }
                }
            }
            .scrollTargetBehavior(.paging)
        } else {
            ScrollView(.horizontal) {
                HStack(spacing: 4) { keyContent(compact: false) }
            }
        }
    }

    @ViewBuilder
    private func keyContent(compact: Bool) -> some View {
        let page = session.uiState.accessoryPage
        let groups = SessionCommandCatalog.keysRow(page, compact: compact, in: session.commandContext)
        ForEach(groups.indices, id: \.self) { index in
            if index > 0 { separator }
            if page == .moreKeys, !compact, index == groups.count - 1 {
                Text("keypad")
                    .font(.caption2.weight(.medium))
                    .fixedSize()
                    .accessibilityHidden(true)
            }
            ForEach(groups[index], id: \.self) { command in
                key(command, on: page, compact: compact)
            }
        }
    }

    /// One of the catalog's commands as a key. A phone's paged row sizes its keys itself; a wider
    /// row gives them their natural widths.
    @ViewBuilder
    private func key(_ command: SessionCommand, on page: AccessoryPage, compact: Bool) -> some View {
        switch command {
        case .key(let key):
            SessionKeyCap(session: session, key: key, title: command.keyCap ?? "", name: session.title(of: command),
                          systemImage: command.systemImage)
                .frame(width: compact ? nil : width(of: command, on: page))
        case .modifier(let modifier):
            ModifierKeyCap(session: session, modifier: modifier)
                .frame(width: compact ? nil : 40)
        case .paste:
            SessionPasteControl(session: session)
        case .accessoryPage(.keys):
            modifierPageButton(compact: compact)
        case .accessoryPage(let target):
            pageButton(name: command.title, target: target) {
                Text("F1–F12")
            }
            .fixedSize(horizontal: true, vertical: false)
        default:
            EmptyView()
        }
    }

    private func width(of command: SessionCommand, on page: AccessoryPage) -> CGFloat {
        switch page {
        case .keys: [.key(.deleteBackward), .key(.deleteForward)].contains(command) ? 42 : 40
        case .functionKeys: 42
        case .moreKeys: (command.keyCap?.count ?? 0) > 3 ? 50 : 40
        }
    }

    private var separator: some View {
        Divider().frame(height: 22)
    }

    private func modifierPageButton(compact: Bool) -> some View {
        pageButton(name: SessionCommand.accessoryPage(.keys).title, target: .keys) {
            if compact {
                Image(systemName: "chevron.backward")
            } else {
                let symbols = [ModifierLatch.Modifier.command, .option].map { modifier in
                    (session.callsCommandSuper ? ModifierKeyCap.pcLabel(of: modifier) : nil) ?? modifier.symbol
                }
                Text(verbatim: symbols.joined(separator: " ") + " …")
            }
        }
        .fixedSize(horizontal: !compact, vertical: false)
    }

    private func pageButton(name: String, target: AccessoryPage, @ViewBuilder label: () -> some View) -> some View {
        Button { session.setAccessoryPage(target) } label: {
            label()
                .font(.system(.footnote, design: .rounded).weight(.medium))
                .lineLimit(1)
                .padding(.horizontal, 8)
        }
        .buttonStyle(KeyCapButtonStyle())
        .accessibilityLabel(name)
        .accessibilityIdentifier("accessory-page-\(target.rawValue)")
    }
}

/// Glass, as the keyboard under it is, or an opaque surface.
private struct AccessorySurface: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        content
            .background { if reduceTransparency { RoundedRectangle(cornerRadius: 22).fill(Color(uiColor: .secondarySystemBackground)) } }
            .glassEffect(reduceTransparency ? .identity : .regular, in: .rect(cornerRadius: 22))
    }
}

/// Hosts the bar as a UIKit input accessory view.
final class KeyboardAccessoryView: UIView {
    private let host: UIHostingController<KeyboardAccessoryBar>

    /// A row of shared keys is under the bar. See ``KeyboardAccessoryBar/hasSharedKeys``.
    var hasSharedKeys = false {
        didSet {
            guard hasSharedKeys != oldValue else { return }
            host.rootView.hasSharedKeys = hasSharedKeys
            host.rootView.session.controls.hasKeyPages = !hasSharedKeys
        }
    }

    init(session: SessionModel) {
        host = UIHostingController(rootView: KeyboardAccessoryBar(session: session))
        super.init(frame: CGRect(x: 0, y: 0, width: 320, height: Self.height))
        autoresizingMask = .flexibleWidth
        backgroundColor = .clear
        host.view.backgroundColor = .clear
        host.safeAreaRegions = []
        addSubview(host.view)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        host.rootView.session.setKeyboardAccessoryVisible(window != nil)
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // The keyboard runs edge to edge in landscape, including behind the camera. The first
        // modifier and the dismiss button have to stay reachable on either side of the cutout.
        let insets = Self.insets(of: self, session: host.rootView.session)
        let width = max(0, bounds.width - insets.left - insets.right)
        host.view.frame = CGRect(x: insets.left, y: 0, width: width, height: bounds.height)
    }

    static func insets(of view: UIView, session: SessionModel) -> UIEdgeInsets {
        var insets = view.window?.safeAreaInsets ?? view.safeAreaInsets
        // Where the desktop above has the column of an open iPhone Duo, so does the row. Read while laying out,
        // it does that again when it changes.
        let column = session.uiState.openColumn
        if view.effectiveUserInterfaceLayoutDirection == .leftToRight {
            insets.right = max(0, insets.right - column)
        } else {
            insets.left = max(0, insets.left - column)
        }
        return insets
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    static let height: CGFloat = 58

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: Self.height)
    }
}
