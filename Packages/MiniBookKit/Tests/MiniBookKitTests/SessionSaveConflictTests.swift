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
