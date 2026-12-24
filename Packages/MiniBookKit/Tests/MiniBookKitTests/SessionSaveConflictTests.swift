// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopSimulated
import Testing
@testable import MiniBookKit

/// A computer edited, moved to another address or deleted in another window while a session with it
/// connects. The session saves what it learned, and only for the computer it is with.
@MainActor
@Suite struct SessionSaveConflictTests {
    /// Connects to something that turns out to be a VNC server, with `meanwhile` happening before it answers.
    private func connect(meanwhile: (Fixture) throws -> Void) async throws -> Fixture {
        var notAMac = fastScenario()
        notAMac.failure = (.negotiating, .otherProtocol(detail: "RFB 003.008"))
        var fixture = try Fixture([notAMac], claimedModes: [.highPerformance, .standard])
        let vnc = RecordingBackend([fastScenario(.genericVNC)], id: BackendID.vnc, holdingAttempt: 1)
        fixture.vnc = vnc
        let model = fixture.makeModel()
        model.start()
        try await waitUntil { vnc.attempts == 1 }
        try meanwhile(fixture)
        vnc.answerHeldAttempt()
        try await waitUntil { model.phase == .connected }
        #expect(model.computer.backendID == BackendID.vnc)
        model.disconnect()
        return fixture
    }

    @Test func theProtocolFoundIsSavedBesideAnEditMadeMeanwhile() async throws {
        var edited = ComputerConfiguration()
        let fixture = try await connect { fixture in
            edited = fixture.computer
            edited.name = "Edited"
            edited.username = "edited"
            edited.mode = .standard
            edited.awayHost = "away.local"
            fixture.repository.save(edited, now: Date())
        }
        edited.backendID = BackendID.vnc
        let record = try #require(fixture.repository.record(id: fixture.computer.id))
        #expect(record.configuration == edited)
        #expect(record.lastConnected != nil)
    }

    @Test(arguments: [
        { $0.host = "moved.local" }, { $0.port = 5999 },
    ] as [@Sendable (inout ComputerConfiguration) -> Void])
    func nothingIsLearnedForAnotherAddress(move: @Sendable (inout ComputerConfiguration) -> Void) async throws {
        var moved = ComputerConfiguration()
        let fixture = try await connect { fixture in
            moved = fixture.computer
            move(&moved)
            fixture.repository.save(moved, now: Date())
        }
        let record = try #require(fixture.repository.record(id: fixture.computer.id))
        #expect(record.configuration == moved)
        #expect(record.kind == nil && record.remoteName == nil && record.lastMode == nil && record.lastConnected == nil)
    }

    /// Found differently elsewhere in the meantime.
    @Test func aProtocolSavedMeanwhileStays() async throws {
        let fixture = try await connect { fixture in
            var edited = fixture.computer
            edited.backendID = BackendID.simulated
            fixture.repository.save(edited, now: Date())
        }
        #expect(fixture.repository.record(id: fixture.computer.id)?.configuration.backendID == BackendID.simulated)
    }

    /// Known as a VNC server from then on, with or without the tunnel, it gets its own password again.
    @Test func theProtocolFoundWithoutTheTunnelServesTheNextConnection() async throws {
        var notAMac = fastScenario()
        notAMac.failure = (.negotiating, .otherProtocol(detail: "RFB 003.008"))
        var fixture = try Fixture([notAMac], claimedModes: [.highPerformance, .standard], savePassword: false)
        fixture.vnc = RecordingBackend([fastScenario(.genericVNC), fastScenario(.genericVNC)], id: BackendID.vnc)
        fixture.computer.tunnel.isEnabled = true
        fixture.repository.save(fixture.computer, now: Date())
        let first = fixture.makeModel()
        first.perform(.connectWithoutTunnel)
        try await waitUntil { first.prompts.pending != nil }
        first.prompts.reply(.credentials(username: "demo", password: "demo"), remember: true)
        try await waitUntil { first.phase == .connected }
        first.disconnect()
        fixture.computer.backendID = BackendID.vnc
        let saved = try #require(fixture.repository.record(id: fixture.computer.id)).configuration
        #expect(saved == fixture.computer, "the tunnel is still on")

        let next = fixture.makeModel()
        next.perform(.connectWithoutTunnel)
        try await waitUntil { next.phase == .connected || next.prompts.pending != nil }
        #expect(next.prompts.pending == nil, "the remembered password is used")
        next.disconnect()
    }

    @Test func aComputerDeletedMeanwhileStaysDeleted() async throws {
        let fixture = try await connect { $0.repository.delete(id: $0.computer.id) }
        #expect(fixture.repository.records().isEmpty)
    }

    /// The person asked to keep the password for a computer that is no longer there, or no longer
    /// at that address.
    @Test(arguments: [true, false])
    func aPasswordIsNotKeptForAComputerDeletedOrMovedMeanwhile(isDeleted: Bool) async throws {
        let fixture = try Fixture(savePassword: false)
        let model = fixture.makeModel()
        model.start()
        try await waitUntil { model.prompts.pending != nil }
        var moved = fixture.computer
        moved.host = "moved.local"
        moved.username = "moved"
        if isDeleted { fixture.repository.delete(id: moved.id) } else { fixture.repository.save(moved, now: Date()) }
        model.prompts.reply(.credentials(username: "demo", password: "demo"), remember: true)
        try await waitUntil { model.phase == .connected }
        #expect(fixture.repository.records().map(\.configuration) == (isDeleted ? [] : [moved]))
        #expect(try fixture.secrets.secret(for: .remoteDesktopPassword(for: fixture.computer)) == nil)
        #expect(try fixture.secrets.secret(for: .remoteDesktopPassword(for: moved)) == nil)
        model.disconnect()
    }

    /// The editor removed the password of the former away address.
    @Test func anSSHPasswordIsNotKeptForAnAddressReplacedMeanwhile() async throws {
        var fixture = try Fixture()
        fixture.computer.awayHost = "away.local"
        fixture.repository.save(fixture.computer, now: Date())
        let model = try await fixture.connectedModel()
        var edited = fixture.computer
        edited.awayHost = "new-away.local"
        fixture.repository.save(edited, now: Date())
        for (host, isKept) in [("away.local", false), (edited.host, true)] {
            let request = CredentialRequest(context: .fileAccess(host: host), kind: .usernameAndPassword)
            let answer = Task { await model.prompts.resolve(.credentials(request)) }
            try await waitUntil { model.prompts.pending != nil }
            model.prompts.reply(.credentials(username: "demo", password: "typed"), remember: true)
            _ = await answer.value
            model.prompts.connectionSucceeded()
            let key = SecretKey.sshPassword(for: fixture.computer, server: fixture.computer.fileAccessServer(at: host))
            #expect(fixture.secrets.hasSecret(for: key) == isKept, "\(host)")
        }
        model.disconnect()
    }

    /// Asked for a password only, the sheet still answers with the user name it was opened with.
    @Test func aUserNameChangedWhileOnlyThePasswordWasAskedForStays() async throws {
        let fixture = try Fixture(savePassword: false)
        let model = fixture.makeModel()
        let request = CredentialRequest(context: .remoteDesktop(host: fixture.computer.host), kind: .passwordOnly)
        let answer = Task { await model.prompts.resolve(.credentials(request)) }
        try await waitUntil { model.prompts.pending != nil }
        var edited = fixture.computer
        edited.username = "edited"
        fixture.repository.save(edited, now: Date())
        model.prompts.reply(.credentials(username: model.prompts.suggestedUsername(for: request), password: "typed"), remember: true)
        _ = await answer.value
        model.prompts.connectionSucceeded()
        #expect(try fixture.secrets.secret(for: .remoteDesktopPassword(for: edited)) == "typed")
        #expect(fixture.repository.record(id: edited.id)?.configuration == edited)
    }

    // MARK: A saved password that was turned down

    private static let faceID = SecretProtection(requiresUserPresence: true, includedInBackups: false)

    /// A session whose saved password, "wrong", was turned down, asking for another.
    private func turnedDown(_ change: (inout Fixture) -> Void = { _ in }) async throws -> (Fixture, SessionModel) {
        var fixture = try Fixture(savePassword: false)
        change(&fixture)
        fixture.repository.save(fixture.computer, now: Date())
        try fixture.secrets.setSecret("wrong", for: .remoteDesktopPassword(for: fixture.computer), protection: fixture.computer.passwordProtection)
        let model = fixture.makeModel()
        model.start()
        try await waitUntil {
            if case .credentials(let request) = model.prompts.pending?.prompt { request.attempt == 2 } else { false }
        }
        return (fixture, model)
    }

    /// Signs in with what works, without remembering it.
    private func signIn(_ model: SessionModel) async throws {
        try await waitUntil { model.prompts.pending != nil }
        model.prompts.reply(.credentials(username: "demo", password: "demo"), remember: false)
        try await waitUntil { model.phase == .connected }
        model.disconnect()
    }

    /// Another window saved a password in its place, also the same one again.
    @Test(arguments: ["new", "wrong"], [true, false])
    func aPasswordSavedInPlaceOfOneTurnedDownStays(saved: String, isProtected: Bool) async throws {
        let (fixture, model) = try await turnedDown { if isProtected { $0.computer.passwordProtection = Self.faceID } }
        let key = SecretKey.remoteDesktopPassword(for: fixture.computer)
        try fixture.secrets.setSecret(saved, for: key, protection: fixture.computer.passwordProtection)
        try await signIn(model)
        #expect(try fixture.secrets.secret(for: key, access: await granted()) == saved)
    }

    @Test(arguments: [true, false])
    func aPasswordTurnedDownGoes(isProtected: Bool) async throws {
        let (fixture, model) = try await turnedDown { if isProtected { $0.computer.passwordProtection = Self.faceID } }
        try await signIn(model)
        #expect(!fixture.secrets.hasSecret(for: .remoteDesktopPassword(for: fixture.computer)))
    }

    /// The user name was corrected after the session took it, and before the password was sent with it.
    @Test func aPasswordSentWithAFormerUserNameStays() async throws {
        let fixture = try Fixture(savePassword: false)
        let key = SecretKey.remoteDesktopPassword(for: fixture.computer)
        try fixture.secrets.setSecret("right for edited", for: key)
        let model = fixture.makeModel()
        var edited = fixture.computer
        edited.username = "edited"
        fixture.repository.save(edited, now: Date())
        model.start()
        try await signIn(model)
        #expect(try fixture.secrets.secret(for: key) == "right for edited")
    }

    /// The app was away before other credentials worked, and the owner's agreement with it: what is
    /// saved now may be another password.
    @Test(arguments: [true, false])
    func aPasswordThatCannotBeToldFromTheOneTurnedDownStays(isReplaced: Bool) async throws {
        let (fixture, model) = try await turnedDown { $0.computer.passwordProtection = Self.faceID }
        let key = SecretKey.remoteDesktopPassword(for: fixture.computer)
        if isReplaced { try fixture.secrets.setSecret("new", for: key, protection: Self.faceID) }
        model.prompts.lockProtectedSecrets()
        try await signIn(model)
        #expect(try fixture.secrets.secret(for: key, access: await granted()) == (isReplaced ? "new" : "wrong"))
    }

    /// Only the user name was wrong, and was corrected or cleared in another window.
    @Test(arguments: ["edited", ""])
    func aPasswordTurnedDownForAnotherUserNameStays(username: String) async throws {
        let (fixture, model) = try await turnedDown()
        var edited = fixture.computer
        edited.username = username
        fixture.repository.save(edited, now: Date())
        try await signIn(model)
        #expect(try fixture.secrets.secret(for: .remoteDesktopPassword(for: edited)) == "wrong")
    }

    /// Turned down, then entered again with Enter Password Again.
    @Test(arguments: [true, false])
    func enteringThePasswordAgainRemovesOnlyWhatWasTurnedDown(isReplaced: Bool) async throws {
        let (fixture, model) = try await turnedDown()
        let key = SecretKey.remoteDesktopPassword(for: fixture.computer)
        if isReplaced { try fixture.secrets.setSecret("new", for: key) }
        model.perform(.editCredentials)
        try await signIn(model)
        #expect(try fixture.secrets.secret(for: key) == (isReplaced ? "new" : nil))
    }

    /// Something else failed, such as the tunnel's login or the Mac's permission, which offers to enter
    /// the password again too.
    @Test(arguments: [true, false])
    func aSavedPasswordThatWasNotTurnedDownStays(isSent: Bool) async throws {
        let fixture = try Fixture(savePassword: false)
        let key = SecretKey.remoteDesktopPassword(for: fixture.computer)
        try fixture.secrets.setSecret("another", for: key)
        let model = fixture.makeModel()
        if isSent {
            let request = CredentialRequest(context: .remoteDesktop(host: fixture.computer.host), kind: .usernameAndPassword)
            #expect(await model.prompts.resolve(.credentials(request)) == .credentials(username: "demo", password: "another"))
        }
        model.perform(.editCredentials)
        try await signIn(model)
        #expect(try fixture.secrets.secret(for: key) == "another")
    }

    /// The Mac accepted it, but logging in to a session of one's own takes only shorter ones.
    @Test func aSavedPasswordThatWasOnlyTooLongStays() async throws {
        let fixture = try Fixture(savePassword: false)
        let key = SecretKey.remoteDesktopPassword(for: fixture.computer)
        try fixture.secrets.setSecret("long", for: key)
        let model = fixture.makeModel()
        var request = CredentialRequest(context: .remoteDesktop(host: fixture.computer.host), kind: .usernameAndPassword)
        #expect(await model.prompts.resolve(.credentials(request)) == .credentials(username: "demo", password: "long"))
        request.attempt = 2
        request.isPreviousAnswerTooLong = true
        let answer = Task { [request] in await model.prompts.resolve(.credentials(request)) }
        try await waitUntil { model.prompts.pending != nil }
        model.prompts.reply(.credentials(username: "other", password: "short"), remember: false)
        _ = await answer.value
        model.prompts.connectionSucceeded()
        #expect(try fixture.secrets.secret(for: key) == "long")
    }

    /// What was to be remembered couldn't be saved: the one turned down isn't offered again.
    @Test func aPasswordTurnedDownIsNotOfferedAgainWhenTheNextCannotBeSaved() async throws {
        final class Full: SecretStore {
            let base = InMemorySecretStore()
            func secret(for key: SecretKey, access: SecretAccess?) throws -> String? { try base.secret(for: key, access: access) }
            func setSecret(_ secret: String, for key: SecretKey, protection: SecretProtection, access: SecretAccess?) throws { throw SecretStoreError.storeFailure(code: -34) }
            func removeSecret(for key: SecretKey) throws { try base.removeSecret(for: key) }
            func revision(of key: SecretKey, access: SecretAccess?) throws -> SecretRevision? { try base.revision(of: key, access: access) }
            func names(of kind: SecretKey.Kind) throws -> [String] { try base.names(of: kind) }
        }
        let computer = ComputerConfiguration(host: "studio.local", username: "me")
        let store = Full()
        try store.base.setSecret("wrong", for: .remoteDesktopPassword(for: computer))
        let prompts = PromptBroker(computer: computer, secrets: store)
        func request(attempt: Int) -> SessionPrompt { .credentials(CredentialRequest(context: .remoteDesktop(host: "studio.local"), attempt: attempt)) }
        #expect(await prompts.resolve(request(attempt: 1)) == .credentials(username: "me", password: "wrong"))
        let answer = Task { await prompts.resolve(request(attempt: 2)) }
        try await waitUntil { prompts.pending != nil }
        prompts.reply(.credentials(username: "me", password: "right"), remember: true)
        _ = await answer.value
        prompts.connectionSucceeded()
        prompts.loginRefused(in: .remoteDesktop(host: "studio.local"))
        #expect(!prompts.hasLoginPassword)
    }

    /// Remembered in this session, with or without a user name before, and turned down when it reconnected.
    @Test(arguments: [nil, "password", "user name"], ["demo", ""])
    func aPasswordRememberedHereAndTurnedDownLaterGoesUnlessItWasChanged(changed: String?, username: String) async throws {
        var fixture = try Fixture(savePassword: false)
        fixture.computer.username = username
        fixture.repository.save(fixture.computer, now: Date())
        let key = SecretKey.remoteDesktopPassword(for: fixture.computer)
        let model = fixture.makeModel()
        let prompts = model.prompts
        func signIn(_ password: String, attempt: Int, remember: Bool) async throws {
            let request = CredentialRequest(context: .remoteDesktop(host: fixture.computer.host), kind: .usernameAndPassword, attempt: attempt)
            let answer = Task { await prompts.resolve(.credentials(request)) }
            try await waitUntil { prompts.pending != nil }
            prompts.reply(.credentials(username: "demo", password: password), remember: remember)
            _ = await answer.value
            prompts.connectionSucceeded()
        }
        try await signIn("old", attempt: 1, remember: true)
        #expect(try fixture.secrets.secret(for: key) == "old")
        let again = CredentialRequest(context: .remoteDesktop(host: fixture.computer.host), kind: .usernameAndPassword)
        #expect(await prompts.resolve(.credentials(again)) == .credentials(username: "demo", password: "old"))
        if changed == "password" { try fixture.secrets.setSecret("new", for: key) }
        if changed == "user name" {
            fixture.computer.username = ""
            fixture.repository.save(fixture.computer, now: Date())
        }
        try await signIn("other", attempt: 2, remember: false)
        #expect(try fixture.secrets.secret(for: key) == (changed == "password" ? "new" : changed == "user name" ? "old" : nil))
    }

    /// Remembered together, in either order, the SSH account takes the user name saved with the other password.
    @Test func anSSHPasswordRememberedWithTheUserNameAndTurnedDownLaterGoes() async throws {
        for _ in 0 ..< 12 {
            var fixture = try Fixture(savePassword: false)
            fixture.computer.username = ""
            fixture.computer.tunnel.isEnabled = true
            fixture.repository.save(fixture.computer, now: Date())
            let key = SecretKey.sshPassword(for: fixture.computer, server: fixture.computer.tunnelServer)
            let model = fixture.makeModel()
            func enter(_ password: String, in context: PromptContext, attempt: Int = 1, remember: Bool) async throws {
                let request = CredentialRequest(context: context, kind: .usernameAndPassword, attempt: attempt)
                let answer = Task { await model.prompts.resolve(.credentials(request)) }
                try await waitUntil { model.prompts.pending != nil }
                model.prompts.reply(.credentials(username: "demo", password: password), remember: remember)
                _ = await answer.value
            }
            try await enter("ssh", in: .sshTunnel(host: "test.local"), remember: true)
            try await enter("demo", in: .remoteDesktop(host: "test.local"), remember: true)
            model.prompts.connectionSucceeded()
            #expect(try fixture.secrets.secret(for: key) == "ssh")
            try await enter("other", in: .sshTunnel(host: "test.local"), attempt: 2, remember: false)
            model.prompts.connectionSucceeded()
            #expect(try fixture.secrets.secret(for: key) == nil)
            #expect(try fixture.secrets.secret(for: .remoteDesktopPassword(for: fixture.computer)) == "demo")
        }
    }

    /// The same for the password of an SSH account, whose name is the tunnel's.
    @Test(arguments: [nil, "password", "user name", "nameless"])
    func anSSHPasswordTurnedDownGoesUnlessItWasChanged(changed: String?) async throws {
        var fixture = try Fixture(savePassword: false)
        fixture.computer.tunnel.isEnabled = true
        // Without a user name, the account typed in the session is used.
        if changed == "nameless" { fixture.computer.username = "" } else { fixture.computer.tunnel.username = "jump" }
        fixture.repository.save(fixture.computer, now: Date())
        let key = SecretKey.sshPassword(for: fixture.computer, server: fixture.computer.tunnelServer)
        try fixture.secrets.setSecret("wrong", for: key)
        let model = fixture.makeModel()
        let prompts = model.prompts
        func request(attempt: Int) -> SessionPrompt {
            .credentials(CredentialRequest(context: .sshTunnel(host: "test.local"), kind: .passwordOnly, suggestedUsername: "jump", attempt: attempt))
        }
        #expect(await prompts.resolve(request(attempt: 1)) == .credentials(username: "jump", password: "wrong"))
        let answer = Task { await prompts.resolve(request(attempt: 2)) }
        try await waitUntil { prompts.pending != nil }
        if changed == "password" { try fixture.secrets.setSecret("new", for: key) }
        if changed == "user name" {
            fixture.computer.tunnel.username = "edited"
            fixture.repository.save(fixture.computer, now: Date())
        }
        prompts.reply(.credentials(username: "jump", password: "right"), remember: false)
        _ = await answer.value
        prompts.connectionSucceeded()
        #expect(try fixture.secrets.secret(for: key) == (changed == "password" ? "new" : changed == "user name" ? "wrong" : nil))
    }

    private func granted() async -> SecretAccess {
        let access = SecretAccess { _ in true }
        _ = await access.authenticate(reason: "")
        return access
    }

    // MARK: A computer moved or deleted

    /// What answers at the address must still prove to be the Mac this session was with.
    @Test(arguments: [true, false])
    func aSessionWhoseComputerIsMovedOrDeletedDoesNotTrustLess(isDeleted: Bool) async throws {
        var proving = fastScenario()
        proving.provesServerIdentity = true
        let fixture = try Fixture([proving, fastScenario()])
        let model = try await fixture.connectedModel()
        var moved = fixture.computer
        moved.host = "moved.local"
        if isDeleted { fixture.repository.delete(id: moved.id) } else { fixture.repository.save(moved, now: Date()) }
        fixture.secrets.removeAllSecrets(for: fixture.computer)
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { if case .failed = model.phase { true } else { false } }
        guard case .failed(.identityUnverifiable) = model.phase else {
            Issue.record("expected the identity failure, got \(model.phase)")
            return
        }
        model.disconnect()
    }

    /// It was no first contact, though the moved computer was never connected to: something else that
    /// answers at the address isn't sent the password signed in with.
    @Test func aSessionWhoseComputerWasMovedKnowsThatItConnected() async throws {
        var inClear = fastScenario()
        inClear.encryptsSession = false
        var notAMac = fastScenario()
        notAMac.failure = (.negotiating, .otherProtocol(detail: "RFB 003.008"))
        var fixture = try Fixture([inClear, notAMac], claimedModes: [.highPerformance, .standard], holdingAttempt: 1)
        fixture.vnc = RecordingBackend([fastScenario(.genericVNC)], id: BackendID.vnc)
        let model = fixture.makeModel()
        model.start()
        try await waitUntil { fixture.backend.attempts == 1 }
        var moved = fixture.computer
        moved.host = "moved.local"
        fixture.repository.save(moved, now: Date())
        fixture.backend.answerHeldAttempt()
        try await waitUntil { model.phase == .connected }
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { model.prompts.pending != nil }
        #expect(model.prompts.pending?.isFromFallbackRung == true)
        let record = try #require(fixture.repository.record(id: moved.id))
        #expect(record.configuration == moved && record.lastConnected == nil)
        model.disconnect()
    }

    /// Password Security chosen while the sign-in waited applies to what it saves. A tunnel turned on
    /// then leaves the address signed in to one of the computer's.
    @Test func whatASessionStoresIsKeptAsTheComputerNowSays() async throws {
        var proving = fastScenario()
        proving.provesServerIdentity = true
        let fixture = try Fixture([proving], savePassword: false)
        let model = fixture.makeModel()
        model.start()
        try await waitUntil { model.prompts.pending != nil }
        var edited = fixture.computer
        edited.name = "Edited"
        edited.tunnel.isEnabled = true
        edited.passwordProtection = SecretProtection(requiresUserPresence: true, includedInBackups: false)
        fixture.repository.save(edited, now: Date())
        model.prompts.reply(.credentials(username: "demo", password: "demo"), remember: true)
        try await waitUntil { model.phase == .connected }
        #expect(fixture.secrets.protection(for: .remoteDesktopPassword(for: fixture.computer)) == edited.passwordProtection)
        #expect(fixture.secrets.protection(for: .provenIdentity(for: fixture.computer)) == edited.passwordProtection.withoutUserPresence)
        #expect(fixture.repository.record(id: edited.id)?.configuration == edited)
        model.disconnect()
    }

    /// Connecting without the tunnel changes where the session goes, not the computer.
    @Test func withoutItsTunnelAComputerIsStillTheSavedOne() async throws {
        var proving = fastScenario()
        proving.provesServerIdentity = true
        var fixture = try Fixture([proving], savePassword: false)
        fixture.computer.tunnel.isEnabled = true
        fixture.repository.save(fixture.computer, now: Date())
        let model = fixture.makeModel()
        model.perform(.connectWithoutTunnel)
        try await waitUntil { model.prompts.pending != nil }
        model.prompts.reply(.credentials(username: "demo", password: "demo"), remember: true)
        try await waitUntil { model.phase == .connected }
        var direct = fixture.computer
        direct.tunnel.isEnabled = false
        #expect(try fixture.secrets.secret(for: .remoteDesktopPassword(for: direct)) == "demo")
        #expect(try fixture.secrets.secret(for: .provenIdentity(for: direct)) != nil)
        #expect(try fixture.secrets.secret(for: .remoteDesktopPassword(for: fixture.computer)) == nil)
        let record = try #require(fixture.repository.record(id: fixture.computer.id))
        #expect(record.configuration == fixture.computer && record.lastConnected != nil)
        model.disconnect()
    }
}
