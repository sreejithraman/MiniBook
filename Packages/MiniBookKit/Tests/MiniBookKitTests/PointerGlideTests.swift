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

    private func staysPut(_ model: SessionModel) async throws -> Bool {
        let pointer = model.uiState.pointer
        try await Task.sleep(for: .milliseconds(120))
        return model.uiState.pointer == pointer && model.stageTrackpad.isIdle && model.deckTrackpad.isIdle
    }

    @Test(arguments: [SessionModel.TouchSurface.stage, .deck])
    func aFlickGoesOnByItselfAndTheComputerHearsOfEveryStep(surface: SessionModel.TouchSurface) async throws {
        let fixture = try Fixture()
        let model = try await trackpadModel(fixture)
        defer { model.disconnect() }
        flick(model, on: surface)
        let lifted = model.uiState.pointer.x
        try await waitUntil { model.uiState.pointer.x > lifted + 20 }
        try await waitUntil { model.stageTrackpad.isIdle && model.deckTrackpad.isIdle }
        #expect(fixture.backend.sessions[0].receivedInput.compactMap(\.pointer).last?.position == model.uiState.pointer)
        #expect(fixture.backend.sessions[0].receivedInput.compactMap(\.pointer).allSatisfy { $0.buttons.isEmpty })
    }

    @Test func openingTheKeyboardEndsIt() async throws {
        let model = try await trackpadModel(try Fixture())
        defer { model.disconnect() }
        flick(model)
        #expect(!model.stageTrackpad.isIdle)
        model.setInputPanel(.systemKeyboard)
        #expect(try await staysPut(model))
    }

    @Test func aLostConnectionEndsIt() async throws {
        let fixture = try Fixture()
        let model = try await trackpadModel(fixture)
        defer { model.disconnect() }
        flick(model)
        #expect(!model.stageTrackpad.isIdle)
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { model.phase != .connected }
        #expect(try await staysPut(model))
    }

    @Test func aFingerOnTheOtherTrackpadEndsIt() async throws {
        let model = try await trackpadModel(try Fixture())
        defer { model.disconnect() }
        for (surface, other) in [(SessionModel.TouchSurface.stage, SessionModel.TouchSurface.deck), (.deck, .stage)] {
            flick(model, on: surface, towards: surface == .stage ? 1 : -1)
            #expect(!model.stageTrackpad.isIdle || !model.deckTrackpad.isIdle)
            let time = ProcessInfo.processInfo.systemUptime
            model.handleTouches([TouchSample(id: 2, phase: .began, location: ViewPoint(x: 100, y: 100), timestamp: time)], on: other)
            let pointer = model.uiState.pointer
            try await Task.sleep(for: .milliseconds(60))
            #expect(model.uiState.pointer == pointer)
            model.handleTouches([TouchSample(id: 2, phase: .cancelled, location: ViewPoint(x: 100, y: 100), timestamp: time + 0.06)], on: other)
        }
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
        #expect(try await staysPut(model))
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
