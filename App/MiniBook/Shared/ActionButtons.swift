// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// A group of actions about one decision, stacked and as wide as each other. Give the most important one first.
///
/// Every button in it is at least 48 points high and grows with its label, whatever its style.
struct ActionButtons<Content: View>: View {
    var spacing: CGFloat = 12
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: spacing) {
            content
        }
        .buttonSizing(.flexible)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .frame(maxWidth: 360)
        .frame(maxWidth: .infinity)
    }
}

/// How much an action in ``ActionButtons`` stands out. One that destroys something has the role for it, and asks first.
enum ActionEmphasis {
    /// The one thing to do next. At most one for each decision.
    case primary
    case secondary
    case tertiary
}

struct ActionStyle: ButtonStyle {
    let emphasis: ActionEmphasis
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorSchemeContrast) private var contrast

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(emphasis == .tertiary ? .medium : .semibold))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 48)
            .foregroundStyle(foreground(role: configuration.role))
            .background(background, in: shape)
            .overlay {
                if emphasis == .secondary, contrast == .increased { shape.strokeBorder(.primary.opacity(0.6)) }
            }
            .contentShape(shape)
            .hoverEffect()
            .opacity(configuration.isPressed ? 0.65 : 1)
    }

    /// A capsule while the label is on one line. Taller, the ends would cut into the text.
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 26) }

    private func foreground(role: ButtonRole?) -> Color {
        guard isEnabled else { return .supportingText }
        if emphasis == .primary { return .actionLabel }
        return role == .destructive ? .errorText : .primary
    }

    private var background: Color {
        switch emphasis {
        case .primary: isEnabled ? .actionFill : Color(uiColor: .tertiarySystemFill)
        case .secondary: Color(uiColor: .tertiarySystemFill)
        case .tertiary: .clear
        }
    }
}

extension ButtonStyle where Self == ActionStyle {
    static func action(_ emphasis: ActionEmphasis) -> ActionStyle { ActionStyle(emphasis: emphasis) }
}
