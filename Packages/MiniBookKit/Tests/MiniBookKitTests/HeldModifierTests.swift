// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopInteraction
import RemoteDesktopSimulated
import Testing
@testable import MiniBookKit

/// What reaches the computer from a modifier held, or tapped, on the deck's keyboard or on the bar above
/// the system keyboard.
@MainActor @Suite struct HeldModifierTests {
    /// A session docked as on a folded iPhone Duo, or not, and fingers on its deck or on the bar.
    @MainActor private final class Deck {
        let model: SessionModel
        let session: SimulatedSession
        private let layout: DeckLayout

        init(_ scenario: SimulationScenario = fastScenario(), kind: ComputerKind? = .macBook, docked: Bool = true) async throws {
            var fixture = try Fixture([scenario])
            fixture.kind = kind
            model = try await fixture.connectedModel()
            session = fixture.backend.sessions[0]
            model.setDeckDocked(docked)
            layout = DeckLayout(in: ViewSize(width: 657, height: 420), docked: true, systemKeys: model.systemKeys)
            if docked { model.setDeckLayout(layout, showsKeys: true) }
        }

        func touch(_ phase: TouchSample.Phase, _ id: String, finger: Int) {
            let point = layout.keyFrames.first { $0.key.id == id }!.frame.center
            model.handleTouches([TouchSample(id: finger, phase: phase, location: point, timestamp: ProcessInfo.processInfo.systemUptime)], on: .deck)
        }

        func tap(_ id: String, finger: Int = 9) {
            touch(.began, id, finger: finger)
            touch(.ended, id, finger: finger)
        }

        /// The keyboard without its top row, as where a row of apps has its place.
        func takeFunctionRow() {
            model.setDeckLayout(DeckLayout(in: ViewSize(width: 657, height: 420), docked: true, functionRow: false), showsKeys: true)
        }

        /// Puts a finger on a modifier and waits until the computer has it down.
        func hold(_ id: String, _ key: KeyCode, finger: Int = 1) async throws {
            touch(.began, id, finger: finger)
            try await waitUntil { self.down.contains(key) }
        }

        /// Fingers side by side in the middle of the trackpad.
        func touchTrackpad(_ phase: TouchSample.Phase, fingers: Int = 1) {
            let pad = layout.trackpadRegions[0]
            model.handleTouches((0..<fingers).map { finger in
                TouchSample(id: 20 + finger, phase: phase, location: ViewPoint(x: pad.midX + Double(finger) * 40, y: pad.midY),
                            timestamp: ProcessInfo.processInfo.systemUptime)
            }, on: .deck)
        }

        func tapTrackpad(fingers: Int = 1) {
            touchTrackpad(.began, fingers: fingers)
            touchTrackpad(.ended, fingers: fingers)
        }

        /// The keys down when a button was pressed, for each press.
        var downAtClicks: [Set<KeyCode>] {
            var down: Set<KeyCode> = [], pressed: PointerButtons = [], clicks: [Set<KeyCode>] = []
            for event in session.receivedInput {
                if let key = event.key, let code = key.key {
                    if key.phase == .down { down.insert(code) } else { down.remove(code) }
                } else if let buttons = event.pointer?.buttons, buttons != pressed {
                    if !buttons.isEmpty { clicks.append(down) }
                    pressed = buttons
                }
            }
            return clicks
        }

        /// A finger on a key of the bar above the system keyboard.
        func tapBar(_ key: KeyCode) {
            model.touchAccessoryKey(key, .began)
            model.touchAccessoryKey(key, .ended)
        }

        /// Puts a finger on one of the bar's modifiers and waits until the computer has it down.
        func holdBar(_ key: KeyCode) async throws {
            model.touchAccessoryKey(key, .began)
            try await waitUntil { self.down.contains(key) }
        }

        var keys: [KeyEvent] { session.receivedInput.compactMap(\.key) }

        /// What went down and up, by key code.
        var log: [String] { keys.map { "\($0.phase == .down ? "down" : "up") \($0.key.map { String($0.rawValue) } ?? "?")" } }

        /// The keys the computer has down.
        var down: Set<KeyCode> {
            keys.reduce(into: []) { down, event in
                guard let key = event.key else { return }
                if event.phase == .down { down.insert(key) } else { down.remove(key) }
            }
        }

        /// The modifiers each press of `key` went out with.
        func modifiers(of key: KeyCode) -> [KeyModifiers] {
            keys.filter { $0.key == key && $0.phase == .down }.map(\.modifiers)
        }
    }

    @Test func onlyThePageBelowTheToolbarTakesCommandsFromIt() async throws {
        let model = try await Deck().model
        model.setDockedCommands([.key(.escape), .key(.tab)])
        #expect(model.commandContext.commandsBelow == [.key(.escape), .key(.tab)])
        model.setDeckDocked(false)
        #expect(model.commandContext.commandsBelow.isEmpty, "a floating toolbar is not right above the deck")
    }

    @Test func aFingerOnTheTrackpadCountsAsUsingItAndOneOnAKeyDoesNot() async throws {
        let deck = try await Deck()
        deck.tap("a")
        #expect(!deck.model.uiState.hasUsedDeckTrackpad)
        deck.tapTrackpad()
        #expect(deck.model.uiState.hasUsedDeckTrackpad)
    }

    private static func log(_ events: (KeyEvent.Phase, KeyCode)...) -> [String] {
        events.map { "\($0.0 == .down ? "down" : "up") \($0.1.rawValue)" }
    }

    @Test(arguments: [("leftCommand", KeyCode.leftCommand), ("rightCommand", .rightCommand), ("leftOption", .leftOption),
                      ("rightOption", .rightOption), ("leftControl", .leftControl), ("leftShift", .leftShift), ("rightShift", .rightShift)])
    func aHeldModifierGoesWithEveryKeyAndComesUpOnce(id: String, key: KeyCode) async throws {
        let deck = try await Deck()
        defer { deck.model.disconnect() }
        try await deck.hold(id, key)
        deck.tap("c")
        deck.tap("v")
        #expect(deck.down == [key])
        deck.touch(.ended, id, finger: 1)
        #expect(deck.log == Self.log((.down, key), (.down, .c), (.up, .c), (.down, .v), (.up, .v), (.up, key)))
        let flag = try #require(key.modifier)
        #expect(deck.modifiers(of: .c) == [flag] && deck.modifiers(of: .v) == [flag])
        #expect(deck.model.uiState.modifiers.isEmpty)
        deck.tap("x")
        #expect(deck.modifiers(of: .x) == [[]])
    }

    @Test func fnHeldGoesWithEveryKeyNotOnlyTheTopRow() async throws {
        let deck = try await Deck()
        defer { deck.model.disconnect() }
        deck.touch(.began, "function", finger: 1)
        // The top row shows its F-keys by this.
        try await waitUntil { deck.model.isFunctionOn }
        for id in ["f3", "leftArrow", "f6", "rightArrow"] { deck.tap(id) }
        deck.touch(.ended, "function", finger: 1)
        #expect(!deck.model.isFunctionOn)
        #expect(deck.keys.filter { $0.phase == .down }.map(\.key) == [.f3, .home, .f6, .end])
        #expect(deck.down.isEmpty && deck.model.uiState.modifiers.isEmpty)
        deck.tap("leftArrow")
        #expect(deck.keys.last?.key == .leftArrow)
    }

    private static let fnLegends: [(id: String, legend: String, name: String, sent: KeyCode)] = [
        ("digit1", "F1", "F1", .f1), ("digit2", "F2", "F2", .f2), ("digit3", "F3", "F3", .f3), ("digit4", "F4", "F4", .f4),
        ("digit5", "F5", "F5", .f5), ("digit6", "F6", "F6", .f6), ("digit7", "F7", "F7", .f7), ("digit8", "F8", "F8", .f8),
        ("digit9", "F9", "F9", .f9), ("digit0", "F10", "F10", .f10), ("hyphen", "F11", "F11", .f11), ("equal", "F12", "F12", .f12),
        ("leftArrow", "home", "Home", .home), ("rightArrow", "end", "End", .end), ("upArrow", "pg up", "Page Up", .pageUp),
        ("downArrow", "pg dn", "Page Down", .pageDown), ("deleteBackward", "⌦", "Forward Delete", .deleteForward),
        ("returnOrEnter", "enter", "Keypad Enter", .keypadEnter),
    ]

    /// While fn is on, each key says what it then sends, on a Mac and on Omarchy, and its own name again once fn is off.
    @Test(arguments: [nil, .hyprland] as [DesktopEnvironment?], ["next key", "locked", "held"])
    func withFnOnTheKeysSayWhatTheySend(desktop: DesktopEnvironment?, fn: String) async throws {
        var scenario = fastScenario()
        scenario.desktopEnvironment = desktop
        let deck = try await Deck(scenario, kind: desktop == nil ? .macBook : nil)
        defer { deck.model.disconnect() }
        let keys = MacKeyboardLayout.ansi.rows.flatMap(\.keys), plain = keys.map { deck.model.deckLegend(for: $0) }
        func key(_ id: String) throws -> MacKeyboardLayout.Key { try #require(keys.first { $0.id == id }) }
        func turnOn() async throws {
            switch fn {
            case "next key": deck.tap("function")
            case "locked": deck.tap("function"); deck.tap("function")
            default: deck.touch(.began, "function", finger: 1)
            }
            try await waitUntil { deck.model.isFunctionOn }
        }
        if fn != "next key" { try await turnOn() }
        for expected in Self.fnLegends {
            if fn == "next key" { try await turnOn() }
            let key = try key(expected.id)
            #expect(deck.model.deckLegend(for: key) == expected.legend && deck.model.deckAccessibilityName(for: key) == expected.name)
            deck.tap(expected.id)
            #expect(deck.keys.last { $0.phase == .down }?.key == expected.sent, "\(expected.id)")
            #expect(deck.model.isInFunctionLayer(key) == (fn != "next key"))
        }
        // The rest have what they had, and none that changes is missing above.
        if fn == "next key" { try await turnOn() }
        #expect(keys.filter { deck.model.isInFunctionLayer($0) }.map(\.id).sorted() == Self.fnLegends.map(\.id).sorted())
        for (key, legend) in zip(keys, plain) where !deck.model.isInFunctionLayer(key) { #expect(deck.model.deckLegend(for: key) == legend) }
        switch fn {
        case "held": deck.touch(.ended, "function", finger: 1)
        case "locked": deck.tap("function")
        default: deck.tap("a")
        }
        #expect(!deck.model.isFunctionOn && keys.map { deck.model.deckLegend(for: $0) } == plain)
        #expect(deck.model.deckAccessibilityName(for: try key("digit1")) == "1")
    }

    /// The key that went down comes up, and no other, whatever the key under the finger says by then.
    @Test(arguments: ["next key", "locked", "held"])
    func aKeyHeldAsFnGoesOffComesUpAsWhatItWas(fn: String) async throws {
        let deck = try await Deck()
        defer { deck.model.disconnect() }
        let digit = try #require(MacKeyboardLayout.ansi.key(withID: "digit1"))
        switch fn {
        case "next key": deck.tap("function")
        case "locked": deck.tap("function"); deck.tap("function")
        default:
            deck.touch(.began, "function", finger: 1)
            try await waitUntil { deck.model.isFunctionOn }
        }
        #expect(deck.model.deckLegend(for: digit) == "F1")
        try await deck.hold("digit1", .f1, finger: 2)
        switch fn {
        case "locked": deck.tap("function")
        case "held": deck.touch(.ended, "function", finger: 1)
        default: break
        }
        // For the next key only, it is on until that key comes up.
        #expect(deck.model.isFunctionOn == (fn == "next key") && deck.down == [.f1])
        #expect(deck.model.deckLegend(for: digit) == (fn == "next key" ? "F1" : "1"))
        deck.touch(.ended, "digit1", finger: 2)
        #expect(!deck.model.isFunctionOn && deck.model.deckLegend(for: digit) == "1")
        #expect(deck.down.isEmpty && Set(deck.keys.compactMap(\.key)) == [.f1])
        #expect(deck.keys.last?.phase == .up && deck.model.uiState.deckPressedKeys.isEmpty)
    }

    /// Before fn has been down for long enough to be held, a key tapped under it goes with it and says so. A tap on fn shows the same
    /// from the touch until fn is off again.
    @Test func inAQuickChordTheKeySaysWhatItSends() async throws {
        let deck = try await Deck()
        defer { deck.model.disconnect() }
        let digit = try #require(MacKeyboardLayout.ansi.key(withID: "digit1"))
        var legend: String { deck.model.deckLegend(for: digit) }
        deck.touch(.began, "function", finger: 1)
        #expect(!deck.model.isFunctionOn && legend == "F1")
        deck.touch(.began, "digit1", finger: 2)
        #expect(legend == "F1" && deck.model.deckAccessibilityName(for: digit) == "F1" && deck.keys.isEmpty)
        deck.touch(.ended, "digit1", finger: 2)
        #expect(deck.keys.map(\.key) == [.f1, .f1])
        deck.touch(.ended, "function", finger: 1)
        #expect(legend == "1" && deck.down.isEmpty)

        for after in ["F1", "F1", "1"] {
            deck.touch(.began, "function", finger: 1)
            #expect(legend == "F1")
            deck.touch(.ended, "function", finger: 1)
            #expect(legend == after)
        }
        deck.touch(.began, "function", finger: 1)
        deck.touch(.cancelled, "function", finger: 1)
        #expect(legend == "1")
    }

    @Test func twoKeysDownAtOnceWithFnEachComeUpAsWhatTheyWere() async throws {
        let deck = try await Deck()
        defer { deck.model.disconnect() }
        deck.touch(.began, "function", finger: 1)
        try await waitUntil { deck.model.isFunctionOn }
        try await deck.hold("digit1", .f1, finger: 2)
        try await deck.hold("digit2", .f2, finger: 3)
        #expect(deck.down == [.f1, .f2])
        deck.touch(.ended, "digit1", finger: 2)
        #expect(deck.down == [.f2])
        deck.touch(.ended, "function", finger: 1)
        deck.touch(.ended, "digit2", finger: 3)
        #expect(deck.down.isEmpty && Set(deck.keys.compactMap(\.key)) == [.f1, .f2])
    }

    @Test func aKeyGoesOnRepeatingWhatItWasAfterFnGoesOff() async throws {
        let deck = try await Deck()
        defer { deck.model.disconnect() }
        deck.tap("function")
        deck.tap("function")
        try await deck.hold("digit1", .f1, finger: 2)
        deck.tap("function")
        #expect(!deck.model.isFunctionOn)
        let before = deck.keys.count
        try await waitUntil { deck.keys.count >= before + 3 }
        #expect(deck.keys.dropFirst(before).allSatisfy { $0.key == .f1 && $0.isRepeat && $0.phase == .down })
        deck.touch(.ended, "digit1", finger: 2)
        #expect(deck.down.isEmpty && Set(deck.keys.compactMap(\.key)) == [.f1])
    }

    /// Its row can go under the finger, as a desktop's new shape gives the apps its place.
    @Test func aKeyHeldAsItsRowGoesComesUp() async throws {
        let deck = try await Deck()
        defer { deck.model.disconnect() }
        try await deck.hold("f7", .f7)
        deck.takeFunctionRow()
        #expect(deck.down == [.f7])
        deck.touch(.ended, "f7", finger: 1)
        #expect(deck.down.isEmpty && Set(deck.keys.compactMap(\.key)) == [.f7] && deck.model.uiState.deckPressedKeys.isEmpty)
    }

    @Test func aModifierTappedStillGoesWithTheNextKeyOnly() async throws {
        let deck = try await Deck()
        defer { deck.model.disconnect() }
        deck.tap("leftCommand")
        #expect(deck.model.uiState.modifiers.state(of: .command) == .oneShot)
        deck.tap("c")
        deck.tap("v")
        #expect(deck.modifiers(of: .c) == [.leftCommand] && deck.modifiers(of: .v) == [[]])
    }

    /// VoiceOver's double tap has no finger to hold.
    @Test func voiceOverStillLatchesAndLocks() async throws {
        let deck = try await Deck()
        defer { deck.model.disconnect() }
        let shift = try #require(MacKeyboardLayout.ansi.key(withID: "leftShift"))
        deck.model.pressDeckKey(shift)
        #expect(deck.model.uiState.modifiers.state(of: .shift) == .oneShot)
        deck.model.pressDeckKey(shift)
        #expect(deck.model.uiState.modifiers.state(of: .shift) == .locked)
        deck.model.pressDeckKey(shift)
        #expect(deck.model.uiState.modifiers.isEmpty && deck.down.isEmpty)
    }

    @Test func aModifierHeldAloneIsNotLatched() async throws {
        let deck = try await Deck()
        defer { deck.model.disconnect() }
        var feedback: [KeyCode] = []
        deck.model.onDeckKey = { feedback.append($0) }
        try await deck.hold("leftOption", .leftOption)
        #expect(deck.model.uiState.deckPressedKeys == ["leftOption"])
        deck.touch(.ended, "leftOption", finger: 1)
        #expect(deck.log == Self.log((.down, .leftOption), (.up, .leftOption)))
        #expect(deck.model.uiState.modifiers.isEmpty)
        #expect(feedback == [.leftOption])
    }

    @Test func heldModifiersAddUp() async throws {
        let deck = try await Deck()
        defer { deck.model.disconnect() }
        try await deck.hold("leftCommand", .leftCommand, finger: 1)
        try await deck.hold("leftShift", .leftShift, finger: 2)
        deck.tap("z")
        deck.touch(.ended, "leftShift", finger: 2)
        deck.tap("z")
        deck.touch(.ended, "leftCommand", finger: 1)
        #expect(deck.modifiers(of: .z) == [[.leftCommand, .leftShift], .leftCommand])
        #expect(deck.down.isEmpty)
    }

    @Test func aLatchedModifierJoinsTheFirstKeyUnderAHeldOneAndALockedOneAll() async throws {
        let deck = try await Deck()
        defer { deck.model.disconnect() }
        deck.tap("leftShift")
        deck.tap("leftOption")
        deck.tap("leftOption")
        #expect(deck.model.uiState.modifiers.state(of: .option) == .locked)
        try await deck.hold("leftCommand", .leftCommand)
        deck.tap("a")
        deck.tap("b")
        deck.touch(.ended, "leftCommand", finger: 1)
        #expect(deck.modifiers(of: .a) == [[.leftCommand, .leftShift, .leftOption]])
        #expect(deck.modifiers(of: .b) == [[.leftCommand, .leftOption]])
        #expect(deck.down == [.leftOption], "a lock outlasts the other finger")
    }

    /// Holding a latched modifier takes over from the latch, all in one press for the computer.
    @Test(arguments: [false, true])
    func aHeldModifierIsOffAfterwardsHoweverItWasLatched(locked: Bool) async throws {
        let deck = try await Deck()
        defer { deck.model.disconnect() }
        deck.tap("leftCommand")
        if locked { deck.tap("leftCommand") }
        deck.touch(.began, "leftCommand", finger: 1)
        deck.tap("a")
        deck.tap("b")
        #expect(deck.down == [.leftCommand])
        deck.touch(.ended, "leftCommand", finger: 1)
        #expect(deck.modifiers(of: .a) == [.leftCommand] && deck.modifiers(of: .b) == [.leftCommand])
        #expect(deck.keys.filter { $0.key == .leftCommand }.count == 2)
        #expect(deck.model.uiState.modifiers.isEmpty && deck.down.isEmpty)
    }

    /// Letting go of the modifier first, as ⌘C's fingers may, must not turn the rest into plain letters.
    @Test func aKeyStillHeldAfterItsModifierLiftsStopsRepeating() async throws {
        let deck = try await Deck()
        defer { deck.model.disconnect() }
        try await deck.hold("leftCommand", .leftCommand, finger: 1)
        deck.touch(.began, "c", finger: 2)
        try await waitUntil { deck.modifiers(of: .c).count >= 3 }
        deck.touch(.ended, "leftCommand", finger: 1)
        let sent = deck.keys.count
        try await Task.sleep(for: KeyboardState.repeatInterval * 10)
        #expect(deck.keys.count == sent)
        #expect(deck.modifiers(of: .c).allSatisfy { $0 == .leftCommand } && deck.down == [.c])
        deck.touch(.ended, "c", finger: 2)
        #expect(deck.down.isEmpty)
    }

    /// The same modifier on the deck and on a hardware keyboard is up only when both have let go.
    @Test(arguments: [true, false])
    func aModifierHeldOnTwoKeyboardsIsOnePress(deckLiftsFirst: Bool) async throws {
        let deck = try await Deck()
        defer { deck.model.disconnect() }
        deck.model.keyDown(.leftCommand, source: .hardware)
        deck.touch(.began, "leftCommand", finger: 1)
        try await waitUntil { deck.model.uiState.deckPressedKeys == ["leftCommand"] }
        deck.tap("a")
        if deckLiftsFirst { deck.touch(.ended, "leftCommand", finger: 1) } else { deck.model.keyUp(.leftCommand, source: .hardware) }
        #expect(deck.down == [.leftCommand])
        deck.tap("b")
        if deckLiftsFirst { deck.model.keyUp(.leftCommand, source: .hardware) } else { deck.touch(.ended, "leftCommand", finger: 1) }
        #expect(deck.log == Self.log((.down, .leftCommand), (.down, .a), (.up, .a), (.down, .b), (.up, .b), (.up, .leftCommand)))
        #expect(deck.modifiers(of: .b) == [.leftCommand])
    }

    @Test func aHeldModifierGoesWithTrackpadClicks() async throws {
        let deck = try await Deck()
        defer { deck.model.disconnect() }
        // At once, before the hold has begun by itself.
        deck.touch(.began, "leftCommand", finger: 1)
        deck.tapTrackpad()
        try await waitUntil { deck.model.inputTally.clicks == 1 }
        let sent = deck.session.receivedInput
        let command = sent.firstIndex { $0.key?.key == .leftCommand }, click = sent.firstIndex { $0.pointer?.buttons == .primary }
        #expect(try #require(command) < #require(click))
        #expect(deck.down == [.leftCommand])
        deck.touch(.ended, "leftCommand", finger: 1)
        #expect(deck.down.isEmpty)
    }

    /// A key already down when a modifier is tapped neither has it nor uses it up.
    @Test func aModifierTappedWhileAKeyIsDownIsForTheNextKey() async throws {
        let deck = try await Deck()
        defer { deck.model.disconnect() }
        deck.touch(.began, "a", finger: 1)
        deck.tap("leftShift", finger: 2)
        deck.touch(.ended, "a", finger: 1)
        #expect(deck.model.uiState.modifiers.state(of: .shift) == .oneShot)
        deck.tap("b")
        deck.tap("c")
        #expect(deck.modifiers(of: .a) == [[]] && deck.modifiers(of: .b) == [.leftShift] && deck.modifiers(of: .c) == [[]])
        #expect(deck.down.isEmpty)
    }

    /// A two-finger tap's click is held back, since a second tap would make it smart zoom.
    @Test(arguments: [true, false])
    func aHeldModifierGoesWithATwoFingerTap(modifierLiftsFirst: Bool) async throws {
        let deck = try await Deck()
        defer { deck.model.disconnect() }
        try await deck.hold("leftOption", .leftOption)
        deck.touchTrackpad(.began, fingers: 2)
        if modifierLiftsFirst { deck.touch(.ended, "leftOption", finger: 1) }
        deck.touchTrackpad(.ended, fingers: 2)
        if !modifierLiftsFirst { deck.touch(.ended, "leftOption", finger: 1) }
        try await waitUntil { !deck.downAtClicks.isEmpty }
        #expect(deck.downAtClicks == [[.leftOption]])
        #expect(deck.model.inputTally.secondaryClicks == 1 && deck.down.isEmpty)
    }

    /// What is pressed after the tap is not part of its click, and is not used up by it.
    @Test func aModifierTappedAfterATwoFingerTapIsForTheNextKey() async throws {
        let deck = try await Deck()
        defer { deck.model.disconnect() }
        deck.tapTrackpad(fingers: 2)
        deck.tap("leftCommand")
        #expect(deck.downAtClicks == [[]])
        deck.tap("c")
        #expect(deck.modifiers(of: .c) == [.leftCommand] && deck.down.isEmpty)
    }

    /// The click goes ahead of a key the Mac acts on itself, as of any other.
    @Test func aSystemKeyDoesNotOvertakeATwoFingerTap() async throws {
        let deck = try await Deck()
        defer { deck.model.disconnect() }
        #expect(!deck.model.systemKeys.isEmpty)
        deck.tapTrackpad(fingers: 2)
        deck.tap("f3")
        let sent = deck.session.receivedInput
        let click = try #require(sent.firstIndex { $0.pointer?.buttons == .secondary }), key = try #require(sent.firstIndex { $0.key != nil })
        #expect(click < key)
    }

    /// Of a drag on the picture as the deck's click waits, the button comes up, and the pointer is where it went.
    @Test func aTwoFingerTapDoesNotDisturbAFingerOnThePicture() async throws {
        let deck = try await Deck()
        let model = deck.model
        defer { model.disconnect() }
        model.stageLayoutChanged(size: CGSize(width: 400, height: 300), safeArea: .zero, deviceScale: 1)
        func finger(_ phase: TouchSample.Phase, x: Double) {
            model.handleTouches([TouchSample(id: 1, phase: phase, location: ViewPoint(x: x, y: 150), timestamp: ProcessInfo.processInfo.systemUptime)], on: .stage)
        }
        var isLong = false
        model.onFeedback = { if $0 == .longPress { isLong = true } }
        finger(.began, x: 200)
        try await waitUntil { isLong }
        deck.tapTrackpad(fingers: 2)
        for x in [220.0, 240, 260] { finger(.moved, x: x) }
        finger(.ended, x: 260)
        let buttons = deck.session.receivedInput.compactMap(\.pointer?.buttons)
        #expect(buttons.first { !$0.isEmpty } == .secondary && buttons.filter { $0 == .primary }.count >= 3 && buttons.last == [])
        #expect(deck.session.receivedInput.compactMap(\.pointer).last?.position == model.uiState.pointer)

        deck.tapTrackpad(fingers: 2)
        model.pencil(TouchSample(id: 0, phase: .began, location: ViewPoint(x: 100, y: 100), timestamp: 1))
        model.pencil(TouchSample(id: 0, phase: .ended, location: ViewPoint(x: 100, y: 100), timestamp: 1.1))
        #expect(deck.session.receivedInput.compactMap(\.pointer).last?.position == model.uiState.pointer)
        #expect(deck.session.receivedInput.last?.pointer?.buttons == [])
    }

    /// Super on Omarchy; the Omarchy key in the right one's place is a button, held or not.
    @Test func superHeldOnOmarchyGoesWithEveryKey() async throws {
        var omarchy = fastScenario()
        omarchy.desktopEnvironment = .hyprland
        let deck = try await Deck(omarchy, kind: .omarchy)
        defer { deck.model.disconnect() }
        try await deck.hold("leftCommand", .leftCommand)
        deck.tap("digit1")
        deck.tap("digit2")
        deck.touch(.ended, "leftCommand", finger: 1)
        #expect(deck.modifiers(of: .digit1) == [.leftCommand] && deck.modifiers(of: .digit2) == [.leftCommand])
        #expect(deck.down.isEmpty)

        deck.touch(.began, "rightCommand", finger: 2)
        try await waitUntil { deck.modifiers(of: .space).count == 1 }
        deck.tap("a")
        deck.touch(.ended, "rightCommand", finger: 2)
        #expect(deck.modifiers(of: .space).count == 1 && deck.modifiers(of: .a) == [[]])
        #expect(!deck.keys.contains { $0.key == .rightCommand } && deck.down.isEmpty)
    }

    // MARK: The bar above the system keyboard

    @Test func backspaceInTheBarRepeatsWhileItIsHeld() async throws {
        let deck = try await Deck(docked: false)
        defer { deck.model.disconnect() }
        deck.model.touchAccessoryKey(.deleteBackward, .began)
        try await waitUntil { deck.keys.filter { $0.key == .deleteBackward && $0.phase == .down }.count > 3 }
        deck.model.touchAccessoryKey(.deleteBackward, .ended)
        #expect(deck.keys.last?.phase == .up && deck.down.isEmpty)
    }

    /// Held for a while, or used at once.
    @Test(arguments: [KeyCode.leftCommand, .leftOption, .leftControl], [true, false])
    func aModifierHeldOnTheBarGoesWithEveryKey(key: KeyCode, waits: Bool) async throws {
        let deck = try await Deck(docked: false)
        let model = deck.model
        defer { model.disconnect() }
        if waits { try await deck.holdBar(key) } else { model.touchAccessoryKey(key, .began) }
        model.insertText("c")
        model.insertText("v")
        deck.tapBar(.leftArrow)
        model.deleteBackward()
        model.pressKey(.tab)
        #expect(deck.down == [key])
        model.touchAccessoryKey(key, .ended)
        let flag = try #require(key.modifier)
        for typed in [KeyCode.c, .v, .leftArrow, .deleteBackward, .tab] { #expect(deck.modifiers(of: typed) == [flag]) }
        #expect(deck.keys.filter { $0.key == key }.map(\.phase) == [.down, .up])
        #expect(model.uiState.modifiers.isEmpty && deck.down.isEmpty)
        model.insertText("q")
        #expect(deck.session.receivedInput.last == .text("q"))
    }

    @Test func switchingToTheTrackpadSettlesTextBeforeAPendingCommand() async throws {
        let deck = try await Deck(docked: false)
        let model = deck.model
        defer { model.disconnect() }
        model.setInputPanel(.systemKeyboard)
        var text = PlaceholderText()
        text.mark("q")
        model.takeMarkedText = { text.unmark().text }
        model.touchAccessoryKey(.leftCommand, .began)
        model.setInputPanel(.trackpad)
        #expect(deck.session.receivedInput.first == .text("q") && text.markedRange == nil)
        model.touchAccessoryKey(.leftCommand, .cancelled)
        #expect(deck.down.isEmpty)
    }

    @Test func aCandidateReplacesTheMarkBeforeANewerModifierTakesEffect() async throws {
        let deck = try await Deck(docked: false)
        let model = deck.model
        defer { model.disconnect() }
        model.touchAccessoryKey(.leftCommand, .began)
        model.insertText("q", completingComposition: true)
        model.touchAccessoryKey(.leftCommand, .cancelled)
        #expect(deck.session.receivedInput == [.text("q")] && deck.down.isEmpty)
    }

    @Test func scrollingFromAModifierLeavesTheCompositionAlone() async throws {
        let deck = try await Deck(docked: false)
        let model = deck.model
        defer { model.disconnect() }
        var marked = "かんじ"
        model.takeMarkedText = { defer { marked = "" }; return marked }
        let revision = model.inputRevision
        model.touchAccessoryKey(.leftCommand, .began)
        model.touchAccessoryKey(.leftCommand, .cancelled)
        #expect(marked == "かんじ" && model.inputRevision == revision)
        #expect(deck.session.receivedInput.isEmpty && deck.down.isEmpty)
    }

    @Test func aChordWithAPendingModifierFollowsTheComposition() async throws {
        let deck = try await Deck(docked: false)
        let model = deck.model
        defer { model.disconnect() }
        var marked = "a"
        model.takeMarkedText = {
            defer { marked = "" }
            return marked
        }
        model.touchAccessoryKey(.leftShift, .began)
        model.insertText("b")
        model.touchAccessoryKey(.leftShift, .ended)
        #expect(deck.session.receivedInput.first == .text("a"))
        #expect(deck.session.receivedInput.contains(.text("B")) && deck.down.isEmpty)
    }

    @Test func whatAnInputMethodStillComposesGoesBeforeTheBarsKeys() async throws {
        let deck = try await Deck(docked: false)
        let model = deck.model
        defer { model.disconnect() }
        var composed = "か"
        model.takeMarkedText = {
            defer { composed = "" }
            return composed
        }
        deck.tapBar(.tab)
        #expect(deck.session.receivedInput.prefix(2).map(\.key?.key) == [nil, .tab] && deck.session.receivedInput.first == .text("か"))
    }

    @Test func whatAnInputMethodStillComposesGoesWithoutAModifierPressedAfterIt() async throws {
        let deck = try await Deck(docked: false)
        let model = deck.model
        defer { model.disconnect() }
        var composed = ""
        model.takeMarkedText = {
            defer { composed = "" }
            return composed
        }
        composed = "か"
        deck.tapBar(.leftCommand)
        #expect(deck.session.receivedInput.first == .text("か") && deck.down == [.leftCommand] && model.uiState.modifiers.hasOneShots)
        deck.tapBar(.leftArrow)
        #expect(deck.log == ["down \(KeyCode.leftCommand.rawValue)", "down \(KeyCode.leftArrow.rawValue)", "up \(KeyCode.leftArrow.rawValue)", "up \(KeyCode.leftCommand.rawValue)"])
        #expect(deck.down.isEmpty && model.uiState.modifiers.isEmpty)

        composed = "a"
        try await deck.holdBar(.leftShift)
        model.insertText("b")
        model.touchAccessoryKey(.leftShift, .ended)
        composed = "c"
        model.keyDown(.leftShift, source: .hardware)
        model.keyUp(.leftShift, source: .hardware)
        #expect(deck.session.receivedInput.compactMap { if case .text(let text) = $0 { text } else { nil } } == ["か", "a", "B", "c"])
        #expect(deck.down.isEmpty)
    }

    @Test func shiftHeldOnTheBarGoesWithTheLettersOfTheSystemKeyboard() async throws {
        let deck = try await Deck(docked: false)
        let model = deck.model
        defer { model.disconnect() }
        try await deck.holdBar(.leftShift)
        model.insertText("a")
        model.insertText("3")
        model.touchAccessoryKey(.leftShift, .ended)
        deck.tapBar(.leftShift)
        model.insertText("b")
        model.insertText("b")
        #expect(["A", "#", "B", "b"].allSatisfy { deck.session.receivedInput.contains(.text($0)) } && !deck.session.receivedInput.contains(.text("a")))
        #expect(deck.down.isEmpty && model.uiState.modifiers.isEmpty)
    }

    @Test func fnHeldOnTheBarGoesWithEveryKey() async throws {
        let deck = try await Deck(docked: false)
        defer { deck.model.disconnect() }
        deck.model.touchAccessoryKey(.function, .began)
        deck.tapBar(.leftArrow)
        deck.model.insertText("1")
        deck.tapBar(.rightArrow)
        deck.model.touchAccessoryKey(.function, .ended)
        deck.tapBar(.leftArrow)
        #expect(deck.keys.filter { $0.phase == .down }.map(\.key) == [.home, .f1, .end, .leftArrow])
        #expect(deck.down.isEmpty && deck.model.uiState.modifiers.isEmpty)
    }

    @Test func aModifierTappedOnTheBarLatchesThenLocks() async throws {
        let deck = try await Deck(docked: false)
        let model = deck.model
        defer { model.disconnect() }
        deck.tapBar(.leftCommand)
        #expect(model.uiState.modifiers.state(of: .command) == .oneShot)
        model.insertText("c")
        #expect(deck.modifiers(of: .c) == [.leftCommand] && deck.down.isEmpty)
        deck.tapBar(.leftShift)
        deck.tapBar(.leftShift)
        #expect(model.uiState.modifiers.state(of: .shift) == .locked)
        // Tapped while ⌘ is held, ⌥ is for the next key.
        try await deck.holdBar(.leftCommand)
        deck.tapBar(.leftOption)
        deck.tapBar(.upArrow)
        deck.tapBar(.downArrow)
        #expect(deck.modifiers(of: .upArrow) == [[.leftCommand, .leftOption, .leftShift]])
        #expect(deck.modifiers(of: .downArrow) == [[.leftCommand, .leftShift]])
        model.touchAccessoryKey(.leftCommand, .ended)
        deck.tapBar(.leftShift)
        #expect(deck.down.isEmpty && model.uiState.modifiers.isEmpty)
    }

    @Test func aModifierHeldAloneOnTheBarIsNotLatched() async throws {
        let deck = try await Deck(docked: false)
        defer { deck.model.disconnect() }
        try await deck.holdBar(.leftOption)
        deck.model.touchAccessoryKey(.leftOption, .ended)
        #expect(deck.log == Self.log((.down, .leftOption), (.up, .leftOption)))
        #expect(deck.model.uiState.modifiers.isEmpty)
    }

    /// It waits for a key of the bar touched while it was held, but not for one of the system keyboard's,
    /// which sends that key first.
    @Test(arguments: [true, false])
    func aModifierThatLiftsFirstOnTheBarStillGoesWithItsKey(typesInBetween: Bool) async throws {
        let deck = try await Deck(docked: false)
        let model = deck.model
        defer { model.disconnect() }
        try await deck.holdBar(.leftOption)
        model.touchAccessoryKey(.leftArrow, .began)
        model.touchAccessoryKey(.leftOption, .ended)
        #expect(deck.down == [.leftOption])
        if typesInBetween {
            model.insertText("x")
            #expect(deck.session.receivedInput.last == .text("x"))
            #expect(deck.down == [.leftArrow])
        }
        model.touchAccessoryKey(.leftArrow, .ended)
        #expect(deck.modifiers(of: .leftArrow) == [.leftOption] && deck.down.isEmpty)
    }

    @Test func aKeyHeldOnTheBarRepeatsUntilItLiftsOrItsModifierDoes() async throws {
        let deck = try await Deck(docked: false)
        let model = deck.model
        defer { model.disconnect() }
        model.touchAccessoryKey(.leftArrow, .began)
        try await waitUntil { deck.modifiers(of: .leftArrow).count >= 3 }
        model.touchAccessoryKey(.leftArrow, .ended)
        #expect(deck.down.isEmpty)
        try await deck.holdBar(.leftOption)
        model.touchAccessoryKey(.upArrow, .began)
        try await waitUntil { deck.modifiers(of: .upArrow).count >= 3 }
        model.touchAccessoryKey(.leftOption, .ended)
        let sent = deck.keys.count
        try await Task.sleep(for: KeyboardState.repeatInterval * 10)
        #expect(deck.keys.count == sent && deck.down == [.upArrow])
        model.touchAccessoryKey(.upArrow, .ended)
        #expect(deck.down.isEmpty)
    }

    /// Paste is a key like any other: ⌘V, with what else is held.
    @Test(arguments: [true, false])
    func pasteGoesWithAModifierHeldOnTheBar(waits: Bool) async throws {
        let deck = try await Deck(docked: false)
        let model = deck.model
        defer { model.disconnect() }
        if waits { try await deck.holdBar(.leftCommand) } else { model.touchAccessoryKey(.leftCommand, .began) }
        model.pasteFromHardwareKeyboard(nil, changeCount: nil)
        model.touchAccessoryKey(.leftCommand, .ended)
        #expect(deck.log == Self.log((.down, .leftCommand), (.down, .v), (.up, .v), (.up, .leftCommand)))
        #expect(model.uiState.modifiers.isEmpty)
        model.touchAccessoryKey(.leftShift, .began)
        model.pasteFromHardwareKeyboard(nil, changeCount: nil)
        #expect(deck.modifiers(of: .v).last == [.leftCommand, .leftShift] && deck.down == [.leftShift])
        model.touchAccessoryKey(.leftShift, .ended)
        #expect(deck.down.isEmpty)
    }

    @Test func aModifierTappedOnTheBarIsUsedUpByPaste() async throws {
        let deck = try await Deck(docked: false)
        let model = deck.model
        defer { model.disconnect() }
        for key in [KeyCode.leftCommand, .leftOption] {
            deck.tapBar(key)
            model.pasteFromHardwareKeyboard(nil, changeCount: nil)
            #expect(model.uiState.modifiers.isEmpty && deck.down.isEmpty)
        }
        #expect(deck.modifiers(of: .v) == [.leftCommand, [.leftCommand, .leftOption]])
    }

    /// Whatever is done while pastes are on their way, each arrives with ⌘ and what was touched before it down,
    /// and nothing stays down.
    @Test(arguments: [KeyCode.leftShift, .leftCommand], [true, false])
    func modifiersTouchedWhileAPasteIsOnItsWayComeUp(latched: KeyCode, holds: Bool) async throws {
        let deck = try await Deck(docked: false)
        let model = deck.model
        defer { model.disconnect() }
        deck.tapBar(latched)
        model.pasteFromHardwareKeyboard("one", changeCount: nil)
        #expect(model.uiState.modifiers.isEmpty, "the first paste's")
        if holds { model.touchAccessoryKey(.leftCommand, .began) } else { deck.tapBar(.leftCommand) }
        deck.tapBar(.leftOption)
        model.pasteFromHardwareKeyboard("two", changeCount: nil)
        if holds { model.touchAccessoryKey(.leftCommand, .ended) }
        model.insertText("q")
        try await waitUntil { deck.session.receivedInput.last == .text("q") }
        var down: Set<KeyCode> = [], pastes = 0
        for event in deck.keys {
            guard let key = event.key else { continue }
            if event.phase == .up { #expect(down.remove(key) != nil, "\(key) came up before it went down") } else { down.insert(key) }
            if key == .v, event.phase == .down {
                pastes += 1
                #expect(down.contains(.leftCommand))
            }
        }
        #expect(pastes == 2 && down.isEmpty && model.uiState.modifiers.isEmpty)
        #expect(deck.modifiers(of: .v).map(\.hasOption) == [false, true])
    }

    /// The bar keeps still while a modifier is held on it, and scrolls again however that ends.
    @Test func theBarIsHeldStillOnlyWhileAModifierIsHeldOnIt() async throws {
        let deck = try await Deck(docked: false)
        let model = deck.model
        defer { model.disconnect() }
        model.touchAccessoryKey(.leftCommand, .began)
        #expect(!model.uiState.isAccessoryModifierHeld, "it may be the start of a scroll")
        try await waitUntil { model.uiState.isAccessoryModifierHeld }
        model.touchAccessoryKey(.leftCommand, .ended)
        #expect(!model.uiState.isAccessoryModifierHeld)
        try await deck.holdBar(.leftCommand)
        model.releaseAllInput()
        #expect(!model.uiState.isAccessoryModifierHeld)
        model.touchAccessoryKey(.leftArrow, .began)
        try await waitUntil { deck.down == [.leftArrow] }
        #expect(!model.uiState.isAccessoryModifierHeld)
    }

    /// A finger may rest on the bar before it scrolls it, and the bar tells of it at once.
    @Test(arguments: ["leftCommand", "f"])
    func aFingerRestingOnTheBarHoldsItsKeyOnlyLater(id: String) throws {
        var touches = DeckTouchRecognizer()
        let key = try #require(MacKeyboardLayout.ansi.key(withID: id))
        touches.press(key, finger: -1, at: 0)
        #expect(touches.advance(to: 0.45).isEmpty)
        #expect(touches.lift(finger: -1, cancelled: true, at: 0.46).isEmpty)
        touches.press(key, finger: -1, at: 1)
        #expect(touches.advance(to: 1.5) == [.keyDown(key)])
        #expect(touches.lift(finger: -1, cancelled: true, at: 1.6) == [.keyUp(key)])
    }

    /// Dictated words are words, whatever is held.
    @Test func forgettingModifiersLeavesTheirFingersNothingToDo() {
        var touches = DeckTouchRecognizer()
        let command = MacKeyboardLayout.ansi.key(withID: "leftCommand")!, shift = MacKeyboardLayout.ansi.key(withID: "leftShift")!
        touches.press(command, finger: -1, at: 0)
        #expect(touches.advance(to: 0.5) == [.keyDown(command)])
        touches.press(shift, finger: -2, at: 0.6)
        touches.forgetModifiers()
        #expect(touches.nextDeadline == nil && touches.makeWayForOtherInput(at: 0.7).isEmpty)
        #expect(touches.lift(finger: -1, cancelled: false, at: 0.7).isEmpty && touches.lift(finger: -2, cancelled: false, at: 0.7).isEmpty)
    }

    enum BarInterruption: CaseIterable {
        case scrolled, resignedActive, sheet, trackpadChosen, folded, disconnected
    }

    /// One held, one only touched.
    @Test(arguments: BarInterruption.allCases)
    func aModifierHeldOnTheBarIsLetGoOfWhen(_ interruption: BarInterruption) async throws {
        let deck = try await Deck(docked: false)
        let model = deck.model
        defer { model.disconnect() }
        model.setInputPanel(.systemKeyboard)
        try await deck.holdBar(.leftCommand)
        model.insertText("c")
        model.touchAccessoryKey(.leftShift, .began)
        switch interruption {
        case .scrolled: for key in [KeyCode.leftCommand, .leftShift] { model.touchAccessoryKey(key, .cancelled) }
        case .resignedActive: model.sceneDidResignActive()
        case .sheet: model.setPresentedTool(.composeText)
        case .trackpadChosen: model.setInputPanel(.trackpad)
        case .folded: model.setDeckDocked(true)
        case .disconnected: model.disconnect()
        }
        #expect(deck.down.isEmpty && !model.hasHeldKeys && model.uiState.modifiers.isEmpty)
        let sent = deck.keys.count
        model.touchAccessoryKey(.leftCommand, .ended)
        model.touchAccessoryKey(.leftShift, .ended)
        try await Task.sleep(for: .seconds(DeckTouchRecognizer.holdDelay + DeckTouchRecognizer.scrollDelay + 0.1))
        #expect(deck.keys.count == sent && model.uiState.modifiers.isEmpty)
    }

    // MARK: Interruptions

    enum Interruption: CaseIterable {
        case touchCancelled, unfolded, trackpadChosen, resignedActive, sheet, disconnected
    }

    /// Nothing is left down on the computer, and lifting afterwards sends nothing more.
    @Test(arguments: Interruption.allCases)
    func aHeldModifierIsLetGoOfWhen(_ interruption: Interruption) async throws {
        let deck = try await Deck()
        let model = deck.model
        defer { model.disconnect() }
        try await deck.hold("leftCommand", .leftCommand, finger: 1)
        try await deck.hold("leftShift", .leftShift, finger: 2)
        deck.tap("c")
        switch interruption {
        case .touchCancelled:
            deck.touch(.cancelled, "leftCommand", finger: 1)
            deck.touch(.cancelled, "leftShift", finger: 2)
        case .unfolded: model.setDeckDocked(false)
        case .trackpadChosen: model.setInputPanel(.trackpad)
        case .resignedActive: model.sceneDidResignActive()
        case .sheet: model.setPresentedTool(.composeText)
        case .disconnected: model.disconnect()
        }
        #expect(deck.down.isEmpty)
        #expect(!model.hasHeldKeys && model.uiState.modifiers.isEmpty && model.uiState.deckPressedKeys.isEmpty)
        let sent = deck.keys.count
        deck.touch(.ended, "leftCommand", finger: 1)
        deck.touch(.ended, "leftShift", finger: 2)
        #expect(deck.keys.count == sent && model.uiState.modifiers.isEmpty)
    }
}
