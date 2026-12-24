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
    init?(hex: some StringProtocol) {
        guard hex.utf8.count == 7, hex.first == "#", hex.dropFirst().allSatisfy({ $0.isASCII && $0.isHexDigit }),
              let value = Int(hex.dropFirst(), radix: 16) else { return nil }
        self.init(red: Double(value >> 16) / 255, green: Double(value >> 8 & 255) / 255, blue: Double(value & 255) / 255)
    }

    var hex: String {
        "#" + [red, green, blue].map { String(format: "%02x", Int(($0 * 255).rounded())) }.joined()
    }

    /// A Mac's accent colour, by the number System Settings saves for it. `nil` for blue, which MiniBook's own
    /// colour for a Mac already is, and for Multicolor, which saves none.
    init?(macAccent number: Int) {
        let hexes = [-1: "#98989d", 0: "#ff453a", 1: "#ff9f0a", 2: "#ffd60a", 3: "#30d158", 5: "#bf5af2", 6: "#ff375f"]
        guard let hex = hexes[number] else { return nil }
        self.init(hex: hex)
    }

    /// The same hue at another lightness, from 0 to 1 as the eye sees it (Oklab's). `saturation` is what is kept
    /// of its own, which leaves a muted theme muted, up to `limit`. Themes choose their accents for text on their
    /// own background, and this makes a tile and what is on it from any of them with the contrast of our own.
    public func toned(lightness: Double, saturation: Double, limit: Double) -> DesktopColor {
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

    private static func linear(_ part: Double) -> Double {
        part <= 0.04045 ? part / 12.92 : pow((part + 0.055) / 1.055, 2.4)
    }

    /// The contrast of one on the other, as WCAG has it.
    func contrast(with other: DesktopColor) -> Double {
        func luminance(_ color: DesktopColor) -> Double {
            0.2126 * Self.linear(color.red) + 0.7152 * Self.linear(color.green) + 0.0722 * Self.linear(color.blue)
        }
        let (one, two) = (luminance(self) + 0.05, luminance(other) + 0.05)
        return max(one, two) / min(one, two)
    }
}
