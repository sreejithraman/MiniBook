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
        #expect(mac.showsSystemRow)
        #expect(layout.keyboard == .ansiWithSystemRow)

        var omarchy = fastScenario()
        omarchy.desktopEnvironment = .hyprland
        let (linux, _, _) = try await macKeyboard(kind: .omarchy, scenario: omarchy)
        defer { linux.disconnect() }
        #expect(!linux.showsSystemRow)

        // A Mac known as one, but reached through a VNC server that is not its own Screen Sharing,
        // keeps plain F-keys: that server has no Mission Control key.
        var plainVNC = fastScenario()
        plainVNC.takesMacKeys = false
        let (other, otherLayout, _) = try await macKeyboard(kind: .macBook, scenario: plainVNC)
        defer { other.disconnect() }
        #expect(!other.showsSystemRow)
        #expect(otherLayout.keyboard == .ansi)

        // What makes the row is the Mac's server, not what the computer was saved as.
        let (unsaved, _, _) = try await macKeyboard(kind: nil)
        defer { unsaved.disconnect() }
        #expect(unsaved.showsSystemRow)

        // Without sealed input there are no Mac key codes, so no Dictation or Do Not Disturb key.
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
        model.handleTouches([TouchSample(id: 1, phase: .began, location: point, timestamp: 1)], on: .deck)
        try await Task.sleep(for: .milliseconds(700))
        model.handleTouches([TouchSample(id: 1, phase: .ended, location: point, timestamp: 1.7)], on: .deck)
        try await Task.sleep(for: .milliseconds(100))
        #expect(session.receivedInput.compactMap(\.key).filter { $0.phase == .down }.count == 1)
    }
}
