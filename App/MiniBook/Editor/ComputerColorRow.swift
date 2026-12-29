// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import SwiftUI

/// The computer's colour in the Computers widget: Automatic, or one of a row of swatches.
struct ComputerColorRow: View {
    @Binding var selection: ComputerColor?
    /// What Automatic is now.
    let automatic: DesktopColor

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            FieldRow("Widget Color") {
                Text(verbatim: Self.name(of: selection)).foregroundStyle(Color.supportingText)
            }
            .accessibilityHidden(true)
            HStack(spacing: 0) {
                ForEach([nil] + ComputerColor.allCases, id: \.self) { choice in
                    Button { selection = choice } label: { swatch(choice) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Self.name(of: choice))
                        .accessibilityAddTraits(selection == choice ? .isSelected : [])
                        .accessibilityIdentifier("computer-color-\(choice?.rawValue ?? "automatic")")
                }
            }
            // As far apart as the form allows, but no further than they look like one row.
            .frame(maxWidth: 440)
            .padding(.horizontal, -6)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Widget Color")
    }

    private func swatch(_ choice: ComputerColor?) -> some View {
        // As the light widget has it: the dark ones are too near black to tell apart this small.
        let block = (choice?.color ?? automatic).block(isDark: false)
        return Circle()
            .fill(LinearGradient(colors: [Color(block.top), Color(block.bottom)], startPoint: .top, endPoint: .bottom))
            .frame(width: 26, height: 26)
            .overlay {
                if choice == nil {
                    Text("A", comment: "On the swatch of the Automatic colour: the first letter of Automatic.")
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundStyle(Color(block.text))
                }
            }
            .padding(4)
            .overlay {
                if selection == choice { Circle().strokeBorder(.primary, lineWidth: 2) }
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(.rect)
    }

    static func name(of choice: ComputerColor?) -> String {
        switch choice {
        case nil: String(localized: "Automatic")
        case .blue: String(localized: "Blue", comment: "A computer's colour.")
        case .purple: String(localized: "Purple", comment: "A computer's colour.")
        case .pink: String(localized: "Pink", comment: "A computer's colour.")
        case .red: String(localized: "Red", comment: "A computer's colour.")
        case .orange: String(localized: "Orange", comment: "A computer's colour.")
        case .yellow: String(localized: "Yellow", comment: "A computer's colour.")
        case .green: String(localized: "Green", comment: "A computer's colour.")
        case .graphite: String(localized: "Graphite", comment: "A computer's colour, a neutral grey, as macOS calls it.")
        }
    }
}
