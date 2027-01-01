// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import MiniBookKit

/// Asks before Login Password is typed.
///
/// Not an alert, which Return on a hardware keyboard answers. Here only Escape does anything, and that is Cancel.
struct LoginPasswordQuestion: View {
    let session: SessionModel

    @Environment(\.colorSchemeContrast) private var contrast
    @AccessibilityFocusState private var isTitleFocused: Bool

    var body: some View {
        ZStack {
            Color.black.opacity(0.4)
                .ignoresSafeArea()
                .contentShape(.rect)
                .onTapGesture {}
                .accessibilityHidden(true)
            GeometryReader { proxy in
                // On one side of the fold, as the system's own questions.
                let fold = FoldContext.resolve(proxy), division = fold.division ?? .zero
                ScrollIfNeeded { card }
                    .padding(16)
                    .padding(.leading, fold.pose == .book ? division.maxX : 0)
                    .padding(.bottom, max(fold.pose == .docked ? proxy.size.height - division.minY : 0, session.uiState.keyboardHeight.map { CGFloat($0) } ?? 0))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .ignoresSafeArea(.keyboard)
        }
        .background {
            KeySink(isForPassword: false, showsKeyboard: session.uiState.isKeyboardRequested, onEscape: cancel).accessibilityHidden(true)
        }
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, cancel)
        .accessibilityIdentifier("login-password-question")
        .task { isTitleFocused = true }
    }

    private var card: some View {
        let asked = session.asked
        return VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Type the Password on “\(asked.name)”?").font(.headline)
                if let address = asked.address { Text(exact: address).font(.subheadline.weight(.medium)) }
            }
            .foregroundStyle(.white)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .accessibilityFocused($isTitleFocused)
            Text("“\(asked.name)” hasn’t reported that a password field is selected. In any other field, the password will be visible.")
                .font(.subheadline)
                .foregroundStyle(contrast == .increased ? .white : .white.opacity(0.8))
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { buttons }
                VStack(spacing: 8) { buttons }
            }
            .padding(.top, 12)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 24)
        .padding(.top, 22)
        .padding(.bottom, 16)
        .frame(maxWidth: 336)
        .glassEffect(.regular.tint(.black.opacity(0.5)), in: .rect(cornerRadius: 34))
    }

    @ViewBuilder private var buttons: some View {
        button("Cancel", Color.white.opacity(0.16), action: cancel).accessibilityIdentifier("login-password-cancel")
        button("Type Password", .blue) { session.answerLoginPasswordQuestion(types: true) }.accessibilityIdentifier("login-password-type")
    }

    private func button(_ title: LocalizedStringKey, _ fill: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.body.weight(.medium))
                .foregroundStyle(.white)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(fill, in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
    }

    private func cancel() { session.answerLoginPasswordQuestion(types: false) }
}
