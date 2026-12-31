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
    /// A session opens out of the preview, which goes by the computer's identifier in here.
    let previews: Namespace.ID
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor

    private var configuration: ComputerConfiguration { item.configuration }
    private var tint: ComputerTint { ComputerTint(color: item.color, kind: item.record.shownKind) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Thumbnail(data: item.record.thumbnail, kind: item.record.shownKind, tint: tint, isTunnelled: configuration.connection.tunnel.isEnabled)
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .overlay(alignment: .topTrailing) { badge }
                .matchedTransitionSource(id: item.id, in: previews) { $0.clipShape(.rect(cornerRadius: Thumbnail.cornerRadius)) }
            VStack(alignment: .leading, spacing: 2) {
                // What the computer is leads its name, set in the text so that it wraps and
                // scales with it: the picture above is of its screen, not of the machine.
                Text("\(kindIcon) \(configuration.displayName)", comment: "A saved computer’s name, after a picture of what kind of computer it is.")
                    .font(.headline)
                    .lineLimit(lineLimit)
                // Being near is on the badge alone: a line for it here would move the cards below as
                // computers come and go.
                Text(subtitle)
                    .font(.footnote)
                    .foregroundStyle(Color.supportingText)
                    .lineLimit(lineLimit)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        // The words reach the lower corners, which the system's own shape rounds off.
        .contentShape(.contextMenuPreview, .rect(topLeadingRadius: Thumbnail.cornerRadius, topTrailingRadius: Thumbnail.cornerRadius))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(configuration.displayName)
        .accessibilityValue(
            [item.record.shownKind?.name, subtitle, status == .nearby ? String(localized: "On this network") : nil].compactMap(\.self).joined(separator: ", ")
        )
        .accessibilityHint(item.isActive ? "Returns to the session with this computer" : "Connects to this computer")
        .accessibilityAddTraits(.isButton)
    }

    private var lineLimit: Int? { dynamicTypeSize.isAccessibilitySize ? nil : 2 }

    private enum Status {
        case connected, nearby
    }

    /// A session says more than being near.
    private var status: Status? { item.isActive ? .connected : item.isOnline ? .nearby : nil }

    /// Over the picture, so that the cards stay where they are as computers come and go. One status fades into the next.
    private var badge: some View {
        ZStack(alignment: .topTrailing) {
            if let status {
                HStack(spacing: 4) {
                    Image(systemName: status == .connected ? "play.fill" : "wifi")
                    // The line under the name says Connected already.
                    if status == .nearby || differentiateWithoutColor {
                        Text(status == .connected ? "Connected" : "Nearby")
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
                .font(.caption2.bold())
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .foregroundStyle(.white)
                .padding(6)
                .frame(minWidth: 26, minHeight: 26)
                .background(.black.opacity(contrast == .increased ? 0.9 : 0.68), in: .capsule)
                .padding(8)
                .id(status)
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.18), value: status)
        .accessibilityHidden(true)
    }

    private var kindIcon: Text {
        Text(Image(kind: item.record.shownKind))
            .font(.headline)
            .foregroundStyle(tint.symbol)
    }

    private var subtitle: String {
        if item.isActive { return String(localized: "Connected") }
        if let date = item.record.lastConnected {
            let formatter = RelativeDateTimeFormatter()
            formatter.unitsStyle = .full
            return String(localized: "Connected \(formatter.localizedString(for: date, relativeTo: now))")
        }
        return configuration.name.isEmpty ? String(localized: "Never connected") : configuration.connection.host
    }
}

/// Nearby machines don't have a last frame. Keep the address and port visible for disambiguation.
struct DiscoveredRow: View {
    let computer: DiscoveredComputer
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(spacing: 12) {
            if !dynamicTypeSize.isAccessibilitySize {
                ComputerTile(kind: computer.kind)
            }
            VStack(alignment: .leading, spacing: 2) {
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
                .foregroundStyle(Color.supportingText)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
        .background(.fill.quaternary, in: .rect(cornerRadius: 16))
        .contentShape(.rect(cornerRadius: 16))
        .contentShape(.contextMenuPreview, .rect(cornerRadius: 16))
        .accessibilityElement(children: .combine)
        .accessibilityValue(computer.kind?.name ?? "")
        .accessibilityAddTraits(.isButton)
    }
}

/// What a computer is, on a tile in its colour.
struct ComputerTile: View {
    let kind: ComputerKind?

    var body: some View {
        let tint = ComputerTint(kind: kind)
        Image(kind: kind)
            .font(.system(size: 24, weight: .medium))
            .foregroundStyle(tint.symbol)
            .frame(width: 48, height: 48)
            .background(tint.tile, in: .rect(cornerRadius: 12))
            .accessibilityHidden(true)
    }
}

/// The last frame of a computer's screen, or a placeholder in the same shape.
private struct Thumbnail: View {
    static let cornerRadius: CGFloat = 12
    let data: Data?
    let kind: ComputerKind?
    let tint: ComputerTint
    let isTunnelled: Bool
    @Environment(\.colorSchemeContrast) private var contrast
    /// Keeps the symbol of the smallest card clear of the badge's text.
    @ScaledMetric(relativeTo: .caption2) private var badgeRoom: CGFloat = 18

    var body: some View {
        Color.clear
            .aspectRatio(16 / 10, contentMode: .fit)
            .overlay {
                Group {
                    if let data, let image = UIImage(data: data) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            // A newer frame is another picture, which fades in over the last.
                            .id(data)
                    } else {
                        placeholder
                    }
                }
                .transition(.opacity)
            }
            .animation(.easeInOut(duration: 0.18), value: data)
            .clipShape(.rect(cornerRadius: Self.cornerRadius))
            .overlay {
                RoundedRectangle(cornerRadius: Self.cornerRadius)
                    .strokeBorder(contrast == .increased ? AnyShapeStyle(.primary.opacity(0.6)) : AnyShapeStyle(.separator), lineWidth: contrast == .increased ? 1 : 0.5)
            }
            .accessibilityHidden(true)
    }

    private var placeholder: some View {
        ZStack {
            tint.tile
            Image(kind: kind)
                .font(.system(size: 48, weight: .regular))
                .foregroundStyle(tint.symbol)
                // As in Apple's own locked computers, the lock of the SSH tunnel.
                .overlay(alignment: .bottomTrailing) {
                    if isTunnelled {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(tint.symbol)
                            .padding(3)
                            .background(.background, in: .circle)
                            .offset(x: 10, y: 6)
                    }
                }
                .padding(.top, badgeRoom)
        }
    }
}
