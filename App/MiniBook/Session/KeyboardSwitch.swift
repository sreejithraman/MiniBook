// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import SwiftUI

/// Beside the toolbar the first time a keyboard opens on an iPad or an open iPhone Duo: MiniBook's own keyboard, or iOS's.
/// From then on the choice is in the menu of the keyboard's button.
struct KeyboardSwitch: View {
    let session: SessionModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// What can bring it up or end it.
    @MainActor struct Reason: Equatable {
        let isPossible: Bool
        let panel: InputPanel
        let screen: LargeScreen?

        init(_ session: SessionModel) {
            (isPossible, panel, screen) = (session.mayShowKeyboardSwitch, session.uiState.inputPanel, session.uiState.largeScreen)
        }
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                title.padding(.leading, 12)
                choices
                done
            }
            // With large text.
            VStack(spacing: 2) {
                title.padding(.top, 6)
                choices
                done
            }
            VStack(spacing: 2) {
                title.padding(.top, 6)
                VStack(spacing: 0) { segments }.background { track }
                done
            }
        }
        .font(.subheadline.weight(.medium))
        .padding(4)
        .toolbarGlass(in: .rect(cornerRadius: SessionLayout.thickness / 2, style: .continuous))
        // Whatever misses a button is not for the desktop below.
        .background { Color.clear.contentShape(.rect).onTapGesture {} }
        .disabled(!session.acceptsInput)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Keyboard")
        .accessibilityIdentifier("keyboard-switch")
    }

    private var title: some View { Text("Keyboard").foregroundStyle(.secondary).fixedSize().accessibilityHidden(true) }

    private var choices: some View { HStack(spacing: 0) { segments }.background { track } }

    private var track: some View { RoundedRectangle(cornerRadius: 22, style: .continuous).fill(.white.opacity(0.14)) }

    @ViewBuilder private var segments: some View {
        segment(Text(verbatim: "MiniBook"), label: Text("MiniBook Keyboard"), choice: .keyboard, identifier: "keyboard-switch-minibook")
        segment(Text(verbatim: "iOS"), label: Text("iOS Keyboard"), choice: .system, identifier: "keyboard-switch-ios")
    }

    private func segment(_ name: Text, label: Text, choice: KeyboardChoice, identifier: String) -> some View {
        let isChosen = (session.uiState.keyboardChoice == .system) == (choice == .system)
        return Button {
            guard !isChosen else { return }
            session.setKeyboardChoice(choice, isOnSwitch: true)
        } label: {
            name.fixedSize()
                .foregroundStyle(isChosen ? .black : .white)
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .frame(minWidth: 64, minHeight: 44)
                .background {
                    if isChosen {
                        RoundedRectangle(cornerRadius: 22, style: .continuous).fill(.white)
                    }
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: isChosen)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }

    private var done: some View {
        Button { session.endKeyboardSwitch() } label: {
            Text("Done").fixedSize()
                .foregroundStyle(Color(red: 0.55, green: 0.78, blue: 1))
                .padding(.horizontal, 12)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Hold the keyboard button to choose again.")
        .accessibilityIdentifier("keyboard-switch-done")
    }
}
