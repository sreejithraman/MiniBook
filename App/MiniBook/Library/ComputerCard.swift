// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later
// Modified 2026-12-13 for MiniBook.

import RemoteDesktopCore
import SwiftUI
import MiniBookKit

/// One saved computer in the library grid: the last frame seen and its name.
struct ComputerCard: View {
    let item: LibraryModel.Item
    let now: Date
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var configuration: ComputerConfiguration { item.configuration }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Thumbnail(data: item.record.thumbnail, kind: item.record.shownKind, isTunnelled: configuration.tunnel.isEnabled)
                .overlay(alignment: .topTrailing) {
                    if item.isOnline || item.isActive {
                        Image(systemName: item.isActive ? "play.fill" : "wifi")
                            .font(.caption2.bold())
                            .foregroundStyle(.white)
                            .padding(6)
                            .frame(minWidth: 26, minHeight: 26)
                            .background(.black.opacity(0.68), in: .capsule)
                            .padding(8)
                            .accessibilityHidden(true)
                    }
                }
            VStack(alignment: .leading, spacing: 2) {
                // What the computer is leads its name, set in the text so that it wraps and
                // scales with it: the picture above is of its screen, not of the machine.
                Text("\(kindIcon) \(configuration.displayName)", comment: "A saved computer’s name, after a picture of what kind of computer it is.")
                    .font(.headline)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                Text(subtitle)
                    .font(.footnote)
                    .foregroundStyle(Color.supportingText)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(configuration.displayName)
        .accessibilityValue(
            [item.record.shownKind?.name, subtitle, item.isOnline ? String(localized: "On this network") : nil].compactMap(\.self).joined(separator: ", ")
        )
        .accessibilityHint("Connects to this computer")
        .accessibilityAddTraits(.isButton)
    }

    private var kindIcon: Text {
        Text(Image(kind: item.record.shownKind))
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
    }

    private var subtitle: String {
        if item.isActive { return String(localized: "Connected") }
        if let date = item.record.lastConnected {
            let formatter = RelativeDateTimeFormatter()
            formatter.unitsStyle = .full
            return String(localized: "Connected \(formatter.localizedString(for: date, relativeTo: now))")
        }
        return configuration.name.isEmpty ? String(localized: "Never connected") : configuration.host
    }
}

/// Nearby machines don't have a last frame. Keep the address and port visible for disambiguation.
struct DiscoveredRow: View {
    let computer: DiscoveredComputer
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(spacing: 14) {
            if !dynamicTypeSize.isAccessibilitySize {
                Image(kind: computer.kind)
                    .font(.title2)
                    .foregroundStyle(.tint)
                    .frame(width: 46, height: 46)
                    .background(.tint.opacity(0.10), in: .rect(cornerRadius: 13))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(computer.name)
                    .font(.headline)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                Text(computer.port == 5900 ? computer.host : Endpoint(host: computer.host, port: computer.port).description)
                    .font(.subheadline)
                    .foregroundStyle(Color.supportingText)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
            Image(systemName: "arrow.up.forward")
                .font(.callout.weight(.semibold))
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityValue(computer.kind?.name ?? "")
        .accessibilityAddTraits(.isButton)
    }
}

/// The last frame of a computer's screen, or a placeholder in the same shape.
private struct Thumbnail: View {
    let data: Data?
    let kind: ComputerKind?
    let isTunnelled: Bool

    var body: some View {
        Color.clear
            .aspectRatio(16 / 10, contentMode: .fit)
            .overlay {
                if let data, let image = UIImage(data: data) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    ZStack {
                        LinearGradient(colors: [.accentColor.opacity(0.18), .accentColor.opacity(0.06)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                        Image(kind: kind)
                            .font(.largeTitle.weight(.medium))
                            .foregroundStyle(.tint)
                            // As in Apple's own locked computers, the lock of the SSH tunnel.
                            .overlay(alignment: .bottomTrailing) {
                                if isTunnelled {
                                    Image(systemName: "lock.fill")
                                        .font(.callout.weight(.semibold))
                                        .foregroundStyle(.tint)
                                        .padding(3)
                                        .background(.background, in: .circle)
                                        .offset(x: 10, y: 6)
                                }
                            }
                    }
                }
            }
            .clipShape(.rect(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12).strokeBorder(.separator, lineWidth: 0.5)
            }
            .accessibilityHidden(true)
    }
}
