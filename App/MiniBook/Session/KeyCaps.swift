// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import RemoteDesktopCore
import RemoteDesktopInteraction
import SwiftUI
import UIKit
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

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let pressed {
                laptopKey(down: pressed)
                    .accessibilityElement()
                    .accessibilityAction { press() }
            } else {
                // A scroll view tells its buttons late about a finger, in case it scrolls. The button is
                // drawn pressed by that, so a swipe lights up nothing, but the key hears of it at once.
                Button {} label: { label }
                .buttonStyle(KeyCapButtonStyle(tone: tone))
                .gesture(KeyTouch(onTouch: onTouch))
                .accessibilityAction { press() }
                .onDisappear { onTouch(.cancelled) }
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
}

/// Reads the finger on a key inside a scroll view, from when it lands. It never recognizes anything, so
/// it takes the finger from nobody. A scroll that recognizes takes the finger from it.
private struct KeyTouch: UIGestureRecognizerRepresentable {
    let onTouch: (TouchSample.Phase) -> Void

    func makeUIGestureRecognizer(context: Context) -> Recognizer { Recognizer() }
    func updateUIGestureRecognizer(_ recognizer: Recognizer, context: Context) { recognizer.onTouch = onTouch }

    final class Recognizer: UIGestureRecognizer {
        var onTouch: (TouchSample.Phase) -> Void = { _ in }
        private var touch: (touch: UITouch, start: CGPoint)?
        /// How far from where it landed a finger may lift, in points, and still have pressed the key.
        private static let reach: CGFloat = 60

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            guard touch == nil, let new = touches.first else { return }
            touch = (new, new.location(in: nil))
            onTouch(.began)
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
            guard let touch, touches.contains(touch.touch) else { return }
            let end = touch.touch.location(in: nil)
            finish(hypot(end.x - touch.start.x, end.y - touch.start.y) <= Self.reach ? .ended : .cancelled)
            state = .failed
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
            guard let touch, touches.contains(touch.touch) else { return }
            finish(.cancelled)
            state = .failed
        }

        /// UIKit calls this when the finger is taken away too, and says nothing else then.
        override func reset() {
            super.reset()
            finish(.cancelled)
        }

        override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
        override func canBePrevented(by other: UIGestureRecognizer) -> Bool { other.view is UIScrollView }

        private func finish(_ phase: TouchSample.Phase) {
            guard touch != nil else { return }
            touch = nil
            onTouch(phase)
        }
    }
}

/// Use the system's pressed state so a scroll cancels both highlighting and the key.
struct KeyCapButtonStyle: ButtonStyle {
    var tone: KeyTone = .control
    @Environment(\.colorScheme) private var colorScheme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(tone == .active ? Color.white : Color.primary)
            .background(tone.fill(isPressed: configuration.isPressed, in: colorScheme), in: .rect(cornerRadius: 6))
            .shadow(color: .black.opacity(colorScheme == .dark ? 0 : 0.25), radius: 0, y: 1)
            .contentShape(.rect)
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
