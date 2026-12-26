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

    var body: some View {
        GeometryReader { proxy in
            let transferring = session.transfers.hasActivity
            let fixedButtons = transferring ? 4 : 3
            let scrollingWidth = max(0, proxy.size.width - CGFloat(fixedButtons * 44) - 12)
            // More, the trackpad and Hide stay put even while the user scrolls through function or keypad keys.
            HStack(spacing: 0) {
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

                if transferring {
                    StripTransferIndicator(session: session)
                        .frame(width: 44)
                }
                SessionMoreMenu(session: session)
                    .frame(width: 44)
                // Over the keys and More while it is open.
                PanelButton(session: session)
                    .frame(width: 44)
                    .zIndex(1)
                Button("Hide Keyboard", systemImage: "keyboard.chevron.compact.down") {
                    session.setInputPanel(.hidden)
                }
                .labelStyle(.iconOnly)
                .font(.body.weight(.medium))
                .foregroundStyle(.primary)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
                .accessibilityShowsLargeContentViewer { Label("Hide Keyboard", systemImage: "keyboard.chevron.compact.down") }
                .accessibilityIdentifier("accessory-dismiss")
            }
            .frame(height: 48)
        }
        .frame(height: 48)
        .clipShape(.rect(cornerRadius: 22))
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
        .padding(.horizontal, 6)
        .padding(.bottom, 4)
        // Fixed height, like the keyboard under it: keys stop growing at the largest
        // non-accessibility size.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("keyboard-accessory")
        // UIKit hosts this, outside the session's views.
        .environment(\.sessionAccent, session.accent)
    }

    /// On phones, stop at a whole group of keys. A sideways swipe never leaves part of a
    /// button at the rounded edge. Wider keyboards keep their natural key widths.
    @ViewBuilder
    private func scrollingKeys(width: CGFloat) -> some View {
        if width < 492 {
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

/// Hosts the bar as a UIKit input accessory view.
final class KeyboardAccessoryView: UIView, UIGestureRecognizerDelegate {
    private let host: UIHostingController<KeyboardAccessoryBar>

    init(session: SessionModel) {
        host = UIHostingController(rootView: KeyboardAccessoryBar(session: session))
        super.init(frame: CGRect(x: 0, y: 0, width: 320, height: Self.height))
        autoresizingMask = .flexibleWidth
        backgroundColor = .clear
        host.view.backgroundColor = .clear
        host.safeAreaRegions = []
        addSubview(host.view)
        for direction in [UISwipeGestureRecognizer.Direction.left, .right] {
            let swipe = UISwipeGestureRecognizer(target: self, action: #selector(swiped))
            swipe.direction = direction
            swipe.delegate = self
            addGestureRecognizer(swipe)
        }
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
        let insets = Self.insets(of: self)
        let width = max(0, bounds.width - insets.left - insets.right)
        host.view.frame = CGRect(x: insets.left, y: 0, width: width, height: bounds.height)
    }

    static func insets(of view: UIView) -> UIEdgeInsets { view.window?.safeAreaInsets ?? view.safeAreaInsets }

    @objc private func swiped() {
        let session = host.rootView.session
        session.setTrackpadInKeyboard(!session.uiState.isTrackpadInKeyboard)
    }

    /// A swipe along the row swaps the keyboard and the trackpad, except where it scrolls the keys, and on the
    /// button that opens under a sliding finger.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        let x = touch.location(in: host.view).x
        let fromEnd = effectiveUserInterfaceLayoutDirection == .leftToRight ? host.view.bounds.width - x : x
        return !(50...94).contains(fromEnd) && !scrolls(at: touch, in: host.view)
    }

    private func scrolls(at touch: UITouch, in view: UIView) -> Bool {
        if let scroll = view as? UIScrollView, scroll.bounds.contains(touch.location(in: scroll)), scroll.contentSize.width > scroll.bounds.width + 1 { return true }
        return view.subviews.contains { scrolls(at: touch, in: $0) }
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
