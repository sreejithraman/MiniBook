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
        #expect(roles["f1"] == .system(.brightnessDown))
        #expect(roles["f2"] == .system(.brightnessUp))
        #expect(roles["f3"] == .system(.missionControl))
        #expect(roles["f4"] == .system(.spotlight))
        #expect(roles["f5"] == .system(.dictation))
        #expect(roles["f6"] == .system(.doNotDisturb))
        // Volume and the media keys do nothing on a Mac over Screen Sharing.
        for id in ["f7", "f8", "f9", "f10", "f11", "f12"] {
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
        #expect(layout.key(withID: "f1")?.accessibilityName == "Brightness Down")
        #expect(layout.key(withID: "f2")?.accessibilityName == "Brightness Up")
        #expect(layout.key(withID: "f5")?.accessibilityName == "Dictation")
        #expect(layout.key(withID: "f6")?.accessibilityName == "Do Not Disturb")
        for key in MacSystemKey.allCases {
            #expect(!key.systemImage.isEmpty)
        }
    }

    /// Mission Control goes as Apple's own key, which a Mac opens itself.
    @Test func missionControlIsOneStrokeOfItsOwnKey() {
        let events = MacSystemKey.missionControl.shortcut.events
        #expect(events == [
            .key(KeyEvent(key: .missionControl, phase: .down)),
            .key(KeyEvent(key: .missionControl, phase: .up)),
        ])
        for case .key(let event) in events {
            #expect(X11Keysym.forEvent(event, style: .mac) == 0x1008_fd02)
        }
    }

    /// Do Not Disturb has no keysym: it goes as its own key, which a Mac takes as its key code.
    @Test func doNotDisturbIsOneStrokeOfTheMacsKeyCode() {
        let chord = MacSystemKey.doNotDisturb.shortcut.chord(holding: .function.union(.leftShift))
        #expect(chord.press + chord.release == [
            .key(KeyEvent(key: .doNotDisturb, modifiers: .leftShift, phase: .down)),
            .key(KeyEvent(key: .doNotDisturb, modifiers: .leftShift, phase: .up)),
        ])
        #expect(KeyCode.doNotDisturb.macKeyCode == 178)
        #expect(KeyCode.dictation.macKeyCode == 176)
        #expect(KeyCode.brightnessUp.macKeyCode == 144)
        #expect(KeyCode.brightnessDown.macKeyCode == 145)
        #expect(X11Keysym.forEvent(KeyEvent(key: .doNotDisturb, phase: .down), style: .mac) == nil)
    }

    /// Without sealed input a Mac cannot be sent a key code: F1, F2, F5 and F6 stay.
    @Test func doNotDisturbNeedsTheMacsKeyCodes() {
        #expect(MacSystemKey.available(takingMacKeyCodes: true) == Set(MacSystemKey.allCases))
        #expect(MacSystemKey.available(takingMacKeyCodes: false) == [.missionControl, .spotlight])
        let without = MacKeyboardLayout.ansi(systemKeys: MacSystemKey.available(takingMacKeyCodes: false))
        for id in ["f1", "f2", "f5", "f6"] {
            #expect(without.key(withID: id)?.role == .function, "\(id)")
        }
        #expect(without.key(withID: "f3")?.role == .system(.missionControl))
    }

    /// Spotlight is ⌘Space, which needs no sealed input; the others are their own keys alone.
    @Test func spotlightIsItsShortcut() throws {
        #expect(MacSystemKey.spotlight.shortcut == ShortcutCatalog.shortcut(withID: "system.spotlight"))
        #expect(MacSystemKey.spotlight.shortcut.symbols == "⌘Space")
        #expect(MacSystemKey.missionControl.shortcut.key == .missionControl)
        #expect(MacSystemKey.dictation.shortcut.key == .dictation)
        #expect(MacSystemKey.brightnessDown.shortcut.key == .brightnessDown)
        #expect(MacSystemKey.brightnessUp.shortcut.key == .brightnessUp)
        for key in MacSystemKey.allCases where key != .spotlight {
            #expect(key.shortcut.modifiers.isEmpty)
        }
    }

    /// With fn held, the key is the F-key in its place, as on a MacBook.
    @Test func eachSystemKeyIsAnFKeyBehindFn() {
        #expect(MacSystemKey.brightnessDown.functionKey == .f1)
        #expect(MacSystemKey.brightnessUp.functionKey == .f2)
        #expect(MacSystemKey.missionControl.functionKey == .f3)
        #expect(MacSystemKey.spotlight.functionKey == .f4)
        #expect(MacSystemKey.dictation.functionKey == .f5)
        #expect(MacSystemKey.doNotDisturb.functionKey == .f6)
        for key in MacSystemKey.allCases {
            #expect(layout.rows[0].keys.first { $0.role == .system(key) }?.key == key.functionKey)
        }
    }
}
