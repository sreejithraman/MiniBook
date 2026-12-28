// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// A colour of a desktop's theme, in sRGB from 0 to 1, and what makes others of the same hue from it.
public struct DesktopColor: Sendable, Hashable {
    public var red, green, blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// "#7aa2f7". It is a computer's own text, so anything else is no colour.
    package init?(hex: some StringProtocol) {
        guard hex.utf8.count == 7, hex.first == "#", hex.dropFirst().allSatisfy({ $0.isASCII && $0.isHexDigit }),
              let value = Int(hex.dropFirst(), radix: 16) else { return nil }
        self.init(red: Double(value >> 16) / 255, green: Double(value >> 8 & 255) / 255, blue: Double(value & 255) / 255)
    }

    package var hex: String {
        "#" + [red, green, blue].map { String(format: "%02x", Int(($0 * 255).rounded())) }.joined()
    }

    /// The Mac's own accent colour, for which MiniBook has a blue of its own.
    public static let macBlue = DesktopColor(red: 10 / 255, green: 132 / 255, blue: 1)

    /// A Mac's accent colour, by the number System Settings saves for it. Multicolor saves none.
    package init?(macAccent number: Int) {
        let colors: [Int: ComputerColor] = [-1: .graphite, 0: .red, 1: .orange, 2: .yellow, 3: .green, 4: .blue, 5: .purple, 6: .pink]
        guard let color = colors[number] else { return nil }
        self = color.color
    }

    /// The green of the Omarchy app icon's screen.
    package static let omarchyGreen = DesktopColor(red: 0.224, green: 0.839, blue: 0.353)

    /// For a computer that is not known to be either and told of none.
    package static let neutral = DesktopColor(red: 0.56, green: 0.56, blue: 0.56)

    /// A computer's colour until it has told or been given one.
    package static func standard(for kind: ComputerKind?) -> DesktopColor { kind == .omarchy ? .omarchyGreen : .macBlue }

    /// Its kind's colour, for a computer that has told of none. `nil` while its kind is not known either.
    public static func automatic(for kind: ComputerKind?) -> DesktopColor? { kind.map { standard(for: $0) } }

    /// The same hue at another lightness, from 0 to 1 as the eye sees it (Oklab's). `saturation` is what is kept
    /// of its own, which leaves a muted theme muted, up to `limit`. Themes choose their accents for text on their
    /// own background, and this makes a tile and what is on it from any of them with the contrast of our own.
    private func toned(lightness: Double, saturation: Double, limit: Double) -> DesktopColor {
        let (a, b) = oklab
        let own = hypot(a, b)
        guard own > 0.0001 else { return Self.color(lightness, 0, 0) ?? self }
        // Not every hue can be this strong at this lightness on a screen.
        var chroma = min(own * saturation, limit)
        while chroma > 0.001 {
            if let color = Self.color(lightness, a / own * chroma, b / own * chroma) { return color }
            chroma *= 0.95
        }
        return Self.color(lightness, 0, 0) ?? self
    }

    /// Dark enough for ``accentGlyph`` to be read on it.
    public var accentTile: DesktopColor { toned(lightness: 0.38, saturation: 0.6, limit: 0.085) }
    public var accentGlyph: DesktopColor { toned(lightness: 0.89, saturation: 1, limit: 0.12) }
    public var accentSolid: DesktopColor { toned(lightness: 0.7, saturation: 1, limit: 0.2) }

    /// The pale tile behind ``ink``, in light appearance.
    public var wash: DesktopColor { toned(lightness: 0.94, saturation: 0.3, limit: 0.035) }
    /// A symbol on ``wash`` or on white.
    public var ink: DesktopColor { toned(lightness: 0.46, saturation: 1, limit: 0.13) }

    /// A computer's block in the Computers widget: a wash from ``top`` to ``bottom``, with its name and picture in
    /// ``text`` and what else it says in ``secondary``. Both can be read anywhere on it.
    public struct Block: Sendable, Hashable {
        public var top, bottom, text, secondary: DesktopColor
    }

    public func block(isDark: Bool) -> Block {
        if isDark {
            return Block(
                top: toned(lightness: 0.31, saturation: 0.7, limit: 0.075), bottom: toned(lightness: 0.17, saturation: 0.6, limit: 0.045),
                text: accentGlyph, secondary: toned(lightness: 0.74, saturation: 1, limit: 0.09)
            )
        }
        if isSunny {
            return Block(
                top: toned(lightness: 0.87, saturation: 1, limit: 0.18), bottom: toned(lightness: 0.79, saturation: 1, limit: 0.18),
                text: toned(lightness: 0.26, saturation: 1, limit: 0.08), secondary: toned(lightness: 0.36, saturation: 1, limit: 0.09)
            )
        }
        return Block(
            top: toned(lightness: 0.525, saturation: 1.15, limit: 0.18), bottom: toned(lightness: 0.42, saturation: 1.15, limit: 0.18),
            text: DesktopColor(red: 1, green: 1, blue: 1), secondary: toned(lightness: 0.97, saturation: 1, limit: 0.02)
        )
    }

    /// From orange to yellow-green. Dark enough for white text these turn to brown and olive, so they stay
    /// light and their text is dark.
    private var isSunny: Bool {
        let (a, b) = oklab
        return hypot(a, b) > 0.06 && (50...132).contains(atan2(b, a) * 180 / .pi)
    }

    private var oklab: (a: Double, b: Double) {
        let (red, green, blue) = (Self.linear(red), Self.linear(green), Self.linear(blue))
        let l = cbrt(0.4122214708 * red + 0.5363325363 * green + 0.0514459929 * blue)
        let m = cbrt(0.2119034982 * red + 0.6806995451 * green + 0.1073969566 * blue)
        let s = cbrt(0.0883024619 * red + 0.2817188376 * green + 0.6299787005 * blue)
        return (1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s, 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
    }

    /// `nil` where sRGB has no such colour.
    private static func color(_ lightness: Double, _ a: Double, _ b: Double) -> DesktopColor? {
        let l = pow(lightness + 0.3963377774 * a + 0.2158037573 * b, 3)
        let m = pow(lightness - 0.1055613458 * a - 0.0638541728 * b, 3)
        let s = pow(lightness - 0.0894841775 * a - 1.2914855480 * b, 3)
        let parts = [
            4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
            -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
            -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s,
        ]
        guard parts.allSatisfy({ (-0.0005...1.0005).contains($0) }) else { return nil }
        let encoded = parts.map { part in
            let part = min(max(part, 0), 1)
            return part <= 0.0031308 ? part * 12.92 : 1.055 * pow(part, 1 / 2.4) - 0.055
        }
        return DesktopColor(red: encoded[0], green: encoded[1], blue: encoded[2])
    }

    package static func linear(_ part: Double) -> Double {
        part <= 0.04045 ? part / 12.92 : pow((part + 0.055) / 1.055, 2.4)
    }
}
