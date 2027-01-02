// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0
// Modified 2026-12-12 for MiniBook.
// Modified 2026-12-12. Test local fitting without a remote resize.

import Foundation
import RemoteDesktopCore
import RemoteDesktopInteraction
@testable import RemoteDesktopRender
import RemoteDesktopSimulated
import RemoteDesktopTransport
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

    @Test func disconnectCancelsTheReconnectHeldForTheReturnToTheApp() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        toBackground(model)
        await model.backgroundTimeExpired()
        #expect(model.phase == .reconnecting(attempt: 1))
        model.disconnect()
        toForeground(model)
        #expect(model.phase == .closed && !model.isResuming)
        #expect(fixture.backend.attempts == 1)

        model.reconnect()
        try await waitUntil { model.phase == .connected }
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
    private func fittedSession(toolbar: DisplayEdge? = nil) async throws -> (SessionModel, SimulatedSession) {
        var fixture = try Fixture()
        fixture.computer.display = .fitToDevice
        let model = fixture.makeModel()
        if let toolbar {
            model.setLargeScreen(.pad)
            stageToolbar(toolbar, on: model)
        } else {
            model.stageLayoutChanged(size: Self.onItsSide, safeArea: .zero, deviceScale: 2)
        }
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

    @Test func theFirstDisplayFillsTheSpaceAboveTheToolbar() async throws {
        var fixture = try Fixture()
        fixture.computer.display = .fitToDevice
        let model = fixture.makeModel()
        defer { model.disconnect() }
        let size = CGSize(width: 402, height: 874)
        let screen = SessionLayout.Screen(size: size, safe: ViewInsets(top: 116, bottom: 34))
        let layout = SessionLayout(screen, panel: nil, contents: ToolbarContents())
        model.stageLayoutChanged(size: size, safeArea: screen.safe, deviceScale: 3, displayPane: layout.desktop.size)
        model.start()
        try await waitUntil { model.phase == .connected && model.selectedDisplay?.kind == .virtual }
        model.stageLayoutChanged(size: size, safeArea: layout.insets(in: size), deviceScale: 3, displayPane: layout.desktop.size)
        await model.waitUntilPaneIsSizedFor(answered: true)
        let mac = try #require(fixture.backend.sessions.first)
        #expect(mac.requestedDisplays.isEmpty)
        let frame = model.uiState.viewport.contentFrame
        #expect(abs(frame.width - 402) < 1)
        #expect(abs(frame.height - 664) < 1)
    }

    @Test func temporaryInsetsLeaveTheRequestedDisplayAloneUntilTheToolbarDrops() async throws {
        var fixture = try Fixture()
        fixture.computer.display = .fitToDevice
        let model = fixture.makeModel()
        defer { model.disconnect() }
        let size = Self.onItsSide
        let screen = SessionLayout.Screen(size: size, safe: ViewInsets(top: 76, bottom: 20), keyboard: 402)
        func layout(_ edge: DisplayEdge, panel: SessionLayout.Panel? = nil, collapsed: Bool = false) -> SessionLayout {
            SessionLayout(screen, panel: panel, position: .init(edge: edge), collapsed: collapsed, contents: ToolbarContents())
        }
        let bottom = layout(.bottom), side = layout(.right)
        model.stageLayoutChanged(size: size, safeArea: bottom.insets(in: size), deviceScale: 2, displayPane: bottom.desktop.size)
        model.start()
        try await waitUntil { model.phase == .connected && model.selectedDisplay?.kind == .virtual }
        let mac = try #require(fixture.backend.sessions.first)
        func check(_ insets: ViewInsets, pane: CGSize = bottom.desktop.size, requests: Int = 0) async {
            model.stageLayoutChanged(size: size, safeArea: insets, deviceScale: 2, displayPane: pane)
            await model.waitUntilPaneIsSizedFor(answered: true)
            #expect(mac.requestedDisplays.count == requests)
        }
        let original = model.uiState.viewport.contentFrame
        for panel in SessionLayout.Panel.allCases {
            if panel == .more { model.openMore() } else { model.setInputPanel(panel == .keyboard ? .systemKeyboard : .trackpad) }
            let open = layout(.bottom, panel: panel)
            await check(open.insets(in: size))
            let frame = model.uiState.viewport.contentFrame
            #expect(frame.width < bottom.desktop.width)
            #expect(abs(frame.center.x - open.desktop.midX) < 1)
            #expect(abs(frame.center.y - open.desktop.midY) < 1)
            model.controls.closeMore()
            model.setInputPanel(.hidden)
            await check(bottom.insets(in: size))
            #expect(model.uiState.viewport.contentFrame == original)
        }
        model.uiState.isPasswordEntryPresented = true
        await check(ViewInsets(top: 76, bottom: 452))
        model.uiState.isPasswordEntryPresented = false
        await check(bottom.insets(in: size))
        mac.simulateNotice(.message("Connected"))
        try await waitUntil { model.banner?.title == "Connected" }
        await check(bottom.insets(in: size))
        model.dismissBanner()
        model.setControlsCollapsed(true)
        await check(layout(.bottom, collapsed: true).insets(in: size))
        #expect(abs(model.uiState.viewport.contentFrame.center.y - original.center.y - 30) < 1)
        model.setControlsCollapsed(false)
        await check(bottom.insets(in: size))
        #expect(model.uiState.viewport.contentFrame == original)
        model.showDesktopOnly()
        await check(.zero)
        #expect(abs(model.uiState.viewport.contentFrame.center.y - size.height / 2) < 1)
        model.setFullScreen(false)
        model.setControlsCollapsed(false)
        await check(bottom.insets(in: size))

        // A preview can last longer than the debounce interval. Only the drop changes the saved position.
        await check(side.insets(in: size))
        model.moveControls(to: .init(edge: .right), pose: screen.pose)
        await check(side.insets(in: size), pane: side.desktop.size, requests: 1)
        #expect(abs(model.uiState.viewport.contentFrame.height - 936) < 1)
        model.moveControls(to: .init(edge: .left), pose: screen.pose)
        await check(layout(.left).insets(in: size), pane: side.desktop.size, requests: 1)
    }

    @Test(arguments: [InputPanel.systemKeyboard, .trackpad, .hidden])
    func aToolbarDropResizesBeforeThePanelCloses(panel: InputPanel) async throws {
        var fixture = try Fixture()
        fixture.computer.display = .fitToDevice
        let model = fixture.makeModel()
        defer { model.disconnect() }
        if panel == .hidden {
            model.setFullScreen(true)
            model.setWindowed(true)
        }
        let size = Self.onItsSide
        let screen = SessionLayout.Screen(size: size, safe: .init(top: 76, bottom: 20), keyboard: 402)
        func stage(_ edge: DisplayEdge, _ panel: SessionLayout.Panel?) {
            let place = ControlStripPosition(edge: edge)
            let layout = SessionLayout(screen, panel: panel, position: place, contents: ToolbarContents())
            let usual = SessionLayout(screen, panel: nil, position: place, contents: ToolbarContents())
            model.stageLayoutChanged(size: size, safeArea: layout.insets(in: size), deviceScale: 2, displayPane: usual.desktop.size)
        }
        stage(.bottom, nil)
        model.start()
        try await waitUntil { model.phase == .connected && model.selectedDisplay?.kind == .virtual }
        let mac = try #require(fixture.backend.sessions.first)
        model.setInputPanel(panel)
        let open: SessionLayout.Panel? = panel == .hidden ? nil : panel == .trackpad ? .trackpad : .keyboard
        stage(.bottom, open)
        await model.waitUntilPaneIsSizedFor(answered: true)
        #expect(mac.requestedDisplays.isEmpty)
        model.moveControls(to: .init(edge: .right), pose: screen.pose)
        stage(.right, open)
        await model.waitUntilPaneIsSizedFor(answered: true)
        #expect(mac.requestedDisplays.count == 1)
        model.setInputPanel(.hidden)
        stage(.right, nil)
        await model.waitUntilPaneIsSizedFor(answered: true)
        #expect(mac.requestedDisplays.count == 1)
    }

    @Test(arguments: [false, true])
    func movingTheToolbarBackKeepsTheChosenZoomAndCentre(onDuo: Bool) async throws {
        var fixture = try Fixture()
        fixture.computer.display = .fitToDevice
        let model = fixture.makeModel()
        defer { model.disconnect() }
        let size = onDuo ? CGSize(width: 669, height: 951) : Self.onItsSide
        let screen = SessionLayout.Screen(size: size, safe: onDuo ? .init(top: 82, bottom: 34) : .init(top: 76, bottom: 20))
        func stage(_ edge: DisplayEdge) {
            model.moveControls(to: .init(edge: edge), pose: screen.pose)
            let layout = SessionLayout(screen, panel: nil, position: .init(edge: edge), contents: ToolbarContents())
            model.stageLayoutChanged(size: size, safeArea: layout.insets(in: size), deviceScale: onDuo ? 3 : 2, displayPane: layout.desktop.size)
        }
        stage(.bottom)
        model.start()
        try await waitUntil { model.phase == .connected && model.selectedDisplay?.kind == .virtual }
        let mac = try #require(fixture.backend.sessions.first)
        func centre() -> PixelPoint {
            let view = model.uiState.viewport
            return view.remotePoint(for: view.availableRect.center)
        }
        for zoom in [1.0, 3.0] {
            if zoom > 1 {
                model.uiState.viewport.zoom(by: zoom, around: .init(x: 300, y: 400))
                model.uiState.viewport.pan(by: .init(dx: 45, dy: -70))
            }
            let before = model.uiState.viewport, anchor = centre()
            for edge in [DisplayEdge.left, .bottom] {
                stage(edge)
                await model.waitUntilPaneIsSizedFor(answered: true)
                if onDuo {
                    let expected = edge == .bottom ? PixelSize(width: 1642, height: 1902) : PixelSize(width: 1368, height: 1902)
                    #expect(model.selectedDisplay?.pixelSize == expected)
                    #expect(model.selectedDisplay?.scale == 1)
                    let pixels = model.uiState.viewport.magnification
                    let previous = 3 * zoom * (edge == .bottom ? 775 : 835) / 1902
                    #expect(abs(pixels - previous) < 0.01)
                    let frame = model.uiState.viewport.contentFrame
                    let geometry = RenderGeometry(viewSize: size, deviceScale: 3,
                                                  contentFrame: CGRect(x: frame.x, y: frame.y, width: frame.width, height: frame.height),
                                                  remoteScale: model.selectedDisplay?.scale ?? 1)
                    let image = CursorImage(pixelSize: .init(width: 16, height: 16), bgraPixels: Data(count: 1024), hotspot: .zero)
                    let cursor = try #require(CursorLayout.frame(pointer: .zero, image: image, geometry: geometry, displayPixelSize: expected))
                    #expect(abs(cursor.width * 3 / 16 - max(3, previous)) < 0.01)
                }
            }
            #expect(abs(model.uiState.viewport.scale - before.scale) < 0.001)
            #expect(abs(centre().x - anchor.x) < 1 && abs(centre().y - anchor.y) < 1)
        }
        #expect(mac.requestedDisplays.count == 4)
        stage(.left)
        model.uiState.viewport.zoom(by: 0.8, around: .init(x: 320, y: 400))
        model.uiState.viewport.pan(by: .init(dx: -36, dy: 30))
        let changed = model.uiState.viewport, point = centre()
        await model.waitUntilPaneIsSizedFor(answered: true)
        let final = model.uiState.viewport
        #expect(abs(centre().x / Double(final.contentSize.width) - point.x / Double(changed.contentSize.width)) < 0.001)
        #expect(abs(centre().y / Double(final.contentSize.height) - point.y / Double(changed.contentSize.height)) < 0.001)
        #expect(abs(final.scale / final.fitScale - 2.4) < 0.01)
    }

    @Test(arguments: [900, 1000])
    func aKnownMacStartsAtTheNarrowWindowsSize(height: Int) async throws {
        var scenario = fastScenario()
        scenario.minimumVirtualPointSize = PixelSize(width: 200, height: 200)
        var fixture = try Fixture([scenario])
        fixture.kind = .mac
        fixture.computer.display = .fitToDevice
        fixture.computer.prefersRetina = false
        let model = fixture.makeModel()
        defer { model.disconnect() }
        model.setWindowed(true)
        model.stageLayoutChanged(size: CGSize(width: 420, height: height), safeArea: ViewInsets(left: 68), deviceScale: 2,
                                 displayPane: CGSize(width: 352, height: height))
        model.start()
        try await waitUntil { model.phase == .connected && model.selectedDisplay?.kind == .virtual }
        await model.waitUntilPaneIsSizedFor(answered: true)
        let mac = try #require(fixture.backend.sessions.first)
        #expect(fixture.backend.requestedOptions.first?.displays == .virtual([
            VirtualDisplayRequest(pointSize: .init(width: 704, height: height * 2), scale: 1)
        ]))
        #expect(mac.requestedDisplays.isEmpty)
    }

    @Test func droppingTheToolbarAgainRetriesARefusedSize() async throws {
        var fixture = try Fixture()
        fixture.computer.display = .fitToDevice
        let model = fixture.makeModel()
        defer { model.disconnect() }
        let size = Self.onItsSide
        func stage(_ edge: DisplayEdge) {
            let layout = SessionLayout(.init(size: size), panel: nil, position: .init(edge: edge), contents: ToolbarContents())
            model.stageLayoutChanged(size: size, safeArea: layout.insets(in: size), deviceScale: 2, displayPane: layout.desktop.size)
        }
        stage(.bottom)
        model.start()
        try await waitUntil { model.phase == .connected && model.selectedDisplay?.kind == .virtual }
        let mac = try #require(fixture.backend.sessions.first)
        let original = model.selectedDisplay?.pixelSize
        mac.refuseNextDisplayChange()
        for edge in [DisplayEdge.left, .bottom, .left] {
            stage(edge)
            await model.waitUntilPaneIsSizedFor(answered: true)
            if edge == .bottom {
                #expect(mac.requestedDisplays.count == 1)
                #expect(model.selectedDisplay?.pixelSize == original)
            }
        }
        #expect(mac.requestedDisplays.count == 2)
        #expect(mac.requestedDisplays.first == mac.requestedDisplays.last)
        #expect(model.selectedDisplay?.pixelSize != original)
    }

    private func stageToolbar(_ edge: DisplayEdge, on model: SessionModel, size: CGSize = SessionResilienceTests.onItsSide) {
        let reach = DeckLayout.keyboardReach(in: ViewSize(width: size.width, height: size.height), bottomInset: 20, choice: model.uiState.keyboardChoice)
        let screen = SessionLayout.Screen(size: size, safe: .init(top: 76, bottom: 20), isWindowed: model.uiState.isWindowed,
                                          keyboard: reach, grip: SessionLayout.grip, hasOwnKeyboard: true)
        let position = ControlStripPosition(edge: edge)
        model.moveControls(to: position, pose: screen.pose)
        let contents = ToolbarContents(keepsPanels: true)
        let panel: SessionLayout.Panel? = model.uiState.isMoreOpen ? .more
            : model.uiState.deckSurface.map { $0 == .keyboard ? .keyboard : .trackpad }
        let layout = SessionLayout(screen, panel: panel, position: position, contents: contents,
                                   panelWidth: model.uiState.sidePanelWidth.map { CGFloat($0) })
        let panes = SessionLayout.displayPanes(on: screen, position: position, contents: contents)
        model.stageLayoutChanged(size: size, safeArea: layout.insets(in: size), deviceScale: 2, displayPane: panes.size, alternatePanes: panes.alternatives)
    }

    @Test(arguments: [DisplayEdge.bottom, .left, .right], [false, true])
    func aRoundTripKeepsTheDesktopPannedToTheEdge(toolbar: DisplayEdge, pointerInView: Bool) async throws {
        let (model, mac) = try await fittedSession(toolbar: toolbar)
        defer { model.disconnect() }
        var requests = 0
        let panels: [(InputPanel, KeyboardChoice?)] = [
            (.hidden, nil), (.trackpad, nil), (.systemKeyboard, .keyboard), (.systemKeyboard, .keyboardAndTrackpad),
        ]
        for (panel, choice) in panels {
            if let choice { model.setKeyboardChoice(choice) } else { model.setInputPanel(panel) }
            #expect(model.uiState.inputPanel == panel)
            if let choice { #expect(model.uiState.keyboardChoice == choice) }
            stageToolbar(toolbar, on: model)
            await model.waitUntilPaneIsSizedFor(answered: true)
            #expect(mac.requestedDisplays.count == requests)
            for edge in DisplayEdge.allCases {
                model.uiState.viewport.setMode(.fit)
                let centre = model.uiState.viewport.availableRect.center
                model.pointerMoved(to: centre)
                model.uiState.viewport.zoom(by: 3, around: centre)
                let amount = edge == .left || edge == .top ? 5000.0 : -5000.0
                model.uiState.viewport.pan(by: edge.isVertical ? .init(dx: amount, dy: 0) : .init(dx: 0, dy: amount))
                if pointerInView { model.pointerMoved(to: centre) }
                let before = model.uiState.viewport
                let point = before.remotePoint(for: centre)
                for destination in [toolbar.isVertical ? toolbar.opposite : .left, toolbar] {
                    stageToolbar(destination, on: model)
                    await model.waitUntilPaneIsSizedFor(answered: true)
                    if !toolbar.isVertical { requests += 1 }
                    #expect(mac.requestedDisplays.count == requests)
                }
                let after = model.uiState.viewport
                let returned = after.remotePoint(for: after.availableRect.center)
                #expect(abs(returned.x - point.x) < 1)
                #expect(abs(returned.y - point.y) < 1)
                #expect(abs(after.scale - before.scale) < 0.001)
            }
        }
    }

    @Test(arguments: [DisplayEdge.top, .bottom])
    func theEdgeStaysInViewAsTheToolbarMovesBesideTheKeyboard(_ edge: DisplayEdge) async throws {
        let (model, _) = try await fittedSession(toolbar: .bottom)
        defer { model.disconnect() }
        model.setKeyboardChoice(.keyboard)
        stageToolbar(.bottom, on: model)
        let centre = model.uiState.viewport.availableRect.center
        model.uiState.viewport.zoom(by: 3, around: centre)
        model.uiState.viewport.pan(by: .init(dx: 0, dy: edge == .top ? 5000 : -5000))
        model.pointerMoved(to: centre)
        for destination in [DisplayEdge.left, .bottom] {
            stageToolbar(destination, on: model)
            await model.waitUntilPaneIsSizedFor(answered: true)
            let view = model.uiState.viewport
            let gap = edge == .top ? view.availableRect.minY - view.contentFrame.minY : view.contentFrame.maxY - view.availableRect.maxY
            #expect(abs(gap) < 1)
        }
    }

    @Test func openingAPanelAndMovingThePointerStillBringItIntoView() async throws {
        let (model, _) = try await fittedSession(toolbar: .left)
        defer { model.disconnect() }
        model.setInputMode(.trackpad)
        model.uiState.viewport.zoom(by: 3, around: model.uiState.viewport.availableRect.center)
        func seesPointer() -> Bool {
            let view = model.uiState.viewport
            return view.availableRect.contains(view.viewPoint(for: model.uiState.pointer))
        }
        model.uiState.viewport.pan(by: .init(dx: 0, dy: 5000))
        #expect(!seesPointer())
        for (panel, edge) in [(InputPanel.trackpad, DisplayEdge.right), (.systemKeyboard, .left), (.hidden, .right)] {
            model.setInputPanel(panel)
            stageToolbar(edge, on: model)
            #expect(seesPointer())
            model.uiState.viewport.pan(by: .init(dx: 0, dy: 5000))
            #expect(!seesPointer())
        }
        stageToolbar(.left, on: model)
        #expect(!seesPointer())
        let pointer = model.uiState.pointer
        for (phase, x, time) in [(TouchSample.Phase.began, 200.0, 1.0), (.moved, 230, 1.1), (.ended, 230, 1.2)] {
            model.handleTouches([TouchSample(id: 1, phase: phase, location: ViewPoint(x: x, y: 200), timestamp: time)], on: .stage)
        }
        #expect(model.uiState.pointer != pointer)
        #expect(seesPointer())
    }

    private func panAwayFromPointer(_ model: SessionModel) -> ViewportModel {
        let centre = model.uiState.viewport.availableRect.center
        model.pointerMoved(to: centre)
        model.uiState.viewport.zoom(by: 3, around: centre)
        model.uiState.viewport.pan(by: .init(dx: 5000, dy: 0))
        let panned = model.uiState.viewport
        #expect(!panned.availableRect.contains(panned.viewPoint(for: model.uiState.pointer)))
        return panned
    }

    @Test func moreInPlaceOfTheSideTrackpadKeepsTheDesktopPanned() async throws {
        let (model, mac) = try await fittedSession(toolbar: .bottom)
        defer { model.disconnect() }
        model.setInputPanel(.trackpad)
        stageToolbar(.bottom, on: model)
        let panned = panAwayFromPointer(model)
        model.openMore()
        stageToolbar(.bottom, on: model)
        #expect(model.uiState.isMoreOpen)
        #expect(model.uiState.viewport == panned)
        model.controls.closeMore()
        stageToolbar(.bottom, on: model)
        #expect(model.uiState.viewport == panned)
        await model.waitUntilPaneIsSizedFor(answered: true)
        #expect(mac.requestedDisplays.isEmpty)
    }

    @Test func draggingOutwardAtTheWidestTrackpadKeepsTheDesktopPanned() async throws {
        let (model, mac) = try await fittedSession(toolbar: .bottom)
        defer { model.disconnect() }
        model.setInputPanel(.trackpad)
        model.setSidePanelWidth(600)
        stageToolbar(.bottom, on: model)
        model.setWindowed(true)
        let narrow = CGSize(width: 1000, height: 750)
        stageToolbar(.bottom, on: model, size: narrow)
        await model.waitUntilPaneIsSizedFor(answered: true)
        let requests = mac.requestedDisplays.count
        let panned = panAwayFromPointer(model)
        #expect(panned.safeAreaInsets.right == 500 + Double(SessionLayout.gap))
        #expect(model.uiState.sidePanelWidth == 600)
        model.setSidePanelWidth(500, isFinal: false)
        stageToolbar(.bottom, on: model, size: narrow)
        #expect(model.uiState.viewport == panned)
        model.setSidePanelWidth(500)
        stageToolbar(.bottom, on: model, size: narrow)
        await model.waitUntilPaneIsSizedFor(answered: true)
        #expect(model.uiState.viewport == panned)
        #expect(mac.requestedDisplays.count == requests)
    }

    @Test func moreRevealsThePointerItWouldCoverInTouchMode() async throws {
        let (model, mac) = try await fittedSession(toolbar: .bottom)
        defer { model.disconnect() }
        model.setInputMode(.touch)
        model.setInputPanel(.hidden)
        stageToolbar(.bottom, on: model)
        #expect(model.deckPage == nil && model.uiState.inputMode == .touch)
        let size = Self.onItsSide
        let screen = SessionLayout.Screen(size: size, safe: .init(top: 76, bottom: 20), grip: SessionLayout.grip, hasOwnKeyboard: true)
        let position = ControlStripPosition(edge: .bottom), contents = ToolbarContents(keepsPanels: true)
        let panes = SessionLayout.displayPanes(on: screen, position: position, contents: contents)
        let goal = SessionLayout(screen, panel: .more, position: position, contents: contents).insets(in: size)
        let before = model.stagePanel, start = model.uiState.viewport.safeAreaInsets
        let room = model.uiState.viewport.availableRect
        model.uiState.viewport.zoom(by: 3, around: room.center)
        model.pointerMoved(to: .init(x: room.maxX - 80, y: room.midY))
        let zoomed = model.uiState.viewport
        #expect(zoomed.viewPoint(for: model.uiState.pointer).x > zoomed.bounds.inset(by: goal).maxX)
        model.openMore()
        // Deliver the previous measurement before the first frame of the new layout.
        model.stageLayoutChanged(size: size, safeArea: start, goal: start, deviceScale: 2,
                                 displayPane: panes.size, alternatePanes: panes.alternatives, panel: before)
        #expect(model.uiState.viewport == zoomed)
        model.stageLayoutChanged(size: size, safeArea: start, goal: goal, deviceScale: 2,
                                 displayPane: panes.size, alternatePanes: panes.alternatives, panel: model.stagePanel)
        stageToolbar(.bottom, on: model)
        let shown = model.uiState.viewport
        #expect(shown.safeAreaInsets == goal)
        #expect(shown.availableRect.contains(shown.viewPoint(for: model.uiState.pointer)))
        await model.waitUntilPaneIsSizedFor(answered: true)
        #expect(mac.requestedDisplays.isEmpty)
    }

    private func stageWindow(_ model: SessionModel, width: CGFloat, height: CGFloat, edge: DisplayEdge) {
        let size = CGSize(width: width, height: height)
        let screen = SessionLayout.Screen(size: size, isWindowed: true, grip: SessionLayout.grip)
        let position = ControlStripPosition(edge: edge)
        model.moveControls(to: position, pose: screen.pose)
        let layout = SessionLayout(screen, panel: nil, position: position, contents: ToolbarContents())
        let panes = SessionLayout.displayPanes(on: screen, position: position, contents: ToolbarContents())
        model.stageLayoutChanged(size: size, safeArea: layout.insets(in: size), deviceScale: 2,
                                 displayPane: panes.size, alternatePanes: panes.alternatives)
    }

    @Test func resizingAcrossTheRetinaLimitChangesScaleBeforeTheToolbarMoves() async throws {
        var fixture = try Fixture()
        fixture.computer.display = .fitToDevice
        let model = fixture.makeModel()
        defer { model.disconnect() }
        model.setWindowed(true)
        func stage(_ width: CGFloat) {
            stageWindow(model, width: width, height: 1000, edge: .bottom)
        }
        stage(810)
        model.start()
        try await waitUntil { model.phase == .connected && model.selectedDisplay?.kind == .virtual }
        let mac = try #require(fixture.backend.sessions.first)
        #expect(model.selectedDisplay?.scale == 2)
        for (width, requests, scale) in [(811, 0, 2.0), (808, 1, 1.0), (810, 2, 2.0)] {
            stage(CGFloat(width))
            await model.waitUntilPaneIsSizedFor(answered: true)
            #expect(mac.requestedDisplays.count == requests)
            #expect(model.selectedDisplay?.scale == scale)
        }
    }

    @Test(arguments: [false, true])
    func tailRemoteKeepsRetinaThroughSmallWindowChanges(reportsScale: Bool) async throws {
        var scenario = fastScenario()
        scenario.account = nil
        scenario.minimumVirtualPointSize = PixelSize(width: 640, height: 480)
        scenario.reportedVirtualScale = reportsScale ? nil : 1
        var fixture = try Fixture()
        fixture.backend = RecordingBackend([scenario], id: BackendID.tailRemote)
        fixture.computer.backendID = BackendID.tailRemote
        fixture.computer.display = .fitToDevice
        let model = fixture.makeModel()
        defer { model.disconnect() }
        model.setWindowed(true)
        stageWindow(model, width: 662, height: 1000, edge: .bottom)
        model.start()
        try await waitUntil { model.phase == .connected && model.selectedDisplay?.kind == .virtual }
        let server = try #require(fixture.backend.sessions.first)
        #expect(model.selectedDisplay?.scale == (reportsScale ? 2 : 1))
        for (width, scales) in [(664, [Int]()), (660, [1]), (662, [1, 2]), (664, [1, 2])] {
            stageWindow(model, width: CGFloat(width), height: 1000, edge: .bottom)
            await model.waitUntilPaneIsSizedFor(answered: true)
            #expect(server.requestedDisplays.compactMap { $0.first?.scale } == scales)
        }
    }

    @Test(arguments: [(760, DisplayEdge.bottom), (812, .bottom), (1200, .bottom), (1120, .bottom), (1120, .top), (1120, .left),
                      (1010, .bottom), (1012, .bottom)])
    func everyToolbarPositionUsesTheSameDisplayScale(width: Int, start: DisplayEdge) async throws {
        var fixture = try Fixture()
        fixture.computer.display = .fitToDevice
        let model = fixture.makeModel()
        defer { model.disconnect() }
        model.setWindowed(true)
        func stage(_ edge: DisplayEdge) {
            stageWindow(model, width: CGFloat(width), height: width < 1000 ? 1000 : 420, edge: edge)
        }
        stage(start)
        model.start()
        try await waitUntil { model.phase == .connected && model.selectedDisplay?.kind == .virtual }
        let mac = try #require(fixture.backend.sessions.first)
        let scale = width == 812 || width == 1010 ? 2.0 : 1.0
        #expect(model.selectedDisplay?.scale == scale)
        let cycle: [DisplayEdge] = [.bottom, .top, .left]
        let index = try #require(cycle.firstIndex(of: start))
        for drop in 1...cycle.count {
            let edge = cycle[(index + drop) % cycle.count]
            stage(edge)
            await model.waitUntilPaneIsSizedFor(answered: true)
            #expect(mac.requestedDisplays.count == drop)
            #expect(model.selectedDisplay?.scale == scale)
            if scale == 1 { #expect(abs(model.uiState.viewport.magnification - 1) < 0.01) }
        }
    }

    @Test func aNarrowWindowKeepsItsFirstDisplayWhenTheComputerAllowsSmallerOnes() async throws {
        var scenario = fastScenario()
        scenario.minimumVirtualPointSize = PixelSize(width: 200, height: 200)
        var fixture = try Fixture([scenario])
        fixture.computer.display = .fitToDevice
        fixture.computer.prefersRetina = false
        fixture.computer.hasSecondaryDisplay = true
        let model = fixture.makeModel()
        defer { model.disconnect() }
        model.setWindowed(true)
        model.stageLayoutChanged(size: CGSize(width: 420, height: 900), safeArea: ViewInsets(left: 68), deviceScale: 2,
                                 displayPane: CGSize(width: 352, height: 900))
        model.start()
        try await waitUntil { model.phase == .connected && model.selectedDisplay?.kind == .virtual }
        await model.waitUntilPaneIsSizedFor(answered: true)
        let mac = try #require(fixture.backend.sessions.first)
        #expect(mac.requestedDisplays.isEmpty)
        #expect(abs(model.uiState.viewport.contentFrame.height - 900) < 2)
        let accepted = model.selectedDisplay?.pixelSize
        model.stageLayoutChanged(size: CGSize(width: 421, height: 900), safeArea: ViewInsets(left: 68), deviceScale: 2,
                                 displayPane: CGSize(width: 353, height: 900))
        await model.waitUntilPaneIsSizedFor(answered: true)
        #expect(mac.requestedDisplays.isEmpty)
        model.windowScreenChanged(showsHDR: true)
        await model.waitUntilPaneIsSizedFor(answered: true)
        #expect(mac.requestedDisplays.last?.first?.pointSize == accepted)
        #expect(mac.requestedDisplays.last?.first?.wantsHDR == true)
        model.externalScreenChanged(ExternalScreen(size: .init(width: 1920, height: 1080), scale: 1))
        await model.waitUntilPaneIsSizedFor(answered: true)
        #expect(mac.requestedDisplays.last?.first?.pointSize == accepted)
        #expect(mac.requestedDisplays.last?.last?.pointSize == PixelSize(width: 1920, height: 1080))
    }

    @Test func aWindowResizeIgnoresTinyGapsButCorrectsVisibleOnes() async throws {
        var fixture = try Fixture()
        fixture.computer.display = .fitToDevice
        let model = fixture.makeModel()
        defer { model.disconnect() }
        func resize(_ width: CGFloat) {
            model.stageLayoutChanged(size: CGSize(width: width, height: 968), safeArea: ViewInsets(bottom: 68), deviceScale: 2,
                                     displayPane: CGSize(width: width, height: 900))
        }
        resize(1000)
        model.start()
        try await waitUntil { model.phase == .connected && model.selectedDisplay?.kind == .virtual }
        let mac = try #require(fixture.backend.sessions.first)
        resize(1004)
        await model.waitUntilPaneIsSizedFor(answered: true)
        #expect(mac.requestedDisplays.isEmpty)
        for width in [1010, 1040, 1060] { resize(CGFloat(width)) }
        await model.waitUntilPaneIsSizedFor(answered: true)
        #expect(mac.requestedDisplays.count == 1)
        #expect(abs(model.uiState.viewport.contentFrame.width - 1060) < 1)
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

@MainActor
@Suite struct PanelFitTests {
    private func stage(_ screen: SessionLayout.Screen, on model: SessionModel, deviceScale: Double = 2) -> CGSize {
        let panes = model.displayPanes(on: screen, position: .init(edge: .left), contents: ToolbarContents())
        model.stageLayoutChanged(size: screen.size, safeArea: screen.safe, deviceScale: deviceScale,
                                 displayPane: panes.size, alternatePanes: panes.alternatives)
        return panes.size
    }

    @Test func automaticHeightFollowsThePictureUntilTheHandleMoves() throws {
        let fixture = try Fixture()
        let model = fixture.makeModel()
        defer { model.disconnect() }
        var screen = SessionLayout.Screen(size: CGSize(width: 466, height: 678), safe: .init(bottom: 34, right: 84),
                                          isFullScreen: true, column: .init(edge: .right, width: 84, free: 82..<666), keyboard: 262)
        screen.hasTallPanels = true
        screen.padContent = .trackpad
        var viewport = ViewportModel(viewSize: ViewSize(width: 466, height: 678), contentSize: PixelSize(width: 2560, height: 1600))
        func measure() throws -> (edge: CGFloat, gap: CGFloat) {
            screen.bottomPanel = model.bottomPanel
            let layout = SessionLayout(screen, panel: .trackpad, position: .init(edge: .right), contents: ToolbarContents())
            viewport.safeAreaInsets = layout.insets(in: screen.size)
            let frame = try #require(layout.panel)
            let edge = frame.minY - layout.spareHeight(under: viewport, on: screen)
            return (edge, edge - viewport.contentFrame.maxY)
        }
        let start = try measure()
        #expect(abs(start.gap - 8) < 0.01)
        model.setBottomPanelHeight(screen.size.height - start.edge - 35, isFinal: false)
        #expect(try measure().edge == start.edge + 35)
        model.finishBottomPanelDrag()
        #expect(try measure().edge == start.edge + 35)
        model.setBottomPanelHeight(nil)
        #expect(try measure().gap == start.gap)
    }

    @Test(arguments: [true, false])
    func identifyingAMacKeepsTheDisplayAndMakesRoomForApps(canShowSpaces: Bool) async throws {
        var scenario = fastScenario()
        scenario.fileTransferCanBrowse = false
        var fixture = try Fixture([scenario])
        fixture.backend = RecordingBackend([scenario], id: BackendID.appleScreenSharing)
        fixture.computer.display = .fitToDevice
        if canShowSpaces {
            fixture.ssh = SSHServices(connector: ScriptedSSHConnector(.init()), hostKeys: InMemoryKnownHostsStore(),
                                      keys: SSHKeyStore(secrets: fixture.secrets))
        }
        var preferences = SessionPreferences(defaults: fixture.defaults)
        preferences.inputPanel = .trackpad
        preferences.bottomPanelHeight = 118
        preferences.save(to: fixture.defaults)
        let model = fixture.makeModel()
        defer { model.disconnect() }
        var screen = SessionLayout.Screen(size: CGSize(width: 466, height: 678), safe: .init(top: 44, bottom: 34, right: 84),
                                          column: .init(edge: .right, width: 84, free: 174..<666), keyboard: 262)
        screen.hasTallPanels = true
        #expect(model.kind == nil)
        let first = stage(screen, on: model)
        model.start()
        try await waitUntil { model.phase == .connected && model.selectedDisplay?.kind == .virtual && !model.isDisplayReconfiguring }
        let mac = try #require(fixture.backend.sessions.first)
        #expect(model.showsAppsPage)
        model.setDeckPage(.apps)
        screen.bottomPanel = model.bottomPanel
        #expect(model.bottomPanel.content == (canShowSpaces ? .spaces : .appNotice))
        #expect(model.bottomPanel.inlineNotice == !canShowSpaces)
        let layout = SessionLayout(screen, panel: .page, position: .init(edge: .left), contents: ToolbarContents(), hasAppRow: canShowSpaces)
        let usable = try #require(layout.panel).height - 16 - SessionLayout.heightHandleInset
        #expect(usable >= (canShowSpaces ? 50 + 72 + 56 + 64 : DeckLayout.leastInlineHeight))
        #expect(stage(screen, on: model) == first)
        await model.waitUntilPaneIsSizedFor(answered: true)
        #expect(mac.requestedDisplays.isEmpty)
        model.setBottomPanelHeight(nil)
        let reset = stage(screen, on: model)
        #expect(reset == CGSize(width: 398, height: canShowSpaces ? 202 : 350))
        await model.waitUntilPaneIsSizedFor(answered: true)
        #expect(mac.requestedDisplays.count == 1)
        model.setBottomPanelHeight(118, isFinal: false)
        #expect(stage(screen, on: model) == reset)
        model.finishBottomPanelDrag()
        let committed = stage(screen, on: model)
        await model.waitUntilPaneIsSizedFor(answered: true)
        #expect(mac.requestedDisplays.count == 2)
        model.setInputPanel(.hidden)
        model.setInputPanel(.trackpad)
        #expect(stage(screen, on: model) == committed)
        model.setBottomPanelHeight(nil)
        #expect(stage(screen, on: model) == reset)
    }

    @Test(arguments: [true, false])
    func unfoldingFromABookThroughALaptopRestoresTheFlatPanelAndItsDisplay(visible: Bool) async throws {
        var fixture = try Fixture()
        fixture.computer.display = .fitToDevice
        let model = fixture.makeModel()
        defer { model.disconnect() }
        model.setInputContext(isBook: false, accessories: [])
        if visible { model.setInputPanel(.trackpad) }
        let flat = SessionLayout.Screen(size: CGSize(width: 669, height: 951), safe: .init(top: 82, bottom: 34), keyboard: 300)
        let first = stage(flat, on: model)
        model.start()
        try await waitUntil { model.phase == .connected && model.selectedDisplay?.kind == .virtual && !model.isDisplayReconfiguring }
        let mac = try #require(fixture.backend.sessions.first)
        model.setInputContext(isBook: true, accessories: [])
        if visible { model.setInputPanel(.hidden) }
        #expect(model.uiState.inputPanel == (visible ? .hidden : .trackpad))
        let book = SessionLayout.Screen(size: CGSize(width: 951, height: 669), fold: 455..<495, keyboard: 227)
        _ = stage(book, on: model)
        await model.waitUntilPaneIsSizedFor(answered: true)
        #expect(mac.requestedDisplays.count == 1)
        model.setDeckDocked(true)
        model.setInputContext(isBook: false, accessories: [])
        _ = stage(.init(size: CGSize(width: 951, height: 320)), on: model)
        await model.waitUntilPaneIsSizedFor(answered: true)
        #expect(mac.requestedDisplays.count == 2)
        model.setDeckDocked(false)
        model.setInputContext(isBook: false, accessories: [])
        #expect(model.uiState.inputPanel == (visible ? .trackpad : .hidden))
        #expect(stage(flat, on: model) == first)
        await model.waitUntilPaneIsSizedFor(answered: true)
        #expect(mac.requestedDisplays.count == 3)
        let sent = try #require(mac.requestedDisplays.last?.first?.pointSize)
        #expect(abs(Double(sent.width) - first.width * Double(sent.height) / first.height) < 4)
    }

    @Test func choosingAnotherKeyboardKeepsTheOpenTrackpadDisplay() async throws {
        var fixture = try Fixture()
        fixture.computer.display = .fitToDevice
        let model = fixture.makeModel()
        defer { model.disconnect() }
        model.setLargeScreen(.pad)
        model.setInputPanel(.trackpad)
        func screen() -> SessionLayout.Screen {
            let window = ViewSize(width: 1032, height: 1376)
            let ui = model.uiState
            let reach = ui.hasOwnKeyboard ? DeckLayout.keyboardReach(in: window, bottomInset: 34, choice: ui.keyboardChoice)
                : ui.keyboardReaches.reach(in: window, bottomInset: 34)
            return .init(size: CGSize(width: 1032, height: 1376), safe: .init(top: 70, bottom: 34), keyboard: reach,
                         grip: SessionLayout.grip, hasOwnKeyboard: ui.hasOwnKeyboard)
        }
        let first = stage(screen(), on: model)
        model.start()
        try await waitUntil { model.phase == .connected && model.selectedDisplay?.kind == .virtual && !model.isDisplayReconfiguring }
        let mac = try #require(fixture.backend.sessions.first)
        for choice in [KeyboardChoice.keyboardAndTrackpad, .system, .keyboard] {
            model.setKeyboardChoice(choice)
            #expect(model.uiState.keyboardChoice == choice)
            #expect(stage(screen(), on: model) == first)
            await model.waitUntilPaneIsSizedFor(answered: true)
            model.setInputPanel(.trackpad)
            #expect(stage(screen(), on: model) == first)
            await model.waitUntilPaneIsSizedFor(answered: true)
            #expect(mac.requestedDisplays.isEmpty)
        }
    }

    @Test(arguments: [true, false])
    func openDuoFitsTheTitleStateAtRelease(fullScreen: Bool) async throws {
        var fixture = try Fixture()
        fixture.computer.display = .fitToDevice
        fixture.kind = .mac
        let model = fixture.makeModel()
        defer { model.disconnect() }
        model.setLargeScreen(.duo)
        model.setFullScreen(!fullScreen)
        model.setInputPanel(.trackpad)
        // The stage supplies the measured title height even while the title is hidden.
        var screen = SessionLayout.Screen(size: CGSize(width: 669, height: 951), safe: .init(top: 82, bottom: 34))
        screen.hasTallPanels = true
        let automatic = stage(screen, on: model, deviceScale: 3)
        model.start()
        try await waitUntil { model.phase == .connected && model.selectedDisplay?.kind == .virtual && !model.isDisplayReconfiguring }
        let mac = try #require(fixture.backend.sessions.first)
        model.setFullScreen(fullScreen)
        model.setBottomPanelHeight(452, isFinal: false)
        #expect(stage(screen, on: model, deviceScale: 3) == automatic)
        model.finishBottomPanelDrag()
        let released = stage(screen, on: model, deviceScale: 3)
        #expect(released == CGSize(width: 601, height: fullScreen ? 491 : 409))
        await model.waitUntilPaneIsSizedFor(answered: true)
        #expect(mac.requestedDisplays.count == 1)
        for state in [!fullScreen, fullScreen, !fullScreen] {
            model.setFullScreen(state)
            #expect(stage(screen, on: model, deviceScale: 3) == released)
            await model.waitUntilPaneIsSizedFor(answered: true)
            #expect(mac.requestedDisplays.count == 1)
        }
        model.setBottomPanelHeight(427)
        #expect(stage(screen, on: model, deviceScale: 3) == CGSize(width: 601, height: fullScreen ? 434 : 516))
        await model.waitUntilPaneIsSizedFor(answered: true)
        #expect(mac.requestedDisplays.count == 2)
    }

    @Test(arguments: [DisplayEdge.bottom, .left])
    func openDuoFillsTheHiddenTitleAtTheUsualHeight(edge: DisplayEdge) throws {
        var fixture = try Fixture()
        fixture.computer.display = .fitToDevice
        fixture.kind = .mac
        let model = fixture.makeModel()
        defer { model.disconnect() }
        model.setLargeScreen(.duo)
        var screen = SessionLayout.Screen(size: CGSize(width: 669, height: 951), safe: .init(top: 82, bottom: 34))
        screen.hasTallPanels = true
        func pane() -> CGSize {
            model.displayPanes(on: screen, position: .init(edge: edge), contents: ToolbarContents()).size
        }
        model.setInputPanel(.trackpad)
        let titled = pane()
        model.setInputPanel(.hidden)
        model.setFullScreen(true)
        model.setInputPanel(.trackpad)
        let full = pane()
        #expect(full == CGSize(width: titled.width, height: titled.height + 82))
        model.setFullScreen(false)
        #expect(pane() == full)
        model.setFullScreen(true)
        model.setBottomPanelHeight(452)
        #expect(pane() != full)
        model.setBottomPanelHeight(nil)
        #expect(pane() == full)
    }

    @Test func onlyTheReleasedHeightIsSavedAndSent() async throws {
        var fixture = try Fixture()
        fixture.computer.display = .fitToDevice
        fixture.kind = .mac
        let model = fixture.makeModel()
        defer { model.disconnect() }
        var screen = SessionLayout.Screen(size: CGSize(width: 466, height: 678), safe: .init(top: 44, bottom: 34, right: 84),
                                          column: .init(edge: .right, width: 84, free: 82..<666), keyboard: 262)
        screen.hasTallPanels = true
        model.setSidePanelWidth(340)
        model.setInputPanel(.trackpad)
        func stage() -> CGSize {
            screen.bottomPanel = model.bottomPanel
            return self.stage(screen, on: model, deviceScale: 3)
        }
        let initial = stage()
        model.start()
        try await waitUntil { model.phase == .connected && model.selectedDisplay?.kind == .virtual && !model.isDisplayReconfiguring }
        let mac = try #require(fixture.backend.sessions.first)
        for height in [240.0, 265, 310] {
            model.setBottomPanelHeight(height, isFinal: false)
            #expect(stage() == initial)
            let preview = SessionLayout(screen, panel: .trackpad, position: .init(edge: .left), contents: ToolbarContents())
            let panel = try #require(preview.panel)
            #expect(panel.minY == screen.size.height - CGFloat(height))
            await model.waitUntilPaneIsSizedFor(answered: true)
            #expect(mac.requestedDisplays.isEmpty)
        }
        #expect(SessionPreferences(defaults: fixture.defaults).bottomPanelHeight == nil)
        model.finishBottomPanelDrag()
        let larger = stage()
        // Fit uses the column width (84) even when the camera alone ends at 82.
        #expect(larger == CGSize(width: 398, height: 268))
        await model.waitUntilPaneIsSizedFor(answered: true)
        #expect(mac.requestedDisplays.count == 1)
        let saved = SessionPreferences(defaults: fixture.defaults)
        #expect(saved.bottomPanelHeight == 310 && saved.sidePanelWidth == 340)
        model.setDeckPage(.apps)
        #expect(stage() == larger)
        await model.waitUntilPaneIsSizedFor(answered: true)
        #expect(mac.requestedDisplays.count == 1)
        model.setBottomPanelHeight(nil)
        #expect(stage() == initial)
        await model.waitUntilPaneIsSizedFor(answered: true)
        #expect(mac.requestedDisplays.count == 2)
        #expect(SessionPreferences(defaults: fixture.defaults).bottomPanelHeight == nil)
    }

    @Test(arguments: [true, false])
    func aSavedTrackpadStartsAtTheSizeItReopensAt(canShowSpaces: Bool) async throws {
        var scenario = fastScenario()
        scenario.fileTransferCanBrowse = false
        var fixture = try Fixture([scenario])
        fixture.computer.display = .fitToDevice
        fixture.kind = .mac
        if canShowSpaces {
            fixture.ssh = SSHServices(connector: ScriptedSSHConnector(.init()), hostKeys: InMemoryKnownHostsStore(),
                                      keys: SSHKeyStore(secrets: fixture.secrets))
        }
        var preferences = SessionPreferences(defaults: fixture.defaults)
        preferences.inputPanel = .trackpad
        preferences.isFullScreen = true
        preferences.save(to: fixture.defaults)
        let model = fixture.makeModel()
        defer { model.disconnect() }
        var screen = SessionLayout.Screen(size: CGSize(width: 466, height: 678), safe: .init(top: 44, bottom: 34, right: 84),
                                          column: .init(edge: .right, width: 84, free: 82..<666), keyboard: 262)
        screen.hasTallPanels = true
        let first = stage(screen, on: model, deviceScale: 3)
        #expect(first == CGSize(width: 398, height: canShowSpaces ? 202 : 350))
        screen.column?.free = 174..<666
        #expect(stage(screen, on: model, deviceScale: 3) == first)
        model.start()
        try await waitUntil { model.phase == .connected && model.selectedDisplay?.kind == .virtual && !model.isDisplayReconfiguring }
        let mac = try #require(fixture.backend.sessions.first)
        screen.aspect = first.width / first.height
        for fullScreen in [false, true, false] {
            model.setFullScreen(fullScreen)
            screen.isFullScreen = fullScreen
            screen.column?.free = (fullScreen ? 82.0 : 174.0)..<666
            #expect(stage(screen, on: model, deviceScale: 3) == first)
            await model.waitUntilPaneIsSizedFor(answered: true)
            #expect(mac.requestedDisplays.isEmpty)
        }
        #expect(stage(screen, on: model, deviceScale: 3) == first)
        await model.waitUntilPaneIsSizedFor(answered: true)
        #expect(mac.requestedDisplays.isEmpty)
        model.setInputPanel(.hidden)
        #expect(stage(screen, on: model, deviceScale: 3) != first)
        await model.waitUntilPaneIsSizedFor(answered: true)
        #expect(mac.requestedDisplays.count == 1)
        model.setInputPanel(.trackpad)
        #expect(stage(screen, on: model, deviceScale: 3) == first)
        await model.waitUntilPaneIsSizedFor(answered: true)
        #expect(mac.requestedDisplays.count == 2)
    }

    @Test(arguments: [true, false])
    func thePanelSharesOneDisplayUntilClosed(fit: Bool) async throws {
        var fixture = try Fixture()
        fixture.computer.display = fit ? .fitToDevice : .remoteDisplays
        fixture.kind = .mac
        let model = fixture.makeModel()
        defer { model.disconnect() }
        var screen = SessionLayout.Screen(size: CGSize(width: 402, height: 874), safe: .init(top: 116, bottom: 34), keyboard: 301)
        let original = stage(screen, on: model, deviceScale: 3)
        model.start()
        try await waitUntil { model.phase == .connected && !model.isDisplayReconfiguring }
        let mac = try #require(fixture.backend.sessions.first)
        func check(_ count: Int, _ width: CGFloat, _ height: CGFloat) async {
            let target = stage(screen, on: model, deviceScale: 3)
            await model.waitUntilPaneIsSizedFor(answered: true)
            #expect(mac.requestedDisplays.count == (fit ? count : 0))
            guard fit else { return }
            #expect(target == CGSize(width: width, height: height))
            if let request = mac.requestedDisplays.last?.first {
                let size = request.pointSize
                #expect(abs(Double(size.width) - width * Double(size.height) / height) < 4)
            }
        }
        #expect(original == CGSize(width: 334, height: 724))
        model.setInputPanel(.trackpad)
        await check(1, 334, 449)
        model.setDeckPage(.apps)
        #expect(model.deckPage == .apps)
        screen.aspect = 0.4
        await check(1, 334, 449)
        model.openMore()
        await check(1, 334, 449)
        model.controls.closeMore()
        model.uiState.isPasswordEntryPresented = true
        await check(1, 334, 449)
        model.uiState.isPasswordEntryPresented = false
        model.setControlsCollapsed(true)
        model.setInputPanel(.systemKeyboard)
        model.noteKeyboardReach(347, in: .init(width: 402, height: 874), bottomInset: 34)
        screen.risen = 347
        await check(1, 334, 449)
        model.setInputPanel(.trackpad)
        model.setControlsCollapsed(false)
        await check(1, 334, 449)
        screen = .init(size: CGSize(width: 951, height: 669), safe: .init(top: 54, bottom: 34), keyboard: 227)
        await check(2, 555, 581)
        model.setSidePanelWidth(388, isFinal: false)
        await check(2, 555, 581)
        model.setSidePanelWidth(388)
        await check(3, 487, 581)
        screen.fold = 455.5..<495.5
        await check(4, 379.5, 581)
        screen = .init(size: CGSize(width: 669, height: 951), safe: .init(top: 54, bottom: 34), keyboard: 311)
        await check(5, 601, 578)
        screen = .init(size: CGSize(width: 466, height: 678), safe: .init(top: 44, bottom: 0, right: 84),
                       column: .init(edge: .right, width: 84, free: 82..<666), keyboard: 262)
        screen.hasTallPanels = true
        await check(6, 398, 364)
        screen.aspect = 398.0 / 364
        screen.padContent = .trackpad
        await check(6, 398, 364)
        model.setInputPanel(.hidden)
        await check(7, 314, 634)
        model.setInputPanel(.systemKeyboard)
        await check(7, 314, 634)
        model.setInputPanel(.hidden)
        await check(7, 314, 634)
    }
}
