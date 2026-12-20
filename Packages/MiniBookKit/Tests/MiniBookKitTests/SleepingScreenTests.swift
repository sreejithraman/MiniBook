// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopSimulated
import Testing
@testable import MiniBookKit

@Suite struct SleepingScreenTests {
    private struct Outcome: Equatable {
        var woken: [Double] = []
        var reported: Double?
    }

    /// When the screen is woken and when it is reported, looking every quarter of a second.
    private func play(_ screen: inout SleepingScreen, from start: Double, to end: Double, isDark: Bool) -> Outcome {
        var outcome = Outcome()
        for time in stride(from: start, to: end, by: 0.25) {
            if screen.note(isDark: isDark, at: time) { outcome.woken.append(time) }
            if screen.isReported, outcome.reported == nil { outcome.reported = time }
        }
        return outcome
    }

    @Test func aScreenFoundBlackIsWokenOnceAndThenReported() {
        var screen = SleepingScreen()
        screen.userArrived(at: 100)
        #expect(play(&screen, from: 100, to: 130, isDark: true) == Outcome(woken: [100.5], reported: 105.5))
    }

    @Test func aScreenThatGoesBlackLaterIsOnlyReported() {
        var screen = SleepingScreen()
        screen.userArrived(at: 0)
        #expect(play(&screen, from: 0, to: 60, isDark: false) == Outcome())
        #expect(play(&screen, from: 60, to: 90, isDark: true) == Outcome(reported: 62))
        #expect(play(&screen, from: 90, to: 91, isDark: false) == Outcome())
        #expect(!screen.isReported)
    }

    /// Omarchy's lock screen goes dark five seconds after it was lit.
    @Test func aScreenThatGoesBlackSoonAfterArrivingIsWokenOnce() {
        var screen = SleepingScreen()
        screen.userArrived(at: 0)
        #expect(play(&screen, from: 0, to: 5, isDark: false) == Outcome())
        #expect(play(&screen, from: 5, to: 6, isDark: true) == Outcome(woken: [5.5]))
        #expect(play(&screen, from: 6, to: 11, isDark: false) == Outcome())
        #expect(play(&screen, from: 11, to: 20, isDark: true) == Outcome(reported: 13))
    }

    @Test func anAnswerIsAllThatIsSentAndCanBeGivenAgain() {
        var screen = SleepingScreen()
        screen.userArrived(at: 0)
        screen.userAnswered(at: 0)
        #expect(play(&screen, from: 0, to: 60, isDark: true) == Outcome(reported: 10))
        // Having shown something, it can fall asleep again.
        _ = play(&screen, from: 60, to: 61, isDark: false)
        #expect(play(&screen, from: 61, to: 70, isDark: true) == Outcome(reported: 63))
    }

    @Test func comingBackWakesItAgain() {
        var screen = SleepingScreen()
        screen.userArrived(at: 0)
        #expect(play(&screen, from: 0, to: 30, isDark: true).woken.count == 1)
        screen.userArrived(at: 30)
        #expect(!screen.isReported)
        #expect(play(&screen, from: 30, to: 60, isDark: true).woken == [30.5])
    }
}

@MainActor
@Suite struct SleepingScreenSessionTests {
    private static func fixture(sleepsAfter: Duration, desktop: DesktopEnvironment? = .hyprland) throws -> Fixture {
        var scenario = fastScenario()
        scenario.frameRate = 20
        scenario.desktopEnvironment = desktop
        scenario.displaysSleepAfter = sleepsAfter
        return try Fixture([scenario])
    }

    private static func shifts(_ session: SimulatedSession) -> [KeyEvent.Phase] {
        session.receivedInput.compactMap(\.key).filter { $0.key == .leftShift }.map(\.phase)
    }

    @Test func connectingWakesASleepingScreen() async throws {
        let fixture = try Self.fixture(sleepsAfter: .seconds(600))
        let model = try await fixture.connectedModel()
        let session = fixture.backend.sessions[0]
        try await waitUntil { Self.shifts(session) == [.down, .up] }
        let renderer = model.renderer
        #expect(renderer.hasFrame)
        try await waitUntil { () async -> Bool in await !renderer.showsOnlyBlack() }
        #expect(!model.isRemoteScreenAsleep)
        model.disconnect()
    }

    /// The simulated screen is black again as soon as the key that woke it is dealt with.
    @Test func aScreenThatGoesBackToSleepIsReportedAndCanBeWoken() async throws {
        let fixture = try Self.fixture(sleepsAfter: .zero)
        let model = try await fixture.connectedModel()
        let session = fixture.backend.sessions[0]
        try await waitUntil(timeout: .seconds(10)) { model.isRemoteScreenAsleep }
        #expect(Self.shifts(session) == [.down, .up])
        model.wakeRemoteScreen()
        #expect(!model.isRemoteScreenAsleep)
        try await waitUntil { Self.shifts(session) == [.down, .up, .down, .up] }
        model.disconnect()
        #expect(!model.isRemoteScreenAsleep)
    }

    @Test func comingBackToTheAppWakesTheScreenAgain() async throws {
        let fixture = try Self.fixture(sleepsAfter: .zero)
        let model = try await fixture.connectedModel()
        let session = fixture.backend.sessions[0]
        try await waitUntil { Self.shifts(session) == [.down, .up] }
        model.sceneDidEnterBackground()
        model.sceneWillEnterForeground()
        try await waitUntil { Self.shifts(session) == [.down, .up, .down, .up] }
        model.disconnect()
    }

    @Test func aReconnectIsNoReasonToWakeTheScreen() async throws {
        let fixture = try Self.fixture(sleepsAfter: .zero)
        let model = try await fixture.connectedModel()
        let first = fixture.backend.sessions[0]
        try await waitUntil { Self.shifts(first) == [.down, .up] }
        first.simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { fixture.backend.sessions.count == 2 && model.phase == .connected && model.hasFirstFrame }
        try await waitUntil(timeout: .seconds(10)) { model.isRemoteScreenAsleep }
        #expect(Self.shifts(fixture.backend.sessions[1]).isEmpty)
        model.disconnect()
    }

    /// Letting go of a Shift the user latched would turn their next shortcut into another one.
    @Test func wakingLeavesALatchedShiftDown() async throws {
        let fixture = try Self.fixture(sleepsAfter: .seconds(600))
        let model = try await fixture.connectedModel()
        let session = fixture.backend.sessions[0]
        try await waitUntil { Self.shifts(session) == [.down, .up] }
        model.tapModifier(.shift)
        model.wakeRemoteScreen()
        try await waitUntil { session.receivedInput.compactMap(\.key).contains { $0.key == .rightShift && $0.phase == .up } }
        #expect(Self.shifts(session) == [.down, .up, .down])
        model.disconnect()
    }

    @Test func aBlackPictureOfAnotherDesktopIsLeftAlone() async throws {
        let fixture = try Self.fixture(sleepsAfter: .zero, desktop: nil)
        let model = try await fixture.connectedModel()
        let session = fixture.backend.sessions[0]
        let renderer = model.renderer
        try await waitUntil { () async -> Bool in await renderer.showsOnlyBlack() }
        try await Task.sleep(for: .seconds(1))
        #expect(Self.shifts(session).isEmpty)
        model.disconnect()
    }
}
