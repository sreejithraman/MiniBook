// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopInteraction
import RemoteDesktopSimulated
import Testing
@testable import MiniBookKit

/// Folded like a laptop on a Mac, the deck's top row is a MacBook's: what reaches the Mac from it.
@MainActor @Suite struct MacSystemRowSessionTests {
    private static let laptopPose = ViewSize(width: 657, height: 420)

    private func macKeyboard(kind: ComputerKind? = .macBook, scenario: SimulationScenario = fastScenario()) async throws -> (SessionModel, DeckLayout, Fixture) {
        var fixture = try Fixture([scenario])
        fixture.kind = kind
        let model = try await fixture.connectedModel()
        model.setDeckDocked(true)
        let layout = DeckLayout(in: Self.laptopPose, docked: true, systemKeys: model.systemKeys)
        model.setDeckLayout(layout, showsKeys: true)
        return (model, layout, fixture)
    }

    private func tap(_ model: SessionModel, _ layout: DeckLayout, id: String, time: inout Double) throws {
        let point = try #require(layout.keyFrames.first { $0.key.id == id }).frame.center
        time += 0.01
        model.handleTouches([TouchSample(id: 1, phase: .began, location: point, timestamp: time)], on: .deck)
        time += 0.01
        model.handleTouches([TouchSample(id: 1, phase: .ended, location: point, timestamp: time)], on: .deck)
    }

    @Test func onlyAMacsOwnServerHasTheSystemRow() async throws {
        let (mac, layout, _) = try await macKeyboard()
        defer { mac.disconnect() }
        #expect(!mac.systemKeys.isEmpty)
        #expect(layout.keyboard == .ansiWithSystemRow)

        var omarchy = fastScenario()
        omarchy.desktopEnvironment = .hyprland
        let (linux, _, _) = try await macKeyboard(kind: .omarchy, scenario: omarchy)
        defer { linux.disconnect() }
        #expect(linux.systemKeys.isEmpty)

        // A Mac known as one, but reached through a VNC server that is not its own Screen Sharing,
        // keeps plain F-keys: that server has no Mission Control key.
        var plainVNC = fastScenario()
        plainVNC.takesMacKeys = false
        let (other, otherLayout, _) = try await macKeyboard(kind: .macBook, scenario: plainVNC)
        defer { other.disconnect() }
        #expect(other.systemKeys.isEmpty)
        #expect(otherLayout.keyboard == .ansi)
        let (demoVNC, _, _) = try await macKeyboard(kind: .macBook, scenario: fastScenario(.genericVNC))
        defer { demoVNC.disconnect() }
        #expect(demoVNC.systemKeys.isEmpty, "the built-in generic VNC demo is not a Mac's server")

        // What makes the row is the Mac's server, not what the computer was saved as.
        let (unsaved, _, _) = try await macKeyboard(kind: nil)
        defer { unsaved.disconnect() }
        #expect(!unsaved.systemKeys.isEmpty)

        // Without sealed input there are no Mac key codes, so only the keys that need none.
        var clear = fastScenario()
        clear.takesMacKeyCodes = false
        let (inClear, clearLayout, _) = try await macKeyboard(scenario: clear)
        defer { inClear.disconnect() }
        #expect(inClear.systemKeys == [.missionControl, .spotlight])
        #expect(clearLayout.keyboard.key(withID: "f6")?.role == .function)
    }

    @Test func theMissionControlKeyOpensMissionControl() async throws {
        let (model, layout, fixture) = try await macKeyboard()
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        var feedback: [KeyCode] = []
        model.onDeckKey = { feedback.append($0) }
        var time = 1.0
        try tap(model, layout, id: "f3", time: &time)
        try await waitUntil { session.receivedInput.compactMap(\.key).count >= 2 }
        let keys = session.receivedInput.compactMap(\.key)
        #expect(keys.map(\.key) == [.missionControl, .missionControl])
        #expect(keys.map(\.phase) == [.down, .up])
        #expect(feedback == [.f3])
    }

    @Test func theSpotlightKeyPressesItsShortcut() async throws {
        let (model, layout, fixture) = try await macKeyboard()
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        var time = 1.0
        try tap(model, layout, id: "f4", time: &time)
        try await waitUntil { session.receivedInput.compactMap(\.key).count >= 4 }
        let keys = session.receivedInput.compactMap(\.key)
        #expect(keys.map(\.key) == [.leftCommand, .space, .space, .leftCommand])
        #expect(keys.map(\.phase) == [.down, .down, .up, .up])
    }

    @Test func theDoNotDisturbAndDictationKeysSendTheirOwnKeys() async throws {
        let (model, layout, fixture) = try await macKeyboard()
        defer { model.disconnect() }
        #expect(model.systemKeys == Set(MacSystemKey.allCases))
        let session = fixture.backend.sessions[0]
        var time = 1.0
        try tap(model, layout, id: "f6", time: &time)
        try tap(model, layout, id: "f5", time: &time)
        try await waitUntil { session.receivedInput.compactMap(\.key).count >= 4 }
        #expect(session.receivedInput.compactMap(\.key).map(\.key) == [.doNotDisturb, .doNotDisturb, .dictation, .dictation])
    }

    /// One tap is one press of the Mac's key, a step of brightness; fn gives F1 and F2 back.
    @Test func theBrightnessKeysSendTheirOwnKeys() async throws {
        let (model, layout, fixture) = try await macKeyboard()
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        var time = 1.0
        try tap(model, layout, id: "f1", time: &time)
        try tap(model, layout, id: "f2", time: &time)
        try await waitUntil { session.receivedInput.compactMap(\.key).count >= 4 }
        #expect(session.receivedInput.compactMap(\.key).map(\.key) == [.brightnessDown, .brightnessDown, .brightnessUp, .brightnessUp])
        try tap(model, layout, id: "function", time: &time)
        try tap(model, layout, id: "f1", time: &time)
        try await waitUntil { session.receivedInput.compactMap(\.key).count >= 6 }
        #expect(session.receivedInput.compactMap(\.key).suffix(2).map(\.key) == [.f1, .f1])
    }

    /// fn makes the key its F-key, as on a MacBook; the row's other keys are F-keys already.
    @Test func withFnTheKeysAreFKeys() async throws {
        let (model, layout, fixture) = try await macKeyboard()
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        var time = 1.0
        try tap(model, layout, id: "function", time: &time)
        try tap(model, layout, id: "f3", time: &time)
        try await waitUntil { session.receivedInput.compactMap(\.key).count >= 2 }
        #expect(session.receivedInput.compactMap(\.key).map(\.key) == [.f3, .f3])
        // fn was for the next key only.
        #expect(model.uiState.modifiers.activeModifiers.isEmpty)
        try tap(model, layout, id: "f7", time: &time)
        try await waitUntil { session.receivedInput.compactMap(\.key).count >= 4 }
        #expect(session.receivedInput.compactMap(\.key).suffix(2).map(\.key) == [.f7, .f7])
    }

    /// Without the top row, fn and the number row are F1 to F12.
    @Test func withoutTheTopRowFnAndTheNumbersAreFKeys() async throws {
        let (model, _, fixture) = try await macKeyboard()
        defer { model.disconnect() }
        let layout = DeckLayout(keysIn: ViewSize(width: 950, height: 260), trackpad: .none, functionRow: false, systemKeys: model.systemKeys)
        model.setDeckLayout(layout, showsKeys: true)
        #expect(!layout.keyFrames.contains { $0.key.id == "escape" || $0.key.id == "f1" })
        let session = fixture.backend.sessions[0]
        var time = 1.0
        for id in (1...9).map({ "digit\($0)" }) + ["digit0", "hyphen", "equal"] {
            try tap(model, layout, id: "function", time: &time)
            try tap(model, layout, id: id, time: &time)
        }
        try await waitUntil { session.receivedInput.compactMap(\.key).count >= 24 }
        #expect(session.receivedInput.compactMap(\.key).filter { $0.phase == .down }.map(\.key) == [.f1, .f2, .f3, .f4, .f5, .f6, .f7, .f8, .f9, .f10, .f11, .f12])
    }

    /// What only the top row has is in Shortcuts and in More too, where the Mac takes it.
    @Test func macKeysAreOfferedOnlyWhereTheMacTakesThem() async throws {
        let (model, _, fixture) = try await macKeyboard()
        defer { model.disconnect() }
        #expect(model.macKeys.map(\.title) == ["Brightness Down", "Brightness Up", "Dictation", "Do Not Disturb"])
        #expect(model.macKeys.map(\.isStep) == [true, true, false, false])
        #expect(model.macKeys.allSatisfy { $0.pinnedImage(isOn: false) != nil })
        for key in model.macKeys { #expect(model.run(key) == .done) }
        let session = fixture.backend.sessions[0]
        try await waitUntil { session.receivedInput.compactMap(\.key).count >= 8 }
        #expect(session.receivedInput.compactMap(\.key).filter { $0.phase == .down }.map(\.key) == [.brightnessDown, .brightnessUp, .dictation, .doNotDisturb])

        var clear = fastScenario(), plainVNC = fastScenario(), omarchy = fastScenario()
        clear.takesMacKeyCodes = false
        plainVNC.takesMacKeys = false
        omarchy.desktopEnvironment = .hyprland
        for scenario in [clear, plainVNC, omarchy] {
            let (other, _, _) = try await macKeyboard(scenario: scenario)
            #expect(other.macKeys.isEmpty)
            other.disconnect()
        }
    }

    /// VoiceOver names a top-row key by what it sends: its F-key while fn is in effect.
    @Test func voiceOverNamesTheKeyByWhatItSends() async throws {
        let (model, layout, _) = try await macKeyboard()
        defer { model.disconnect() }
        let doNotDisturb = try #require(layout.keyboard.key(withID: "f6"))
        let plain = try #require(layout.keyboard.key(withID: "f7"))
        #expect(model.deckAccessibilityName(for: doNotDisturb) == "Do Not Disturb" && !model.isInFunctionLayer(doNotDisturb))
        model.tapModifier(.function)
        #expect(model.deckAccessibilityName(for: doNotDisturb) == "F6")
        // It looks changed, and one that sends the same as ever does not.
        #expect(model.isInFunctionLayer(doNotDisturb) && !model.isInFunctionLayer(plain))
        model.tapModifier(.function)
        #expect(model.uiState.modifiers.activeModifiers.contains(.function), "locked")
        #expect(model.deckAccessibilityName(for: doNotDisturb) == "F6")
        model.tapModifier(.function)
        #expect(model.deckAccessibilityName(for: doNotDisturb) == "Do Not Disturb")
        let escape = try #require(layout.keyboard.key(withID: "escape"))
        #expect(model.deckAccessibilityName(for: escape) == "Escape")
    }

    /// A latched modifier goes with the key and is used up by it, as for any other key.
    @Test func aLatchedModifierIsUsedUpByTheKey() async throws {
        let (model, layout, fixture) = try await macKeyboard()
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        var time = 1.0
        try tap(model, layout, id: "leftControl", time: &time)
        try tap(model, layout, id: "f3", time: &time)
        try await waitUntil { session.receivedInput.compactMap(\.key).contains { $0.key == .missionControl && $0.phase == .up } }
        try await waitUntil { session.receivedInput.compactMap(\.key).last?.key == .leftControl }
        let mission = try #require(session.receivedInput.compactMap(\.key).first { $0.key == .missionControl })
        #expect(mission.modifiers == .leftControl)
        #expect(model.uiState.modifiers.activeModifiers.isEmpty)
    }

    /// Mission Control opens once however long the key is held: a Mac toggles it on each press.
    @Test func holdingTheKeyDoesNotRepeatIt() async throws {
        let (model, layout, fixture) = try await macKeyboard()
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        let point = try #require(layout.keyFrames.first { $0.key.id == "f3" }).frame.center
        func downs() -> Int { session.receivedInput.compactMap(\.key).filter { $0.phase == .down }.count }
        model.handleTouches([TouchSample(id: 1, phase: .began, location: point, timestamp: 1)], on: .deck)
        try await waitUntil { downs() == 1 }
        // Well past the delay and several intervals of a repeating key, still held.
        try await Task.sleep(for: KeyboardState.repeatDelay + KeyboardState.repeatInterval * 10)
        #expect(downs() == 1)
        model.handleTouches([TouchSample(id: 1, phase: .ended, location: point, timestamp: 2)], on: .deck)
    }

    /// A finger kept on fn means fn for every top-row key tapped meanwhile, not just the first.
    @Test func whileFnIsHeldEachKeyIsItsFKey() async throws {
        let (model, layout, fixture) = try await macKeyboard()
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        func point(_ id: String) throws -> ViewPoint { try #require(layout.keyFrames.first { $0.key.id == id }).frame.center }
        let fn = try point("function")
        model.handleTouches([TouchSample(id: 1, phase: .began, location: fn, timestamp: 1)], on: .deck)
        var time = 1.4
        for (finger, id) in [(2, "f3"), (3, "f6")] {
            let key = try point(id)
            model.handleTouches([TouchSample(id: finger, phase: .began, location: key, timestamp: time)], on: .deck)
            model.handleTouches([TouchSample(id: finger, phase: .ended, location: key, timestamp: time + 0.05)], on: .deck)
            time += 0.2
        }
        model.handleTouches([TouchSample(id: 1, phase: .ended, location: fn, timestamp: time)], on: .deck)
        try await waitUntil { session.receivedInput.compactMap(\.key).filter { $0.key != .function }.count >= 4 }
        #expect(session.receivedInput.compactMap(\.key).map(\.key).filter { $0 != .function } == [.f3, .f3, .f6, .f6])
        #expect(model.uiState.modifiers.activeModifiers.isEmpty)
    }

    /// Lifting fn and the key together, as a quick chord does, still sends the F-key.
    @Test func fnAndTheKeyLiftedTogetherStillSendTheFKey() async throws {
        let (model, layout, fixture) = try await macKeyboard()
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        func point(_ id: String) throws -> ViewPoint { try #require(layout.keyFrames.first { $0.key.id == id }).frame.center }
        let fn = try point("function"), f3 = try point("f3"), f6 = try point("f6")
        model.handleTouches([TouchSample(id: 1, phase: .began, location: fn, timestamp: 1)], on: .deck)
        model.handleTouches([TouchSample(id: 2, phase: .began, location: f3, timestamp: 1.4)], on: .deck)
        model.handleTouches([TouchSample(id: 2, phase: .ended, location: f3, timestamp: 1.45)], on: .deck)
        model.handleTouches([TouchSample(id: 3, phase: .began, location: f6, timestamp: 1.6)], on: .deck)
        model.handleTouches([TouchSample(id: 1, phase: .ended, location: fn, timestamp: 1.65),
                             TouchSample(id: 3, phase: .ended, location: f6, timestamp: 1.65)], on: .deck)
        try await waitUntil { session.receivedInput.compactMap(\.key).filter { $0.key != .function }.count >= 4 }
        #expect(session.receivedInput.compactMap(\.key).map(\.key).filter { $0 != .function } == [.f3, .f3, .f6, .f6])
    }
}
