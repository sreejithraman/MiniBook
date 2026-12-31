// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopSimulated
import RemoteDesktopTransport
import Synchronization
import Testing
@testable import MiniBookKit

/// The session's offer to type the user's password at an Omarchy desktop's lock screen. The remote desktop
/// password, "demo" here, is WayShare's and another one.
@MainActor
@Suite(.timeLimit(.minutes(10))) struct HyprlandUnlockTests {
    /// An Omarchy desktop, with all that was asked of it over SSH.
    private final class Computer: Sendable {
        let desktop = ScriptedHyprland(.init(password: "tux"))
        private let commands = Mutex<[String]>([])
        /// What becomes of a question about the lock, instead of its answer.
        let onQuestion = Mutex<(@Sendable () async throws -> Void)?>(nil)

        let holdsCheck = Mutex(false)

        var asked: [String] { commands.withLock { $0 } }
        var questions: Int { asked.count { $0.contains("hyprctl locked") } }

        func run(_ command: String, input: Data?) async throws -> Data {
            commands.withLock { $0.append(command) }
            if let input {
                while holdsCheck.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(10)) }
                return desktop.run(command, input: input)
            }
            let answer = desktop.run(command)
            if command.contains("hyprctl locked"), let onQuestion = onQuestion.withLock({ $0 }) { try await onQuestion() }
            return answer
        }
    }

    /// Asks a computer as often as in the app, but in less time.
    private struct HurriedClock: AppClock {
        var now: Date { Date() }
        /// No answer takes long, on a busy Mac either.
        var uptime: Double { 100 }
        func sleep(for duration: Duration) async throws {
            // Keep the full window-list timeout while the shared main actor is busy.
            let hurry = await [HyprlandDesk.interval, HyprlandDesk.lockPatience].contains(duration)
            try await TurnClock().sleep(for: hurry ? duration / 40 : duration)
        }
    }

    private struct Rig {
        let computer: Computer
        let connector: ScriptedSSHConnector
        let fixture: Fixture
        let model: SessionModel

        @MainActor var key: SecretKey { .lockScreenPassword(for: fixture.computer) }
        @MainActor var saved: String? { (try? fixture.secrets.secret(for: key)) ?? nil }
        /// Keys pressed and text typed, in order.
        @MainActor func typed(in session: Int = 0) -> [String] {
            var typed: [String] = []
            for event in fixture.backend.sessions[session].receivedInput {
                switch event {
                case .text(let text): typed.append(text)
                case .key(let event) where event.phase == .down: typed.append(event.key.map { "\($0)" } ?? "")
                default: break
                }
            }
            return typed
        }
    }

    private func rig(isLocked: Bool = true, saved: String? = nil, protection: SecretProtection = .standard, showsWindows: Bool = true) async throws -> Rig {
        var scenario = fastScenario()
        scenario.fileTransferCanBrowse = false
        scenario.desktopEnvironment = .hyprland
        let computer = Computer()
        computer.desktop.change { $0.isLocked = isLocked }
        var server = ScriptedSSHConnector.Server()
        server.shell = { try await computer.run($0, input: nil) }
        server.shellWithInput = { try await computer.run($0, input: $1) }
        let connector = ScriptedSSHConnector(server)
        var fixture = try Fixture([scenario, scenario])
        fixture.computer.passwordProtection = protection
        fixture.repository.save(fixture.computer, now: Date())
        if let saved { try fixture.secrets.setSecret(saved, for: .lockScreenPassword(for: fixture.computer), protection: protection) }
        fixture.ssh = SSHServices(connector: connector, hostKeys: InMemoryKnownHostsStore(), keys: SSHKeyStore(secrets: fixture.secrets))
        fixture.clock = HurriedClock()
        let model = try await fixture.connectedModel()
        let rig = Rig(computer: computer, connector: connector, fixture: fixture, model: model)
        guard showsWindows else { return rig }
        model.setDeckPage(.workspaces)
        model.setShowsWindows(true)
        try await waitUntil { model.prompts.pending != nil }
        model.prompts.reply(.trustHostKey(remember: true))
        try await waitUntil { model.desk.state != nil && !model.isOpeningWindows }
        return rig
    }

    private func isOffered(_ rig: Rig) -> Bool { rig.model.unlockOffer?.reason == .lockScreen }

    private func question(_ rig: Rig) async throws -> CredentialRequest {
        try await waitUntil { rig.model.prompts.pending != nil }
        guard case .credentials(let request) = rig.model.prompts.pending?.prompt else { throw TimedOut() }
        return request
    }

    private func reply(_ password: String, to rig: Rig) {
        rig.model.prompts.reply(.credentials(username: "demo", password: password), remember: true)
    }

    /// Lets the desktop be asked a few more times.
    private func letItBeAsked(_ rig: Rig, times: Int = 4) async throws {
        let before = rig.computer.questions
        try await waitUntil { rig.computer.questions >= before + times }
    }

    @Test func thePasswordIsAskedForOnceAndSavedOnceTheDesktopIsUnlocked() async throws {
        let rig = try await rig(), model = rig.model
        defer { model.disconnect() }
        try await waitUntil { isOffered(rig) }
        #expect(model.unlockOffer?.title == "Unlock" && model.prompts.pending == nil)
        model.answerUnlockOffer()
        #expect(try await question(rig).context == .lockScreen(user: "demo", host: "Test Mac"))
        reply("demo", to: rig)
        #expect(try await question(rig).attempt == 2)
        #expect(rig.typed().isEmpty)
        reply("tux", to: rig)
        try await waitUntil { !rig.typed().isEmpty && !model.isAnsweringUnlockOffer }
        // Whatever was left in the field goes first.
        #expect(rig.typed() == ["\(KeyCode.escape)", "tux", "\(KeyCode.returnOrEnter)"])
        try await letItBeAsked(rig)
        #expect(!isOffered(rig) && rig.saved == nil, "typed, and not unlocked yet")

        rig.computer.desktop.change { $0.isLocked = false }
        try await waitUntil { rig.saved == "tux" }
        #expect(!isOffered(rig))
        rig.computer.desktop.change { $0.isLocked = true }
        try await waitUntil { isOffered(rig) }
        model.answerUnlockOffer()
        try await waitUntil { rig.typed().count == 6 }
        #expect(rig.typed().suffix(2) == ["tux", "\(KeyCode.returnOrEnter)"] && model.prompts.pending == nil)
        #expect(rig.connector.logins.count == 1, "no connection of its own")
        #expect(!rig.computer.asked.contains { $0.contains("tux") }, "it is in no command")
    }

    @Test(arguments: ["unlocked", "another desktop", "no answer"]) func thereIsNoOfferWithoutAClearYes(_ state: String) async throws {
        let rig = try await rig(isLocked: state != "unlocked", saved: "tux")
        defer { rig.model.disconnect() }
        if state == "another desktop" { rig.computer.desktop.change { $0.viewers = 0 } }
        if state == "no answer" { rig.computer.onQuestion.withLock { $0 = { throw TransportError.unsupported(detail: "") } } }
        try await waitUntil { !isOffered(rig) }
        for _ in 0..<5 {
            try await letItBeAsked(rig, times: 1)
            #expect(!isOffered(rig))
        }
        #expect(rig.model.prompts.pending == nil)
    }

    /// WayShare doesn't say so.
    @Test func aDesktopThatLocksLaterIsNoticed() async throws {
        let rig = try await rig(isLocked: false)
        defer { rig.model.disconnect() }
        try await letItBeAsked(rig)
        #expect(!isOffered(rig))
        rig.computer.desktop.change { $0.isLocked = true }
        try await waitUntil { isOffered(rig) }
        rig.computer.desktop.change { $0.isLocked = false }
        try await waitUntil { !isOffered(rig) }
        rig.computer.desktop.change { $0.isLocked = true }
        try await waitUntil { isOffered(rig) }
        rig.model.setShowsWindows(false)
        #expect(!isOffered(rig), "it is left alone then")
    }

    @Test func nothingIsAskedWithoutItsWindows() async throws {
        let rig = try await rig(showsWindows: false)
        defer { rig.model.disconnect() }
        for _ in 0..<20 { try await settle() }
        #expect(!isOffered(rig) && rig.computer.asked.isEmpty && rig.connector.logins.isEmpty && rig.model.prompts.pending == nil)
    }

    /// Asked again after the tap: somebody may have unlocked it, or the connection may have gone quiet.
    @Test(arguments: ["unlocked", "another desktop", "another user", "failed", "silent"])
    func nothingIsTypedUnlessItIsStillLockedAfterTheTap(_ then: String) async throws {
        let rig = try await rig(saved: "tux")
        defer { rig.model.disconnect() }
        try await waitUntil { isOffered(rig) }
        rig.computer.desktop.change {
            if then == "unlocked" { $0.isLocked = false }
            if then == "another desktop" { $0.viewers = 0 }
            if then == "another user" { $0.user = "someone" }
        }
        if then == "failed" { rig.computer.onQuestion.withLock { $0 = { throw TransportError.unsupported(detail: "") } } }
        if then == "silent" { rig.computer.onQuestion.withLock { $0 = { try await Task.sleep(for: .seconds(600)) } } }
        rig.model.answerUnlockOffer()
        try await waitUntil { !rig.model.isAnsweringUnlockOffer }
        #expect(rig.typed().isEmpty && rig.saved == "tux")
        #expect(rig.model.banner?.title == (["unlocked", "another desktop"].contains(then) ? "Password Not Typed" : nil), "a clear answer is told")
    }

    /// Hyprland says that it is locked until the end of the check.
    @Test(arguments: ["right", "wrong", "never ends"]) func aPasswordBeingCheckedAtTheDeskIsWaitedFor(_ outcome: String) async throws {
        let rig = try await rig(saved: "tux")
        defer { rig.model.disconnect() }
        try await waitUntil { isOffered(rig) }
        rig.computer.desktop.change { $0.isChecking = true }
        rig.model.answerUnlockOffer()
        try await waitUntil { rig.computer.asked.count { $0.contains("omarchy-shell") } >= 2 }
        #expect(rig.typed().isEmpty && rig.model.isAnsweringUnlockOffer)
        if outcome != "never ends" {
            rig.computer.desktop.change { ($0.isChecking, $0.isLocked) = (false, outcome == "wrong") }
        }
        try await waitUntil(timeout: .seconds(20)) { !rig.model.isAnsweringUnlockOffer }
        #expect(rig.typed().contains("tux") == (outcome == "wrong"))
    }

    /// Whatever is in front then must not get it.
    @Test func nothingIsTypedIfItWasUnlockedWhileThePasswordWasEntered() async throws {
        let rig = try await rig()
        defer { rig.model.disconnect() }
        try await waitUntil { isOffered(rig) }
        rig.model.answerUnlockOffer()
        _ = try await question(rig)
        rig.computer.desktop.change { $0.isLocked = false }
        try await letItBeAsked(rig)
        reply("tux", to: rig)
        try await waitUntil { !rig.model.isAnsweringUnlockOffer }
        try await letItBeAsked(rig)
        #expect(rig.typed().isEmpty && rig.saved == nil)
    }

    @Test func aSavedPasswordThatWasChangedIsAskedForAgain() async throws {
        let rig = try await rig(saved: "old")
        defer { rig.model.disconnect() }
        try await waitUntil { isOffered(rig) }
        rig.model.answerUnlockOffer()
        #expect(try await question(rig).previousFailure != nil)
        #expect(rig.saved == nil && rig.typed().isEmpty)
        // Not now.
        rig.model.prompts.cancelPending()
        try await waitUntil { isOffered(rig) }
        #expect(rig.typed().isEmpty)
    }

    /// Only a password that has unlocked it is saved.
    @Test func aSessionThatEndsFirstSavesNothing() async throws {
        let rig = try await rig()
        defer { rig.model.disconnect() }
        try await waitUntil { isOffered(rig) }
        rig.model.answerUnlockOffer()
        _ = try await question(rig)
        reply("tux", to: rig)
        try await waitUntil { rig.typed().contains("tux") }
        rig.fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        rig.computer.desktop.change { $0.isLocked = false }
        try await waitUntil { rig.fixture.backend.sessions.count == 2 && rig.model.phase == .connected }
        try await letItBeAsked(rig)
        #expect(rig.saved == nil && !isOffered(rig))
        rig.computer.desktop.change { $0.isLocked = true }
        try await waitUntil { isOffered(rig) }
        #expect(rig.typed(in: 1).isEmpty)
    }

    /// The person may be fetching it from another app.
    @Test func theQuestionOutlastsAVisitToAnotherApp() async throws {
        let rig = try await rig()
        defer { rig.model.disconnect() }
        try await waitUntil { isOffered(rig) }
        rig.model.answerUnlockOffer()
        _ = try await question(rig)
        // Which keeps the session.
        rig.model.pictureInPictureChanged(isActive: true)
        rig.model.sceneDidResignActive()
        rig.model.sceneDidEnterBackground()
        rig.model.sceneWillEnterForeground()
        rig.model.sceneDidBecomeActive()
        _ = try await question(rig)
        reply("tux", to: rig)
        try await waitUntil { rig.typed().contains("tux") }
    }

    /// As for a Mac's password.
    @Test func whateverThePersonDoesMeanwhileCallsItOff() async throws {
        let rig = try await rig(saved: "tux")
        defer { rig.model.disconnect() }
        try await waitUntil { isOffered(rig) }
        rig.computer.desktop.change { $0.isChecking = true }
        rig.model.answerUnlockOffer()
        try await waitUntil { rig.model.isWaitingToTypePassword && rig.computer.asked.contains { $0.contains("omarchy-shell") } }
        rig.model.pressKey(.upArrow)
        #expect(!rig.model.isWaitingToTypePassword)
        rig.computer.desktop.change { $0.isChecking = false }
        try await waitUntil { isOffered(rig) }
        try await letItBeAsked(rig)
        #expect(!rig.typed().contains("tux"))
    }

    @Test(arguments: [false, true]) func aCancelledUnlockCannotAskAgain(overAnotherQuestion: Bool) async throws {
        let rig = try await rig(saved: "old")
        let model = rig.model
        defer { rig.computer.holdsCheck.withLock { $0 = false }; model.disconnect() }
        try await waitUntil { isOffered(rig) }
        rig.computer.holdsCheck.withLock { $0 = true }
        model.answerUnlockOffer()
        try await waitUntil { rig.computer.asked.contains(LinuxPassword.commandLine) }
        model.goToWorkspace(2)
        #expect(!model.isAnsweringUnlockOffer)
        if overAnotherQuestion {
            Task { await model.prompts.resolve(.credentials(CredentialRequest(context: .fileAccess(host: "example")))) }
            try await waitUntil { model.prompts.pending != nil }
        }
        let questionID = model.prompts.pending?.id
        rig.computer.holdsCheck.withLock { $0 = false }
        try await letItBeAsked(rig)
        #expect(model.prompts.pending?.id == questionID)
        #expect(rig.saved == "old" && rig.typed().isEmpty)
        let command = HyprlandCommand.focusWorkspace(2, perMonitor: model.desk.state?.block != nil)
        #expect(rig.computer.asked.count { $0 == command.commandLine } == 1)
        model.prompts.cancelPending()
        model.answerUnlockOffer()
        #expect(try await question(rig).attempt == 2)
        #expect(rig.saved == nil)
        reply("tux", to: rig)
        try await waitUntil { !model.isAnsweringUnlockOffer }
        #expect(model.loginPasswordsTyped == 1)
    }

    @Test(arguments: [true, false]) func changingWorkspaceDuringTheLockCheck(fromMenu: Bool) async throws {
        let rig = try await rig(saved: "tux")
        defer { rig.model.disconnect() }
        try await waitUntil { isOffered(rig) }
        let desk = rig.model.desk
        let command = HyprlandCommand.focusWorkspace(2, perMonitor: desk.state?.block != nil).commandLine
        #expect(desk.state?.currentWorkspace == 1)
        rig.computer.desktop.change { $0.isChecking = true }
        if fromMenu { rig.model.pasteLoginPassword() } else { rig.model.answerUnlockOffer() }
        try await waitUntil { rig.model.isWaitingToTypePassword && rig.computer.asked.contains { $0.contains("omarchy-shell") } }
        rig.model.goToWorkspace(2)
        #expect(rig.model.isWaitingToTypePassword == fromMenu)
        if fromMenu {
            #expect(desk.state?.currentWorkspace == 1)
            #expect(rig.model.banner?.message == "Wait for typing or pasting to finish, then try again.")
        }
        rig.computer.desktop.change { $0.isChecking = false }
        try await waitUntil { !rig.model.isAnsweringUnlockOffer }
        #expect(await desk.look())
        #expect(rig.typed().filter { $0 == "tux" }.count == (fromMenu ? 1 : 0))
        #expect(rig.model.banner == nil)
        if fromMenu {
            #expect(!rig.computer.asked.contains(command))
            rig.model.goToWorkspace(2)
            #expect(await desk.look())
        }
        #expect(desk.state?.currentWorkspace == 2)
        #expect(rig.computer.asked.count { $0 == command } == 1)
    }

    @Test func unlockingDiscardsCompositionAtTheLockScreen() async throws {
        let rig = try await rig(saved: "tux")
        defer { rig.model.disconnect() }
        try await waitUntil { isOffered(rig) }
        var mark: String? = "か"
        rig.model.takeMarkedText = {
            defer { mark = nil }
            return mark
        }
        let revision = rig.model.inputRevision
        try await letItBeAsked(rig)
        #expect(mark != nil && rig.model.inputRevision == revision)
        rig.computer.desktop.change { $0.isLocked = false }
        try await waitUntil { !rig.model.isLockedAtItsScreen }
        #expect(mark == nil && rig.model.inputRevision > revision)
        rig.model.pressKey(.tab)
        #expect(!rig.typed().contains("か"))
    }

    /// Login Password in the menu means the same one there, also once more after it was turned down.
    @Test func loginPasswordIsTheUsersOwnAtTheLockScreen() async throws {
        let rig = try await rig(saved: "tux")
        defer { rig.model.disconnect() }
        try await waitUntil { isOffered(rig) }
        for times in 1...2 {
            rig.model.pasteLoginPassword()
            try await waitUntil { rig.typed().count == 2 * times && !rig.model.isAnsweringUnlockOffer }
            #expect(rig.typed().last == "tux" && !isOffered(rig) && rig.model.loginPasswordsTyped == times)
        }
        rig.computer.desktop.change { $0.isLocked = false }
        try await waitUntil { !rig.model.isLockedAtItsScreen }
        rig.model.pasteLoginPassword()
        try await waitUntil { rig.typed().last == "demo" }
    }

    @Test func theQuestionGoesWithTheSession() async throws {
        let rig = try await rig()
        defer { rig.model.disconnect() }
        try await waitUntil { isOffered(rig) }
        rig.model.answerUnlockOffer()
        _ = try await question(rig)
        rig.fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { rig.model.prompts.pending == nil && !rig.model.isAnsweringUnlockOffer }
        #expect(rig.typed().isEmpty)
    }

    /// Face ID opens what is saved. There is nothing for it to open before.
    @Test func theOwnerIsNamedOnlyForASavedPassword() async throws {
        let protection = SecretProtection(requiresUserPresence: true)
        let without = try await rig(protection: protection)
        try await waitUntil { isOffered(without) }
        #expect(without.model.unlockOffer?.ownerCheck == nil)
        without.model.disconnect()
        let with = try await rig(saved: "tux", protection: protection)
        defer { with.model.disconnect() }
        try await waitUntil { isOffered(with) }
        #expect(with.model.unlockOffer?.ownerCheck != nil)
    }

    @Test func nothingIsAskedOrTypedWhileTheAppIsAway() async throws {
        let rig = try await rig(saved: "tux")
        defer { rig.model.disconnect() }
        try await waitUntil { isOffered(rig) }
        // Which keeps the session.
        rig.model.pictureInPictureChanged(isActive: true)
        rig.model.sceneDidResignActive()
        rig.computer.onQuestion.withLock { $0 = { try await Task.sleep(for: .milliseconds(60)) } }
        rig.model.answerUnlockOffer()
        rig.model.sceneDidEnterBackground()
        try await waitUntil { !rig.model.isAnsweringUnlockOffer }
        try await Task.sleep(for: .milliseconds(100))
        let before = rig.computer.questions
        try await Task.sleep(for: .milliseconds(400))
        #expect(rig.typed().isEmpty && rig.computer.questions == before)
    }
}
