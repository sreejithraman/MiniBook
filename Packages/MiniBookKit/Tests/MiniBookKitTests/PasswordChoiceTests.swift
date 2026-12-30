// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopSimulated
import Synchronization
import Testing
@testable import MiniBookKit

/// Another password than the computer's own, entered for a password field of the remote machine: it is typed there
/// or nowhere, and Return is never pressed.
@MainActor
@Suite(.timeLimit(.minutes(10))) struct PasswordChoiceTests {
    private final class Line: Sendable { let isSilent = Mutex(false) }

    private struct Rig {
        let line: Line
        let mac: ScriptedMac?
        let fixture: Fixture
        let model: SessionModel
        @MainActor var session: SimulatedSession { fixture.backend.sessions[0] }
        @MainActor var typed: String { session.receivedInput.map { if case .text(let text) = $0 { text } else { "" } }.joined() }
        @MainActor var returns: Int { session.receivedInput.compactMap(\.key).count { $0.key == .returnOrEnter } }
    }

    /// A Mac on which an app's password field has focus, and that can be asked over SSH or not.
    private func rig(ssh: Bool) async throws -> Rig {
        var scenario = fastScenario()
        scenario.fileTransferCanBrowse = false
        var fixture = try Fixture([scenario, scenario])
        fixture.repository.setKind(.macStudio, id: fixture.computer.id)
        let mac = ScriptedMac(), line = Line()
        if ssh {
            var server = ScriptedSSHConnector.Server()
            server.shell = { line.isSilent.withLock { $0 } ? Data() : mac.run($0) }
            fixture.ssh = SSHServices(connector: ScriptedSSHConnector(server), hostKeys: InMemoryKnownHostsStore(), keys: SSHKeyStore(secrets: fixture.secrets))
        }
        let model = try await fixture.connectedModel()
        if ssh {
            model.setDeckPage(.apps)
            model.setShowsWindows(true)
            try await waitUntil { model.prompts.pending != nil }
            model.prompts.reply(.trustHostKey(remember: true))
            try await waitUntil { model.macDesk.state != nil && !model.isOpeningWindows }
        }
        mac.change { $0.asksForPassword = true }
        fixture.backend.sessions[0].simulateNotice(.remoteSecureInput(true))
        try await waitUntil { model.unlockOffer?.reason == .passwordField }
        return Rig(line: line, mac: ssh ? mac : nil, fixture: fixture, model: model)
    }

    /// Long enough for the app in front to have been told.
    private func open(_ rig: Rig) async throws {
        rig.model.setPasswordEntryPresented(true)
        #expect(rig.model.unlockOffer == nil)
        if let mac = rig.mac {
            let map = MacCommand.map(everySpace: false).commandLine
            try await waitUntil { mac.current.asked.contains(map) }
            try await Task.sleep(for: .milliseconds(200))
        }
    }

    private func submitted(_ rig: Rig) async throws {
        rig.model.submitPasswordEntry("another")
        try await waitUntil { !rig.model.isAnsweringUnlockOffer && !rig.model.isWaitingToTypePassword }
    }

    @Test(arguments: [false, true]) func anotherPasswordIsTypedWithoutReturn(ssh: Bool) async throws {
        let rig = try await rig(ssh: ssh)
        defer { rig.model.disconnect() }
        try await open(rig)
        try await submitted(rig)
        #expect(rig.typed == "another" && rig.returns == 0 && rig.model.isReturnAwaited && rig.model.banner == nil)
        #expect(rig.model.unlockOffer == nil, "answered")
        try await Task.sleep(for: .milliseconds(300))
        #expect(rig.returns == 0)
        rig.session.simulateNotice(.remoteSecureInput(false))
        try await waitUntil { !rig.model.isReturnAwaited }
    }

    @Test(arguments: [false, true]) func cancellingOffersBothAgain(ssh: Bool) async throws {
        let rig = try await rig(ssh: ssh)
        defer { rig.model.disconnect() }
        let offer = rig.model.unlockOffer
        try await open(rig)
        rig.model.setPasswordEntryPresented(false)
        #expect(rig.model.unlockOffer == offer && rig.typed.isEmpty && rig.model.banner == nil)
    }

    /// The Mac says so by itself, so this holds without SSH too. Focus that comes back may be another field's.
    @Test(arguments: ["closes", "moves on", "is locked over"], [false, true])
    func theEntryGoesWithItsField(then: String, ssh: Bool) async throws {
        let rig = try await rig(ssh: ssh), model = rig.model
        defer { model.disconnect() }
        try await open(rig)
        if then == "is locked over" {
            rig.session.simulateNotice(.remoteScreenLocked(true))
        } else {
            rig.session.simulateNotice(.remoteSecureInput(false))
            if then == "moves on" { rig.session.simulateNotice(.remoteSecureInput(true)) }
        }
        try await waitUntil { !model.uiState.isPasswordEntryPresented }
        #expect(model.banner?.title == "Password Not Typed")
        model.submitPasswordEntry("another")
        try await Task.sleep(for: .milliseconds(200))
        #expect(rig.typed.isEmpty)
    }

    /// What the Mac hasn't said yet as the password is sent.
    @Test(arguments: ["closed", "locked", "another app", "another user", "silent"]) func theMacIsAskedRightBeforeTyping(state: String) async throws {
        let rig = try await rig(ssh: true), model = rig.model
        defer { model.disconnect() }
        try await open(rig)
        rig.mac?.change {
            switch state {
            case "closed": $0.asksForPassword = false
            case "locked": $0.isLocked = true
            case "another app": $0.front = "com.apple.mail"
            case "another user": $0.user = "someone"
            default: break
            }
        }
        rig.line.isSilent.withLock { $0 = state == "silent" }
        try await submitted(rig)
        #expect(rig.typed.isEmpty && rig.returns == 0 && model.banner?.title == "Password Not Typed")
        #expect(model.unlockOffer != nil, "offered again while the Mac reports a field")
    }

    /// From Paste, with no field that the Mac tells of: where it goes is the person's choice, as before.
    @Test func withoutARequestItIsTypedAsBefore() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        model.setPasswordEntryPresented(true)
        model.submitPasswordEntry("another")
        let session = fixture.backend.sessions[0]
        #expect(session.receivedInput.contains(.text("another")) && !model.isReturnAwaited)
    }

    /// Unlocked by somebody else while the entry is open.
    @Test func oneOpenedAtTheLockScreenIsNotTypedOnceThatIsGone() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        session.simulateNotice(.remoteScreenLocked(true))
        try await waitUntil { model.isRemoteScreenLocked }
        model.setPasswordEntryPresented(true)
        session.simulateNotice(.remoteScreenLocked(false))
        try await waitUntil { !model.isRemoteScreenLocked }
        model.submitPasswordEntry("another")
        #expect(!session.receivedInput.contains(.text("another")) && model.banner?.title == "Password Not Typed")
    }
}
