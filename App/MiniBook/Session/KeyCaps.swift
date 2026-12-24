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

    static let cornerRadius: CGFloat = 9
    /// A key at rest on the deck: a flat tile in one faint tone, whatever it types.
    static let flatFill = Color.primary.opacity(0.075)

    func fill(isPressed: Bool, isFlat: Bool, accent: SessionAccent, in colorScheme: ColorScheme) -> AnyShapeStyle {
        if self == .active { return AnyShapeStyle(accent.tile) }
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
    var onPress: () -> Void
    enum Hold {
        case tapOnly
        case remoteKey(release: () -> Void)
        case modifier(track: ((() -> Void)?) -> Void)
    }
    let hold: Hold
    @ViewBuilder var label: Label

    @State private var holdTask: Task<Void, Never>?
    @State private var held = false
    @State private var consumedTap = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.sessionAccent) private var accent

    var body: some View {
        Group {
            if let pressed {
                deckKey(down: pressed)
                    .accessibilityElement()
                    .accessibilityAction { activate() }
            } else {
                Button {
                    if !consumedTap { activate() }
                    consumedTap = false
                } label: { label }
                .buttonStyle(KeyCapButtonStyle(tone: tone, pressing: setPressing))
                .accessibilityAction { activate() }
                .onDisappear { setPressing(false) }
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
            .animation(reduceMotion || down ? nil : .easeOut(duration: 0.22), value: down)
            .contentShape(.rect)
    }

    /// A tap fires on release. A stationary hold starts key repeat and consumes the
    /// eventual button action, even if the finger lifts before the first repeat.
    private func setPressing(_ pressing: Bool) {
        if case .tapOnly = hold { return }
        if pressing { consumedTap = false }
        if case .modifier(let track) = hold {
            if pressing { track { consumedTap = true } }
            else { track(nil) }
            return
        }
        holdTask?.cancel()
        holdTask = nil
        if pressing {
            holdTask = Task {
                try? await Task.sleep(for: .milliseconds(240))
                guard !Task.isCancelled else { return }
                held = true
                consumedTap = true
                onPress()
            }
        } else if held, case .remoteKey(let release) = hold {
            held = false
            release()
        }
    }

    private func activate() {
        onPress()
        if case .remoteKey(let release) = hold { release() }
    }
}

/// Use the system's pressed state so a scroll cancels both highlighting and key repeat.
struct KeyCapButtonStyle: ButtonStyle {
    var tone: KeyTone = .control
    var pressing: ((Bool) -> Void)?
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
            .shadow(color: .black.opacity(isFlat || colorScheme == .dark ? 0 : 0.25), radius: 0, y: 1)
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
            onPress: {
                if let deckKey { session.pressDeckKey(deckKey) }
                else { session.tapModifier(modifier, side: side) }
            },
            hold: .modifier { session.trackAccessoryModifier(modifier, onChord: $0) }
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

/// A key that sends one key code: down while pressed, up when let go.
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
            onPress: { session.keyDown(key) },
            hold: .remoteKey { session.keyUp(key) }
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
