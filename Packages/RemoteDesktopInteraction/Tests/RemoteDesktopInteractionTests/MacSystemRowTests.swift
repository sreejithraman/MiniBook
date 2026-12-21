// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import RemoteDesktopCore
@testable import RemoteDesktopInteraction
import Testing

/// The top row of a MacBook's keyboard: the keys a Mac acts on itself, with F1 … F12 behind fn.
@Suite struct MacSystemRowTests {
    private let layout = MacKeyboardLayout.ansiWithSystemRow

    @Test func onlyTheTopRowDiffersFromTheFullLayout() {
        #expect(Array(layout.rows.dropFirst()) == Array(MacKeyboardLayout.ansi.rows.dropFirst()))
        let top = layout.rows[0]
        let plain = MacKeyboardLayout.ansi.rows[0]
        #expect(top.heightFactor == plain.heightFactor)
        #expect(top.keys.map(\.id) == plain.keys.map(\.id))
        #expect(top.keys.map(\.key) == plain.keys.map(\.key), "each key stays the F-key in its place, for fn")
        #expect(top.keys.map(\.width) == plain.keys.map(\.width))
    }

    /// Where a MacBook has them, and only the keys a Mac's Screen Sharing acts on.
    @Test func theSystemKeysSitWhereAMacBookHasThem() {
        let roles = Dictionary(uniqueKeysWithValues: layout.rows[0].keys.map { ($0.id, $0.role) })
        #expect(roles["f3"] == .system(.missionControl))
        #expect(roles["f4"] == .system(.spotlight))
        for id in ["f1", "f2", "f5", "f6", "f7", "f8", "f9", "f10", "f11", "f12"] {
            #expect(roles[id] == .function, "\(id)")
        }
        #expect(roles["escape"] == .editing)
    }

    @Test func aSystemKeyIsNamedForWhatItDoes() throws {
        let missionControl = try #require(layout.key(withID: "f3"))
        #expect(missionControl.accessibilityName == "Mission Control")
        #expect(missionControl.label == "F3")
        let spotlight = try #require(layout.key(withID: "f4"))
        #expect(spotlight.accessibilityName == "Spotlight")
        for key in MacSystemKey.allCases {
            #expect(!key.systemImage.isEmpty)
        }
    }

    /// Mission Control goes as Apple's own key, which a Mac opens itself.
    @Test func missionControlIsOneStrokeOfItsOwnKey() {
        let events = MacSystemKey.missionControl.events(modifiers: [])
        #expect(events == [
            .key(KeyEvent(key: .missionControl, phase: .down)),
            .key(KeyEvent(key: .missionControl, phase: .up)),
        ])
        for case .key(let event) in events {
            #expect(X11Keysym.forEvent(event, style: .mac) == 0x1008_fd02)
        }
    }

    /// A Mac has no key of its own for Spotlight over Screen Sharing; its shortcut opens it.
    @Test func spotlightIsItsShortcut() throws {
        let shortcut = try #require(ShortcutCatalog.shortcut(withID: "system.spotlight"))
        #expect(MacSystemKey.spotlight.shortcut == shortcut)
        #expect(MacSystemKey.spotlight.events(modifiers: []) == shortcut.events)
        #expect(MacSystemKey.missionControl.shortcut == nil)
    }

    /// With fn held, the key is the F-key in its place, as on a MacBook.
    @Test func eachSystemKeyIsAnFKeyBehindFn() {
        #expect(MacSystemKey.missionControl.functionKey == .f3)
        #expect(MacSystemKey.spotlight.functionKey == .f4)
        for key in MacSystemKey.allCases {
            #expect(layout.rows[0].keys.first { $0.role == .system(key) }?.key == key.functionKey)
        }
    }
}
