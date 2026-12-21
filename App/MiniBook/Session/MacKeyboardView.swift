// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import RemoteDesktopCore
import RemoteDesktopInteraction
import SwiftUI
import MiniBookKit

/// A Mac-layout keyboard for the input deck. Sends key codes, not text. The deck reads the touches
/// on it (``SessionModel/handleTouches(_:on:hitTested:)``): a key goes down when its finger lifts or
/// has held it, and is drawn pressed while a finger is on it. Modifiers latch as on the bar above the
/// system keyboard; both share the session model's modifier state. VoiceOver presses a key with its
/// own action.
struct MacKeyboardView: View {
    let session: SessionModel
    /// The deck's layout: the keys are drawn where it reads them.
    let layout: DeckLayout
    private var settings = LaptopKeyboardSettings()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Feedback: Equatable {
        let haptics: Bool
        let clicks: Bool
    }

    var body: some View {
        let pressed = session.uiState.deckPressedKeys
        ZStack(alignment: .topLeading) {
            ForEach(layout.keyFrames, id: \.key.id) { placed in
                let down = pressed.contains(placed.key.id)
                keyCap(placed.key, pressed: down)
                    .frame(width: placed.frame.width, height: placed.frame.height)
                    .overlay(alignment: .top) {
                        if down, settings.previews, placed.key.role == .character {
                            preview(placed)
                        }
                    }
                    .animation(reduceMotion || down ? nil : .easeOut(duration: 0.09), value: down)
                    .zIndex(down ? 1 : 0)
                    .offset(x: placed.frame.x - layout.keys.x, y: placed.frame.y - layout.keys.y)
            }
        }
        .frame(width: layout.keys.width, height: layout.keys.height, alignment: .topLeading)
        // Key width is bounded by the screen, so legends stop growing at the largest
        // non-accessibility size.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .disabled(!session.acceptsInput)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mac-keyboard")
        .onChange(of: Feedback(haptics: settings.haptics, clicks: settings.clicks), initial: true) { _, options in
            let feedback = LaptopKeyFeedback(clicks: options.clicks)
            session.onDeckKey = { feedback.play($0, haptics: options.haptics) }
        }
        .onDisappear { session.onDeckKey = nil }
    }

    /// Keep the magnified legend inside the deck even for the outermost columns.
    private func preview(_ placed: DeckLayout.KeyFrame) -> some View {
        let width = min(60, max(38, placed.frame.width + 14))
        let centre = min(layout.keys.maxX - width / 2, max(layout.keys.x + width / 2, placed.frame.midX))
        return Text(session.deckLegend(for: placed.key))
            .font(.system(size: 32, weight: .medium, design: .rounded))
            .foregroundStyle(.black)
            .frame(width: width, height: 56)
            .background(.white, in: .rect(cornerRadius: 13))
            .shadow(color: .black.opacity(0.4), radius: 4, y: 2)
            .offset(x: centre - placed.frame.midX, y: -60)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .transition(reduceMotion ? .identity : .opacity)
    }

    @ViewBuilder
    private func keyCap(_ key: MacKeyboardLayout.Key, pressed: Bool) -> some View {
        if session.isOmarchyMenuKey(key) {
            KeyCap(
                accessibilityName: OmarchyShortcut.menu.shortcut.title,
                pressed: pressed,
                onPress: { session.pressDeckKey(key) },
                hold: .tapOnly
            ) {
                Image(.omarchy)
            }
            .accessibilityIdentifier("mac-key-omarchy-menu")
        } else if case .modifier(let modifier) = key.role {
            ModifierKeyCap(session: session, modifier: modifier, pressed: pressed, deckKey: key)
        } else if case .system(let system) = key.role {
            KeyCap(
                accessibilityName: key.accessibilityName,
                pressed: pressed,
                onPress: { session.pressDeckKey(key) },
                hold: .remoteKey { session.keyUp(key.key) }
            ) {
                SystemKeyLegend(systemImage: system.systemImage, functionLabel: key.label)
            }
            .accessibilityIdentifier("mac-key-\(key.id)")
        } else {
            KeyCap(
                tone: key.role == .character ? .character : .control,
                accessibilityName: key.accessibilityName,
                pressed: pressed,
                onPress: { session.pressDeckKey(key) },
                hold: .remoteKey { session.keyUp(key.key) }
            ) {
                Text(session.deckLegend(for: key))
                    .font(.system(key.role == .character ? .title3 : .footnote, design: .rounded))
                    .minimumScaleFactor(0.4)
                    .lineLimit(1)
                    .padding(.horizontal, 2)
            }
            .accessibilityIdentifier("mac-key-\(key.id)")
        }
    }
}

/// A MacBook's top-row key: what it does, with its F-key, which fn gives, small beneath.
private struct SystemKeyLegend: View {
    let systemImage: String
    let functionLabel: String

    var body: some View {
        VStack(spacing: 1) {
            Image(systemName: systemImage)
                .font(.system(.footnote).weight(.medium))
                .imageScale(.medium)
            Text(functionLabel)
                .font(.system(size: 8, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
        }
        .minimumScaleFactor(0.5)
        .lineLimit(1)
        .padding(.horizontal, 2)
    }
}
