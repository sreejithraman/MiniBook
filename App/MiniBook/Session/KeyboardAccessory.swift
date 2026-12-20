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
/// Modifiers latch on a completed tap. Holding a remote key starts repeat after the scroll
/// gesture has had time to cancel the press.
struct KeyboardAccessoryBar: View {
    let session: SessionModel

    private static let editingKeys: [(key: KeyCode, title: String, name: String, image: String?)] = [
        (.escape, String(localized: "esc"), String(localized: "Escape"), nil),
        (.tab, String(localized: "tab"), String(localized: "Tab"), "arrow.right.to.line"),
    ]

    private static let arrowKeys: [(key: KeyCode, name: String, image: String)] = [
        (.leftArrow, String(localized: "Left Arrow"), "arrow.left"),
        (.downArrow, String(localized: "Down Arrow"), "arrow.down"),
        (.upArrow, String(localized: "Up Arrow"), "arrow.up"),
        (.rightArrow, String(localized: "Right Arrow"), "arrow.right"),
    ]

    private static let functionKeys: [KeyCode] = [.f1, .f2, .f3, .f4, .f5, .f6, .f7, .f8, .f9, .f10, .f11, .f12]

    /// The "More Keys" page, in groups: every key with a meaning on the wire (an X11 keysym) that
    /// neither the system keyboard nor the other pages have.
    private static let moreKeyGroups: [[(key: KeyCode, title: String, name: String)]] = [
        [
            (.home, String(localized: "home"), String(localized: "Home")), (.end, String(localized: "end"), String(localized: "End")),
            (.pageUp, String(localized: "pg up"), String(localized: "Page Up")), (.pageDown, String(localized: "pg dn"), String(localized: "Page Down")),
            (.insert, String(localized: "ins"), String(localized: "Insert (Help on a Mac)")),
        ],
        [
            (.f13, "F13", "F13"), (.f14, "F14", "F14"), (.f15, "F15", "F15"), (.f16, "F16", "F16"),
            (.f17, "F17", "F17"), (.f18, "F18", "F18"), (.f19, "F19", "F19"), (.f20, "F20", "F20"),
        ],
        [
            (.printScreen, String(localized: "prt sc"), String(localized: "Print Screen")), (.scrollLock, String(localized: "scr lk"), String(localized: "Scroll Lock")),
            (.pause, String(localized: "pause"), String(localized: "Pause")), (.application, String(localized: "menu"), String(localized: "Menu")), (.capsLock, String(localized: "caps"), String(localized: "Caps Lock")),
        ],
        [
            (.keypadNumLock, String(localized: "clear"), String(localized: "Keypad Clear (Num Lock)")), (.keypadEqual, "=", String(localized: "Keypad Equals")),
            (.keypadSlash, "÷", String(localized: "Keypad Divide")), (.keypadAsterisk, "×", String(localized: "Keypad Multiply")),
            (.keypad7, "7", String(localized: "Keypad 7")), (.keypad8, "8", String(localized: "Keypad 8")), (.keypad9, "9", String(localized: "Keypad 9")),
            (.keypadHyphen, "−", String(localized: "Keypad Minus")),
            (.keypad4, "4", String(localized: "Keypad 4")), (.keypad5, "5", String(localized: "Keypad 5")), (.keypad6, "6", String(localized: "Keypad 6")),
            (.keypadPlus, "+", String(localized: "Keypad Plus")),
            (.keypad1, "1", String(localized: "Keypad 1")), (.keypad2, "2", String(localized: "Keypad 2")), (.keypad3, "3", String(localized: "Keypad 3")),
            (.keypad0, "0", String(localized: "Keypad 0")), (.keypadPeriod, ".", String(localized: "Keypad Decimal Point")),
            (.keypadEnter, String(localized: "enter"), String(localized: "Keypad Enter")),
        ],
    ]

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
                    .disabled(!session.acceptsInput)
                    .accessibilityIdentifier("keyboard-key-scroll")
                    .id(session.uiState.accessoryPage)

                if transferring {
                    StripTransferIndicator(session: session, compact: true)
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
        switch session.uiState.accessoryPage {
        case .keys: keysPage(compact: compact)
        case .functionKeys: functionPage(compact: compact)
        case .moreKeys: moreKeysPage(compact: compact)
        }
    }

    @ViewBuilder
    private func keysPage(compact: Bool) -> some View {
        // On a portrait phone, fit Escape, Tab, Command and all four arrows first.
        let keyWidth: CGFloat? = compact ? nil : 40
        ForEach(Self.editingKeys, id: \.name) { entry in
            SessionKeyCap(session: session, key: entry.key, title: entry.title, name: entry.name, systemImage: entry.image)
                .frame(width: keyWidth)
        }
        if !compact { otherModifiers(width: keyWidth) }
        ModifierKeyCap(session: session, modifier: .command)
            .frame(width: keyWidth)
        ForEach(Self.arrowKeys, id: \.name) { entry in
            SessionKeyCap(session: session, key: entry.key, title: "", name: entry.name, systemImage: entry.image)
                .frame(width: keyWidth)
        }
        if session.offersDevicePaste { pasteButton }
        if compact { otherModifiers(width: keyWidth) } else { separator }
        SessionKeyCap(session: session, key: .deleteForward, title: String(localized: "del"),
                      name: String(localized: "Forward Delete"), systemImage: "delete.forward")
            .frame(width: compact ? nil : 42)
        if !compact {
            pageButton(name: String(localized: "Function Keys"), target: .functionKeys) {
                Text("F1–F12")
            }
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    private func otherModifiers(width: CGFloat?) -> some View {
        ForEach(ModifierLatch.Modifier.allCases.filter { $0 != .command }, id: \.self) { modifier in
            ModifierKeyCap(session: session, modifier: modifier)
                .frame(width: width)
        }
    }

    @ViewBuilder
    private func functionPage(compact: Bool) -> some View {
        modifierPageButton(compact: compact)
        if !compact { separator }
        ForEach(Array(Self.functionKeys.enumerated()), id: \.offset) { index, key in
            SessionKeyCap(session: session, key: key, title: "F\(index + 1)", name: "F\(index + 1)")
                .frame(width: compact ? nil : 42)
        }
    }

    @ViewBuilder
    private func moreKeysPage(compact: Bool) -> some View {
        modifierPageButton(compact: compact)
        ForEach(Array(Self.moreKeyGroups.enumerated()), id: \.offset) { index, group in
            if !compact { separator }
            if !compact, index == Self.moreKeyGroups.count - 1 {
                Text("keypad")
                    .font(.caption2.weight(.medium))
                    .fixedSize()
                    .accessibilityHidden(true)
            }
            ForEach(group, id: \.name) { entry in
                SessionKeyCap(session: session, key: entry.key, title: entry.title, name: entry.name)
                    .frame(width: compact ? nil : (entry.title.count > 3 ? 50 : 40))
            }
        }
    }

    private var separator: some View {
        Divider().frame(height: 22)
    }

    private func modifierPageButton(compact: Bool) -> some View {
        pageButton(name: String(localized: "Modifier Keys"), target: .keys) {
            if compact {
                Image(systemName: "chevron.backward")
            } else {
                Text(verbatim: "⌘ ⌥ …")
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

    /// The system paste control: hands over the clipboard without the "Allow Paste" prompt. Shown
    /// in every clipboard mode; with sharing off it types the text instead.
    private var pasteButton: some View {
        SessionPasteControl(session: session, isKeyCap: true)
    }
}

/// Hosts the bar as a UIKit input accessory view.
final class KeyboardAccessoryView: UIView {
    private let host: UIHostingController<KeyboardAccessoryBar>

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
        let insets = window?.safeAreaInsets ?? safeAreaInsets
        let width = max(0, bounds.width - insets.left - insets.right)
        host.view.frame = CGRect(x: insets.left, y: 0, width: width, height: bounds.height)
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
