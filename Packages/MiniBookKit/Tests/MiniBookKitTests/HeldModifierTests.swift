// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopInteraction
import RemoteDesktopSimulated
import Testing
@testable import MiniBookKit

/// What reaches the computer from a modifier held on the deck's keyboard, or tapped.
@MainActor @Suite struct HeldModifierTests {
    /// A session docked as on a folded iPhone Duo, and fingers on its deck.
    @MainActor private final class Deck {
        let model: SessionModel
        let session: SimulatedSession
        private let layout: DeckLayout

        init(_ scenario: SimulationScenario = fastScenario(), kind: ComputerKind? = .macBook) async throws {
            var fixture = try Fixture([scenario])
            fixture.kind = kind
            model = try await fixture.connectedModel()
            session = fixture.backend.sessions[0]
            model.setDeckDocked(true)
            layout = DeckLayout(in: ViewSize(width: 657, height: 420), docked: true, systemKeys: model.systemKeys)
            model.setDeckLayout(layout, showsKeys: true)
        }

        func touch(_ phase: TouchSample.Phase, _ id: String, finger: Int) {
            let point = layout.keyFrames.first { $0.key.id == id }!.frame.center
            model.handleTouches([TouchSample(id: finger, phase: phase, location: point, timestamp: ProcessInfo.processInfo.systemUptime)], on: .deck)
        }

        func tap(_ id: String, finger: Int = 9) {
            touch(.began, id, finger: finger)
            touch(.ended, id, finger: finger)
        }

        /// Puts a finger on a modifier and waits until the computer has it down.
        func hold(_ id: String, _ key: KeyCode, finger: Int = 1) async throws {
            touch(.began, id, finger: finger)
            try await waitUntil { self.down.contains(key) }
        }

        func tapTrackpad() {
            let pad = layout.trackpadRegions[0]
            for phase in [TouchSample.Phase.began, .ended] {
                model.handleTouches([TouchSample(id: 8, phase: phase, location: ViewPoint(x: pad.midX, y: pad.midY),
                                                 timestamp: ProcessInfo.processInfo.systemUptime)], on: .deck)
            }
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

    @Test func onlyTheKeyboardBelowTheToolbarTakesKeysFromIt() async throws {
        let model = try await Deck().model
        model.setDockedKeys([.escape, .tab, .returnOrEnter])
        #expect(model.commandContext.keysBelow == (model.uiState.deckSurface == .keyboard ? [.escape, .tab, .returnOrEnter] : []))
        model.setDeckPage(.keyboard)
        #expect(model.commandContext.keysBelow == [.escape, .tab, .returnOrEnter])
        model.setDeckPage(.trackpad)
        #expect(model.commandContext.keysBelow.isEmpty)
        model.setDeckPage(.keyboard)
        model.setDeckDocked(false)
        #expect(model.commandContext.keysBelow.isEmpty)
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

    enum OtherCommand: CaseIterable { case held, heldRight, latched, locked, heldOnBothKeyboards, heldDuringTheSlide }

    /// The slide's ⌘ is its own, so it comes up whatever else has one, and only once Escape has closed the
    /// Mac's switcher.
    @Test(arguments: OtherCommand.allCases)
    func cancellingAnAppSwitchWithAnotherCommandSwitchesNothingAndLeavesNoKeyDown(_ other: OtherCommand) async throws {
        let deck = try await Deck()
        let model = deck.model
        defer { model.disconnect() }
        let id = other == .heldRight ? "rightCommand" : "leftCommand"
        switch other {
        case .held: try await deck.hold(id, .leftCommand)
        case .heldRight: try await deck.hold(id, .rightCommand)
        case .latched: deck.tap(id)
        case .locked: for _ in 0..<2 { deck.tap(id) }
        case .heldOnBothKeyboards:
            model.keyDown(.leftCommand, source: .hardware)
            try await deck.hold(id, .leftCommand)
        case .heldDuringTheSlide: break
        }
        model.beginAppSwitch()
        #expect(model.appSwitchOffset == 1 && deck.down == [.leftCommand])
        model.moveAppSwitch(to: 2)
        if other == .heldDuringTheSlide {
            try await deck.hold(id, .leftCommand)
            // Holding it ends the slide, and is then a ⌘ like any other.
            try await waitUntil { model.appSwitchOffset == nil }
            #expect(deck.down == [.leftCommand])
        }
        model.cancelAppSwitch()
        #expect(model.appSwitchOffset == nil && model.uiState.modifiers.isEmpty)
        deck.touch(.ended, id, finger: 1)
        model.keyUp(.leftCommand, source: .hardware)
        #expect(deck.down.isEmpty && !model.hasHeldKeys)

        // As the Mac takes them: Tab with ⌘ opens the switcher, and ⌘ coming up while it is open switches.
        var isOpen = false, switches = 0, closes = 0, commands: Set<KeyCode> = []
        for event in deck.keys {
            guard let key = event.key else { continue }
            if key.modifier?.hasCommand == true {
                if event.phase == .down { commands.insert(key) } else { commands.remove(key) }
                if commands.isEmpty, isOpen { (isOpen, switches) = (false, switches + 1) }
            } else if event.phase == .down, !commands.isEmpty {
                if key == .tab { isOpen = true } else if key == .escape, isOpen { (isOpen, closes) = (false, closes + 1) }
            }
        }
        #expect(switches == 0 && closes == 1 && !isOpen)
        deck.tap("x")
        #expect(deck.modifiers(of: .x) == [[]])
    }

    @Test func fnHeldGoesWithEveryKeyNotOnlyTheTopRow() async throws {
        let deck = try await Deck()
        defer { deck.model.disconnect() }
        deck.touch(.began, "function", finger: 1)
        for id in ["f3", "leftArrow", "f6", "rightArrow"] { deck.tap(id) }
        deck.touch(.ended, "function", finger: 1)
        #expect(deck.keys.filter { $0.phase == .down }.map(\.key) == [.f3, .home, .f6, .end])
        #expect(deck.down.isEmpty && deck.model.uiState.modifiers.isEmpty)
        deck.tap("leftArrow")
        #expect(deck.keys.last?.key == .leftArrow)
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
