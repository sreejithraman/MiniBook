// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopSimulated
import RemoteDesktopTransport
import Synchronization
import Testing
@testable import MiniBookKit

/// A Mac throws out whoever connects just after its last viewer has left, and then lets nobody in for
/// 8 seconds.
@MainActor
struct ReopeningTests {
    private nonisolated static let hold = Duration.seconds(RecentDepartures.hold)
    private nonisolated static let highPerformanceHold = Duration.seconds(RecentDepartures.highPerformanceHold)
    private nonisolated static let closing = SessionPhase.connecting(.closingLastSession)
    private nonisolated static let closed = ConnectionFailure.closed(host: "test.local")

    /// The waits looked at here are the test's to end.
    private let clock = StillClock { [hold, highPerformanceHold, RecentDepartures.block].contains($0) ? .held : .usual }

    private func ending(in failure: ConnectionFailure, at phase: ConnectionPhase = .authenticating) -> SimulationScenario {
        var scenario = fastScenario(.standard)
        scenario.failure = (phase, failure)
        return scenario
    }

    /// `scenarios` are what the connections after the first session find.
    private func fixture(first: SimulationScenario = fastScenario(.standard), _ scenarios: [SimulationScenario] = [fastScenario(.standard)]) throws -> Fixture {
        var fixture = try Fixture([first] + scenarios)
        fixture.clock = clock
        return fixture
    }

    /// A session, and then another with the same Mac opened as soon as the first has been left.
    private func reopening(_ fixture: Fixture) async throws -> SessionModel {
        try await fixture.connectedModel().disconnect()
        let model = fixture.makeModel()
        model.start()
        return model
    }

    /// The new connection has been closed by the Mac.
    private func turnedAway(_ fixture: Fixture) async throws -> SessionModel {
        let model = try await reopening(fixture)
        try await clock.runOut(Self.hold)
        try await waitUntil { clock.waits(for: RecentDepartures.block) == 1 && model.phase == Self.closing }
        #expect(fixture.backend.attempts == 2)
        return model
    }

    // MARK: The wait before connecting

    @Test(arguments: [SessionMode.standard, .highPerformance])
    func aMacJustLeftIsGivenTimeToCloseTheLastSession(mode: SessionMode) async throws {
        let scenario = fastScenario(mode == .standard ? .standard : .highPerformance)
        let fixture = try fixture(first: scenario, [scenario])
        let model = try await reopening(fixture)
        try await waitUntil { clock.waits(for: mode == .standard ? Self.hold : Self.highPerformanceHold) == 1 && model.phase == Self.closing }
        try await settle()
        #expect(fixture.backend.attempts == 1)
        clock.advance(by: mode == .standard ? Self.hold : Self.highPerformanceHold)
        try await waitUntil { model.phase == .connected }
        #expect(fixture.backend.attempts == 2 && model.info?.mode == mode)
        model.disconnect()
    }

    /// Whoever takes a while to come back waits only for the rest, if at all.
    @Test(arguments: [(1.5, 0.5), (2, nil), (60, nil)] as [(Double, Double?)])
    func theWaitCountsFromLeaving(after seconds: Double, waits rest: Double?) async throws {
        let fixture = try fixture()
        try await fixture.connectedModel().disconnect()
        clock.advance(by: .seconds(seconds))
        let model = try await fixture.connectedModel()
        #expect(!clock.hasBegun(Self.hold))
        if let rest { #expect(clock.hasBegun(.seconds(rest))) }
        model.disconnect()
    }

    @Test func cancellingTheWaitConnectsNothing() async throws {
        let fixture = try fixture()
        let model = try await reopening(fixture)
        try await waitUntil { clock.waits(for: Self.hold) == 1 }
        model.disconnect()
        #expect(model.phase == .closed)
        clock.advance(by: Self.hold)
        try await settle()
        #expect(fixture.backend.attempts == 1)
    }

    @Test func anotherComputerIsConnectedToAtOnce() async throws {
        var fixture = try fixture()
        try await fixture.connectedModel().disconnect()
        fixture.computer = ComputerConfiguration(name: "Other Mac", host: "other.local", username: "demo", display: .remoteDisplays)
        try fixture.secrets.setSecret("demo", for: .remoteDesktopPassword(for: fixture.computer))
        let model = try await fixture.connectedModel()
        #expect(!clock.hasBegun(Self.hold))
        model.disconnect()
    }

    @Test func aComputerThatIsNotAMacIsConnectedToAtOnce() async throws {
        var linux = fastScenario(.genericVNC)
        linux.account = nil
        let model = try await reopening(try fixture(first: linux, [linux]))
        try await waitUntil { model.phase == .connected }
        #expect(!clock.hasBegun(Self.hold))
        model.disconnect()
    }

    /// Siri, widgets and controls open a computer this way.
    @Test func aRequestFromOutsideTheAppWaitsToo() async throws {
        let fixture = try fixture()
        let sessions = SessionStore { [fixture, clock] in
            var dependencies = SessionModel.Dependencies(
                ladder: fixture.ladder, secrets: fixture.secrets, pasteboard: fixture.pasteboard,
                clock: clock, repository: fixture.repository, defaults: fixture.defaults
            )
            dependencies.recentDepartures = fixture.recentDepartures
            return dependencies
        }
        sessions.request(fixture.computer)
        try await waitUntil { sessions.presented?.phase == .connected }
        sessions.disconnect()
        sessions.request(fixture.computer)
        try await waitUntil { clock.waits(for: Self.hold) == 1 && sessions.presented?.phase == Self.closing }
        #expect(fixture.backend.attempts == 1)
        clock.advance(by: Self.hold)
        try await waitUntil { sessions.presented?.phase == .connected }
        sessions.disconnect()
    }

    // MARK: One more try

    @Test(arguments: [closed, .closedUnanswered(host: "test.local")])
    func aMacThatStillTurnsThisDeviceAwayIsTriedOnceMore(failure: ConnectionFailure) async throws {
        let fixture = try fixture([ending(in: failure), fastScenario(.standard)])
        let model = try await turnedAway(fixture)
        clock.advance(by: RecentDepartures.block)
        try await waitUntil { model.phase == .connected }
        #expect(fixture.backend.attempts == 3)
        model.disconnect()
    }

    /// The step down from High Performance leaves the Mac too, and comes straight back. Most of the time the
    /// Mac lets it, so there is no wait before.
    @Test(arguments: [false, true])
    func aStepDownToStandardThatIsTurnedAwayIsTriedOnceMore(staysClosed: Bool) async throws {
        var blocked = fastScenario()
        blocked.failure = (.startingMedia, .modeUnavailable(mode: .highPerformance, reason: .mediaBlocked))
        let fixture = try fixture(first: blocked, [ending(in: Self.closed), staysClosed ? ending(in: Self.closed) : fastScenario(.standard)])
        let model = fixture.makeModel()
        model.start()
        try await waitUntil { clock.waits(for: RecentDepartures.block) == 1 && model.phase == Self.closing }
        #expect(fixture.backend.attempts == 2 && !clock.hasBegun(Self.hold) && !clock.hasBegun(Self.highPerformanceHold))
        clock.advance(by: RecentDepartures.block)
        try await waitUntil { staysClosed ? model.phase == .failed(Self.closed) : model.phase == .connected }
        #expect(fixture.backend.attempts == 3 && model.info?.mode == (staysClosed ? nil : .standard))
        model.disconnect()
    }

    @Test func theSecondTimeTheMacClosesTheConnectionIsShown() async throws {
        let fixture = try fixture([ending(in: Self.closed)])
        let model = try await turnedAway(fixture)
        clock.advance(by: RecentDepartures.block)
        try await waitUntil { model.phase == .failed(Self.closed) }
        #expect(fixture.backend.attempts == 3)
        // Nor is there more to wait for when asked to try again.
        model.reconnect()
        try await waitUntil { fixture.backend.attempts == 4 && model.phase == .failed(Self.closed) }
        model.disconnect()
    }

    @Test func cancellingTheSecondWaitStopsAndOpeningAgainWaitsForTheRest() async throws {
        let fixture = try fixture([ending(in: Self.closed), fastScenario(.standard)])
        let model = try await turnedAway(fixture)
        model.disconnect()
        #expect(model.phase == .closed)
        try await settle()
        #expect(fixture.backend.attempts == 2)
        clock.advance(by: .seconds(8))
        let next = try await fixture.connectedModel()
        #expect(clock.hasBegun(RecentDepartures.block - .seconds(8)))
        #expect(fixture.backend.attempts == 3)
        next.disconnect()
    }

    /// Whatever has another reason is shown at once.
    @Test(arguments: [
        ConnectionFailure.permissionDenied(detail: "No."), .unreachable(host: "test.local", detail: ""), .refused(host: "test.local"),
        .timedOut(phase: .negotiating), .authenticationFailed(detail: nil),
    ])
    func otherFailuresAreNotTriedAgain(failure: ConnectionFailure) async throws {
        let fixture = try fixture([ending(in: failure)])
        let model = try await reopening(fixture)
        try await clock.runOut(Self.hold)
        try await waitUntil { model.phase == .failed(failure) }
        try await settle()
        #expect(fixture.backend.attempts == 2 && !clock.hasBegun(RecentDepartures.block))
        model.disconnect()
    }

    @Test func aMacNotJustLeftIsNotTriedAgain() async throws {
        let fixture = try fixture([ending(in: Self.closed)])
        try await fixture.connectedModel().disconnect()
        clock.advance(by: .seconds(RecentDepartures.window))
        let model = try await fixture.startedModel { $0.phase == .failed(Self.closed) }
        #expect(fixture.backend.attempts == 2 && !clock.hasBegun(RecentDepartures.block))
        model.disconnect()
    }

    /// Somebody at the Mac ended it, and that stands, also straight after this device left it before.
    @Test(arguments: [false, true])
    func aSessionTheMacEndedIsNeitherWaitedForNorTriedAgain(isSecond: Bool) async throws {
        let fixture = try Fixture((isSecond ? [fastScenario(.standard)] : []) + [fastScenario(.standard), ending(in: Self.closed)])
        var clocked = fixture
        clocked.clock = clock
        let model = isSecond ? try await reopening(clocked) : try await clocked.connectedModel()
        if isSecond { try await clock.runOut(Self.hold) }
        try await waitUntil { model.phase == .connected }
        let attempts = fixture.backend.attempts
        fixture.backend.sessions[attempts - 1].simulateDisconnect(.remoteClosed(detail: nil))
        try await waitUntil { model.phase == .ended(.remoteClosed(detail: nil)) }
        model.reconnect()
        try await waitUntil { model.phase == .failed(Self.closed) }
        #expect(fixture.backend.attempts == attempts + 1 && !clock.hasBegun(RecentDepartures.block))
        model.disconnect()
    }

    /// It is given time to fall asleep instead, and then woken. The two waits do not add up.
    @Test func aMacOnItsWayToSleepIsNeitherWaitedForNorTriedAgain() async throws {
        let fixture = try fixture([ending(in: Self.closed)])
        let first = try await fixture.connectedModel()
        fixture.recentSleeps.told(fixture.computer.id, at: clock.uptime)
        first.disconnect()
        let model = try await fixture.startedModel { $0.phase == .failed(Self.closed) }
        #expect(fixture.backend.attempts == 2)
        #expect(!clock.hasBegun(Self.hold) && !clock.hasBegun(RecentDepartures.block))
        model.disconnect()
    }

    /// This device ended the session itself when its time in the background was over. Most people are back
    /// later than the wait would last.
    @Test(arguments: [true, false])
    func aReturnToTheAppWaitsOnlyStraightAfterTheSessionEnded(isAtOnce: Bool) async throws {
        let fixture = try fixture()
        let model = try await fixture.connectedModel()
        model.sceneDidResignActive()
        model.sceneDidEnterBackground()
        await model.backgroundTimeExpired()
        if !isAtOnce { clock.advance(by: Self.hold) }
        model.sceneWillEnterForeground()
        model.sceneDidBecomeActive()
        if isAtOnce {
            try await waitUntil { clock.waits(for: Self.hold) == 1 }
            #expect(model.phase == .reconnecting(attempt: 1) && fixture.backend.attempts == 1)
            clock.advance(by: Self.hold)
        }
        try await waitUntil { fixture.backend.attempts == 2 && model.phase == .connected }
        #expect(clock.hasBegun(Self.hold) == isAtOnce)
        model.disconnect()
    }

    /// The redials have waits of their own.
    @Test func aLostConnectionIsPickedUpAsQuicklyAsEver() async throws {
        let fixture = try fixture([ending(in: Self.closed), fastScenario(.standard)])
        let model = try await fixture.connectedModel()
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { fixture.backend.attempts == 3 && model.phase == .connected }
        #expect(!clock.hasBegun(Self.hold) && !clock.hasBegun(RecentDepartures.block))
        model.disconnect()
    }
}
