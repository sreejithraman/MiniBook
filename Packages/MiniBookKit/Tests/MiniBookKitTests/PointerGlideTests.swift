// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopInteraction
import RemoteDesktopSimulated
import Testing
@testable import MiniBookKit

/// A flick that sends the pointer gliding, and what else in a session ends it.
@MainActor
@Suite struct PointerGlideTests {
    private func trackpadModel(_ fixture: Fixture) async throws -> SessionModel {
        let model = try await fixture.connectedModel()
        model.setInputMode(.trackpad)
        return model
    }

    private func presses(_ fixture: Fixture) -> Int {
        let buttons = fixture.backend.sessions[0].receivedInput.compactMap(\.pointer).map(\.buttons)
        return zip([[]] + buttons, buttons).count { $0.isEmpty && !$1.isEmpty }
    }

    /// Ends now: the pointer goes on from here by the session's own timer.
    private func flick(_ model: SessionModel, on surface: SessionModel.TouchSurface = .stage, towards direction: Double = 1) {
        let now = ProcessInfo.processInfo.systemUptime
        func finger(_ phase: TouchSample.Phase, _ step: Int) {
            model.handleTouches([TouchSample(id: 1, phase: phase, location: ViewPoint(x: 150 + direction * 8 * Double(step), y: 100),
                                             timestamp: now + Double(step - 5) * 0.01)], on: surface)
        }
        finger(.began, 0)
        for step in 1...5 { finger(.moved, step) }
        finger(.ended, 5)
    }

    private func hasStopped(_ model: SessionModel) -> Bool { model.stageTrackpad.isIdle && model.deckTrackpad.isIdle }

    @Test(arguments: [SessionModel.TouchSurface.stage, .deck])
    func aFlickGoesOnByItselfAndTheComputerHearsOfEveryStep(surface: SessionModel.TouchSurface) async throws {
        let fixture = try Fixture()
        let model = try await trackpadModel(fixture)
        defer { model.disconnect() }
        flick(model, on: surface)
        let lifted = model.uiState.pointer.x
        try await waitUntil { model.uiState.pointer.x > lifted + 20 }
        try await waitUntil { hasStopped(model) }
        #expect(fixture.backend.sessions[0].receivedInput.compactMap(\.pointer).last?.position == model.uiState.pointer)
        #expect(fixture.backend.sessions[0].receivedInput.compactMap(\.pointer).allSatisfy { $0.buttons.isEmpty })
    }

    @Test(arguments: [SessionModel.TouchSurface.stage, .deck])
    func aFlickCannotMoveHyprlandsFocusWhileTextIsBeingComposed(surface: SessionModel.TouchSurface) async throws {
        var scenario = fastScenario()
        scenario.desktopEnvironment = .hyprland
        let fixture = try Fixture([scenario])
        let model = try await trackpadModel(fixture)
        defer { model.disconnect() }
        flick(model, on: surface)
        #expect(!hasStopped(model))
        let revision = model.inputRevision
        model.beginComposingText()
        var marked = "かな"
        model.takeMarkedText = {
            defer { marked = "" }
            return marked
        }
        try await waitUntil { hasStopped(model) }
        #expect(model.inputRevision == revision && marked == "かな")
    }

    @Test(arguments: [SessionModel.TouchSurface.stage, .deck])
    func aShortcutStopsThePointerAndStaysDownForItsWholePress(surface: SessionModel.TouchSurface) async throws {
        let clock = StillClock(runs: true) { $0 == Shortcut.holdDuration ? .held : .usual }
        var fixture = try Fixture()
        fixture.clock = clock
        let model = try await trackpadModel(fixture)
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        let copy = try #require(ShortcutCatalog.shortcut(withID: "editing.copy"))
        flick(model, on: surface)
        let lifted = model.uiState.pointer
        #expect(model.perform(copy))
        try await waitUntil { hasStopped(model) }
        #expect(model.uiState.pointer == lifted)
        try #require(session.receivedInput.compactMap(\.key).map(\.phase) == [.down, .down])
        try await clock.runOut(Shortcut.holdDuration)
        try await waitUntil { session.receivedInput.compactMap(\.key).count == 4 }
        #expect(session.receivedInput.compactMap(\.key) == copy.events.compactMap(\.key))
    }

    @Test(arguments: [false, true]) func theFirstDeleteStopsAnEarlierFlick(onMonitor: Bool) async throws {
        var scenario = fastScenario()
        scenario.desktopEnvironment = .hyprland
        let fixture = try Fixture([scenario])
        let model = try await trackpadModel(fixture)
        defer { model.disconnect() }
        if onMonitor {
            model.externalScreenChanged(ExternalScreen(size: ViewSize(width: 1920, height: 1080), scale: 1), preferredMode: .externalOnly)
        }
        model.setInputPanel(.systemKeyboard)
        flick(model)
        #expect(!hasStopped(model))
        let session = fixture.backend.sessions[0]
        let before = session.receivedInput.count
        model.deleteBackward()
        try await waitUntil { hasStopped(model) }
        model.deleteBackward()
        let sent = session.receivedInput.dropFirst(before)
        #expect(sent.compactMap(\.pointer).isEmpty)
        #expect(sent.compactMap(\.key).map(\.phase) == [.down, .up, .down, .up])
    }

    @Test func openingTheKeyboardEndsIt() async throws {
        let model = try await trackpadModel(try Fixture())
        defer { model.disconnect() }
        flick(model)
        #expect(!model.stageTrackpad.isIdle)
        model.setInputPanel(.systemKeyboard)
        #expect(hasStopped(model))
    }

    @Test func theKeyboardComingBackInTheTrackpadsPlaceEndsIt() async throws {
        let model = try await trackpadModel(try Fixture())
        defer { model.disconnect() }
        model.setInputPanel(.systemKeyboard)
        model.setTrackpadInKeyboard(true)
        flick(model, on: .deck)
        #expect(!model.deckTrackpad.isIdle)
        model.setTrackpadInKeyboard(false)
        #expect(hasStopped(model))
    }

    @Test func aLostConnectionEndsIt() async throws {
        let fixture = try Fixture()
        let model = try await trackpadModel(fixture)
        defer { model.disconnect() }
        flick(model)
        #expect(!model.stageTrackpad.isIdle)
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { model.phase != .connected }
        #expect(hasStopped(model))
    }

    @Test(arguments: [(SessionModel.TouchSurface.stage, SessionModel.TouchSurface.deck), (.deck, .stage)])
    func aTapOnTheOtherTrackpadEndsItWithoutAClick(surface: SessionModel.TouchSurface, other: SessionModel.TouchSurface) async throws {
        let fixture = try Fixture()
        let model = try await trackpadModel(fixture)
        defer { model.disconnect() }
        let time = ProcessInfo.processInfo.systemUptime
        func tap(at time: Double) {
            for (phase, delay) in [(TouchSample.Phase.began, 0.0), (.ended, 0.06)] {
                model.handleTouches([TouchSample(id: 2, phase: phase, location: ViewPoint(x: 100, y: 100), timestamp: time + delay)], on: other)
            }
        }
        flick(model, on: surface)
        #expect(!hasStopped(model))
        tap(at: time)
        #expect(hasStopped(model))
        // They go out in order, so the next tap's click shows that this one had none.
        tap(at: time + 1)
        try await waitUntil { presses(fixture) > 0 }
        #expect(presses(fixture) == 1)
    }

    /// The monitor's display is the one it glides on, up to its edge, and unplugging the monitor ends it.
    @Test func itGlidesOnAMonitorUntilThatIsUnplugged() async throws {
        let model = try await trackpadModel(try Fixture())
        defer { model.disconnect() }
        model.externalScreenChanged(ExternalScreen(size: ViewSize(width: 1920, height: 1080), scale: 1), preferredMode: .externalOnly)
        flick(model)
        let lifted = model.uiState.pointer.x
        try await waitUntil { model.uiState.pointer.x > lifted }
        flick(model, towards: -1)
        #expect(!model.deckTrackpad.isIdle)
        model.externalScreenDisconnected()
        #expect(hasStopped(model))
    }

    @Test func onlyAMomentumOfOnesOwnIsSaved() throws {
        let fixture = try Fixture(), key = "input.pointerMomentum"
        var preferences = SessionPreferences(defaults: fixture.defaults)
        #expect(preferences.pointerMomentum == SessionPreferences.defaultPointerMomentum)
        preferences.save(to: fixture.defaults)
        #expect(fixture.defaults.object(forKey: key) == nil, "a later version can still change the default")
        preferences.pointerMomentum = 0
        preferences.save(to: fixture.defaults)
        #expect(SessionPreferences(defaults: fixture.defaults).pointerMomentum == 0)
        preferences.pointerMomentum = SessionPreferences.defaultPointerMomentum
        preferences.save(to: fixture.defaults)
        #expect(fixture.defaults.object(forKey: key) == nil)
    }
}
