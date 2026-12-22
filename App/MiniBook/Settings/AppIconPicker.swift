// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import UIKit

/// The icons MiniBook can have on the Home Screen. The system keeps the choice.
enum AppIcon: String, CaseIterable {
    case mac, both, omarchy

    /// The icon in use.
    @MainActor static var current: AppIcon {
        let name = UIApplication.shared.alternateIconName
        return allCases.first { $0.alternateName == name } ?? .mac
    }

    /// Its name in the asset catalogue, and none for the app's own icon, which a Dev app replaces.
    var alternateName: String? {
        switch self {
        case .mac: nil
        case .both: "AppIconBoth"
        case .omarchy: "AppIconOmarchy"
        }
    }

    var picture: ImageResource {
        switch self {
        case .mac: .appIconPicture
        case .both: .appIconBothPicture
        case .omarchy: .appIconOmarchyPicture
        }
    }

    var title: String {
        switch self {
        case .mac: String(localized: "Mac")
        case .both: String(localized: "Both", comment: "The app icon for a Mac and an Omarchy desktop, beside the icons named Mac and Omarchy.")
        case .omarchy: "Omarchy"
        }
    }
}

/// Chooses the app's icon, side by side, or one above another in the largest text sizes.
struct AppIconPicker: View {
    @Binding var selection: AppIcon
    @State private var problem: String?
    @State private var isChanging = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let stacks = dynamicTypeSize.isAccessibilitySize
        let layout = stacks ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16)) : AnyLayout(HStackLayout(spacing: 0))
        layout {
            ForEach(AppIcon.allCases, id: \.self) { icon in
                Button { choose(icon) } label: { choice(icon, stacks: stacks) }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(icon.title)
                    .accessibilityAddTraits(icon == selection ? [.isButton, .isSelected] : .isButton)
                    .accessibilityIdentifier("app-icon-\(icon.rawValue)")
            }
        }
        .padding(.vertical, 6)
        .alert("Couldn’t Change the App Icon", item: $problem) { _ in
            Button("OK") {}
        } message: {
            Text($0)
        }
    }

    private func choice(_ icon: AppIcon, stacks: Bool) -> some View {
        let layout = stacks ? AnyLayout(HStackLayout(spacing: 16)) : AnyLayout(VStackLayout(spacing: 8))
        return layout {
            Image(icon.picture)
                .resizable()
                .frame(width: 64, height: 64)
            Text(icon.title)
                .font(.subheadline)
                .frame(maxWidth: stacks ? .infinity : nil, alignment: .leading)
            Image(systemName: icon == selection ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(icon == selection ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
        }
        .frame(maxWidth: .infinity)
        .contentShape(.rect)
    }

    private func choose(_ icon: AppIcon) {
        guard icon != selection, !isChanging else { return }
        let previous = selection
        // The system answers only once its own alert is closed, so the choice shows first.
        selection = icon
        isChanging = true
        Task {
            defer { isChanging = false }
            do {
                try await UIApplication.shared.setAlternateIconName(icon.alternateName)
            } catch {
                selection = previous
                problem = error.localizedDescription
            }
        }
    }
}
