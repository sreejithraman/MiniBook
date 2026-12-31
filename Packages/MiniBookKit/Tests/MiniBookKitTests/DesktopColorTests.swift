// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing
@testable import MiniBookKit

@Suite struct DesktopColorTests {
    @Test func onlySixHexDigitsAreAColor() {
        #expect(DesktopColor(hex: "#7aa2f7")?.hex == "#7aa2f7")
        for text in ["", "7aa2f7", "#7aa2f", "#7aa2f70", "#7aa2fg", "#+aa2f7", "blue"] { #expect(DesktopColor(hex: text) == nil) }
    }

    /// Whatever a theme has, from black to white: a symbol on its tile, and on a window lit on that tile.
    @Test func everyThemeCanBeRead() throws {
        for red in stride(from: 0.0, through: 1, by: 0.125) {
            for green in stride(from: 0.0, through: 1, by: 0.125) {
                for blue in stride(from: 0.0, through: 1, by: 0.125) {
                    let color = DesktopColor(red: red, green: green, blue: blue)
                    let (tile, glyph) = (color.accentTile, color.accentGlyph)
                    func mixed(_ part: KeyPath<DesktopColor, Double>) -> Double { tile[keyPath: part] * 0.82 + glyph[keyPath: part] * 0.18 }
                    let lit = DesktopColor(red: mixed(\.red), green: mixed(\.green), blue: mixed(\.blue))
                    #expect(glyph.contrast(with: tile) >= 6 && glyph.contrast(with: lit) >= 4.5, "\(color.hex)")
                    // The row of workspaces: the current one solid with a window lit on it, and the others faint on a dark panel.
                    let (solid, ink) = (color.accentSolid, DesktopColor.onAccentSolid), panel = DesktopColor(red: 0.11, green: 0.11, blue: 0.118)
                    #expect(ink.contrast(with: solid) >= 4.5 && ink.contrast(with: glyph) >= 7, "\(color.hex)")
                    let faint = DesktopColor(red: panel.red * 0.6 + solid.red * 0.4, green: panel.green * 0.6 + solid.green * 0.4, blue: panel.blue * 0.6 + solid.blue * 0.4)
                    #expect(glyph.contrast(with: faint) >= 4.5 && solid.contrast(with: panel) >= 3, "\(color.hex)")
                }
            }
        }
    }

    /// A computer's name and when it was used, from the top to the bottom of its block in the widget.
    @Test(arguments: [false, true]) func everyColorsBlockCanBeRead(isDark: Bool) {
        let steps = stride(from: 0.0, through: 1, by: 0.125)
        let themes = steps.flatMap { red in steps.flatMap { green in steps.map { DesktopColor(red: red, green: green, blue: $0) } } }
        for color in themes + ComputerColor.allCases.map(\.color) + [.omarchyGreen, .neutral] {
            let block = color.block(isDark: isDark)
            for text in [block.text, block.secondary] {
                #expect(min(text.contrast(with: block.top), text.contrast(with: block.bottom)) >= 4.5, "\(color.hex)")
            }
        }
    }

    /// With Increase Contrast the tile is bright and the symbol dark, also on a window lit on that tile. In light
    /// appearance a computer's symbol is on a pale tile or on white.
    @Test(arguments: [DesktopColor(hex: "#ffd1dc"), DesktopColor(hex: "#fdf6e3"), DesktopColor(hex: "#1a1b26"), .macBlue, .omarchyGreen]
        + ComputerColor.allCases.map(\.color))
    func brightTilesAndPaleOnesCanBeRead(color: DesktopColor?) throws {
        let color = try #require(color)
        let (tile, glyph) = (color.accentGlyph, color.accentTile)
        func mixed(_ part: KeyPath<DesktopColor, Double>) -> Double { tile[keyPath: part] * 0.82 + glyph[keyPath: part] * 0.18 }
        let lit = DesktopColor(red: mixed(\.red), green: mixed(\.green), blue: mixed(\.blue))
        #expect(glyph.contrast(with: tile) >= 6 && glyph.contrast(with: lit) >= 4.5)
        #expect(color.ink.contrast(with: color.wash) >= 4.5)
        #expect(color.ink.contrast(with: DesktopColor(red: 1, green: 1, blue: 1)) >= 4.5)
    }

    @Test func anUnknownComputerHasNoColorOfItsKind() {
        #expect(DesktopColor.automatic(for: nil) == nil)
        #expect(DesktopColor.automatic(for: .omarchy) == .omarchyGreen && DesktopColor.automatic(for: .macMini) == .macBlue)
    }

    @Test func aGrayThemeStaysGray() throws {
        let tile = try #require(DesktopColor(hex: "#8a8a8a")).accentTile
        #expect(abs(tile.red - tile.green) < 0.01 && abs(tile.green - tile.blue) < 0.01)
    }

    @Test func aMacsAccentIsReadFromItsAnswer() async throws {
        for (number, color) in [(nil, nil), (4, "#0a84ff"), (5, "#bf5af2"), (-1, "#98989d"), (99, nil)] as [(Int?, String?)] {
            var mac = ScriptedMac.Mac()
            mac.accent = number
            let state = try #require(MacCommand.state(from: ScriptedMac(mac).run(MacCommand.look.commandLine)))
            #expect(state.accent?.hex == color)
            #expect(state.apps.count == mac.apps.count)
        }
    }

    @Test func anOmarchyThemesAccentIsReadFromItsAnswer() throws {
        for (text, color) in [("", nil), ("#7DAEA3", "#7daea3"), ("teal", nil)] as [(String, String?)] {
            let desk = ScriptedHyprland(ScriptedHyprland.Desk(accent: text))
            #expect(try #require(HyprlandCommand.state(from: desk.run(HyprlandCommand.look.commandLine))).accent?.hex == color)
        }
    }
}

private extension DesktopColor {
    /// The contrast of one on the other, as WCAG has it.
    func contrast(with other: DesktopColor) -> Double {
        func luminance(_ color: DesktopColor) -> Double {
            0.2126 * Self.linear(color.red) + 0.7152 * Self.linear(color.green) + 0.0722 * Self.linear(color.blue)
        }
        let (one, two) = (luminance(self) + 0.05, luminance(other) + 0.05)
        return max(one, two) / min(one, two)
    }
}
