// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import UIKit

/// The icons MiniBook can have on the Home Screen. The system keeps the choice.
enum AppIcon: String, CaseIterable {
    case mac, both, omarchy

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

/// The icon in use, the same in every window.
@MainActor @Observable final class AppIconChoice {
    static let shared = AppIconChoice()

    private(set) var icon = AppIconChoice.installed
    @ObservationIgnored private var isChanging = false

    private static var installed: AppIcon {
        let name = UIApplication.shared.alternateIconName
        return AppIcon.allCases.first { $0.alternateName == name } ?? .mac
    }

    /// Shows the choice at once. The system takes one change at a time and answers only after its own
    /// alert has closed, so a choice made before then follows, and the last one stays.
    func choose(_ new: AppIcon) async throws {
        var installed = icon
        icon = new
        guard !isChanging else { return }
        isChanging = true
        defer { isChanging = false }
        do {
            while installed != icon {
                let next = icon
                try await UIApplication.shared.setAlternateIconName(next.alternateName)
                installed = next
            }
        } catch {
            icon = Self.installed
            throw error
        }
    }
}

/// Chooses the app's icon, side by side, or one above another in the largest text sizes.
struct AppIconPicker: View {
    @State private var problem: String?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let selection = AppIconChoice.shared.icon
        let stacks = dynamicTypeSize.isAccessibilitySize
        let layout = stacks ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16)) : AnyLayout(HStackLayout(spacing: 0))
        layout {
            ForEach(AppIcon.allCases, id: \.self) { icon in
                Button { choose(icon) } label: { choice(icon, isSelected: icon == selection, stacks: stacks) }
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

    private func choice(_ icon: AppIcon, isSelected: Bool, stacks: Bool) -> some View {
        let layout = stacks ? AnyLayout(HStackLayout(spacing: 16)) : AnyLayout(VStackLayout(spacing: 8))
        return layout {
            Image(icon.picture)
                .resizable()
                .frame(width: 64, height: 64)
            Text(icon.title)
                .font(.subheadline)
                .frame(maxWidth: stacks ? .infinity : nil, alignment: .leading)
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
        }
        .frame(maxWidth: .infinity)
        .contentShape(.rect)
    }

    private func choose(_ icon: AppIcon) {
        Task {
            do {
                try await AppIconChoice.shared.choose(icon)
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}
