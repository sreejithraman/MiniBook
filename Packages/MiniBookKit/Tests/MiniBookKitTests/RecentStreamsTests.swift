// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopSimulated
import Synchronization
import Testing
@testable import MiniBookKit

/// A Mac frees its High Performance stream a moment after a session ends, and says until then
/// that another viewer has it.
@MainActor
struct RecentStreamsTests {
    private static let taken = "Another viewer is using this Mac's High Performance stream."

    private func busy() -> SimulationScenario {
        var scenario = fastScenario()
        scenario.failure = (.startingMedia, .busy(detail: Self.taken))
        return scenario
    }

    /// `scenarios` are what the connections after the first session find.
    private func fixture(_ scenarios: [SimulationScenario], clock: PausingClock) throws -> Fixture {
        var fixture = try Fixture([fastScenario()] + scenarios)
        fixture.clock = clock
        return fixture
    }

    /// The time every reopened session waits (see ``ReopeningTests``) is over then.
    private func useOnce(_ fixture: Fixture, _ clock: PausingClock) async throws {
        let first = try await fixture.connectedModel()
        #expect(first.info?.mode == .highPerformance)
        first.disconnect()
        clock.advance(by: RecentDepartures.highPerformanceHold)
    }

    @Test func reconnectingWaitsForTheStreamThisDeviceJustHeld() async throws {
        let clock = PausingClock()
        let fixture = try fixture([busy(), fastScenario()], clock: clock)
        try await useOnce(fixture, clock)
        let model = try await fixture.connectedModel()
        #expect(model.info?.mode == .highPerformance)
        #expect(model.banner == nil)
        #expect(clock.pauses == 1)
        #expect(fixture.backend.attempts == 3)
        model.disconnect()
    }

    @Test func aStreamThatStaysTakenFallsBackWithoutBlamingAnotherViewer() async throws {
        let clock = PausingClock()
        let fixture = try fixture([busy(), busy(), busy(), fastScenario(.standard)], clock: clock)
        try await useOnce(fixture, clock)
        let model = try await fixture.connectedModel()
        #expect(model.info?.mode == .standard)
        #expect(clock.pauses == 2)
        let message = try #require(model.banner?.message)
        #expect(message.contains("may still be closing your last session"))
        #expect(!message.contains("Another viewer"))
        model.disconnect()
    }

    /// The wait is for what was so at the first refusal, however long the Mac takes.
    @Test func theWaitIsNotCutShortByItsOwnLength() async throws {
        let clock = PausingClock(pauseTakes: RecentStreams.window)
        let fixture = try fixture([busy(), busy(), fastScenario()], clock: clock)
        try await useOnce(fixture, clock)
        let model = try await fixture.connectedModel()
        #expect(model.info?.mode == .highPerformance)
        #expect(clock.pauses == 2)
        model.disconnect()
    }

    @Test func anotherViewersStreamGetsNoWait() async throws {
        let clock = PausingClock()
        var fixture = try Fixture([busy(), fastScenario(.standard)])
        fixture.clock = clock
        let model = try await fixture.connectedModel()
        #expect(model.info?.mode == .standard)
        #expect(clock.pauses == 0)
        #expect(model.banner?.message.contains("Another viewer") == true)
        model.disconnect()
    }

    @Test func aSessionLongOverGetsNoWait() async throws {
        let clock = PausingClock()
        let fixture = try fixture([busy(), fastScenario(.standard)], clock: clock)
        try await useOnce(fixture, clock)
        clock.advance(by: RecentStreams.window + 1)
        let model = try await fixture.connectedModel()
        #expect(model.info?.mode == .standard)
        #expect(clock.pauses == 0)
        model.disconnect()
    }

    @Test func cancellingDuringTheWaitStopsTheAttempt() async throws {
        let clock = PausingClock(isStuck: true)
        let fixture = try fixture([busy(), fastScenario()], clock: clock)
        try await useOnce(fixture, clock)
        let model = fixture.makeModel()
        model.start()
        try await waitUntil { clock.pauses == 1 }
        model.disconnect()
        #expect(model.phase == .closed)
        try await Task.sleep(for: .milliseconds(50))
        #expect(fixture.backend.attempts == 2)
    }

    @Test func onlyTheComputerTheStreamCameFromIsWaitedFor() {
        let (streams, mac) = (RecentStreams(), UUID())
        streams.ended(with: mac, at: 100)
        #expect(streams.mayLinger(with: mac, at: 101))
        #expect(!streams.mayLinger(with: mac, at: 100 + RecentStreams.window))
        #expect(!streams.mayLinger(with: UUID(), at: 101))
    }
}

/// Real time, except that waiting for a stream takes none (or, stuck, lasts until cancelled).
private final class PausingClock: AppClock {
    private let state = Mutex<(pauses: Int, offset: Double)>((0, 0))
    private let isStuck: Bool
    /// How far ``uptime`` moves during each wait.
    private let pauseTakes: Double

    init(isStuck: Bool = false, pauseTakes: Double = 0) {
        self.isStuck = isStuck
        self.pauseTakes = pauseTakes
    }

    var pauses: Int { state.withLock { $0.pauses } }
    var now: Date { Date() }
    var uptime: Double { ProcessInfo.processInfo.systemUptime + state.withLock { $0.offset } }

    func advance(by seconds: Double) { state.withLock { $0.offset += seconds } }

    func sleep(for duration: Duration) async throws {
        guard duration == OwnStreamWait.pause else { return try await TurnClock().sleep(for: duration) }
        state.withLock { $0 = ($0.pauses + 1, $0.offset + pauseTakes) }
        if isStuck { try await Task.sleep(for: .seconds(600)) }
    }
}
