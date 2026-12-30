// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopInteraction
import RemoteDesktopSimulated
import RemoteDesktopTransport
import Synchronization
import Testing
@testable import MiniBookKit

/// Unlock types the password at a lock screen and presses Return, but only where the computer says over SSH,
/// before and after typing, that this user's own lock screen asks for it.
@MainActor
@Suite(.timeLimit(.minutes(10))) struct UnlockInOneStepTests {
    /// Waits between looks take less time than in the app. Those for an answer don't.
    private struct HurriedClock: AppClock {
        var now: Date { Date() }
        var uptime: Double { ProcessInfo.processInfo.systemUptime }
        func sleep(for duration: Duration) async throws { try await Task.sleep(for: [1, 5].contains(duration / .seconds(1)) ? duration / 40 : duration) }
    }

    /// A Mac or an Omarchy desktop, with what happens as it is asked about its lock screen.
    private final class Computer: Sendable {
        /// In a struct, since a closure is wrapped anew each time it goes in and out of a `Mutex`.
        struct Change { var run: @Sendable () async throws -> Void }

        let mac = ScriptedMac()
        let desktop = ScriptedHyprland(.init(password: "demo"))
        let isOmarchy: Bool
        /// Runs before each answer given once the password was typed.
        let afterTyping = Mutex<Change?>(nil)
        let session = Mutex<SimulatedSession?>(nil)

        private var hasTyped: Bool {
            session.withLock { $0 }?.receivedInput.contains { if case .text = $0 { true } else { false } } == true
        }

        init(isOmarchy: Bool) { self.isOmarchy = isOmarchy }

        func run(_ command: String, input: Data? = nil) async throws -> Data {
            if let input { return desktop.run(command, input: input) }
            let asks = isOmarchy ? command.contains("omarchy-shell lock") : command == MacCommand.console.commandLine
            if asks, hasTyped, let change = afterTyping.withLock({ $0?.run }) { try await change() }
            return isOmarchy ? desktop.run(command) : mac.run(command)
        }

        func set(isLocked: Bool) {
            if isOmarchy { desktop.change { $0.isLocked = isLocked } } else { mac.change { $0.isLocked = isLocked } }
        }
    }

    private struct Rig {
        let computer: Computer
        let fixture: Fixture
        let model: SessionModel

        @MainActor func session(_ index: Int = 0) -> SimulatedSession { fixture.backend.sessions[index] }
        @MainActor func typed(in index: Int = 0) -> String {
            session(index).receivedInput.map { if case .text(let text) = $0 { text } else { "" } }.joined()
        }
        @MainActor func returns(in index: Int = 0) -> Int {
            session(index).receivedInput.compactMap(\.key).count { $0.phase == .down && $0.key == .returnOrEnter }
        }
        @MainActor var saved: ComputerConfiguration? { fixture.repository.record(id: fixture.computer.id)?.configuration }
    }

    private func rig(omarchy: Bool = false, protection: SecretProtection = .standard, owner: CountingOwner = CountingOwner()) async throws -> Rig {
        var scenario = fastScenario()
        scenario.fileTransferCanBrowse = false
        if omarchy { scenario.desktopEnvironment = .hyprland }
        let computer = Computer(isOmarchy: omarchy)
        computer.set(isLocked: true)
        var server = ScriptedSSHConnector.Server()
        server.shell = { try await computer.run($0) }
        server.shellWithInput = { try await computer.run($0, input: $1) }
        var fixture = try Fixture([scenario, scenario], savePassword: false)
        fixture.computer.passwordProtection = protection
        fixture.repository.save(fixture.computer, now: Date())
        if !omarchy { fixture.repository.setKind(.macStudio, id: fixture.computer.id) }
        for key in [SecretKey.remoteDesktopPassword(for: fixture.computer), .lockScreenPassword(for: fixture.computer)] {
            try fixture.secrets.setSecret("demo", for: key, protection: protection)
        }
        fixture.owner = owner.authentication
        fixture.ssh = SSHServices(connector: ScriptedSSHConnector(server), hostKeys: InMemoryKnownHostsStore(), keys: SSHKeyStore(secrets: fixture.secrets))
        fixture.clock = HurriedClock()
        let model = try await fixture.connectedModel()
        computer.session.withLock { $0 = fixture.backend.sessions[0] }
        let rig = Rig(computer: computer, fixture: fixture, model: model)
        model.setDeckPage(omarchy ? .workspaces : .apps)
        model.setShowsWindows(true)
        try await waitUntil { model.prompts.pending != nil }
        model.prompts.reply(.trustHostKey(remember: true))
        try await waitUntil { model.unlockOffer?.reason == .lockScreen && !model.isOpeningWindows }
        return rig
    }

    private func answer(_ rig: Rig) async throws {
        rig.model.answerUnlockOffer()
        try await waitUntil { rig.model.loginPasswordsTyped == 1 && !rig.model.isAnsweringUnlockOffer }
    }

    /// Long enough for the computer to be asked many times.
    private func wait() async throws { try await Task.sleep(for: .milliseconds(500)) }

    @Test(arguments: [false, true]) func returnFollowsOnceAtTheLockScreen(omarchy: Bool) async throws {
        let rig = try await rig(omarchy: omarchy)
        defer { rig.model.disconnect() }
        try await answer(rig)
        #expect(rig.typed() == "demo" && rig.returns() == 1)
        #expect(!rig.model.isReturnAwaited)
        #expect(rig.session().receivedInput.last?.key?.key == .returnOrEnter)
        rig.computer.set(isLocked: false)
        try await waitUntil { !rig.model.isLockedAtItsScreen }
        try await wait()
        #expect(rig.typed() == "demo" && rig.returns() == 1 && rig.model.banner == nil)
    }

    /// Control-Command-Q is reported only as a password field, until the Mac is asked.
    @Test func anOrdinaryLockDuringTheSessionIsTold() async throws {
        let rig = try await rig()
        defer { rig.model.disconnect() }
        rig.computer.set(isLocked: false)
        try await waitUntil { rig.model.unlockOffer == nil }
        rig.computer.set(isLocked: true)
        rig.session().simulateNotice(.remoteSecureInput(true))
        try await waitUntil { rig.model.unlockOffer?.reason == .lockScreen }
        try await answer(rig)
        #expect(rig.typed() == "demo" && rig.returns() == 1)
    }

    @Test func anAppsFieldGetsNoReturn() async throws {
        let rig = try await rig()
        defer { rig.model.disconnect() }
        rig.computer.mac.change { ($0.isLocked, $0.asksForPassword) = (false, true) }
        try await waitUntil { rig.model.unlockOffer == nil }
        rig.session().simulateNotice(.remoteSecureInput(true))
        try await waitUntil { rig.model.unlockOffer?.reason == .passwordField }
        try await answer(rig)
        try await wait()
        #expect(rig.typed() == "demo" && rig.returns() == 0)
        #expect(!rig.model.isReturnAwaited && rig.model.ownerCheckOffer == nil)
    }

    /// The Mac locks just as the password goes to an app's field: it isn't in the lock screen's.
    @Test func aFieldThatTheMacLocksOverGetsNoReturn() async throws {
        let rig = try await rig()
        defer { rig.model.disconnect() }
        let mac = rig.computer.mac
        mac.change { ($0.isLocked, $0.asksForPassword) = (false, true) }
        try await waitUntil { rig.model.unlockOffer == nil }
        rig.session().simulateNotice(.remoteSecureInput(true))
        try await waitUntil { rig.model.unlockOffer?.reason == .passwordField }
        rig.computer.afterTyping.withLock { $0 = .init { mac.change { $0.isLocked = true } } }
        try await answer(rig)
        try await wait()
        #expect(rig.typed() == "demo" && rig.returns() == 0)
    }

    /// What it answers between typing and Return.
    @Test(arguments: ["unlocked", "field", "field closed", "another user", "login window", "garbled", "failed", "silent", "checking", "another desktop"], [false, true])
    func aChangeAfterTypingLeavesReturnToThePerson(_ then: String, omarchy: Bool) async throws {
        guard omarchy ? !["field", "field closed", "login window"].contains(then) : !["checking", "another desktop"].contains(then) else { return }
        let rig = try await rig(omarchy: omarchy), computer = rig.computer
        defer { rig.model.disconnect() }
        computer.afterTyping.withLock {
            $0 = .init {
                switch then {
                case "unlocked": computer.set(isLocked: false)
                case "field": computer.mac.change { ($0.isLocked, $0.asksForPassword) = (false, true) }
                case "field closed": computer.mac.change { $0.asksForPassword = false }
                case "another user", "login window":
                    computer.mac.change { $0.user = "someone" }
                    computer.desktop.change { $0.user = "someone" }
                case "garbled": computer.mac.change { $0.user = "" }; computer.desktop.change { $0.user = "" }
                case "checking": computer.desktop.change { $0.isChecking = true }
                case "another desktop": computer.desktop.change { $0.viewers = 0 }
                case "silent": try await Task.sleep(for: .seconds(600))
                default: throw TransportError.unsupported(detail: "")
                }
            }
        }
        try await answer(rig)
        #expect(rig.typed() == "demo" && rig.returns() == 0)
        // Return would go to something else.
        if ["unlocked", "field"].contains(then) { #expect(!rig.model.isReturnAwaited) }
        if ["failed", "silent", "field closed", "checking"].contains(then) { #expect(rig.model.isReturnAwaited) }
        try await wait()
        #expect(rig.typed() == "demo" && rig.returns() == 0, "nor later")
    }

    /// What it says by itself while it is asked is newer than its answer.
    @Test func aNoticeAfterTypingLeavesReturnToThePerson() async throws {
        let rig = try await rig(), session = rig.session()
        defer { rig.model.disconnect() }
        rig.computer.afterTyping.withLock {
            $0 = .init {
                session.simulateNotice(.remoteSecureInput(false))
                try await Task.sleep(for: .milliseconds(100))
            }
        }
        try await answer(rig)
        #expect(rig.typed() == "demo" && rig.returns() == 0)
    }

    /// Screen Sharing says that it is locked, but not for whom.
    @Test(arguments: [SessionNotice.remoteScreenLocked(true), .remoteSecureInput(true)])
    func withoutSSHReturnIsLeftToThePerson(notice: SessionNotice) async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        session.simulateNotice(notice)
        try await waitUntil { model.unlockOffer != nil }
        model.answerUnlockOffer()
        try await waitUntil { model.loginPasswordsTyped == 1 }
        try await settle()
        #expect(!session.receivedInput.compactMap(\.key).contains { $0.key == .returnOrEnter })
        #expect(model.isReturnAwaited == (notice == .remoteScreenLocked(true)))
    }

    @Test(arguments: ["types", "presses a key", "holds a modifier", "clicks", "leaves", "pastes"], [false, true])
    func whatThePersonDoesAfterTypingLeavesReturnToThem(_ what: String, omarchy: Bool) async throws {
        let rig = try await rig(omarchy: omarchy), model = rig.model
        defer { model.disconnect() }
        let isAsked = Mutex(false), goesOn = Mutex(false)
        rig.computer.afterTyping.withLock {
            $0 = .init {
                isAsked.withLock { $0 = true }
                while !goesOn.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }
            }
        }
        model.answerUnlockOffer()
        try await waitUntil { isAsked.withLock { $0 } }
        #expect(rig.typed() == "demo" && model.unlockOffer == nil && !model.isReturnAwaited)
        switch what {
        case "types": model.insertText("x")
        case "presses a key": model.pressKey(.a)
        case "holds a modifier": model.keyDown(.leftShift, source: .hardware)
        case "clicks": for samples in tap(at: ViewPoint(x: 300, y: 200)) { model.handleTouches(samples, on: .stage) }
        case "leaves": model.sceneDidEnterBackground()
        default: model.paste("x", changeCount: nil)
        }
        goesOn.withLock { $0 = true }
        try await waitUntil { model.loginPasswordsTyped == 1 && !model.isAnsweringUnlockOffer }
        try await wait()
        #expect(rig.returns() == 0 && rig.typed().components(separatedBy: "demo").count == 2)
    }

    /// The field has "x" in it, and the password would go behind that.
    @Test func whatWasTypedAtAMacBeforeTheTapLeavesReturnToThePerson() async throws {
        let rig = try await rig()
        defer { rig.model.disconnect() }
        rig.model.insertText("x")
        try await answer(rig)
        #expect(rig.typed() == "xdemo" && rig.returns() == 0 && rig.model.isReturnAwaited)
    }

    @Test(arguments: [false, true]) func theMenusLoginPasswordGetsNoReturn(omarchy: Bool) async throws {
        let rig = try await rig(omarchy: omarchy)
        defer { rig.model.disconnect() }
        rig.model.pasteLoginPassword()
        try await waitUntil { rig.model.loginPasswordsTyped == 1 }
        try await wait()
        #expect(rig.returns() == 0 && rig.model.isReturnAwaited)
    }

    /// It stays locked: said once, and nothing is typed again, on this connection or the next.
    @Test(arguments: [false, true]) func aWrongPasswordIsSentOnce(omarchy: Bool) async throws {
        let rig = try await rig(omarchy: omarchy), model = rig.model
        defer { model.disconnect() }
        try await answer(rig)
        try await waitUntil { model.banner?.title == "Still Locked" }
        try await wait()
        #expect(rig.typed() == "demo" && rig.returns() == 1 && model.ownerCheckOffer == nil)
        rig.session().simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { rig.fixture.backend.sessions.count == 2 && model.unlockOffer?.reason == .lockScreen }
        try await wait()
        #expect(rig.typed(in: 1).isEmpty && rig.returns(in: 1) == 0, "offered, not typed")
    }

    @Test func theNoticeGoesOnceItIsUnlocked() async throws {
        let rig = try await rig()
        defer { rig.model.disconnect() }
        try await answer(rig)
        try await waitUntil { rig.model.banner != nil }
        rig.computer.set(isLocked: false)
        try await waitUntil { rig.model.banner == nil }
        #expect(rig.model.ownerCheckOffer == nil, "it wasn't this password")
    }

    @Test func aConnectionLostBeforeReturnSendsNoneAfterIt() async throws {
        let rig = try await rig(), session = rig.session()
        defer { rig.model.disconnect() }
        rig.computer.afterTyping.withLock {
            $0 = .init {
                session.simulateDisconnect(.connectionLost(detail: ""))
                try await Task.sleep(for: .milliseconds(100))
            }
        }
        rig.model.answerUnlockOffer()
        try await waitUntil { rig.fixture.backend.sessions.count == 2 && rig.model.unlockOffer != nil }
        try await wait()
        #expect(rig.returns() == 0 && rig.returns(in: 1) == 0 && rig.typed(in: 1).isEmpty)
        // The first password is still in the field.
        rig.model.answerUnlockOffer()
        try await waitUntil { rig.typed(in: 1) == "demo" && !rig.model.isAnsweringUnlockOffer }
        #expect(rig.returns(in: 1) == 0 && rig.model.isReturnAwaited)
    }

    // MARK: Require Face ID

    private func unlock(_ rig: Rig) async throws {
        rig.model.answerUnlockOffer()
        try await waitUntil { rig.returns() == 1 && !rig.model.isAnsweringUnlockOffer }
        rig.computer.set(isLocked: false)
        try await waitUntil { rig.model.unlockOffer == nil && !rig.model.isLockedAtItsScreen }
    }

    @Test(arguments: [false, true], [false, true]) func theOwnerCheckIsOfferedOnceItWorked(isAccepted: Bool, omarchy: Bool) async throws {
        let owner = CountingOwner(check: .touchID), rig = try await rig(omarchy: omarchy, owner: owner), model = rig.model
        defer { model.disconnect() }
        #expect(model.ownerCheckOffer == nil)
        try await unlock(rig)
        try await waitUntil { model.ownerCheckOffer == .touchID }
        #expect(model.acceptsInput && rig.saved?.passwordProtection.requiresUserPresence == false)
        model.answerOwnerCheckOffer(isAccepted: isAccepted)
        #expect(model.ownerCheckOffer == nil)
        if isAccepted { try await waitUntil { model.banner?.title == "Require Touch ID Is On" } }
        #expect(rig.saved?.passwordProtection.requiresUserPresence == isAccepted)
        let key = omarchy ? SecretKey.lockScreenPassword(for: rig.fixture.computer) : .remoteDesktopPassword(for: rig.fixture.computer)
        #expect(rig.fixture.secrets.requiresOwner(for: key) == isAccepted)
        // Not another time.
        rig.computer.set(isLocked: true)
        if !omarchy { rig.session().simulateNotice(.remoteSecureInput(true)) }
        try await waitUntil { model.unlockOffer?.reason == .lockScreen }
        #expect(model.unlockOffer?.ownerCheck == (isAccepted ? .touchID : nil))
        model.answerUnlockOffer()
        try await waitUntil { rig.returns() == 2 }
        rig.computer.set(isLocked: false)
        try await waitUntil { !model.isLockedAtItsScreen }
        try await wait()
        #expect(model.ownerCheckOffer == nil)
    }

    /// Another window deletes the computer while it is asked.
    @Test func aComputerDeletedMeanwhileIsNotSavedAgain() async throws {
        let rig = try await rig()
        defer { rig.model.disconnect() }
        try await unlock(rig)
        try await waitUntil { rig.model.ownerCheckOffer != nil }
        rig.fixture.repository.delete(id: rig.fixture.computer.id)
        rig.model.answerOwnerCheckOffer(isAccepted: true)
        try await wait()
        #expect(rig.saved == nil && rig.model.ownerCheckOffer == nil && rig.model.banner == nil)
    }

    @Test(arguments: ["required already", "no passcode", "deleted"]) func itIsNotOfferedWhereItMakesNoSense(_ why: String) async throws {
        let owner = CountingOwner(check: why == "no passcode" ? .unavailable : .faceID)
        let rig = try await rig(protection: SecretProtection(requiresUserPresence: why == "required already"), owner: owner)
        defer { rig.model.disconnect() }
        if why == "deleted" { rig.fixture.repository.delete(id: rig.fixture.computer.id) }
        try await unlock(rig)
        try await wait()
        #expect(rig.model.ownerCheckOffer == nil)
    }

    /// Without SSH the person presses Return, and Screen Sharing says that it is unlocked.
    @Test func itIsOfferedAfterAReturnByHandToo() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        session.simulateNotice(.remoteScreenLocked(true))
        try await waitUntil { model.unlockOffer != nil }
        model.answerUnlockOffer()
        try await waitUntil { model.isReturnAwaited }
        model.pressKey(.returnOrEnter)
        session.simulateNotice(.remoteScreenLocked(false))
        try await waitUntil { model.ownerCheckOffer == .faceID }
    }
}
