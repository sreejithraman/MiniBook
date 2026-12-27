// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0
// Modified 2026-12-12 for MiniBook.
// Modified 2026-12-12. Test local fitting without a remote resize.

import Foundation
import RemoteDesktopCore
@testable import RemoteDesktopRender
import RemoteDesktopSimulated
import Synchronization
import Testing
@testable import MiniBookKit

@MainActor
@Suite struct SessionResilienceTests {
    /// A reconnect that would have to wait this long is a counted, delayed one.
    private static let slow = ReconnectionPolicy(attempts: 2, initialDelay: .seconds(30), maximumDelay: .seconds(30), jitter: 0)

    private func dropping(after delay: Duration = .milliseconds(100), _ reason: DisconnectReason = .connectionLost(detail: "")) -> SimulationScenario {
        var scenario = fastScenario()
        scenario.disconnect = (delay, reason)
        return scenario
    }

    private func toBackground(_ model: SessionModel) {
        model.sceneDidResignActive()
        model.sceneDidEnterBackground()
    }

    private func toForeground(_ model: SessionModel) {
        model.sceneWillEnterForeground()
        model.sceneDidBecomeActive()
    }

    // MARK: What is retried

    @Test func aReconnectThatCannotSucceedStopsAtOnceWithTheRealFailure() async throws {
        var refused = fastScenario()
        refused.failure = (.negotiating, .permissionDenied(detail: "Not this account."))
        let fixture = try Fixture([dropping(), refused, fastScenario()])
        let model = try await fixture.startedModel { if case .failed = $0.phase { true } else { false } }
        #expect(model.phase == .failed(.permissionDenied(detail: "Not this account.")))
        #expect(fixture.backend.attempts == 2, "asking again would fail the same way")
        model.disconnect()
    }

    /// The card that says the session is reconnecting, and its Disconnect button, would be under the trackpad.
    @Test func theDeckStandsAsideWhileTheSessionReconnects() async throws {
        var stuck = fastScenario()
        stuck.phaseDelay = .seconds(600)
        let fixture = try Fixture([fastScenario(), stuck])
        let model = try await fixture.connectedModel()
        model.setInputPanel(.trackpad)
        #expect(model.shownDeckSurface == .trackpad)
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { if case .reconnecting = model.phase { true } else { false } }
        #expect(model.shownDeckSurface == nil)
        model.disconnect()
    }

    @Test func theDelaysGrowToACapAndAreJittered() {
        let policy = ReconnectionPolicy(attempts: 6, initialDelay: .seconds(1), maximumDelay: .seconds(8), jitter: 0.5)
        #expect((1...6).map { policy.delay(beforeAttempt: $0, random: 0) } == [.seconds(1), .seconds(2), .seconds(4), .seconds(8), .seconds(8), .seconds(8)])
        #expect(policy.delay(beforeAttempt: 3, random: 1) == .seconds(2))
        #expect(policy.delay(beforeAttempt: 3, random: 0.5) == .seconds(3))
        #expect(policy.delay(beforeAttempt: 100, random: 0) == .seconds(8))
    }

    // MARK: Lossy and silent media

    @Test func aLossyStallReconnectsInStandardForOneConnectionAndASilentOneKeepsTheMode() async throws {
        let fixture = try Fixture(
            [dropping(.mediaStalled(.lossy)), dropping(.mediaStalled(.silent)), fastScenario()],
            claimedModes: [.highPerformance, .standard]
        )
        let model = try await fixture.startedModel { _ in fixture.backend.sessions.count == 3 }
        try await waitUntil { model.phase == .connected }
        #expect(fixture.backend.sessions.map(\.info.mode) == [.highPerformance, .standard, .highPerformance])
        model.disconnect()
    }

    // MARK: Session select

    @Test func aReconnectAnswersTheMacsFirstOfferWithTheChoiceItAccepted() async throws {
        var console = dropping(after: .milliseconds(300))
        console.consoleUser = "jamie"
        var again = fastScenario()
        again.consoleUser = "jamie"
        let fixture = try Fixture([console, again])
        let model = fixture.makeModel()
        model.start()
        try await waitUntil { if case .sessionSelect = model.prompts.pending?.prompt { true } else { false } }
        model.prompts.reply(.sessionChoice(.logInAsSelf))
        try await waitUntil { model.phase == .connected }
        try await waitUntil { fixture.backend.attempts == 2 && model.phase == .connected }
        #expect(model.prompts.pending == nil)
        model.disconnect()
    }

    // MARK: Background

    @Test func backgroundStopsAudioBeforeTheRemoteSessionSuspends() async throws {
        var scenario = fastScenario()
        scenario.playsTone = true
        scenario.suspendDelay = .milliseconds(100)
        var fixture = try Fixture([scenario])
        let player = AudioPlayer(output: .offline(sampleRate: 48_000, channelCount: 2))
        fixture.audioPlayer = player
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        try await waitUntil(timeout: .seconds(45)) { player.isEngineRunning }

        toBackground(model)
        #expect(!player.isEngineRunning)
        let scheduled = player.scheduledChunkCount
        try await waitUntil { fixture.backend.sessions[0].state == .suspended }
        #expect(player.scheduledChunkCount == scheduled)

        toForeground(model)
        try await waitUntil(timeout: .seconds(45)) { player.isEngineRunning && player.scheduledChunkCount > scheduled }
        #expect(player.isMuted)
    }

    @Test func aDropInTheBackgroundWaitsForTheForegroundAndIsThenRedialledAtOnce() async throws {
        var fixture = try Fixture([fastScenario(), fastScenario()])
        fixture.reconnection = Self.slow
        let model = try await fixture.connectedModel()
        toBackground(model)
        // Dropped once in the background, not on a timer that a loaded machine can let fire first.
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { model.phase == .reconnecting(attempt: 1) }
        try await Task.sleep(for: .milliseconds(100))
        #expect(fixture.backend.attempts == 1, "nothing dials in the background")
        toForeground(model)
        try await waitUntil { model.phase == .connected }
        #expect(fixture.backend.attempts == 2)
        model.disconnect()
    }

    @Test func aConnectionThatDidNotSurviveTheBackgroundIsRedialledAtOnce() async throws {
        var fixture = try Fixture([fastScenario(), fastScenario()])
        fixture.reconnection = Self.slow
        let model = try await fixture.connectedModel()
        toBackground(model)
        toForeground(model)
        // iOS reclaimed the socket meanwhile; it shows once the app is back.
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { fixture.backend.attempts == 2 && model.phase == .connected }
        model.disconnect()
    }

    /// Back before the session has finished suspending, as after a glance at another app: the
    /// resume comes after the suspend, not before it.
    @Test(.timeLimit(.minutes(10))) func aQuickTripToTheBackgroundLeavesTheSessionRunning() async throws {
        var scenario = fastScenario()
        scenario.suspendDelay = .milliseconds(100)
        let fixture = try Fixture([scenario])
        let model = try await fixture.connectedModel()
        let session = fixture.backend.sessions[0]
        var states = session.events().compactMap { if case .stateChanged(let state) = $0 { state } else { nil } }.makeAsyncIterator()
        toBackground(model)
        toForeground(model)
        #expect(await states.next() == .suspended)
        #expect(await states.next() == .connected, "resumed after the suspend")
        model.disconnect()
    }

    @Test func aSessionThatReconnectsInTheBackgroundIsSuspendedAndDrawsNothing() async throws {
        var audible = fastScenario()
        audible.playsTone = true
        audible.suspendDelay = .milliseconds(100)
        // Connects only once the app is in the background, however long getting there takes.
        var fixture = try Fixture([fastScenario(), audible], holdingAttempt: 2)
        let player = AudioPlayer(output: .offline(sampleRate: 48_000, channelCount: 2))
        fixture.audioPlayer = player
        let model = try await fixture.connectedModel()
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { fixture.backend.attempts == 2 }
        toBackground(model)
        fixture.backend.answerHeldAttempt()
        try await waitUntil { model.phase == .connected }
        #expect(!player.hasStream)
        try await waitUntil { fixture.backend.sessions[1].state == .suspended }
        #expect(model.renderer.isDrawingSuspended)
        #expect(player.scheduledChunkCount == 0)
        toForeground(model)
        try await waitUntil { fixture.backend.sessions[1].state == .connected }
        #expect(!model.renderer.isDrawingSuspended)
        try await waitUntil(timeout: .seconds(45)) { player.isEngineRunning }
        model.disconnect()
    }

    // MARK: Picture in Picture

    @Test func pictureInPictureKeepsTheSessionRunningInTheBackground() async throws {
        var scenario = fastScenario()
        scenario.playsTone = true
        var fixture = try Fixture([scenario])
        let player = AudioPlayer(output: .offline(sampleRate: 48_000, channelCount: 2))
        fixture.audioPlayer = player
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        var graces = 0
        model.onDormancyChanged = { [unowned model] in if model.isDormant { graces += 1 } }
        try await waitUntil(timeout: .seconds(45)) { player.isEngineRunning }
        model.pictureInPictureChanged(isActive: true)
        toBackground(model)
        #expect(model.renderer.isDrawingSuspended, "the GPU is out of bounds in the background all the same")
        let scheduled = player.scheduledChunkCount
        try await waitUntil(timeout: .seconds(45)) { player.scheduledChunkCount > scheduled }
        await model.backgroundTimeExpired()
        #expect(fixture.backend.sessions[0].state == .connected)
        #expect(graces == 0)

        // Closed in the background: from here on it is like any other session there.
        model.pictureInPictureChanged(isActive: false)
        #expect(graces == 1)
        #expect(!player.isEngineRunning)
        try await waitUntil { fixture.backend.sessions[0].state == .suspended }
        await model.backgroundTimeExpired()
        #expect(fixture.backend.sessions[0].state == .disconnected(.userInitiated))
    }

    /// iOS may say that the window starts only once the app is in the background.
    @Test func pictureInPictureThatStartsLateResumesTheSession() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        toBackground(model)
        model.pictureInPictureChanged(isActive: true)
        try await waitUntil { !model.isDormant && fixture.backend.sessions[0].state == .connected }
        await model.backgroundTimeExpired()
        #expect(fixture.backend.sessions[0].state == .connected)
    }

    @Test(arguments: [true, false]) func pausingOrLockingSuspendsAPictureInPictureSession(locks: Bool) async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        func set(_ away: Bool) {
            if locks { model.deviceLockChanged(isLocked: away) } else { model.setPictureInPicturePaused(away) }
        }
        model.pictureInPictureChanged(isActive: true)
        toBackground(model)
        set(true)
        try await waitUntil { fixture.backend.sessions[0].state == .suspended }
        set(false)
        try await waitUntil { fixture.backend.sessions[0].state == .connected }
    }

    @Test func aDropDuringPictureInPictureIsRedialledInTheBackground() async throws {
        let fixture = try Fixture([fastScenario(), fastScenario()])
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        model.pictureInPictureChanged(isActive: true)
        toBackground(model)
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { fixture.backend.attempts == 2 && model.phase == .connected }
        #expect(model.isInBackground)
        #expect(fixture.backend.sessions[1].state == .connected, "not suspended: the window is up")
    }

    /// Face ID cannot be asked for in the background. The window would go on showing an old picture.
    @Test(arguments: [true, false]) func aDropThatNeedsTheOwnerClosesPictureInPictureAndWaits(throughTunnel: Bool) async throws {
        var fixture = try Fixture([fastScenario(), fastScenario()])
        if throughTunnel {
            fixture.computer.tunnel.isEnabled = true
            try fixture.secrets.setSecret("demo", for: .remoteDesktopPassword(for: fixture.computer))
        } else {
            fixture.computer.passwordProtection.requiresUserPresence = true
            fixture.repository.save(fixture.computer, now: Date())
        }
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        var requests: [Bool] = []
        model.onPictureInPictureRequest = { requests.append($0) }
        model.pictureInPictureChanged(isActive: true)
        toBackground(model)
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { requests == [false] }
        #expect(fixture.backend.attempts == 1)
        // Even if the window is still there when the app returns.
        toForeground(model)
        try await waitUntil { fixture.backend.attempts == 2 }
    }

    /// The prompt would wait, unseen, behind a window that shows an old picture.
    @Test func aQuestionDuringABackgroundReconnectClosesPictureInPictureAndWaits() async throws {
        var asks = fastScenario()
        asks.consoleUser = "jamie"
        let fixture = try Fixture([fastScenario(), asks, fastScenario()])
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        var requests: [Bool] = []
        model.onPictureInPictureRequest = { requests.append($0) }
        model.pictureInPictureChanged(isActive: true)
        toBackground(model)
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { requests == [false] }
        #expect(model.prompts.pending == nil)
        #expect(model.phase == .reconnecting(attempt: 1))
        model.pictureInPictureChanged(isActive: false)
        toForeground(model)
        try await waitUntil { model.phase == .connected }
    }

    @Test func aQuestionLeftUnansweredInTheAppIsNotLeftBehindPictureInPicture() async throws {
        var asks = fastScenario()
        asks.consoleUser = "jamie"
        let fixture = try Fixture([fastScenario(), asks, fastScenario()])
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        var requests: [Bool] = []
        model.onPictureInPictureRequest = { requests.append($0) }
        model.pictureInPictureChanged(isActive: true)
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { model.prompts.pending != nil }
        #expect(requests.isEmpty)
        toBackground(model)
        #expect(requests == [false])
        model.pictureInPictureChanged(isActive: false)
        toForeground(model)
        try await waitUntil { model.phase == .connected }
    }

    @Test func aReconnectUnderWayThatMayNeedTheOwnerIsHeldWhenTheAppLeaves() async throws {
        var stuck = fastScenario()
        stuck.phaseDelay = .seconds(600)
        let fixture = try Fixture([fastScenario(), stuck, fastScenario()])
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        // In another window, with the session open.
        var edited = fixture.computer
        edited.passwordProtection.requiresUserPresence = true
        fixture.repository.save(edited, now: Date())
        var requests: [Bool] = []
        model.onPictureInPictureRequest = { requests.append($0) }
        model.pictureInPictureChanged(isActive: true)
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { fixture.backend.attempts == 2 }
        toBackground(model)
        #expect(requests == [false])
        toForeground(model)
        try await waitUntil { fixture.backend.attempts == 3 && model.phase == .connected }
    }

    @Test func aWindowPausedWhileTheSessionEndedClosesWhenItPlaysAgain() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        var requests: [Bool] = []
        model.onPictureInPictureRequest = { requests.append($0) }
        model.pictureInPictureChanged(isActive: true)
        model.setPictureInPicturePaused(true)
        fixture.backend.sessions[0].simulateDisconnect(.remoteClosed(detail: nil))
        try await waitUntil { if case .ended = model.phase { true } else { false } }
        #expect(requests.isEmpty)
        model.setPictureInPicturePaused(false)
        #expect(requests == [false])
    }

    @Test func pictureInPictureIsOfferedOnlyWithALivePicture() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        #expect(!model.canTogglePictureInPicture)
        model.setPictureInPictureAvailable(true)
        try await waitUntil { model.hasFirstFrame }
        #expect(model.canTogglePictureInPicture && model.startsPictureInPictureAutomatically)
        var preferences = SessionPreferences(defaults: fixture.defaults)
        preferences.startsPictureInPicture = false
        preferences.save(to: fixture.defaults)
        #expect(model.canTogglePictureInPicture && !model.startsPictureInPictureAutomatically)
        fixture.backend.sessions[0].simulateDisconnect(.remoteClosed(detail: nil))
        try await waitUntil { if case .ended = model.phase { true } else { false } }
        #expect(!model.canTogglePictureInPicture)
    }

    // MARK: Coming back

    @Test func aResumeThatTakesLongSaysThatItIsReconnecting() async throws {
        var stuck = fastScenario()
        stuck.phaseDelay = .seconds(600)
        var fixture = try Fixture([fastScenario(), stuck])
        fixture.clock = InstantClock()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        toBackground(model)
        await model.backgroundTimeExpired()
        toForeground(model)
        try await waitUntil { !model.isResuming }
        #expect(model.phase == .reconnecting(attempt: 1))
    }

    /// The last connection's picture is still up, and must not pass for a live one.
    @Test func aConnectionThatBringsNoPictureDoesNotPassForALiveOne() async throws {
        var blank = fastScenario()
        blank.sendsFrames = false
        var fixture = try Fixture([fastScenario(), blank])
        fixture.clock = InstantClock()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        model.setPictureInPictureAvailable(true)
        try await waitUntil { model.canTogglePictureInPicture }
        toBackground(model)
        await model.backgroundTimeExpired()
        toForeground(model)
        try await waitUntil { model.phase == .connected && !model.isResuming }
        try await Task.sleep(for: .milliseconds(50))
        #expect(!model.hasFirstFrame)
        #expect(!model.canTogglePictureInPicture && !model.startsPictureInPictureAutomatically)
    }

    @Test func comingBackAfterALongTimeResumesWithoutSayingThatTheConnectionWasLost() async throws {
        var fixture = try Fixture([fastScenario(), fastScenario()])
        fixture.reconnection = Self.slow
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        toBackground(model)
        await model.backgroundTimeExpired()
        #expect(model.isResuming)
        toForeground(model)
        #expect(model.isResuming)
        try await waitUntil { model.phase == .connected && model.hasFirstFrame }
        try await waitUntil { !model.isResuming }
    }

    @Test func aResumeThatFailsSaysSo() async throws {
        var refused = fastScenario()
        refused.failure = (.negotiating, .permissionDenied(detail: "No."))
        let fixture = try Fixture([fastScenario(), refused])
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        toBackground(model)
        await model.backgroundTimeExpired()
        toForeground(model)
        try await waitUntil { if case .failed = model.phase { true } else { false } }
        #expect(!model.isResuming)
    }

    @Test func aDropInTheForegroundIsNotAResume() async throws {
        var fixture = try Fixture([fastScenario(), fastScenario()])
        fixture.reconnection = Self.slow
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { if case .reconnecting = model.phase { true } else { false } }
        #expect(!model.isResuming)
    }

    @Test func whenTheBackgroundTimeRunsOutTheSessionEndsCleanlyAndReturnsWithTheApp() async throws {
        var fixture = try Fixture([fastScenario(), fastScenario()])
        fixture.reconnection = Self.slow
        let model = try await fixture.connectedModel()
        await model.backgroundTimeExpired()
        #expect(model.phase == .connected, "only an app in the background gives its session up")
        toBackground(model)
        await model.backgroundTimeExpired()
        #expect(fixture.backend.sessions[0].state == .disconnected(.userInitiated))
        #expect(model.phase == .reconnecting(attempt: 1))
        try await Task.sleep(for: .milliseconds(50))
        #expect(fixture.backend.attempts == 1)
        toForeground(model)
        try await waitUntil { model.phase == .connected }
        #expect(fixture.backend.attempts == 2)
        model.disconnect()
    }

    @Test func drawingStopsTheMomentTheAppResignsActive() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        model.sceneDidResignActive()
        #expect(model.renderer.isDrawingSuspended && model.externalRenderer.isDrawingSuspended)
        model.sceneDidBecomeActive()
        #expect(!model.renderer.isDrawingSuspended && !model.externalRenderer.isDrawingSuspended)
        model.disconnect()
    }

    private static let onItsSide = CGSize(width: 1376, height: 1032)
    private static let upright = CGSize(width: 1032, height: 1376)

    /// A fitted session connected on its side.
    private func fittedSession() async throws -> (SessionModel, SimulatedSession) {
        var fixture = try Fixture()
        fixture.computer.display = .fitToDevice
        let model = fixture.makeModel()
        model.stageLayoutChanged(size: Self.onItsSide, safeArea: .zero, deviceScale: 2)
        model.start()
        try await waitUntil { model.phase == .connected && model.selectedDisplay?.kind == .virtual && !model.isDisplayReconfiguring }
        let mac = try #require(fixture.backend.sessions.last)
        return (model, mac)
    }

    /// Let the pane's sizing task finish before timing the Mac's response. The test can hold
    /// that response, so wait only for sizing here.
    private func turn(_ model: SessionModel, _ size: CGSize) async {
        model.stageLayoutChanged(size: size, safeArea: .zero, deviceScale: 2)
        await model.waitUntilPaneIsSizedFor()
    }

    @Test func turningBackWhileAResizeIsOnItsWayAsksForTheFirstSizeAgain() async throws {
        let (model, mac) = try await fittedSession()
        defer { model.disconnect() }
        try await mac.withDisplayChangesHeld { @MainActor in
            await turn(model, Self.upright)
            try await waitUntil { model.isDisplayReconfiguring }
            // Turned back before the Mac has made the upright display: the layout still shows the one
            // lying on its side, which is no longer what is coming.
            await turn(model, Self.onItsSide)
            await mac.answerDisplayChange()
            try await waitUntil { (model.selectedDisplay?.pixelSize.height ?? 0) > (model.selectedDisplay?.pixelSize.width ?? 0) }
        }
        try await waitUntil { (model.selectedDisplay?.pixelSize.width ?? 0) > (model.selectedDisplay?.pixelSize.height ?? 0) && !model.isDisplayReconfiguring }
    }

    /// wayshare restarts its video for every request, also for a monitor that keeps its size.
    @Test(arguments: [true, false])
    func turningTheDeviceAsksNothingOfAMonitorThatKeepsItsSize(keepsItsSize: Bool) async throws {
        var scenario = fastScenario()
        scenario.desktopEnvironment = .hyprland
        if keepsItsSize { scenario.fixedVirtualPixelSize = PixelSize(width: 6144, height: 3456) }
        var fixture = try Fixture([scenario])
        fixture.computer.display = .fitToDevice
        let model = fixture.makeModel()
        defer { model.disconnect() }
        model.stageLayoutChanged(size: Self.onItsSide, safeArea: .zero, deviceScale: 2)
        model.start()
        try await waitUntil { model.phase == .connected && model.selectedDisplay?.kind == .virtual && !model.isDisplayReconfiguring }
        let server = try #require(fixture.backend.sessions.last)
        let asked = server.requestedDisplays.count
        for size in [Self.upright, Self.onItsSide, Self.upright] {
            model.stageLayoutChanged(size: size, safeArea: .zero, deviceScale: 2)
            await model.waitUntilPaneIsSizedFor(answered: true)
        }
        #expect(server.requestedDisplays.count == asked + (keepsItsSize ? 0 : 3))
        #expect(model.phase == .connected)
    }

    /// Without an answer to the first request the session opens with a display of another size, which says
    /// nothing about the monitor.
    @Test func aComputerThatMissedTheFirstRequestIsAskedWhenTheDeviceTurns() async throws {
        var scenario = fastScenario()
        scenario.desktopEnvironment = .hyprland
        scenario.ignoresOpeningDisplays = true
        var fixture = try Fixture([scenario])
        fixture.computer.display = .fitToDevice
        let model = fixture.makeModel()
        defer { model.disconnect() }
        model.stageLayoutChanged(size: CGSize(width: 900, height: 900), safeArea: .zero, deviceScale: 2)
        model.start()
        try await waitUntil { model.phase == .connected && model.selectedDisplay?.kind == .virtual && !model.isDisplayReconfiguring }
        let server = try #require(fixture.backend.sessions.last)
        let asked = server.requestedDisplays.count
        for (count, size) in [Self.upright, Self.onItsSide].enumerated() {
            model.stageLayoutChanged(size: size, safeArea: .zero, deviceScale: 2)
            await model.waitUntilPaneIsSizedFor(answered: true)
            #expect(server.requestedDisplays.count == asked + count + 1)
        }
    }

    /// A request that failed doesn't say that the monitor keeps its size.
    @Test func aComputerThatOnceFailedToResizeIsAskedAgain() async throws {
        var scenario = fastScenario()
        scenario.desktopEnvironment = .hyprland
        var fixture = try Fixture([scenario])
        fixture.computer.display = .fitToDevice
        let model = fixture.makeModel()
        defer { model.disconnect() }
        model.stageLayoutChanged(size: Self.onItsSide, safeArea: .zero, deviceScale: 2)
        model.start()
        try await waitUntil { model.phase == .connected && model.selectedDisplay?.kind == .virtual && !model.isDisplayReconfiguring }
        let server = try #require(fixture.backend.sessions.last)
        let asked = server.requestedDisplays.count
        server.refuseNextDisplayChange()
        model.stageLayoutChanged(size: Self.upright, safeArea: .zero, deviceScale: 2)
        await model.waitUntilPaneIsSizedFor(answered: true)
        #expect(server.requestedDisplays.count == asked + 1)
        // A third shape, as when a foldable phone opens.
        model.stageLayoutChanged(size: CGSize(width: 900, height: 900), safeArea: .zero, deviceScale: 2)
        await model.waitUntilPaneIsSizedFor(answered: true)
        #expect(server.requestedDisplays.count == asked + 2)
        try await waitUntil { model.selectedDisplay.map { $0.pixelSize.width == $0.pixelSize.height } == true }
    }

    @Test func turnsMadeWhileAResizeIsOnItsWayCostOneMoreResize() async throws {
        let (model, mac) = try await fittedSession()
        defer { model.disconnect() }
        let asked = mac.requestedDisplays.count
        try await mac.withDisplayChangesHeld { @MainActor in
            await turn(model, Self.upright)
            try await waitUntil { mac.requestedDisplays.count == asked + 1 }
            // Each turn is asked for before the next is made, and all before the first is answered.
            for size in [Self.onItsSide, Self.upright, Self.onItsSide] { await turn(model, size) }
            #expect(mac.requestedDisplays.count == asked + 1, "a turn went to the Mac while it was still making a display")
        }
        await model.waitUntilPaneIsSizedFor(answered: true)
        // The upright display that was on its way, then the one on its side: the two turns between
        // were never asked of the Mac.
        let sent = mac.requestedDisplays.dropFirst(asked).compactMap(\.first?.pointSize)
        #expect(sent.map { $0.width > $0.height } == [false, true])
        try await waitUntil { (model.selectedDisplay?.pixelSize.width ?? 0) > (model.selectedDisplay?.pixelSize.height ?? 0) && !model.isDisplayReconfiguring }
    }

    /// Turned away and back while the resize those turns cost is on its way: the turn back asks for
    /// the display that is coming, so nothing more is asked of the Mac.
    @Test func turningAwayAndBackWhileTheNextResizeIsOnItsWayCostsNothing() async throws {
        let (model, mac) = try await fittedSession()
        defer { model.disconnect() }
        let asked = mac.requestedDisplays.count
        try await mac.withDisplayChangesHeld { @MainActor in
            await turn(model, Self.upright)
            try await waitUntil { mac.requestedDisplays.count == asked + 1 }
            await turn(model, Self.onItsSide)
            await mac.answerDisplayChange()
            // The upright display is made, and the one on its side goes to the Mac in its place.
            try await waitUntil { mac.requestedDisplays.count == asked + 2 }
            for size in [Self.upright, Self.onItsSide] { await turn(model, size) }
        }
        await model.waitUntilPaneIsSizedFor(answered: true)
        let sent = mac.requestedDisplays.dropFirst(asked).compactMap(\.first?.pointSize)
        #expect(sent.map { $0.width > $0.height } == [false, true], "the display on its side was asked for twice")
        try await waitUntil { (model.selectedDisplay?.pixelSize.width ?? 0) > (model.selectedDisplay?.pixelSize.height ?? 0) && !model.isDisplayReconfiguring }
    }

    @Test func movingTheControlsChangesTheLocalFitWithoutResizingTheVirtualDisplay() async throws {
        var fixture = try Fixture()
        fixture.computer.display = .fitToDevice
        let model = fixture.makeModel()
        let pane = CGSize(width: 951, height: 669)
        model.stageLayoutChanged(size: pane, safeArea: .zero, deviceScale: 3)
        model.start()
        try await waitUntil { model.phase == .connected && model.selectedDisplay?.kind == .virtual && !model.isDisplayReconfiguring }
        let mac = try #require(fixture.backend.sessions.last)
        let asked = mac.requestedDisplays.count
        let before = model.uiState.viewport.contentFrame
        for collapsed in [false, true, false] {
            let strip = ControlStripLayout(bounds: ControlStripLayout.bounds(in: pane, safe: .zero), position: .init(edge: .bottom),
                                           collapsed: collapsed, contents: ToolbarContents())
            model.stageLayoutChanged(size: pane, safeArea: strip.fittedInsets(in: pane, preserving: .zero).picture, deviceScale: 3)
            await model.waitUntilPaneIsSizedFor(answered: true)
            #expect((model.uiState.viewport.contentFrame == before) == collapsed)
            #expect(mac.requestedDisplays.count == asked)
        }
        model.stageLayoutChanged(size: pane, safeArea: .init(bottom: 325), deviceScale: 3)
        await model.waitUntilPaneIsSizedFor(answered: true)
        #expect(model.uiState.viewport.contentFrame.height < before.height)
        #expect(mac.requestedDisplays.count == asked)
        model.showDesktopOnly()
        model.stageLayoutChanged(size: pane, safeArea: .zero, deviceScale: 3)
        await model.waitUntilPaneIsSizedFor(answered: true)
        #expect(model.uiState.viewport.contentFrame == before)
        #expect(mac.requestedDisplays.count == asked)
        model.disconnect()
    }

    /// An iPhone Duo opened into the laptop pose: the whole inner screen first, the pane above the
    /// fold once the fold is reported.
    @Test func aPaneOnANewScreenIsSizedForOnlyOnceItHasSettled() async throws {
        var fixture = try Fixture()
        fixture.computer.display = .fitToDevice
        let isStill = Mutex(false)
        let clock = StillClock(runs: true) { _ in isStill.withLock { $0 } ? .held : .usual }
        fixture.clock = clock
        let model = fixture.makeModel()
        let (outer, inner) = (NSObject(), NSObject())
        model.windowScreenChanged(showsHDR: false, screen: ObjectIdentifier(outer))
        model.stageLayoutChanged(size: CGSize(width: 466, height: 678), safeArea: .zero, deviceScale: 3)
        model.start()
        try await waitUntil { model.phase == .connected && model.selectedDisplay?.kind == .virtual && !model.isDisplayReconfiguring }
        let mac = try #require(fixture.backend.sessions.last)
        let asked = mac.requestedDisplays.count
        isStill.withLock { $0 = true }
        clock.stop()
        model.stageLayoutChanged(size: CGSize(width: 669, height: 951), safeArea: .zero, deviceScale: 3)
        model.windowScreenChanged(showsHDR: false, screen: ObjectIdentifier(inner))
        // Past the debounce, with most of the wait after a change of screen still to run.
        clock.advance(by: .milliseconds(450))
        try await settle()
        #expect(mac.requestedDisplays.count == asked, "the whole inner screen was asked for")
        model.stageLayoutChanged(size: CGSize(width: 669, height: 455), safeArea: .zero, deviceScale: 3)
        clock.advance(by: .seconds(SessionModel.screenChangeSettleTime))
        await model.waitUntilPaneIsSizedFor(answered: true)
        let sent = mac.requestedDisplays.dropFirst(asked).compactMap(\.first?.pointSize)
        #expect(sent.count == 1, "\(sent)")
        #expect(sent.allSatisfy { $0.width > $0.height }, "only the pane above the fold")
        withExtendedLifetime((outer, inner)) {}
        model.disconnect()
    }

    @Test func thePaneChangingWhileInactiveResizesNothingUntilTheAppIsBack() async throws {
        var fixture = try Fixture()
        fixture.computer.display = .fitToDevice
        let model = fixture.makeModel()
        model.stageLayoutChanged(size: CGSize(width: 1376, height: 1032), safeArea: .zero, deviceScale: 2)
        model.start()
        try await waitUntil { model.phase == .connected && model.selectedDisplay?.kind == .virtual }
        // iPadOS takes its app-switcher snapshot in the other orientation.
        model.sceneDidResignActive()
        model.stageLayoutChanged(size: CGSize(width: 1032, height: 1376), safeArea: .zero, deviceScale: 2)
        try await Task.sleep(for: .milliseconds(700))
        let display = try #require(model.selectedDisplay)
        #expect(display.pixelSize.width > display.pixelSize.height, "the Mac was not reconfigured")
        // Back, in the orientation the device really has now: it is sized for once.
        model.sceneDidBecomeActive()
        try await waitUntil { (model.selectedDisplay?.pixelSize.height ?? 0) > (model.selectedDisplay?.pixelSize.width ?? 0) }
        model.disconnect()
    }
}

@MainActor
@Suite struct SessionSecurityTests {
    @Test func theVNCRungAsksInsteadOfSendingTheMacsPasswordAndSaysItIsNotEncrypted() async throws {
        var notAMac = fastScenario()
        notAMac.failure = (.negotiating, .unsupportedServer(detail: "The server speaks RFB 3.8."))
        var fixture = try Fixture([notAMac], claimedModes: [.highPerformance, .standard])
        fixture.vnc = RecordingBackend([fastScenario(.genericVNC)], id: BackendID.vnc)
        try fixture.secrets.setSecret("mac-secret", for: .remoteDesktopPassword(for: fixture.computer))
        var preferences = SessionPreferences(defaults: fixture.defaults)
        preferences.clipboardMode = .automatic
        preferences.save(to: fixture.defaults)
        let model = fixture.makeModel()
        model.start()
        try await waitUntil { model.prompts.pending != nil }
        #expect(model.prompts.pending?.isFromFallbackRung == true)
        model.prompts.reply(.credentials(username: "demo", password: "demo"), remember: true)
        try await waitUntil { model.phase == .connected }
        #expect(fixture.vnc?.attempts == 1)
        #expect(model.banner?.title == "Screen Sharing Isn’t Encrypted")
        #expect(model.clipboard.isAvailable && !model.clipboard.sendsAutomatically)
        #expect(try fixture.secrets.secret(for: .remoteDesktopPassword(for: fixture.computer)) == "mac-secret", "never saved")
        model.disconnect()
    }

    /// Which protocol a computer speaks is found out, not asked. A computer that says on first
    /// contact that it is not a Mac is a VNC server: straight to VNC, which is then its own
    /// protocol (the saved password is used), and it is remembered as one.
    @Test func aComputerThatIsNotAMacGoesStraightToVNCWithItsOwnPassword() async throws {
        var notAMac = fastScenario()
        notAMac.failure = (.negotiating, .otherProtocol(detail: "RFB 003.008"))
        var fixture = try Fixture([notAMac], claimedModes: [.highPerformance, .standard])
        fixture.vnc = RecordingBackend([fastScenario(.genericVNC)], id: BackendID.vnc)
        let model = fixture.makeModel()
        model.start()
        try await waitUntil { model.phase == .connected }
        #expect(fixture.backend.attempts == 1, "no Standard rung after the server said it is not a Mac")
        #expect(fixture.vnc?.attempts == 1)
        #expect(model.prompts.pending == nil, "the saved password answered")
        #expect(fixture.repository.record(id: fixture.computer.id)?.configuration.backendID == BackendID.vnc)
        #expect(fixture.repository.record(id: fixture.computer.id)?.configuration.isKnownVNCServer == true)
        model.disconnect()
    }

    /// Set to High Performance, a Mac that refuses it does not fall back to VNC; a computer that is
    /// not a Mac at all still gets there.
    @Test func aHighPerformanceComputerThatIsNotAMacStillReachesVNC() async throws {
        var notAMac = fastScenario()
        notAMac.failure = (.negotiating, .otherProtocol(detail: "RFB 003.008"))
        var fixture = try Fixture([notAMac], claimedModes: [.highPerformance, .standard])
        fixture.vnc = RecordingBackend([fastScenario(.genericVNC)], id: BackendID.vnc)
        fixture.computer.mode = .highPerformance
        fixture.repository.save(fixture.computer, now: Date(timeIntervalSince1970: 0))
        let model = fixture.makeModel()
        model.start()
        try await waitUntil { model.phase == .connected }
        #expect(fixture.vnc?.attempts == 1)
        model.disconnect()
    }

    /// A computer known as a Mac that answers as something else is not given the Mac's password,
    /// and stays a Mac.
    @Test func aKnownMacThatStopsAnsweringAsOneIsNotGivenItsPassword() async throws {
        var notAMac = fastScenario()
        notAMac.failure = (.negotiating, .otherProtocol(detail: "RFB 003.008"))
        var fixture = try Fixture([notAMac], claimedModes: [.highPerformance, .standard])
        fixture.vnc = RecordingBackend([fastScenario(.genericVNC)], id: BackendID.vnc)
        fixture.repository.recordConnection(id: fixture.computer.id, mode: .highPerformance, remoteName: "Test Mac", at: Date(timeIntervalSince1970: 10))
        let model = fixture.makeModel()
        model.start()
        try await waitUntil { model.prompts.pending != nil }
        #expect(model.prompts.pending?.isFromFallbackRung == true)
        model.prompts.reply(.credentials(username: "demo", password: "demo"), remember: false)
        try await waitUntil { model.phase == .connected }
        let record = fixture.repository.record(id: fixture.computer.id)
        #expect(record?.configuration.backendID == BackendID.appleScreenSharing)
        #expect(record?.remoteName == "Test Mac", "the VNC desktop's name is not the Mac's")
        model.disconnect()
    }

    @Test func aMacThatProvedItsIdentityIsNotTakenForAnythingWeakerUnlessTheUserAgrees() async throws {
        var proving = fastScenario()
        proving.provesServerIdentity = true
        // Something answering at the same address, without SRP.
        let impostor = fastScenario()
        var fixture = try Fixture([proving, impostor], claimedModes: [.highPerformance, .standard])
        fixture.vnc = RecordingBackend([fastScenario(.genericVNC)], id: BackendID.vnc)
        let first = try await fixture.connectedModel()
        #expect(try fixture.secrets.secret(for: .provenIdentity(for: fixture.computer)) != nil)
        first.disconnect()

        let model = fixture.makeModel()
        model.start()
        try await waitUntil { if case .failed = model.phase { true } else { false } }
        guard case .failed(let failure) = model.phase, case .identityUnverifiable = failure else {
            Issue.record("expected the identity failure, got \(model.phase)")
            return
        }
        #expect(failure.recoveryActions.contains(.connectWithoutVerifying))
        #expect(fixture.vnc?.attempts == 0, "no fallback to a protocol that proves nothing")
        #expect(model.prompts.pending == nil, "nothing was asked, so nothing was sent")

        model.perform(.connectWithoutVerifying)
        try await waitUntil { model.phase == .connected }
        model.disconnect()
    }

    /// Once a saved computer's sessions were encrypted at its address, nothing answering there can
    /// talk it down to a session in clear: no fallback, no way to go ahead but adding it again.
    @Test func aComputerThatEncryptedBeforeIsNeverTalkedDownToASessionInClear() async throws {
        var inClear = fastScenario()
        inClear.encryptsSession = false
        var fixture = try Fixture([fastScenario(), inClear], claimedModes: [.highPerformance, .standard])
        fixture.vnc = RecordingBackend([fastScenario(.genericVNC)], id: BackendID.vnc)
        let first = try await fixture.connectedModel()
        #expect(try fixture.secrets.secret(for: .encryptedBefore(for: fixture.computer)) != nil)
        #expect(!first.statusLine.contains("Not Secure"))
        first.disconnect()

        let model = fixture.makeModel()
        model.start()
        try await waitUntil { if case .failed = model.phase { true } else { false } }
        guard case .failed(let failure) = model.phase, case .notEncrypted = failure else {
            Issue.record("expected the encryption failure, got \(model.phase)")
            return
        }
        #expect(!failure.recoveryActions.contains(.connectWithoutVerifying), "no way to go ahead in clear")
        #expect(fixture.vnc?.attempts == 0, "no fallback to plain VNC, which never encrypts")
    }

    @Test func highPerformanceFallbackExplainsMissingEncryption() async throws {
        var blocked = fastScenario()
        blocked.failure = (.negotiating, .modeUnavailable(mode: .highPerformance, reason: .requiresStreamEncryption))
        var standard = fastScenario()
        standard.encryptsSession = false
        let fixture = try Fixture([blocked, standard], claimedModes: [.highPerformance, .standard])
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        #expect(model.info?.mode == .standard)
        #expect(model.banner?.title == "Screen Sharing Isn’t Encrypted")
        #expect(model.banner?.message == "High Performance isn’t available. This mode requires stream encryption. \(SessionBanner.notEncryptedMessage)")
    }

    /// A computer that never encrypted (a server that leaves sessions in clear) is the user's to
    /// use, and says plainly that it is not secure.
    @Test func aComputerThatNeverEncryptedConnectsMarkedNotSecure() async throws {
        var inClear = fastScenario()
        inClear.encryptsSession = false
        let fixture = try Fixture([inClear])
        let model = try await fixture.connectedModel()
        #expect(model.statusLine.contains("Not Secure"))
        #expect(model.banner?.title == "Not Secure")
        #expect(try fixture.secrets.secret(for: .encryptedBefore(for: fixture.computer)) == nil)
        model.disconnect()
    }

    @Test func aRejectedSavedPasswordGoesOnceTheTypedOneHasWorked() async throws {
        var fixture = try Fixture(savePassword: false)
        try fixture.secrets.setSecret("stale", for: .remoteDesktopPassword(for: fixture.computer))
        fixture.computer.username = "demo"
        let model = fixture.makeModel()
        model.start()
        try await waitUntil {
            if case .credentials(let request) = model.prompts.pending?.prompt { request.attempt == 2 } else { false }
        }
        #expect(try fixture.secrets.secret(for: .remoteDesktopPassword(for: fixture.computer)) == "stale")
        model.prompts.reply(.credentials(username: "demo", password: "demo"), remember: false)
        try await waitUntil { model.phase == .connected }
        #expect(try fixture.secrets.secret(for: .remoteDesktopPassword(for: fixture.computer)) == nil)
        model.disconnect()
    }

    @Test func editingCredentialsAndThenGivingUpLosesNothing() async throws {
        let computer = ComputerConfiguration(host: "studio.local", username: "me")
        let secrets = InMemorySecretStore()
        try secrets.setSecret("pw", for: .remoteDesktopPassword(for: computer))
        let broker = PromptBroker(computer: computer, secrets: secrets)
        broker.forgetCredentials()
        let asking = Task { await broker.resolve(.credentials(CredentialRequest(context: .remoteDesktop(host: "studio.local")))) }
        try await waitUntil { broker.pending != nil }
        broker.cancelPending()
        #expect(await asking.value == .cancel)
        #expect(try secrets.secret(for: .remoteDesktopPassword(for: computer)) == "pw")
    }

    @Test func passwordsAreFiledByAddressAndOldOnesMoveToTheCurrentOne() async throws {
        let secrets = InMemorySecretStore()
        let computer = ComputerConfiguration(host: "Studio.local", username: "me")
        // Saved by an earlier version, under the computer alone.
        try secrets.setSecret("pw", for: SecretKey(computerID: computer.id, kind: .remoteDesktopPassword))
        try secrets.setSecret("ssh", for: SecretKey(computerID: computer.id, kind: .tunnelPassword))
        let broker = PromptBroker(computer: computer, secrets: secrets)
        #expect(try secrets.secret(for: SecretKey(computerID: computer.id, kind: .remoteDesktopPassword)) == nil)
        #expect(try secrets.secret(for: .remoteDesktopPassword(for: computer)) == "pw")
        #expect(try secrets.secret(for: .sshPassword(for: computer, server: computer.tunnelServer)) == "ssh")
        #expect(await broker.resolve(.credentials(CredentialRequest(context: .remoteDesktop(host: "")))) == .credentials(username: "me", password: "pw"))

        // The same computer at another address, or through a tunnel, is asked.
        var moved = computer
        moved.host = "elsewhere.example"
        var tunnelled = computer
        tunnelled.tunnel.isEnabled = true
        #expect(SecretKey.remoteDesktopPassword(for: tunnelled) != .remoteDesktopPassword(for: computer))
        let elsewhere = PromptBroker(computer: moved, secrets: secrets)
        let asking = Task { await elsewhere.resolve(.credentials(CredentialRequest(context: .remoteDesktop(host: "")))) }
        try await waitUntil { elsewhere.pending != nil }
        elsewhere.cancelPending()
        _ = await asking.value
        // Case does not make another address.
        var lowercase = computer
        lowercase.host = "studio.local"
        #expect(SecretKey.remoteDesktopPassword(for: lowercase) == .remoteDesktopPassword(for: computer))
    }
}
