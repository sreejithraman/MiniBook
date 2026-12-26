// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import Synchronization
import Testing
@testable import MiniBookKit

/// The password of a desktop's own user, which is asked for once.
@MainActor
@Suite(.timeLimit(.minutes(10))) struct LockScreenPasswordTests {
    @MainActor private final class Rig {
        var computer = ComputerConfiguration(name: "Omarchy", host: "omarchy.local")
        let secrets = InMemorySecretStore()
        /// What the computer says is right. `nil` when it can't tell.
        var right: String? = "right"
        private(set) var checked: [String] = []
        var ownerAgrees = true
        private(set) var ownerAsked = 0

        lazy var broker = PromptBroker(computer: computer, secrets: secrets, access: SecretAccess { [weak self] _ in await self?.askOwner() ?? false })
        var key: SecretKey { .lockScreenPassword(for: computer) }
        var saved: String? { (try? secrets.secret(for: key, access: broker.secretAccess)) ?? nil }

        private func askOwner() -> Bool {
            ownerAsked += 1
            return ownerAgrees
        }

        func password() -> Task<String?, Never> {
            Task {
                await broker.lockScreenPassword(of: "demo") { password in
                    self.checked.append(password)
                    return self.right.map { $0 == password ? .right : .wrong }
                }
            }
        }

        /// The question on screen.
        func question() async throws -> CredentialRequest {
            try await waitUntil { self.broker.pending != nil }
            guard case .credentials(let request) = broker.pending?.prompt else { throw TimedOut() }
            return request
        }

        func type(_ password: String, remember: Bool = true) {
            broker.reply(.credentials(username: "demo", password: password), remember: remember)
        }
    }

    @Test func itIsAskedForOnceAndSavedOnceItHasWorked() async throws {
        let rig = Rig()
        let first = rig.password()
        let request = try await rig.question()
        #expect(request.context == .lockScreen(user: "demo", host: "Omarchy") && request.kind == .passwordOnly && request.attempt == 1)
        rig.type("wrong")
        let again = try await rig.question()
        #expect(again.attempt == 2 && again.previousFailure == "The password is incorrect.")
        rig.type("right")
        #expect(await first.value == "right" && rig.checked == ["wrong", "right"])
        #expect(rig.saved == nil, "it has not worked yet")
        // Nor does another sign-in save it, or get it.
        rig.broker.connectionSucceeded()
        #expect(rig.saved == nil && !rig.broker.hasLoginPassword && rig.broker.knownCredentials(for: .fileAccess(host: "omarchy.local")) == nil)

        rig.broker.lockScreenPasswordWorked()
        #expect(rig.saved == "right" && rig.secrets.protection(for: rig.key) == rig.computer.passwordProtection)
        #expect(await rig.password().value == "right")
        #expect(rig.broker.pending == nil && rig.checked == ["wrong", "right", "right"])
    }

    @Test func dismissingTheFirstQuestionCannotCancelItsRetry() async throws {
        let rig = Rig()
        let answer = rig.password()
        defer { answer.cancel() }
        _ = try await rig.question()
        let first = try #require(rig.broker.pending?.id)
        rig.type("wrong")
        #expect(try await rig.question().attempt == 2)
        let retry = try #require(rig.broker.pending?.id)
        rig.broker.cancelPending(id: first)
        #expect(rig.broker.pending?.id == retry)
        rig.broker.cancelPending(id: retry)
        #expect(rig.broker.pending == nil)
        #expect(await answer.value == nil)
    }

    @Test func oneNotToBeRememberedServesTheSession() async throws {
        let rig = Rig()
        let first = rig.password()
        _ = try await rig.question()
        rig.type("right", remember: false)
        #expect(await first.value == "right")
        rig.broker.lockScreenPasswordWorked()
        #expect(rig.saved == nil)
        #expect(await rig.password().value == "right" && rig.broker.pending == nil)
    }

    /// Its question doesn't offer to remember it, as there is no saved computer to keep it with.
    @Test func thatOfAComputerThatIsntSavedServesTheSession() async throws {
        let rig = Rig()
        rig.broker.isComputerSaved = false
        let first = rig.password()
        _ = try await rig.question()
        rig.type("right")
        #expect(await first.value == "right")
        rig.broker.lockScreenPasswordWorked()
        #expect(!rig.secrets.hasSecret(for: rig.key))
        #expect(await rig.password().value == "right" && rig.broker.pending == nil)
    }

    /// Only a clear "wrong" removes it.
    @Test func aSavedOneIsCheckedEveryTime() async throws {
        let rig = Rig()
        try rig.secrets.setSecret("old", for: rig.key)
        rig.right = nil
        #expect(await rig.password().value == nil)
        #expect(rig.saved == "old" && rig.broker.pending == nil)

        rig.right = "right"
        let changed = rig.password()
        let request = try await rig.question()
        #expect(rig.saved == nil && request.attempt == 2 && request.previousFailure != nil)
        rig.broker.cancelPending()
        #expect(await changed.value == nil && rig.checked == ["old", "old"])
    }

    /// Another window may have saved another one while it was being checked.
    @Test func oneSavedMeanwhileStays() async throws {
        let rig = Rig()
        try rig.secrets.setSecret("old", for: rig.key)
        let password = Task {
            await rig.broker.lockScreenPassword(of: "demo") { _ in
                try? rig.secrets.setSecret("new", for: rig.key)
                return .wrong
            }
        }
        _ = try await rig.question()
        rig.broker.cancelPending()
        #expect(await password.value == nil && rig.saved == "new")
    }

    @Test func oneTheComputerCantCheckIsGivenButNeverKept() async throws {
        let rig = Rig()
        rig.right = nil
        let first = rig.password()
        _ = try await rig.question()
        rig.type("perhaps")
        #expect(await first.value == "perhaps")
        rig.broker.lockScreenPasswordWorked()
        #expect(rig.saved == nil)
        // It is asked for again.
        let second = rig.password()
        _ = try await rig.question()
        rig.broker.cancelPending()
        #expect(await second.value == nil)
    }

    @Test func givingUpTakesTheQuestionAway() async throws {
        let rig = Rig()
        let password = rig.password()
        _ = try await rig.question()
        password.cancel()
        #expect(await password.value == nil)
        try await waitUntil { rig.broker.pending == nil }
        #expect(rig.checked.isEmpty)
    }

    @Test(arguments: [true, false]) func theDeviceOwnerIsAskedForASavedOne(agrees: Bool) async throws {
        let rig = Rig()
        rig.computer.passwordProtection.requiresUserPresence = true
        rig.ownerAgrees = agrees
        #expect(!rig.broker.lockScreenRequiresOwner, "there is nothing to unlock yet")
        try rig.secrets.setSecret("right", for: rig.key, protection: rig.computer.passwordProtection)
        #expect(rig.broker.lockScreenRequiresOwner)
        #expect(await rig.password().value == (agrees ? "right" : nil))
        #expect(rig.ownerAsked == 1 && rig.checked == (agrees ? ["right"] : []) && rig.broker.pending == nil)
        // Leaving the app takes the agreement back.
        rig.broker.lockProtectedSecrets()
        _ = await rig.password().value
        #expect(rig.ownerAsked == 2)
    }

    @Test func itIsFiledWithTheComputersOtherPasswords() throws {
        let secrets = InMemorySecretStore()
        let computer = ComputerConfiguration(name: "Omarchy", host: "omarchy.local")
        var moved = computer
        moved.host = "elsewhere.local"
        #expect(computer.passwordKeys.contains(.lockScreenPassword(for: computer)))
        #expect(SecretKey.lockScreenPassword(for: moved) != .lockScreenPassword(for: computer))
        #expect(SecretKey.lockScreenPassword(for: computer).account != SecretKey.remoteDesktopPassword(for: computer).account)
        try secrets.setSecret("right", for: .lockScreenPassword(for: computer))
        secrets.removeAllSecrets(for: computer)
        #expect(!secrets.hasSecret(for: .lockScreenPassword(for: computer)))
    }
}
