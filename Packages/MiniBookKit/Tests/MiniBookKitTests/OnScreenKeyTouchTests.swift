// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopInteraction
import RemoteDesktopSimulated
import Testing
@testable import MiniBookKit

/// Fingers on the on-screen keys, wherever those are.
@MainActor @Suite struct OnScreenKeyTouchTests {
    enum Place: CaseIterable { case deck, toolbar }

    @MainActor private struct Rig {
        let model: SessionModel
        let session: SimulatedSession
        let clock = StillClock(runs: true) { _ in .usual }
        let layout = DeckLayout(keysIn: ViewSize(width: 800, height: 300), trackpad: .below, functionRow: true)
        private let start: Double

        /// Time stands still.
        init(omarchy: Bool = false) async throws {
            var scenario = fastScenario()
            if omarchy { scenario.desktopEnvironment = .hyprland }
            var fixture = try Fixture([scenario])
            fixture.clock = clock
            model = try await fixture.connectedModel()
            session = fixture.backend.sessions[0]
            clock.stop()
            start = clock.uptime
            model.setDeckLayout(layout, showsKeys: true)
            model.setPasswordEntryPresented(true)
            model.setPasswordEntryPresented(false)
        }

        /// On to `time`, in milliseconds.
        func at(_ time: Double) { clock.advance(by: .seconds(start + time / 1000 - clock.uptime)) }

        func touch(_ key: KeyCode, _ phase: TouchSample.Phase, on place: Place = .deck, by offset: Double = 0) throws {
            guard place == .deck else { return model.touchAccessoryKey(key, phase) }
            let frame = try #require(layout.keyFrames.first { $0.key.key == key }).frame
            touch(ViewPoint(x: frame.midX + offset, y: frame.midY), phase, finger: Int(key.rawValue))
        }

        func touchTrackpad(_ phase: TouchSample.Phase) throws {
            let pad = try #require(layout.trackpadRegions.last)
            touch(ViewPoint(x: pad.midX, y: pad.midY), phase, finger: 1000)
        }

        private func touch(_ point: ViewPoint, _ phase: TouchSample.Phase, finger: Int) {
            model.handleTouches([TouchSample(id: finger, phase: phase, location: point, timestamp: clock.uptime)], on: .deck, hitTested: true)
        }

        var keys: [KeyEvent] { session.receivedInput.compactMap(\.key) }
        var isPressed: Bool { !model.uiState.deckPressedKeys.isEmpty }
        var isAtRest: Bool { !model.hasHeldKeys && model.uiState.modifiers.isEmpty && !isPressed }
    }

    @Test(arguments: Place.allCases, [(499.0, false), (501.0, true)]) func aKeyGoesByItsFirstContact(on place: Place, landing: (Double, Bool)) async throws {
        let (time, counts) = landing
        let rig = try await Rig()
        defer { rig.model.disconnect() }
        rig.at(time)
        try rig.touch(.tab, .began, on: place)
        #expect(rig.isPressed == counts)
        rig.at(600)
        try rig.touch(.tab, .ended, on: place)
        #expect(rig.keys.map(\.phase) == (counts ? [.down, .up] : []) && rig.isAtRest)
    }

    /// It neither repeats nor slides off to the trackpad.
    @Test func anIgnoredKeyStaysIgnored() async throws {
        let rig = try await Rig(), model = rig.model
        defer { model.disconnect() }
        let count = rig.session.receivedInput.count
        try rig.touch(.a, .began)
        rig.at(1100)
        for offset in [40.0, 90, 160] { try rig.touch(.a, .moved, by: offset) }
        #expect(model.uiState.deckTrackpadGrowth == 0 && !rig.isPressed)
        try rig.touch(.a, .ended, by: 160)
        #expect(rig.session.receivedInput.count == count && !model.hasHeldKeys)
    }

    @Test(arguments: Place.allCases) func aModifierLiftedAloneLeavesTheNextKeyPlain(on place: Place) async throws {
        let rig = try await Rig()
        defer { rig.model.disconnect() }
        try rig.touch(.leftShift, .began, on: place)
        #expect(!rig.isPressed)
        rig.at(499)
        try rig.touch(.leftShift, .ended, on: place)
        rig.at(1500)
        try rig.touch(.tab, .began)
        try rig.touch(.tab, .ended)
        #expect(rig.keys.allSatisfy { $0.key == .tab && $0.modifiers.isEmpty } && rig.keys.count == 2 && rig.isAtRest)
    }

    @Test(arguments: Place.allCases, [0.0, 450]) func aModifierThatStaysDownGoesWithTheNextKey(on place: Place, landing: Double) async throws {
        let rig = try await Rig(), model = rig.model
        defer { model.disconnect() }
        rig.at(landing)
        try rig.touch(.leftCommand, .began, on: place)
        rig.at(499)
        #expect(!rig.isPressed && rig.keys.isEmpty)
        rig.at(501)
        try await waitUntil { rig.keys.count == 1 }
        #expect(rig.keys[0].key == .leftCommand && rig.keys[0].phase == .down && rig.isPressed)
        try rig.touch(.c, .began)
        try rig.touch(.c, .ended)
        try rig.touch(.leftCommand, .ended, on: place)
        #expect(try #require(rig.keys.first { $0.key == .c }).modifiers.contains(.leftCommand) && rig.isAtRest)
    }

    /// Whichever finger lifts first.
    @Test(arguments: Place.allCases, [false, true]) func aModifierGoesWithAClick(on place: Place, liftsFirst: Bool) async throws {
        let rig = try await Rig()
        defer { rig.model.disconnect() }
        rig.at(450)
        try rig.touch(.leftShift, .began, on: place)
        rig.at(520)
        try rig.touchTrackpad(.began)
        rig.at(550)
        if liftsFirst { try rig.touch(.leftShift, .ended, on: place) } else { try rig.touchTrackpad(.ended) }
        rig.at(580)
        if liftsFirst { try rig.touchTrackpad(.ended) } else { try rig.touch(.leftShift, .ended, on: place) }
        try await waitUntil {
            rig.clock.advance(by: .milliseconds(5))
            return rig.session.receivedInput.contains { $0.pointer?.buttons == .primary } && rig.isAtRest
        }
        let input = rig.session.receivedInput
        let down = try #require(input.firstIndex { $0.key?.phase == .down }), up = try #require(input.firstIndex { $0.key?.phase == .up })
        #expect((down..<up).contains(try #require(input.firstIndex { $0.pointer?.buttons == .primary })))
    }

    /// Omarchy's menu key is where a Mac has another Command, and does something by itself.
    @Test(arguments: [false, true]) func theOmarchyMenuKeyIsNotHeld(omarchy: Bool) async throws {
        let rig = try await Rig(omarchy: omarchy)
        defer { rig.model.disconnect() }
        rig.at(100)
        try rig.touch(.rightCommand, .began)
        rig.at(1000)
        // Settles what is due.
        try rig.touch(.tab, .began)
        try rig.touch(.tab, .ended)
        #expect(rig.keys.contains { $0.key == .rightCommand } == !omarchy && !rig.keys.contains { $0.key == .space })
        try rig.touch(.rightCommand, .ended)
        #expect(rig.isAtRest)
        let count = rig.keys.count
        try rig.touch(.rightCommand, .began)
        try rig.touch(.rightCommand, .ended)
        #expect(omarchy ? rig.keys.count > count : !rig.model.uiState.modifiers.isEmpty, "a tap is as ever")
    }

    /// Whatever else is on the toolbar doesn't.
    @Test func keysThatArePlainButtonsFollowTheOthers() async throws {
        let rig = try await Rig(), model = rig.model
        defer { model.disconnect() }
        let keys: [SessionCommand] = [.key(.returnOrEnter), .key(.escape), .key(.capsLock), .modifier(.shift)]
        rig.at(499)
        #expect(!keys.contains(where: model.mayPress) && model.mayPress(.omarchy(.menu)) && model.mayPress(.paste))
        rig.at(501)
        #expect(keys.allSatisfy(model.mayPress))
        model.setPasswordEntryPresented(true)
        #expect(!keys.contains(where: model.mayPress))
    }

    @Test func aClickFromElsewhereLeavesAModifierAlone() async throws {
        let rig = try await Rig(), model = rig.model
        defer { model.disconnect() }
        try rig.touch(.leftShift, .began)
        rig.at(499)
        model.pointerButtons(.primary, at: ViewPoint(x: 100, y: 75))
        model.pointerButtons([], at: ViewPoint(x: 100, y: 75))
        #expect(rig.keys.isEmpty && rig.isAtRest)
        try rig.touch(.leftShift, .cancelled)
        rig.at(1000)
        #expect(rig.keys.isEmpty && rig.isAtRest)
    }

    @Test func aReleasedModifierDoesNotComeBack() async throws {
        let rig = try await Rig(), model = rig.model
        defer { model.disconnect() }
        rig.at(600)
        try rig.touch(.leftShift, .began)
        rig.at(1000)
        try await waitUntil { model.hasHeldKeys }
        model.setPasswordEntryPresented(true)
        #expect(!model.hasHeldKeys && rig.keys.last?.phase == .up)
        try rig.touch(.leftShift, .ended)
        model.setPasswordEntryPresented(false)
        rig.at(1600)
        try rig.touch(.a, .began)
        try rig.touch(.a, .ended)
        #expect(rig.keys.first { $0.key == .a }?.modifiers.hasShift == false && !model.hasHeldKeys)
    }
}
