// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

/// A colour someone can give a computer: the accent colours a Mac offers, in its order.
public enum ComputerColor: String, Sendable, Hashable, CaseIterable {
    case blue
    case purple
    case pink
    case red
    case orange
    case yellow
    case green
    case graphite

    public var color: DesktopColor {
        switch self {
        case .blue: .macBlue
        case .purple: DesktopColor(red: 191 / 255, green: 90 / 255, blue: 242 / 255)
        case .pink: DesktopColor(red: 247 / 255, green: 79 / 255, blue: 158 / 255)
        case .red: DesktopColor(red: 1, green: 69 / 255, blue: 58 / 255)
        case .orange: DesktopColor(red: 1, green: 159 / 255, blue: 10 / 255)
        case .yellow: DesktopColor(red: 1, green: 214 / 255, blue: 10 / 255)
        case .green: DesktopColor(red: 48 / 255, green: 209 / 255, blue: 88 / 255)
        case .graphite: DesktopColor(red: 152 / 255, green: 152 / 255, blue: 157 / 255)
        }
    }
}
