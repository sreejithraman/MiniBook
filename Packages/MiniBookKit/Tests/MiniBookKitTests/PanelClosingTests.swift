// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopInteraction
import RemoteDesktopSimulated
import Testing
@testable import MiniBookKit

/// A keyboard or trackpad that is closed or replaced, with fingers on it.
@MainActor @Suite struct PanelClosingTests {
    private static let size = ViewSize(width: 820, height: 358)

    /// `docked`: folded like a laptop, where the keyboard has the lower pane.
    private func keyboard(docked: Bool = false, closing: Duration? = nil) async throws -> (SessionModel, DeckLayout, SimulatedSession) {
        var fixture = try Fixture([fastScenario()])
        fixture.kind = .macBook
        fixture.panelClosingTime = closing
        let model = try await fixture.connectedModel()
        if docked { model.setDeckDocked(true) } else { model.setLargeScreen(.pad) }
        model.setDeckPage(.keyboard)
        #expect(model.uiState.deckSurface == .keyboard)
        let layout = DeckLayout(in: Self.size, docked: docked, systemKeys: model.systemKeys)
        model.setDeckLayout(layout, showsKeys: true)
        return (model, layout, fixture.backend.sessions[0])
    }

    private func touch(_ model: SessionModel, _ phase: TouchSample.Phase, _ point: ViewPoint, finger: Int = 1, at time: Double, panel: DeckSurface = .keyboard) {
        model.handleTouches([TouchSample(id: finger, phase: phase, location: point, timestamp: time)], on: .deck, hitTested: true, panel: panel)
    }

    private func key(_ id: String, in layout: DeckLayout) throws -> ViewPoint { try #require(layout.keyFrames.first { $0.key.id == id }).frame.center }
    private func keys(_ session: SimulatedSession, _ phase: KeyEvent.Phase) -> [KeyCode] {
        session.receivedInput.compactMap(\.key).filter { $0.phase == phase }.compactMap(\.key)
    }

    /// Longer than a held key takes to repeat.
    private func wait() async throws { try await Task.sleep(for: KeyboardState.repeatDelay + KeyboardState.repeatInterval * 8) }

    @Test(arguments: ["a", "leftShift", "leftCommand", "function"])
    func aFingerThatLandsOnAClosedKeyboardSendsNothing(id: String) async throws {
        let (model, layout, session) = try await keyboard()
        defer { model.disconnect() }
        let point = try key(id, in: layout)
        model.setInputPanel(.hidden)
        touch(model, .began, point, at: 1)
        try await wait()
        #expect(keys(session, .down).isEmpty)
        #expect(model.uiState.deckPressedKeys.isEmpty)
        touch(model, .ended, point, at: 2)
        try await wait()
        #expect(session.receivedInput.compactMap(\.key).isEmpty)
        #expect(model.uiState.modifiers.activeModifiers.isEmpty)
    }

    /// Nor is a finger that was there before, and lifts after it, a tap.
    @Test func aFingerThatLiftsFromAClosedKeyboardSendsNothing() async throws {
        let (model, layout, session) = try await keyboard()
        defer { model.disconnect() }
        let point = try key("a", in: layout)
        touch(model, .began, point, at: 1)
        model.setInputPanel(.hidden)
        touch(model, .ended, point, at: 1.1)
        try await wait()
        #expect(session.receivedInput.compactMap(\.key).isEmpty)
    }

    /// Open again at once, it takes the first key, whatever became of the finger that came too late.
    @Test(arguments: [true, false])
    func theFirstKeyWorksAfterAQuickReopening(oneWasLate: Bool) async throws {
        let (model, layout, session) = try await keyboard()
        defer { model.disconnect() }
        let late = try key("a", in: layout), first = try key("b", in: layout)
        model.setInputPanel(.hidden)
        if oneWasLate { touch(model, .began, late, at: 1) }
        model.setDeckPage(.keyboard)
        touch(model, .began, first, finger: 2, at: 1.05)
        touch(model, .ended, first, finger: 2, at: 1.1)
        try await waitUntil { keys(session, .up) == [.b] }
        if oneWasLate { touch(model, .ended, late, at: 1.2) }
        try await wait()
        #expect(keys(session, .down) == [.b] && keys(session, .up) == [.b])
    }

    /// Whatever takes the keyboard away, folded like a laptop or not.
    @Test(arguments: [true, false], ["a", "leftShift", "leftCommand"])
    func aKeyGoesUpWithTheViewItsFingerIsOn(docked: Bool, id: String) async throws {
        let (model, layout, session) = try await keyboard(docked: docked)
        defer { model.disconnect() }
        touch(model, .began, try key(id, in: layout), at: 1)
        try await waitUntil { keys(session, .down).count >= 1 }
        let held = try #require(keys(session, .down).first)
        model.deckWentAway(with: [1])
        try await waitUntil { keys(session, .up) == [held] }
        let downs = keys(session, .down).count
        try await wait()
        #expect(keys(session, .down).count == downs, "it went on repeating")
        #expect(model.uiState.deckPressedKeys.isEmpty && model.uiState.modifiers.activeModifiers.isEmpty)
    }

    /// The next keyboard is there before the last one has gone.
    @Test func aViewThatGoesLeavesTheNextOnesFingersAlone() async throws {
        let (model, layout, session) = try await keyboard()
        defer { model.disconnect() }
        touch(model, .began, try key("a", in: layout), finger: 1, at: 1)
        try await waitUntil { keys(session, .down).contains(.a) }
        touch(model, .began, try key("leftShift", in: layout), finger: 2, at: 1)
        try await waitUntil { keys(session, .down).contains(.leftShift) }
        model.deckWentAway(with: [1])
        try await waitUntil { keys(session, .up) == [.a] }
        try await wait()
        #expect(keys(session, .up) == [.a])
        touch(model, .ended, try key("leftShift", in: layout), finger: 2, at: 3)
        try await waitUntil { keys(session, .up) == [.a, .leftShift] }
    }

    /// Turning the device can put the row of apps in the place of the keyboard's top row.
    @Test func aKeyHeldInATopRowThatGoesComesUpOnce() async throws {
        let (model, layout, session) = try await keyboard()
        defer { model.disconnect() }
        let point = try key("escape", in: layout)
        touch(model, .began, point, at: 1)
        try await waitUntil { keys(session, .down).contains(.escape) }
        let without = DeckLayout(in: Self.size, functionRow: false, systemKeys: model.systemKeys)
        #expect(!without.keyFrames.contains { $0.key.id == "escape" })
        model.setDeckLayout(without, showsKeys: true)
        touch(model, .ended, point, at: 2)
        try await waitUntil { keys(session, .up) == [.escape] }
        let downs = keys(session, .down).count
        try await wait()
        #expect(keys(session, .up) == [.escape] && keys(session, .down).count == downs)
        #expect(model.uiState.deckPressedKeys.isEmpty)
    }

    /// The keys say what they send with fn only as long as it is held.
    @Test func theFunctionLabelsGoWithTheViewFnIsHeldOn() async throws {
        let (model, layout, _) = try await keyboard()
        defer { model.disconnect() }
        #expect(!model.showsFunctionLayer)
        touch(model, .began, try key("function", in: layout), at: 1)
        #expect(model.showsFunctionLayer)
        model.deckWentAway(with: [1])
        #expect(!model.showsFunctionLayer)
        try await wait()
        #expect(!model.showsFunctionLayer)
    }

    /// What was let go of as the keyboard closed is not let go of again.
    @Test func aKeyGoesUpOnce() async throws {
        let (model, layout, session) = try await keyboard()
        defer { model.disconnect() }
        touch(model, .began, try key("a", in: layout), at: 1)
        try await waitUntil { !keys(session, .down).isEmpty }
        model.setInputPanel(.hidden)
        model.deckWentAway(with: [1])
        try await wait()
        #expect(keys(session, .up) == [.a])
    }

    @Test(arguments: [true, false])
    func aTrackpadThatGoesLetsGoOfTheButtonAndClicksNothing(isDragging: Bool) async throws {
        let (model, _, session) = try await keyboard()
        defer { model.disconnect() }
        model.setDeckPage(.trackpad)
        model.setDeckLayout(DeckLayout(in: Self.size), showsKeys: false)
        let point = ViewPoint(x: 300, y: 180)
        func buttons() -> [PointerButtons] { session.receivedInput.compactMap(\.pointer).map(\.buttons) }
        if isDragging {
            touch(model, .began, point, at: 1, panel: .trackpad)
            touch(model, .ended, point, at: 1.05, panel: .trackpad)
            touch(model, .began, point, finger: 2, at: 1.15, panel: .trackpad)
            for step in 1...6 { touch(model, .moved, ViewPoint(x: 300 + Double(step) * 12, y: 180), finger: 2, at: 1.15 + Double(step) * 0.02, panel: .trackpad) }
            try await waitUntil { buttons().last == .primary }
        } else {
            touch(model, .began, point, finger: 2, at: 1, panel: .trackpad)
        }
        let presses = buttons().filter { !$0.isEmpty }.count
        model.deckWentAway(with: [2])
        try await wait()
        #expect(buttons().last?.isEmpty != false)
        #expect(buttons().filter { !$0.isEmpty }.count == presses)
    }

    /// For UI tests, which touch it there.
    @Test func aPanelThatClosesLateIsClosedAllTheSame() async throws {
        let (model, layout, session) = try await keyboard(closing: .milliseconds(300))
        defer { model.disconnect() }
        model.setInputPanel(.hidden)
        #expect(model.uiState.deckSurface == .keyboard && model.uiState.inputPanel == .hidden)
        touch(model, .began, try key("a", in: layout), at: 1)
        try await waitUntil { model.uiState.deckSurface == nil }
        #expect(session.receivedInput.compactMap(\.key).isEmpty)
    }

    @Test func onlySimulatedComputersHavePanelsThatCloseLate() {
        #expect(LaunchOptions(arguments: ["-MiniBookPanelsCloseLate"]).panelClosingTime == nil)
        #expect(LaunchOptions(arguments: ["-MiniBookScenario", "hp", "-MiniBookPanelsCloseLate"]).panelClosingTime != nil)
        #expect(LaunchOptions(arguments: ["-MiniBookScenario", "hp"]).panelClosingTime == nil)
    }
}
