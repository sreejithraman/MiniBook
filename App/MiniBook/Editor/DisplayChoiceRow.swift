// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import UIKit

/// One of the displays a session can show: a small picture of it, what it is, and a checkmark on the
/// one chosen.
struct DisplayChoiceRow: View {
    enum Picture {
        /// A desktop in the shape of this device.
        case device
        /// A desktop on the computer's own screens.
        case computer
    }

    let title: LocalizedStringKey
    let explanation: LocalizedStringKey
    let picture: Picture
    let isSelected: Bool
    let choose: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(_ title: LocalizedStringKey, explanation: LocalizedStringKey, picture: Picture, isSelected: Bool, choose: @escaping () -> Void) {
        self.title = title
        self.explanation = explanation
        self.picture = picture
        self.isSelected = isSelected
        self.choose = choose
    }

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 12) {
                // Its width is better spent on the words at the largest sizes.
                if !dynamicTypeSize.isAccessibilitySize {
                    DisplayPicture(picture: picture).frame(width: 60, height: 44)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    Text(explanation)
                        .font(.footnote)
                        .foregroundStyle(Color.supportingText)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "checkmark")
                    .fontWeight(.semibold)
                    .opacity(isSelected ? 1 : 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityHint(explanation)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

/// A desktop with a bar and a window, on the screen that shows it. Drawn rather than a symbol, so that
/// the two choices differ in the shape of the desktop and not only in the device around it.
private struct DisplayPicture: View {
    let picture: DisplayChoiceRow.Picture

    var body: some View {
        switch picture {
        case .device:
            let isPad = UIDevice.current.userInterfaceIdiom == .pad
            desktop
                .clipShape(.rect(cornerRadius: isPad ? 3 : 5))
                .padding(2.5)
                .background(Color.primary, in: .rect(cornerRadius: isPad ? 5 : 7))
                .frame(width: isPad ? 52 : 60, height: isPad ? 39 : 30)
        case .computer:
            VStack(spacing: 0) {
                desktop
                    .clipShape(.rect(cornerRadius: 1.5))
                    .padding(2)
                    .background(Color.primary, in: .rect(cornerRadius: 3))
                    .frame(width: 54, height: 35)
                Rectangle().fill(.primary).frame(width: 8, height: 4)
                Capsule().fill(.primary).frame(width: 22, height: 2)
            }
        }
    }

    private var desktop: some View {
        Color(uiColor: .systemGray4)
            .overlay(alignment: .top) { Color(uiColor: .systemGray2).frame(height: 3) }
            .overlay {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color(uiColor: .systemBackground))
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                    .padding(.bottom, 5)
            }
    }
}
