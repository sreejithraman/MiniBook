// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import RemoteDesktopCore
import RemoteDesktopInteraction
import SwiftUI
import MiniBookKit

/// What kind of key a key cap is, which decides its colour.
enum KeyTone {
    /// Letters, digits, punctuation.
    case character
    /// Modifiers and the other keys that do not type anything.
    case control
    /// A modifier that is latched or locked.
    case active

    func fill(isPressed: Bool, in colorScheme: ColorScheme) -> Color {
        let dark = colorScheme == .dark
        switch (self, isPressed) {
        case (.active, _): return .prominentFill
        case (.character, _): return dark ? Color(white: 0.33) : .white
        case (.control, false): return dark ? Color(white: 0.28) : Color(white: 0.70)
        case (.control, true): return dark ? Color(white: 0.42) : .white
        }
    }
}

/// One key of an on-screen keyboard. A key cap is content, so it is an opaque surface, never glass.
struct KeyCap<Label: View>: View {
    typealias Tone = KeyTone

    var tone: Tone = .control
    let accessibilityName: String
    var accessibilityValue = ""
    /// Whether a finger is on the key, when something else reads the touches (the Mac keyboard's
    /// deck). `nil`: the key reads its own.
    var pressed: Bool?
    /// Presses the key without a finger on it, as VoiceOver does.
    let press: () -> Void
    /// A finger going down on the key, lifting, or being taken by a scroll, when the key reads its own.
    var onTouch: (TouchSample.Phase) -> Void = { _ in }
    @ViewBuilder var label: Label

    @State private var isTouched = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let pressed {
                laptopKey(down: pressed)
                    .accessibilityElement()
                    .accessibilityAction { press() }
            } else {
                // Its action, which means the finger lifted on it, comes ahead of the end of its press.
                Button {
                    if isTouched { endTouch(.ended) } else { press() }
                } label: { label }
                .buttonStyle(KeyCapButtonStyle(tone: tone) { down in
                    if down { beginTouch() } else { endTouch(.cancelled) }
                })
                .accessibilityAction { press() }
                .onDisappear { endTouch(.cancelled) }
            }
        }
        .accessibilityLabel(accessibilityName)
        .accessibilityValue(Text(verbatim: accessibilityValue))
        .accessibilityAddTraits([.isButton, .isKeyboardKey])
    }

    private func laptopKey(down: Bool) -> some View {
        let keyColor = colorScheme == .dark && tone == .control
            ? Color(white: 0.23) : tone.fill(isPressed: false, in: colorScheme)
        return label
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(down ? Color.black : (tone == .active ? Color.white : Color.primary))
            .background {
                RoundedRectangle(cornerRadius: 7)
                    .fill(down ? Color(white: 0.95) : keyColor)
                    .overlay {
                        RoundedRectangle(cornerRadius: 7).fill(LinearGradient(
                            colors: [.white.opacity(0.06), .black.opacity(0.08)],
                            startPoint: .top, endPoint: .bottom
                        ))
                    }
                    .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(.white.opacity(0.14)) }
                    .shadow(color: .black.opacity(down ? 0 : 0.6), radius: 0, y: 2)
            }
            .offset(y: down && !reduceMotion ? 2 : 0)
            .animation(reduceMotion || down ? nil : .easeOut(duration: 0.09), value: down)
            .contentShape(.rect)
    }

    private func beginTouch() {
        isTouched = true
        onTouch(.began)
    }

    private func endTouch(_ phase: TouchSample.Phase) {
        guard isTouched else { return }
        isTouched = false
        onTouch(phase)
    }
}

/// Use the system's pressed state so a scroll cancels both highlighting and the key.
struct KeyCapButtonStyle: ButtonStyle {
    var tone: KeyTone = .control
    var pressing: ((Bool) -> Void)?
    @Environment(\.colorScheme) private var colorScheme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(tone == .active ? Color.white : Color.primary)
            .background(tone.fill(isPressed: configuration.isPressed, in: colorScheme), in: .rect(cornerRadius: 6))
            .shadow(color: .black.opacity(colorScheme == .dark ? 0 : 0.25), radius: 0, y: 1)
            .contentShape(.rect)
            .onChange(of: configuration.isPressed) { _, down in pressing?(down) }
    }
}

/// A modifier key with its three states: off, on for the next key, and locked.
struct ModifierKeyCap: View {
    let session: SessionModel
    let modifier: ModifierLatch.Modifier
    var pressed: Bool?
    var deckKey: MacKeyboardLayout.Key?
    @ScaledMetric(relativeTo: .caption2) private var lockSize: CGFloat = 7

    private var side: ModifierLatch.Side { deckKey?.modifierSide ?? .left }
    private var isSuper: Bool { modifier == .command && session.callsCommandSuper }

    var body: some View {
        let state = session.uiState.modifiers.state(of: modifier, side: side)
        KeyCap(
            tone: state == .off ? .control : .active,
            accessibilityName: name,
            accessibilityValue: state == .off ? String(localized: "Off") : state == .oneShot ? String(localized: "On for the next key") : String(localized: "Locked"),
            pressed: pressed,
            press: {
                if let deckKey { session.pressDeckKey(deckKey) }
                else { session.tapModifier(modifier, side: side) }
            },
            onTouch: { session.touchAccessoryKey(modifier.key ?? .function, $0) }
        ) {
            VStack(spacing: 0) {
                Text(isSuper ? String(localized: "super") : deckKey?.label ?? modifier.symbol)
                    .font(.system(isSuper ? .footnote : .body, design: .rounded).weight(.medium))
                    .minimumScaleFactor(isSuper ? 0.4 : 0.6)
                    .lineLimit(1)
                    .padding(.horizontal, isSuper ? 3 : 0)
                // The lock mark is what tells "locked" from "next key only" without relying on colour.
                Image(systemName: "lock.fill")
                    .font(.system(size: lockSize, weight: .bold))
                    .opacity(state == .locked ? 1 : 0)
                    .frame(height: lockSize + 1)
            }
            .padding(.top, 4)
        }
        .accessibilityHint("Tap for the next key, tap again to lock")
        .accessibilityIdentifier(side == .left || modifier == .function ? "modifier-\(modifier.rawValue)" : "modifier-\(modifier.rawValue)-right")
    }

    private var name: String {
        if isSuper { return String(localized: "Left Super") }
        if let deckKey { return deckKey.accessibilityName }
        return SessionCommand.modifier(modifier).title
    }
}

/// A key of the bar above the system keyboard that sends one key code: on a tap, or for as long as it is held.
struct SessionKeyCap: View {
    let session: SessionModel
    let key: KeyCode
    let title: String
    let name: String
    var systemImage: String?
    var tone: KeyCap<AnyView>.Tone = .control

    var body: some View {
        KeyCap(
            tone: tone,
            accessibilityName: name,
            press: {
                session.keyDown(key)
                session.keyUp(key)
            },
            onTouch: { session.touchAccessoryKey(key, $0) }
        ) {
            AnyView(
                Group {
                    if let systemImage {
                        Image(systemName: systemImage)
                    } else {
                        Text(title)
                    }
                }
                .font(.system(.callout, design: .rounded).weight(.medium))
                .minimumScaleFactor(0.5)
                .lineLimit(1)
            )
        }
        .accessibilityIdentifier("key-\(name)")
    }
}
