// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0
// Changes © 2026 MiniBook contributors. Adapted sign-in cancellation setup from SessionModelTests.

import Foundation
import RemoteDesktopCore
import RemoteDesktopInteraction
import RemoteDesktopSimulated
import Testing
@testable import MiniBookKit

/// What a connection asks for, says and lets through while it starts, drops and comes back.
@MainActor
@Suite struct ConnectionRecoveryTests {
    private static let unreachable = ConnectionFailure.unreachable(host: "test.local", detail: "")

    private func failing(_ failure: ConnectionFailure = unreachable) -> SimulationScenario {
        var scenario = fastScenario()
        scenario.failure = (.reachingHost, failure)
        return scenario
    }

    private func isFailed(_ model: SessionModel) -> Bool {
        if case .failed = model.phase { true } else { false }
    }

    private func notice(_ title: String, message: String = "", _ kind: SessionBanner.Kind = .information, needsAttention: Bool = false) -> SessionBanner {
        SessionBanner(kind: kind, title: title, message: message, needsAttention: needsAttention)
    }

    // MARK: Signing in

    @Test func aRejectedSignInAsksAgainWithTheNameThatWasTyped() async throws {
        let fixture = try Fixture(savePassword: false)
        let model = fixture.makeModel()
        model.start()
        defer { model.disconnect() }
        try await waitUntil { model.prompts.pending != nil }
        guard case .credentials(let first)? = model.prompts.pending?.prompt else { Issue.record("no sign-in"); return }
        #expect(model.prompts.suggestedUsername(for: first) == "demo")
        #expect(model.prompts.session === model)
        model.prompts.reply(.credentials(username: "robin", password: "wrong"), remember: true)
        try await waitUntil {
            if case .credentials(let request)? = model.prompts.pending?.prompt { request.attempt > 1 } else { false }
        }
        guard case .credentials(let second)? = model.prompts.pending?.prompt else { return }
        #expect(model.prompts.suggestedUsername(for: second) == "robin")
        #expect(try fixture.secrets.secret(for: .remoteDesktopPassword(for: fixture.computer)) == nil, "a password turned down is not saved")
        model.prompts.reply(.credentials(username: "demo", password: "demo"), remember: false)
        try await waitUntil { model.phase == .connected }
    }

    @Test func cancellingTheSignInEndsTheAttemptAndKeepsTheComputer() async throws {
        let fixture = try Fixture(savePassword: false)
        let model = fixture.makeModel()
        model.start()
        try await waitUntil { model.prompts.pending != nil }
        model.prompts.cancelPending()
        try await waitUntil { !model.phase.isConnecting }
        #expect(model.prompts.pending == nil && model.phase != .connected)
        #expect(fixture.backend.attempts == 1, "cancelling asks for nothing more")
        #expect(fixture.repository.record(id: fixture.computer.id) != nil)
        model.disconnect()
    }

    // MARK: Temporary alternatives

    @Test func goingWithoutTheTunnelIsForOneAttemptAndChangesNothingSaved() async throws {
        var fixture = try Fixture([failing(), failing(), fastScenario()])
        fixture.computer.tunnel.isEnabled = true
        fixture.repository.save(fixture.computer, now: Date())
        try fixture.secrets.setSecret("demo", for: .remoteDesktopPassword(for: fixture.computer))
        let model = try await fixture.startedModel { self.isFailed($0) }
        defer { model.disconnect() }
        model.perform(.connectWithoutTunnel)
        #expect(!model.computer.tunnel.isEnabled)
        try await waitUntil { fixture.backend.attempts == 2 && isFailed(model) }
        #expect(fixture.repository.record(id: fixture.computer.id)?.configuration.tunnel.isEnabled == true)
        model.perform(.retry)
        try await waitUntil { model.phase == .connected }
        #expect(fixture.backend.attempts == 3 && model.info?.isTunnelled == true, "trying again goes through the tunnel")
    }

    @Test func anotherModeIsForThatSessionOnly() async throws {
        let fixture = try Fixture([failing(), failing(), fastScenario()], claimedModes: [.highPerformance, .standard])
        let model = try await fixture.startedModel { self.isFailed($0) }
        defer { model.disconnect() }
        let saved = fixture.repository.record(id: fixture.computer.id)?.configuration.mode
        model.perform(.connectWithStandardMode)
        try await waitUntil { fixture.backend.attempts == 2 && isFailed(model) }
        #expect(fixture.repository.record(id: fixture.computer.id)?.configuration.mode == saved)
        model.perform(.retry)
        try await waitUntil { model.phase == .connected }
        #expect(model.info?.mode == .highPerformance)
    }

    // MARK: The earlier picture

    @Test func nothingReachesTheComputerUntilThePictureIsNew() async throws {
        var dark = fastScenario()
        dark.sendsFrames = false
        let fixture = try Fixture([fastScenario(), dark])
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        try await waitUntil { model.hasFirstFrame }
        #expect(model.acceptsInput && !model.isRecovering)
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { model.isRecovering }
        #expect(!model.acceptsInput)
        try await waitUntil { fixture.backend.attempts == 2 && model.phase == .connected }
        #expect(model.isShowingEarlierPicture && model.isRecovering)
        #expect(!model.acceptsInput && model.offersInput)
        #expect(model.spokenStatus == "Reconnecting…")
        model.insertText("secret")
        model.pressKey(.returnOrEnter)
        for samples in tap(at: ViewPoint(x: 200, y: 150)) { model.handleTouches(samples, on: .stage) }
        try await settle()
        let received = fixture.backend.sessions[1].receivedInput
        #expect(!received.contains(.text("secret")))
        #expect(received.compactMap(\.key).isEmpty && received.allSatisfy { ($0.pointer?.buttons ?? []).isEmpty })
    }

    @Test func aNewPictureGivesControlBack() async throws {
        let fixture = try Fixture([fastScenario(), fastScenario()])
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        try await waitUntil { model.hasFirstFrame }
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { fixture.backend.attempts == 2 && model.acceptsInput }
        #expect(!model.isShowingEarlierPicture && !model.isRecovering && model.hasFirstFrame)
    }

    // MARK: Feedback

    @Test func aConnectionIsFeltOnceAndNotAgainWhenItComesBackByItself() async throws {
        let fixture = try Fixture([fastScenario(), fastScenario()])
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        try await waitUntil { model.connectionFeedback != nil }
        #expect(model.takeConnectionFeedback() == .ready)
        #expect(model.takeConnectionFeedback() == nil)
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { fixture.backend.attempts == 2 && model.hasFirstFrame && model.phase == .connected }
        #expect(model.connectionFeedback == nil)
    }

    @Test func aFailureIsFeltForEachAttemptAskedForAndNotLeftOver() async throws {
        let fixture = try Fixture([failing(), failing(), fastScenario()])
        let model = try await fixture.startedModel { self.isFailed($0) }
        defer { model.disconnect() }
        #expect(model.takeConnectionFeedback() == .failed)
        model.perform(.retry)
        try await waitUntil { fixture.backend.attempts == 2 && isFailed(model) }
        #expect(model.connectionFeedback == .failed)
        model.perform(.retry)
        #expect(model.connectionFeedback == nil, "the last failure is not played over a new attempt")
    }

    // MARK: Notices

    @Test func aNoticeThatOnlyInformsWaitsForOneThatComesFirst() async throws {
        let model = try await Fixture().connectedModel()
        defer { model.disconnect() }
        model.show(notice("Problem", needsAttention: true))
        model.show(notice("News"))
        #expect(model.banner?.title == "Problem")
        model.show(notice("Newer Problem", needsAttention: true))
        #expect(model.banner?.title == "Newer Problem")
        model.dismissBanner()
        #expect(model.banner?.title == "News")
        model.show(notice("Fallback", .fallback))
        #expect(model.banner?.title == "Fallback")
        model.dismissBanner()
        #expect(model.banner == nil)
    }

    @Test func aNoticeThatWaitedTooLongIsNoLongerNews() async throws {
        var fixture = try Fixture()
        let clock = StillClock(runs: true) { _ in .usual }
        fixture.clock = clock
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        model.show(notice("Problem", needsAttention: true))
        model.show(notice("News"))
        clock.advance(by: .seconds(60))
        model.dismissBanner()
        #expect(model.banner == nil)
    }

    @Test func aNoticeIsSaidOnce() async throws {
        let model = try await Fixture().connectedModel()
        defer { model.disconnect() }
        model.show(notice("Title", message: "Message."))
        #expect(model.takeBannerAnnouncement() == "Title. Message.")
        #expect(model.takeBannerAnnouncement() == nil)
        model.show(notice("Next"))
        #expect(model.takeBannerAnnouncement() == "Next")
    }

    @Test func aNoticeStaysWhileItIsHeldAndLongerForALongerText() async throws {
        let short: Duration = .seconds(77)
        var fixture = try Fixture()
        let clock = StillClock(runs: true) { $0 >= short && $0 < short * 3 ? .held : .usual }
        fixture.clock = clock
        var dependencies = SessionModel.Dependencies(
            ladder: fixture.ladder, secrets: fixture.secrets, pasteboard: fixture.pasteboard, clock: clock,
            repository: fixture.repository, defaults: fixture.defaults
        )
        dependencies.mutesAudio = true
        dependencies.bannerDuration = short
        let model = SessionModel(computer: fixture.computer, dependencies: dependencies)
        model.windowScreenChanged(showsHDR: false)
        model.start()
        defer { model.disconnect() }
        try await waitUntil { model.phase == .connected }
        model.show(notice("Short"))
        try await waitUntil { clock.waits(for: short) == 1 }
        model.setBannerHeld(true)
        try await waitUntil { clock.waits(for: short) == 0 }
        clock.advance(by: short * 2)
        try await settle()
        #expect(model.banner != nil)
        model.setBannerHeld(false)
        try await clock.runOut(short)
        try await waitUntil { model.banner == nil }
        let long = notice(String(repeating: "word ", count: 48).trimmingCharacters(in: .whitespaces))
        #expect(long.duration(ofShort: short) > short)
        #expect(notice(String(repeating: "word ", count: 900)).duration(ofShort: short) == short * 2.5)
    }

    @Test func aNoticeGoesWithTheConnectionItWasAbout() async throws {
        var stuck = fastScenario()
        stuck.phaseDelay = .seconds(600)
        let fixture = try Fixture([fastScenario(), stuck])
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        model.show(notice("Problem", needsAttention: true))
        model.show(notice("News"))
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { model.phase != .connected }
        #expect(model.banner == nil)
        model.show(notice("Late"))
        #expect(model.banner == nil)
    }

    // MARK: Words

    @Test func theStepsOfConnectingAreNotReadOut() async throws {
        var stuck = fastScenario()
        stuck.phaseDelay = .seconds(600)
        let model = try Fixture([stuck]).makeModel()
        model.start()
        #expect(model.spokenStatus == "Connecting…")
        model.disconnect()
        #expect(model.spokenStatus == nil)
        #expect(ConnectionPhase.waitingForRemoteUser.explanation != nil && ConnectionPhase.authenticating.explanation == nil)
    }

    @Test(arguments: [DisconnectReason.userInitiated, .remoteClosed(detail: "Refused"), .connectionLost(detail: "Timed out"),
                      .protocolViolation(detail: "Unsupported reply")])
    func anEndedSessionIncludesItsHiddenNameAndKeepsTheReason(_ reason: DisconnectReason) {
        #expect(reason.message(naming: nil) == reason.message)
        let hidden = reason.message(naming: "Studio")
        #expect(hidden.components(separatedBy: "Studio").count == 2)
        if !reason.message.isEmpty { #expect(hidden.contains(reason.message)) }
    }

    @Test func aHiddenNameIsLeftOutOfWhatWentWrong() {
        let reason = DisconnectReason.connectionLost(detail: "")
        #expect(reason.message(naming: "Studio").contains("Studio"))
        #expect(!reason.message(naming: nil).contains("“"))
        let failure = Self.unreachable
        #expect(!failure.message(connectingTo: fixtureComputer, naming: nil).contains(fixtureComputer.host))
    }

    private var fixtureComputer: ComputerConfiguration { ComputerConfiguration(name: "Studio", host: "test.local", username: "demo") }

    // MARK: Statistics

    @Test func statisticsAreThereWhileConnectedWhereTheBackEndHasThem() async throws {
        let fixture = try Fixture()
        let model = fixture.makeModel()
        #expect(model.statisticsSource == nil)
        model.start()
        try await waitUntil { model.phase == .connected }
        let offered = fixture.backend.sessions[0].capabilities.statistics.value
        #expect(offered != nil && model.statisticsSource != nil)
        model.disconnect()
        #expect(model.statisticsSource == nil)
    }

    // MARK: Practice

    @Test func theGuideLeavesPracticeAndItsLayoutAsTheyWere() async throws {
        let environment = await AppEnvironment.make(arguments: ["MiniBook", "-MiniBookScenario", "empty"], pasteboard: InMemoryPasteboard())
        let demo = environment.sessions.open(.demo)
        defer { demo.disconnect() }
        try await waitUntil { demo.phase == .connected && demo.acceptsInput }
        demo.insertText("Hello")
        try await waitUntil { demo.demoProgress != nil }
        try await settle()
        let progress = demo.demoProgress
        let touch = demo.uiState.inputMode
        demo.setInputPanel(.systemKeyboard)
        demo.setTrackpadInKeyboard(true)
        #expect(demo.visiblePage == .trackpad)
        demo.setPresentedTool(.gestureGuide)
        #expect(demo.uiState.presentedTool == .gestureGuide)
        demo.setPresentedTool(nil)
        demo.setDeckPage(.keyboard)
        #expect(demo.visiblePage == .keyboard && demo.demoProgress == progress)
        demo.tapModifier(.command)
        demo.insertText("c")
        try await waitUntil { demo.demoProgress != progress }
        let afterShortcut = demo.demoProgress
        demo.setPresentedTool(.gestureGuide)
        demo.setPresentedTool(nil)
        demo.setInputPanel(.trackpad)
        #expect(demo.demoProgress == afterShortcut && demo.uiState.inputMode == touch && demo.phase == .connected)
        #expect(demo.uiState.inputPanel == .trackpad)
        #expect(environment.repository.records().isEmpty)
    }

    // MARK: Appearance

    /// iPad: another window, with its editor still open, saves only the color of a computer in a session.
    @Test func anOpenSessionShowsAColorSavedInAnotherWindow() async throws {
        let environment = await AppEnvironment.make(arguments: ["-MiniBookUITestMode"], pasteboard: InMemoryPasteboard())
        let item = try #require(environment.library.items.first)
        let session = environment.sessions.open(item.configuration)
        defer { session.disconnect() }
        try await waitUntil { session.phase == .connected }
        let before = session.computer
        for color in [ComputerColor.pink, nil] {
            let editor = try #require(environment.library.editor(for: item.id))
            editor.configuration.chosenColor = color
            editor.configuration.awayHost = color == nil ? "" : "away.local"
            _ = try #require(await editor.save())
            #expect(session.computer.chosenColor == color && session.computer.chosenKind == before.chosenKind)
            #expect(session.computer.awayHost == before.awayHost, "the rest waits for the next session")
            #expect(session.phase == .connected)
        }
        let editor = try #require(environment.library.editor(for: item.id))
        editor.configuration.chosenKind = .iMac
        _ = try #require(await editor.save())
        #expect(session.shownKind == .iMac && session.computer.chosenColor == nil)
    }
}
