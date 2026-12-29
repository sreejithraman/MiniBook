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

    static let cornerRadius: CGFloat = 8
    /// Of what is larger than a key: the trackpad, and the cards and panels above it.
    static let surfaceRadius: CGFloat = 16
    /// A key at rest on the deck: a flat tile in one faint tone, whatever it types.
    static let flatFill = Color.primary.opacity(0.075)

    func fill(isPressed: Bool, isFlat: Bool, accent: SessionAccent, in colorScheme: ColorScheme) -> AnyShapeStyle {
        if self == .active { return AnyShapeStyle(isPressed ? accent.tile.mix(with: accent.solid, by: 0.4) : accent.tile) }
        if isFlat { return AnyShapeStyle(isPressed ? Color.primary.opacity(0.26) : Self.flatFill) }
        let dark = colorScheme == .dark
        return switch (self, isPressed) {
        case (.character, _): AnyShapeStyle(dark ? Color(white: 0.33) : .white)
        case (_, false): AnyShapeStyle(dark ? Color(white: 0.28) : Color(white: 0.70))
        case (_, true): AnyShapeStyle(dark ? Color(white: 0.42) : .white)
        }
    }

    /// On the Mac keyboard letters lead, and the keys around them step back.
    func legend(isPressed: Bool, accent: SessionAccent) -> Color {
        switch self {
        case .active: accent.glyph
        case .character: .primary
        case .control: .primary.opacity(isPressed ? 1 : 0.62)
        }
    }
}

extension EnvironmentValues {
    /// Whether key caps lie flat, as on the deck, or are raised to go with the iOS keyboard's.
    @Entry var hasFlatKeys = false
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
    @Environment(\.sessionAccent) private var accent

    var body: some View {
        Group {
            if let pressed {
                deckKey(down: pressed)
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

    /// Lights at once and fades as the finger leaves, in place of a cap's travel.
    private func deckKey(down: Bool) -> some View {
        label
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(tone.legend(isPressed: down, accent: accent))
            .background(tone.fill(isPressed: down, isFlat: true, accent: accent, in: colorScheme), in: .rect(cornerRadius: KeyTone.cornerRadius))
            .flatOutline()
            .animation(reduceMotion || down ? nil : .easeOut(duration: 0.22), value: down)
            .contentShape(.rect)
    }
}

extension View {
    /// Draws the edge of a flat tile for those who ask for more contrast than its faint fill has.
    func flatOutline(_ isFlat: Bool = true, cornerRadius: CGFloat = KeyTone.cornerRadius) -> some View {
        modifier(FlatOutline(isFlat: isFlat, cornerRadius: cornerRadius))
    }
}

private struct FlatOutline: ViewModifier {
    let isFlat: Bool
    let cornerRadius: CGFloat
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content.overlay {
            if isFlat, contrast == .increased {
                RoundedRectangle(cornerRadius: cornerRadius).strokeBorder(.primary.opacity(0.6)).allowsHitTesting(false)
            }
        }
    }
}

/// Reads the finger on a key inside a scroll view, from when it lands. It never recognizes anything, so
/// it takes the finger from nobody. A scroll that recognizes takes the finger from it.
struct KeyTouch: UIGestureRecognizerRepresentable {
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

/// Use the system's pressed state so a scroll cancels the highlighting.
struct KeyCapButtonStyle: ButtonStyle {
    var tone: KeyTone = .control
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.sessionAccent) private var accent
    @Environment(\.hasFlatKeys) private var isFlat

    func makeBody(configuration: Configuration) -> some View {
        let isPressed = configuration.isPressed
        return configuration.label
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(tone == .active ? accent.glyph : Color.primary)
            .background(tone.fill(isPressed: isPressed, isFlat: isFlat, accent: accent, in: colorScheme),
                        in: .rect(cornerRadius: isFlat ? KeyTone.cornerRadius : 6))
            .flatOutline(isFlat)
            .shadow(color: .black.opacity(isFlat || colorScheme == .dark ? 0 : 0.25), radius: 0, y: 1)
            .contentShape(.rect)
    }
}

/// A modifier key with its three states: off, on for the next key, and locked.
struct ModifierKeyCap: View {
    let session: SessionModel
    let modifier: ModifierLatch.Modifier
    var pressed: Bool?
    var deckKey: MacKeyboardLayout.Key?
    /// Where there is room for the word beside the symbol.
    var showsName = false
    @Environment(\.sessionAccent) private var accent
    @ScaledMetric(relativeTo: .caption2) private var lockSize: CGFloat = 7

    private var side: ModifierLatch.Side { deckKey?.modifierSide ?? .left }
    private var isSuper: Bool { modifier == .command && session.callsCommandSuper }
    /// What a PC's key has on it, where the computer has a PC's keys.
    private var pcLabel: String? { session.callsCommandSuper ? Self.pcLabel(of: modifier) : nil }

    static func pcLabel(of modifier: ModifierLatch.Modifier) -> String? {
        switch modifier {
        case .control: String(localized: "ctrl")
        case .option: String(localized: "alt")
        case .command: String(localized: "super")
        default: nil
        }
    }

    var body: some View {
        let state = session.uiState.modifiers.state(of: modifier, side: side)
        let isReady = modifier == .shift && session.uiState.modifiers.invitesShift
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
                Group {
                    if showsName {
                        Label(modifier.symbolName, systemImage: "shift")
                            .labelStyle(.titleAndIcon)
                            .labelIconToTitleSpacing(3)
                            .font(.system(.footnote, design: .rounded).weight(.medium))
                            .minimumScaleFactor(0.6)
                            .foregroundStyle(state != .off ? AnyShapeStyle(.foreground) : AnyShapeStyle(isReady ? accent.glyph : .primary))
                    } else {
                        Text(pcLabel ?? deckKey?.label ?? modifier.symbol)
                            .font(.system(pcLabel == nil ? .body : .footnote, design: .rounded).weight(.medium))
                            .minimumScaleFactor(pcLabel == nil ? 0.6 : 0.4)
                    }
                }
                .lineLimit(1)
                .padding(.horizontal, pcLabel == nil && !showsName ? 0 : 3)
                // A dot for the next key only, a lock until it is tapped again. Neither relies on colour.
                ZStack {
                    switch state {
                    case .off: Color.clear
                    case .oneShot: Circle().frame(width: 4, height: 4)
                    case .locked: Image(systemName: "lock.fill").font(.system(size: lockSize, weight: .bold))
                    }
                }
                .frame(height: lockSize + 1)
                // The key's value says it. A lock that joins the key's label also replaces its accessibility element.
                .accessibilityHidden(true)
            }
            .padding(.top, 4)
        }
        .overlay {
            if isReady {
                RoundedRectangle(cornerRadius: KeyTone.cornerRadius).strokeBorder(accent.glyph.opacity(0.6), lineWidth: 1).allowsHitTesting(false)
            }
        }
        // Not as it is used up by a key. The deck's keyboard has its own, which can be turned off.
        .sensoryFeedback(.selection, trigger: state) { old, new in (pressed == nil || showsName) && (new != .off || old == .locked) }
        .accessibilityHint("Tap for the next key, tap again to lock")
        .accessibilityIdentifier(side == .left || modifier == .function ? "modifier-\(modifier.rawValue)" : "modifier-\(modifier.rawValue)-right")
    }

    private var name: String {
        if isSuper { return String(localized: "Left Super") }
        if let deckKey, modifier == .option, session.commandContext.desktop == .omarchy {
            return deckKey.modifierSide == .right ? String(localized: "Right Alt") : String(localized: "Left Alt")
        }
        if let deckKey, modifier != .control { return deckKey.accessibilityName }
        return session.title(of: .modifier(modifier))
    }
}

private extension ModifierLatch.Modifier {
    /// Only Shift has a key with room for it.
    var symbolName: String { self == .shift ? String(localized: "Shift") : symbol }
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
