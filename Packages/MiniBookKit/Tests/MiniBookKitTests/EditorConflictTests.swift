// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Synchronization
import Testing
@testable import MiniBookKit

/// An editor left open while the computer it shows changes elsewhere: in another window's editor, or
/// by a session opened there, by Siri or from the widget. Saving changes what was edited, and only that.
@MainActor
@Suite struct EditorConflictTests {
    private struct Rig {
        let secrets = InMemorySecretStore()
        let repository: ComputerRepository
        let library: LibraryModel
        let computer: ComputerConfiguration

        @MainActor
        init(owner: OwnerAuthentication = .simulated, store: (any SecretStore)? = nil, _ change: (inout ComputerConfiguration) -> Void = { _ in }) throws {
            repository = ComputerRepository(container: try ComputerRepository.makeContainer(inMemory: true))
            var computer = ComputerConfiguration(name: "Studio", host: "studio-mac.local", username: "alex")
            change(&computer)
            self.computer = computer
            repository.save(computer, now: Date(timeIntervalSince1970: 0))
            library = LibraryModel(
                repository: repository, secrets: store ?? secrets, discovery: SimulatedDiscoveryProvider(computers: []), clock: FixedClock(), owner: owner
            )
        }

        @MainActor var saved: ComputerConfiguration? { repository.record(id: computer.id)?.configuration }
        var passwordKey: SecretKey { .remoteDesktopPassword(for: computer) }
        var sshKey: SecretKey { .sshPassword(for: computer, server: computer.tunnelServer) }

        /// Changes the stored computer as a session or another window does.
        @MainActor func elsewhere(_ change: (inout ComputerConfiguration) -> Void) throws {
            var configuration = try #require(saved)
            change(&configuration)
            repository.save(configuration, now: Date(timeIntervalSince1970: 1))
        }
    }

    /// A Keychain that can't be read until ``fails`` is cleared, nor changed while ``failsToSave`` and
    /// ``failsToRemove``.
    private final class Unreadable: SecretStore {
        let base = InMemorySecretStore()
        let fails = Mutex(true)
        let failsToSave = Mutex(false)
        let failsToRemove = Mutex(false)
        /// How many secrets were saved behind the owner check.
        let protectedSaves = Mutex(0)
        func secret(for key: SecretKey, access: SecretAccess?) throws -> String? {
            if fails.withLock({ $0 }) { throw SecretStoreError.storeFailure(code: -25291) }
            return try base.secret(for: key, access: access)
        }
        func setSecret(_ secret: String, for key: SecretKey, protection: SecretProtection, access: SecretAccess?) throws {
            if failsToSave.withLock({ $0 }) { throw SecretStoreError.storeFailure(code: -25291) }
            if protection.requiresUserPresence { protectedSaves.withLock { $0 += 1 } }
            try base.setSecret(secret, for: key, protection: protection, access: access)
        }
        func removeSecret(for key: SecretKey) throws {
            if failsToRemove.withLock({ $0 }) { throw SecretStoreError.storeFailure(code: -25291) }
            try base.removeSecret(for: key)
        }
        func revision(of key: SecretKey, access: SecretAccess?) throws -> SecretRevision? { try base.revision(of: key, access: access) }
        func names(of kind: SecretKey.Kind) throws -> [String] { try base.names(of: kind) }
    }

    // MARK: Passwords

    @Test func aPasswordRememberedMeanwhileStays() async throws {
        let rig = try Rig()
        let editor = try #require(rig.library.editor(for: rig.computer.id))
        try rig.secrets.setSecret("remembered", for: rig.passwordKey)
        try rig.secrets.setSecret("ssh-remembered", for: rig.sshKey)
        editor.configuration.name = "Studio Mac"
        _ = try #require(await editor.save())
        #expect(rig.saved?.name == "Studio Mac")
        #expect(try rig.secrets.secret(for: rig.passwordKey) == "remembered")
        #expect(try rig.secrets.secret(for: rig.sshKey) == "ssh-remembered")
    }

    @Test func aPasswordChangedOrRemovedMeanwhileStaysSo() async throws {
        let rig = try Rig()
        try rig.secrets.setSecret("old", for: rig.passwordKey)
        try rig.secrets.setSecret("ssh-old", for: rig.sshKey)
        let editor = try #require(rig.library.editor(for: rig.computer.id))
        try rig.secrets.setSecret("new", for: rig.passwordKey)
        try rig.secrets.removeSecret(for: rig.sshKey)
        editor.configuration.name = "Studio Mac"
        _ = try #require(await editor.save())
        #expect(try rig.secrets.secret(for: rig.passwordKey) == "new")
        #expect(try rig.secrets.secret(for: rig.sshKey) == nil)
    }

    @Test func aPasswordTypedOrClearedInTheEditorWins() async throws {
        let rig = try Rig()
        try rig.secrets.setSecret("old", for: rig.passwordKey)
        try rig.secrets.setSecret("ssh-old", for: rig.sshKey)
        let editor = try #require(rig.library.editor(for: rig.computer.id))
        try rig.secrets.setSecret("remembered", for: rig.passwordKey)
        try rig.secrets.setSecret("ssh-remembered", for: rig.sshKey)
        editor.password = ""
        editor.tunnelPassword = "typed"
        _ = try #require(await editor.save())
        #expect(try rig.secrets.secret(for: rig.passwordKey) == nil)
        #expect(try rig.secrets.secret(for: rig.sshKey) == "typed")
    }

    @Test func aPasswordRememberedMeanwhileTakesTheNewPasswordSecurity() async throws {
        let rig = try Rig()
        let editor = try #require(rig.library.editor(for: rig.computer.id))
        try rig.secrets.setSecret("remembered", for: rig.passwordKey)
        editor.configuration.passwordProtection.requiresUserPresence = true
        let saved = try #require(await editor.save())
        #expect(rig.secrets.protection(for: rig.passwordKey) == saved.passwordProtection)
        #expect(try await rig.secrets.unlockedSecret(for: rig.passwordKey, access: SecretAccess { _ in true }, reason: "") == "remembered")
    }

    /// The owner is asked before anything is stored, which takes a while.
    @Test func whatChangesWhileTheOwnerIsAskedStays() async throws {
        let isAsking = Mutex(false)
        let (answers, answer) = AsyncStream.makeStream(of: Void.self)
        let owner = OwnerAuthentication(check: { .faceID }, makeAccess: {
            SecretAccess { _ in
                isAsking.withLock { $0 = true }
                for await _ in answers { break }
                return true
            }
        })
        let rig = try Rig(owner: owner) { $0.passwordProtection.requiresUserPresence = true }
        try rig.secrets.setSecret("old", for: rig.passwordKey, protection: rig.computer.passwordProtection)
        let editor = try #require(rig.library.editor(for: rig.computer.id))
        editor.configuration.passwordProtection.requiresUserPresence = false
        let saving = Task { await editor.save() }
        try await waitUntil { isAsking.withLock { $0 } }
        try rig.elsewhere { $0.username = "jamie" }
        try rig.secrets.setSecret("new", for: rig.passwordKey, protection: rig.computer.passwordProtection)
        try rig.secrets.setSecret("ssh-new", for: rig.sshKey, protection: rig.computer.passwordProtection)
        answer.yield()
        let saved = try #require(await saving.value)
        #expect(saved.username == "jamie" && saved.passwordProtection == .standard)
        #expect(try rig.secrets.secret(for: rig.passwordKey) == "new")
        #expect(try rig.secrets.secret(for: rig.sshKey) == "ssh-new")
    }

    /// A Keychain that can't be read while the form opens leaves the field empty, as with no password.
    @Test func aPasswordThatCouldNotBeReadIsKept() async throws {
        let store = Unreadable()
        let rig = try Rig(store: store)
        try store.setSecret("saved", for: rig.passwordKey)
        try store.setSecret("ssh-saved", for: rig.sshKey)
        let editor = try #require(rig.library.editor(for: rig.computer.id))
        editor.configuration.name = "Studio Mac"
        _ = try #require(await editor.save())
        #expect(try store.base.secret(for: rig.passwordKey) == "saved")
        #expect(try store.base.secret(for: rig.sshKey) == "ssh-saved")

        // Nor is it left behind by a new Password Security.
        editor.configuration.passwordProtection.requiresUserPresence = true
        #expect(await editor.save() == nil)
        #expect(editor.problem != nil && rig.saved?.passwordProtection == .standard)
        editor.configuration.passwordProtection.requiresUserPresence = false

        editor.password = "typed"
        _ = try #require(await editor.save())
        #expect(try store.base.secret(for: rig.passwordKey) == "typed", "replaced")
        store.fails.withLock { $0 = false }
        let again = try #require(rig.library.editor(for: rig.computer.id))
        again.password = ""
        _ = try #require(await again.save())
        #expect(try store.base.secret(for: rig.passwordKey) == nil, "removed")
    }

    /// The two choices of Password Security are edited apart.
    @Test(arguments: [true, false])
    func twoEditorsKeepEachOthersPasswordSecurity(backupsFirst: Bool) async throws {
        let rig = try Rig()
        try rig.secrets.setSecret("saved", for: rig.passwordKey, protection: .standard)
        try rig.secrets.setSecret("ssh-saved", for: rig.sshKey, protection: .standard)
        try rig.secrets.setSecret("1", for: .provenIdentity(for: rig.computer), protection: .standard)
        let backups = try #require(rig.library.editor(for: rig.computer.id))
        let faceID = try #require(rig.library.editor(for: rig.computer.id))
        backups.configuration.passwordProtection.includedInBackups = false
        faceID.configuration.passwordProtection.requiresUserPresence = true
        for editor in backupsFirst ? [backups, faceID] : [faceID, backups] { _ = try #require(await editor.save()) }
        let both = SecretProtection(requiresUserPresence: true, includedInBackups: false)
        #expect(rig.saved?.passwordProtection == both)
        #expect(rig.secrets.protection(for: rig.passwordKey) == both && rig.secrets.protection(for: rig.sshKey) == both)
        #expect(rig.secrets.protection(for: .provenIdentity(for: rig.computer)) == both.withoutUserPresence)
        let granted = SecretAccess { _ in true }
        #expect(try await rig.secrets.unlockedSecret(for: rig.passwordKey, access: granted, reason: "") == "saved")
    }

    /// Password Security isn't changed around a password, or a mark, that can no longer be read once
    /// the owner agreed.
    @Test(arguments: [SecretKey.Kind.remoteDesktopPassword, .encryptedBefore])
    func whatCannotBeReadAfterTheOwnerAgreedChangesNothing(kind: SecretKey.Kind) async throws {
        final class FailingOnceGranted: SecretStore {
            let base = InMemorySecretStore()
            let kind: SecretKey.Kind
            private let isGranted = Mutex(false)
            init(kind: SecretKey.Kind) { self.kind = kind }
            func secret(for key: SecretKey, access: SecretAccess?) throws -> String? {
                if access?.isGranted == true { isGranted.withLock { $0 = true } }
                if key.kind == kind, isGranted.withLock({ $0 }) { throw SecretStoreError.storeFailure(code: -25291) }
                return try base.secret(for: key, access: access)
            }
            func setSecret(_ secret: String, for key: SecretKey, protection: SecretProtection, access: SecretAccess?) throws { try base.setSecret(secret, for: key, protection: protection, access: access) }
            func removeSecret(for key: SecretKey) throws { try base.removeSecret(for: key) }
            func revision(of key: SecretKey, access: SecretAccess?) throws -> SecretRevision? { try base.revision(of: key, access: access) }
            func names(of kind: SecretKey.Kind) throws -> [String] { try base.names(of: kind) }
        }
        let store = FailingOnceGranted(kind: kind)
        let rig = try Rig(owner: OwnerAuthentication(check: { .faceID }, makeAccess: { SecretAccess { _ in true } }), store: store) {
            $0.passwordProtection.requiresUserPresence = true
        }
        try store.setSecret("saved", for: rig.passwordKey, protection: rig.computer.passwordProtection)
        let editor = try #require(rig.library.editor(for: rig.computer.id))
        editor.configuration.name = "Studio Mac"
        editor.configuration.passwordProtection.requiresUserPresence = false
        #expect(await editor.save() == nil)
        #expect(editor.problem != nil && rig.saved == rig.computer)
        #expect(store.base.protection(for: rig.passwordKey) == rig.computer.passwordProtection)
    }

    // MARK: Settings

    /// The key the form showed was deleted, which is no choice of none.
    @Test func aKeyChosenMeanwhileInPlaceOfADeletedOneStays() async throws {
        let rig = try Rig { $0.tunnel.keyName = "Old" }
        let keys = SSHKeyStore(secrets: rig.secrets)
        try keys.generate(named: "Old")
        try keys.generate(named: "New")
        let editor = try #require(rig.library.editor(for: rig.computer.id))
        try keys.delete(named: "Old")
        try rig.elsewhere { $0.tunnel.keyName = "New" }
        editor.configuration.tunnel.keyName = nil
        editor.configuration.name = "Studio Mac"
        #expect(try #require(await editor.save()).tunnel.keyName == "New")
    }

    /// What a session learns, or saves for the person who answered it.
    @Test func whatASessionSavedMeanwhileStays() async throws {
        let rig = try Rig()
        let editor = try #require(rig.library.editor(for: rig.computer.id))
        let mac = try #require(HardwareAddress("3c:22:fb:5d:9a:10"))
        try SSHKeyStore(secrets: rig.secrets).generate(named: "MiniBook")
        try rig.elsewhere {
            $0.username = "jamie"
            $0.backendID = BackendID.vnc
            $0.tunnel.keyName = "MiniBook"
        }
        rig.repository.learnWakeAddress(mac, id: rig.computer.id)
        rig.repository.recordConnection(id: rig.computer.id, mode: .standard, remoteName: "Studio", kind: .omarchy, at: Date(timeIntervalSince1970: 2))
        try rig.secrets.setSecret("1", for: .provenIdentity(for: rig.computer))
        try rig.secrets.setSecret("1", for: .encryptedBefore(for: rig.computer))
        editor.configuration.name = "Studio Mac"
        let saved = try #require(await editor.save())

        let record = try #require(rig.repository.record(id: rig.computer.id))
        #expect(record.configuration == saved && saved.name == "Studio Mac")
        #expect(saved.username == "jamie" && saved.backendID == BackendID.vnc && saved.tunnel.keyName == "MiniBook" && saved.wakeAddress == mac)
        #expect(record.kind == .omarchy && record.remoteName == "Studio" && record.lastMode == .standard)
        #expect(try rig.secrets.secret(for: .provenIdentity(for: rig.computer)) == "1")
        #expect(try rig.secrets.secret(for: .encryptedBefore(for: rig.computer)) == "1")
    }

    @Test func twoEditorsKeepEachOthersEdits() async throws {
        let rig = try Rig()
        let first = try #require(rig.library.editor(for: rig.computer.id))
        let second = try #require(rig.library.editor(for: rig.computer.id))
        first.configuration.mode = .standard
        first.configuration.tunnel.username = "tunnel"
        first.awayAddress = "studio.example.ts.net"
        first.configuration.username = "first"
        first.password = "first"
        _ = try #require(await first.save())
        second.configuration.observeOnly = true
        second.tunnelPortText = "2222"
        second.configuration.username = "second"
        second.tunnelPassword = "second"
        let saved = try #require(await second.save())
        #expect(saved == rig.saved)
        #expect(saved.mode == .standard && saved.tunnel.username == "tunnel" && saved.awayHost == "studio.example.ts.net")
        #expect(saved.observeOnly && saved.tunnel.port == 2222)
        #expect(saved.username == "second", "edited in both: the one saved last")
        #expect(try rig.secrets.secret(for: rig.passwordKey) == "first")
        #expect(try rig.secrets.secret(for: .sshPassword(for: saved, server: saved.tunnelServer)) == "second")
    }

    @Test(arguments: [true, false])
    func twoEditorsKeepTheMacMethodAndEachOthersDisplaySettings(fitFirst: Bool) async throws {
        let rig = try Rig {
            $0.host = "studio-mac.example.ts.net"
            $0.prefersTailRemote = false
            $0.display = .fitToDevice
        }
        rig.repository.setKind(.mac, id: rig.computer.id)
        func open() async -> ComputerEditorModel {
            let editor = ComputerEditorModel(configuration: rig.computer, kind: .mac, isNew: false,
                repository: rig.repository, secrets: rig.secrets, clock: InstantClock(),
                network: .init(hasTailscaleAddress: { true }, tailRemoteKind: { _, _ in .mac }), onSave: {})
            await editor.lookUpComputer()
            return editor
        }
        let first = await open()
        let second = await open()
        first.useDetectedTailRemote = true
        first.fitsTailRemoteDisplay = false
        second.useDetectedTailRemote = true
        second.usesDataSaver = true
        for editor in fitFirst ? [first, second] : [second, first] { _ = try #require(await editor.save()) }
        let edit = try #require(rig.library.editor(for: rig.computer.id))
        #expect(edit.isTailRemote && !edit.fitsTailRemoteDisplay && edit.usesDataSaver)
        #expect(rig.saved?.directTailRemoteHost == rig.computer.host)
    }

    /// Every setting is either taken from the form or left as saved, and none is forgotten.
    @Test func everySettingIsMergedByItself() throws {
        let edits: [(inout ComputerConfiguration) -> Void] = [
            { $0.name = "Edited" }, { $0.host = "edited.local" }, { $0.port = 5999 }, { $0.backendID = BackendID.vnc }, { $0.username = "edited" },
            { $0.mode = .standard }, { $0.quality = .full }, { $0.display = .remoteDisplays }, { $0.audioEnabled = false },
            { $0.clipboardEnabled = false }, { $0.observeOnly = true }, { $0.prefersRetina = false }, { $0.hasSecondaryDisplay = true },
            { $0.passwordProtection.requiresUserPresence = true }, { $0.passwordProtection.includedInBackups = false }, { $0.awayHost = "away.local" }, { $0.removeWakeAddress() }, { $0.chosenKind = .iMac }, { $0.chosenColor = .pink },
            { $0.tunnel.isEnabled = true }, { $0.tunnel.host = "edited" }, { $0.tunnel.port = 2222 }, { $0.tunnel.username = "edited" },
            { $0.tailRemoteEndpoint = .init(addresses: $0.addresses, host: "desk.example.ts.net") }, { $0.tailRemoteFitsDisplay = true }, { $0.tailRemoteDataSaver = true },
            { $0.tunnel.keyName = "Edited" }, { $0.wasOfferedOwnerCheck = true }, { $0.prefersTailRemote = true },
        ]
        let opened = ComputerConfiguration(name: "Studio", host: "studio-mac.local")
        let all = edits.reduce(into: opened) { $1(&$0) }
        func settings(_ value: Any) -> [String: String] {
            Dictionary(uniqueKeysWithValues: Mirror(reflecting: value).children.map { ($0.label ?? "", String(describing: $0.value)) })
        }
        #expect(settings(opened).filter { settings(all)[$0.key] == $0.value }.keys.sorted() == ["id", "isDemo"], "a setting missing above")
        #expect(settings(opened.passwordProtection).filter { settings(all.passwordProtection)[$0.key] == $0.value }.keys.sorted() == ["sync"])
        #expect(settings(opened.tunnel).filter { settings(all.tunnel)[$0.key] == $0.value }.isEmpty)
        for (index, edit) in edits.enumerated() {
            var edited = opened
            edit(&edited)
            var saved = opened
            saved.takeChanges(from: opened, to: edited)
            #expect(saved == edited, "edit \(index) is taken")
            saved.takeChanges(from: edited, to: opened)
            #expect(saved == opened, "edit \(index) can be undone on the same computer")
            saved = all
            saved.takeChanges(from: opened, to: opened)
            #expect(saved == all)
            // Undone in the form, though saved elsewhere.
            saved.takeChanges(from: edited, to: opened)
            var expected = opened
            for other in edits.indices where other != index { edits[other](&expected) }
            // A host and its port are one setting.
            if (edited.host, edited.port) != (opened.host, opened.port) { (expected.host, expected.port) = (opened.host, opened.port) }
            if (edited.tunnel.host, edited.tunnel.port) != (opened.tunnel.host, opened.tunnel.port) {
                (expected.tunnel.host, expected.tunnel.port) = (opened.tunnel.host, opened.tunnel.port)
            }
            if edited.prefersTailRemote != opened.prefersTailRemote || edited.tailRemoteEndpoint != opened.tailRemoteEndpoint {
                expected.prefersTailRemote = all.prefersTailRemote
                expected.tailRemoteEndpoint = all.tailRemoteEndpoint
            }
            if edited.addresses != opened.addresses || edited.port != opened.port {
                expected.prefersTailRemote = nil
                expected.tailRemoteEndpoint = nil
            }
            #expect(saved == expected, "only edit \(index) is undone")
        }
    }

    // MARK: Another address

    @Test func anAddressChangedMeanwhileStaysWithItsPassword() async throws {
        let rig = try Rig()
        try rig.secrets.setSecret("old", for: rig.passwordKey)
        let editor = try #require(rig.library.editor(for: rig.computer.id))
        let moving = try #require(rig.library.editor(for: rig.computer.id))
        moving.address = "new-mac.local"
        moving.password = "new"
        moving.tunnelPassword = "ssh-new"
        let moved = try #require(await moving.save())
        rig.repository.recordConnection(id: moved.id, mode: .standard, remoteName: "New Mac", kind: .omarchy, at: Date(timeIntervalSince1970: 2))
        editor.configuration.name = "Studio Mac"
        let saved = try #require(await editor.save())
        #expect(saved.host == "new-mac.local" && saved.name == "Studio Mac")
        #expect(rig.repository.record(id: saved.id)?.kind == .omarchy)
        #expect(try rig.secrets.secret(for: .remoteDesktopPassword(for: moved)) == "new")
        #expect(try rig.secrets.secret(for: .sshPassword(for: moved, server: moved.tunnelServer)) == "ssh-new")
    }

    /// The form still showed the former address: its password isn't for another machine.
    @Test func aPasswordTypedForAFormerAddressIsNotSentToTheNewOne() async throws {
        let rig = try Rig()
        let editor = try #require(rig.library.editor(for: rig.computer.id))
        try rig.elsewhere { $0.host = "new-mac.local" }
        editor.password = "typed"
        editor.tunnelPassword = "ssh-typed"
        let saved = try #require(await editor.save())
        #expect(saved.host == "new-mac.local")
        for key in [rig.passwordKey, rig.sshKey, .remoteDesktopPassword(for: saved), .sshPassword(for: saved, server: saved.tunnelServer)] {
            #expect(try rig.secrets.secret(for: key) == nil)
        }
        // Typed with the address it goes to, it is.
        let again = try #require(rig.library.editor(for: rig.computer.id))
        try rig.elsewhere { $0.host = "newer-mac.local" }
        again.address = "newest-mac.local"
        again.password = "typed"
        let newest = try #require(await again.save())
        #expect(newest.host == "newest-mac.local")
        #expect(try rig.secrets.secret(for: .remoteDesktopPassword(for: newest)) == "typed")
    }

    /// The form showed the password of the former address, not the one another window saved since.
    @Test func clearingAPasswordLeavesTheOneForAnAddressSetMeanwhile() async throws {
        let rig = try Rig()
        try rig.secrets.setSecret("old", for: rig.passwordKey)
        try rig.secrets.setSecret("ssh-old", for: rig.sshKey)
        let editor = try #require(rig.library.editor(for: rig.computer.id))
        let other = try #require(rig.library.editor(for: rig.computer.id))
        other.configuration.tunnel.isEnabled = true
        other.configuration.tunnel.host = "gateway.local"
        other.password = "new"
        other.tunnelPassword = "gateway"
        let changed = try #require(await other.save())
        #expect(try rig.secrets.secret(for: rig.sshKey) == "ssh-old", "still for files")
        editor.password = ""
        editor.tunnelPassword = ""
        #expect(await editor.save() == changed)
        #expect(try rig.secrets.secret(for: .remoteDesktopPassword(for: changed)) == "new")
        #expect(try rig.secrets.secret(for: .sshPassword(for: changed, server: changed.tunnelServer)) == "gateway")
        #expect(try rig.secrets.secret(for: rig.sshKey) == nil, "the one that was shown")
    }

    @Test func anAddressTypedIsNotGivenAPortSetMeanwhile() async throws {
        let rig = try Rig()
        let editor = try #require(rig.library.editor(for: rig.computer.id))
        try rig.elsewhere { $0.port = 5901; $0.tunnel.port = 2222 }
        editor.address = "new-mac.local"
        editor.password = "new"
        editor.configuration.tunnel.host = "gateway.local"
        let saved = try #require(await editor.save())
        #expect(saved.host == "new-mac.local" && saved.port == nil && saved.tunnel.host == "gateway.local" && saved.tunnel.port == 22)
        #expect(try rig.secrets.secret(for: .remoteDesktopPassword(for: saved)) == "new")
    }

    /// Edited in both, the address is the one its editor showed, never the host of one with the port
    /// of the other.
    @Test func aPortTypedIsSavedWithTheHostItWasTypedFor() async throws {
        let rig = try Rig()
        let editor = try #require(rig.library.editor(for: rig.computer.id))
        let other = try #require(rig.library.editor(for: rig.computer.id))
        other.address = "new-mac.local"
        other.password = "new"
        other.tunnelPassword = "ssh-new"
        let moved = try #require(await other.save())
        editor.portText = "5901"
        editor.password = "typed"
        let saved = try #require(await editor.save())
        #expect(saved.host == rig.computer.host && saved.port == 5901)
        #expect(try rig.secrets.secret(for: .remoteDesktopPassword(for: saved)) == "typed")
        #expect(!rig.secrets.hasSecret(for: .remoteDesktopPassword(for: moved)))
        #expect(!rig.secrets.hasSecret(for: .sshPassword(for: moved, server: moved.tunnelServer)))
    }

    /// Clearing removes the password that was shown, and no other, whichever route is saved with it.
    @Test(arguments: [true, false])
    func clearingAPasswordWhileTheTunnelIsSwitchedRemovesTheOneShown(isTunnelled: Bool) async throws {
        let rig = try Rig { $0.tunnel.isEnabled = isTunnelled }
        var switched = rig.computer
        switched.tunnel.isEnabled.toggle()
        let otherKey = SecretKey.remoteDesktopPassword(for: switched)
        try rig.secrets.setSecret("shown", for: rig.passwordKey)
        try rig.secrets.setSecret("other", for: otherKey)
        let editor = try #require(rig.library.editor(for: rig.computer.id))
        #expect(editor.password == "shown")
        editor.password = ""
        editor.configuration.tunnel.isEnabled.toggle()
        #expect(await editor.save() == switched)
        #expect(try rig.secrets.secret(for: rig.passwordKey) == nil)
        #expect(try rig.secrets.secret(for: otherKey) == "other")
    }

    /// A computer with a tunnel may have been connected to without it, and has a password there too.
    @Test func theDirectPasswordOfATunnelledComputerIsNotForgotten() async throws {
        let rig = try Rig { $0.tunnel.isEnabled = true }
        var direct = rig.computer
        direct.tunnel.isEnabled = false
        try rig.secrets.setSecret("direct", for: .remoteDesktopPassword(for: direct), protection: .standard)
        try rig.secrets.setSecret("1", for: .encryptedBefore(for: direct), protection: .standard)
        let editor = try #require(rig.library.editor(for: rig.computer.id))
        #expect(editor.hasPassword)
        editor.configuration.passwordProtection = SecretProtection(requiresUserPresence: true, includedInBackups: false)
        let saved = try #require(await editor.save())
        #expect(rig.secrets.protection(for: .remoteDesktopPassword(for: direct)) == saved.passwordProtection)
        #expect(rig.secrets.protection(for: .encryptedBefore(for: direct)) == saved.passwordProtection.withoutUserPresence)
        rig.library.delete(saved.id)
        #expect(!rig.secrets.hasSecret(for: .remoteDesktopPassword(for: direct)))
        #expect(!rig.secrets.hasSecret(for: .encryptedBefore(for: direct)))
    }

    /// Passwords filed by computer alone, which wait to be filed by address until the Keychain can be read.
    @Test(arguments: [true, false])
    func passwordsFiledByComputerStayWithTheirAddress(isReadableWhenSaving: Bool) async throws {
        let store = Unreadable()
        let rig = try Rig(store: store)
        let old = [SecretKey(computerID: rig.computer.id, kind: .remoteDesktopPassword), SecretKey(computerID: rig.computer.id, kind: .tunnelPassword)]
        for key in old { try store.setSecret("saved", for: key) }
        let editor = try #require(rig.library.editor(for: rig.computer.id))
        // Another name is no other address.
        editor.configuration.name = "Studio Mac"
        _ = try #require(await editor.save())
        for key in old { #expect(try store.base.secret(for: key) == "saved") }

        editor.address = "new-mac.local"
        if !isReadableWhenSaving {
            #expect(await editor.save() == nil)
            #expect(editor.problem != nil && editor.hasChanges)
            #expect(rig.saved?.host == "studio-mac.local")
            for key in old { #expect(try store.base.secret(for: key) == "saved") }
        }
        store.fails.withLock { $0 = false }
        store.failsToSave.withLock { $0 = true }
        #expect(await editor.save() == nil)
        #expect(editor.problem != nil && rig.saved?.host == "studio-mac.local")
        for key in old { #expect(try store.base.secret(for: key) == "saved") }
        store.failsToSave.withLock { $0 = false }
        let saved = try #require(await editor.save())
        #expect(saved.host == "new-mac.local" && editor.problem == nil)
        let again = try #require(rig.library.editor(for: saved.id))
        #expect(again.password.isEmpty && again.tunnelPassword.isEmpty && !again.hasPassword)
        for key in old + [rig.passwordKey, rig.sshKey] { #expect(!store.base.hasSecret(for: key)) }
    }

    /// A tunnel leaves the computer's own address as it was, and what is saved for it.
    @Test func passwordsFiledByComputerStayWhenATunnelIsAdded() async throws {
        let store = Unreadable()
        let rig = try Rig(store: store)
        try store.setSecret("saved", for: SecretKey(computerID: rig.computer.id, kind: .remoteDesktopPassword))
        try store.setSecret("ssh-saved", for: SecretKey(computerID: rig.computer.id, kind: .tunnelPassword))
        let editor = try #require(rig.library.editor(for: rig.computer.id))
        store.fails.withLock { $0 = false }
        editor.configuration.tunnel.isEnabled = true
        editor.configuration.tunnel.host = "gateway.local"
        editor.configuration.passwordProtection.requiresUserPresence = true
        let saved = try #require(await editor.save())
        _ = rig.library.editor(for: saved.id)
        #expect(!store.base.hasSecret(for: .remoteDesktopPassword(for: saved)))
        #expect(!store.base.hasSecret(for: .sshPassword(for: saved, server: saved.tunnelServer)))
        #expect(store.base.protection(for: rig.passwordKey) == saved.passwordProtection)
        #expect(store.base.protection(for: rig.sshKey) == saved.passwordProtection)
        let granted = SecretAccess { _ in true }
        #expect(try await store.unlockedSecret(for: rig.passwordKey, access: granted, reason: "") == "saved")
        #expect(try await store.unlockedSecret(for: rig.sshKey, access: granted, reason: "") == "ssh-saved")
    }

    /// The Password Security chosen before they could be read applies to them too.
    @Test func passwordsFiledByComputerTakeThePasswordSecurityWhenTheyAreFiledByAddress() async throws {
        let store = Unreadable()
        let rig = try Rig(store: store)
        for kind in [SecretKey.Kind.remoteDesktopPassword, .tunnelPassword] { try store.setSecret("saved", for: SecretKey(computerID: rig.computer.id, kind: kind)) }
        let editor = try #require(rig.library.editor(for: rig.computer.id))
        store.fails.withLock { $0 = false }
        editor.configuration.passwordProtection.requiresUserPresence = true
        let saved = try #require(await editor.save())
        let again = try #require(rig.library.editor(for: rig.computer.id))
        #expect(again.isPasswordLocked && again.isTunnelPasswordLocked)
        #expect(store.base.protection(for: rig.passwordKey) == saved.passwordProtection && store.base.protection(for: rig.sshKey) == saved.passwordProtection)
        #expect(await again.unlockPasswords())
        #expect(again.password == "saved" && again.tunnelPassword == "saved")
    }

    /// Until the change is saved, they are kept as the computer still says.
    @Test func passwordsFiledByComputerKeepThePasswordSecurityOfAChangeThatIsNotSaved() async throws {
        let store = Unreadable()
        let rig = try Rig(store: store) { $0.passwordProtection.requiresUserPresence = true }
        let old = SecretKey(computerID: rig.computer.id, kind: .remoteDesktopPassword)
        try store.setSecret("saved", for: old)
        let editor = try #require(rig.library.editor(for: rig.computer.id))
        store.fails.withLock { $0 = false }
        store.failsToRemove.withLock { $0 = true }
        editor.address = "new-mac.local"
        editor.configuration.passwordProtection.requiresUserPresence = false
        #expect(await editor.save() == nil)
        #expect(editor.problem != nil && rig.saved == rig.computer)
        #expect(store.base.hasSecret(for: old))
        #expect(store.base.protection(for: rig.passwordKey) == rig.computer.passwordProtection)
        store.failsToRemove.withLock { $0 = false }
        let saved = try #require(await editor.save())
        #expect(saved.host == "new-mac.local" && saved.passwordProtection == .standard)
        for key in [old, rig.passwordKey, .remoteDesktopPassword(for: saved)] { #expect(!store.base.hasSecret(for: key)) }
    }

    /// Without a passcode nothing can be kept behind the owner check, and nothing has to be.
    @Test func passwordsFiledByComputerAreFiledWithoutTheOwnerCheckOnADeviceWithoutAPasscode() async throws {
        let store = Unreadable()
        let rig = try Rig(owner: CountingOwner(check: .unavailable).authentication, store: store) { $0.passwordProtection.requiresUserPresence = true }
        try store.setSecret("saved", for: SecretKey(computerID: rig.computer.id, kind: .remoteDesktopPassword))
        let editor = try #require(rig.library.editor(for: rig.computer.id))
        store.fails.withLock { $0 = false }
        editor.configuration.tunnel.isEnabled = true
        editor.configuration.tunnel.host = "gateway.local"
        _ = try #require(await editor.save())
        #expect(store.base.protection(for: rig.passwordKey) == .standard)
        #expect(store.protectedSaves.withLock { $0 } == 0)
    }

    /// One saved by address since is the newer one, also when only the owner can read it.
    @Test func aPasswordFiledByAddressIsKeptOverOneFiledByComputer() async throws {
        let owner = CountingOwner()
        let rig = try Rig(owner: owner.authentication) { $0.passwordProtection.requiresUserPresence = true }
        let old = SecretKey(computerID: rig.computer.id, kind: .remoteDesktopPassword)
        try rig.secrets.setSecret("old", for: old)
        try rig.secrets.setSecret("new", for: rig.passwordKey, protection: rig.computer.passwordProtection)
        _ = try #require(rig.library.editor(for: rig.computer.id))
        #expect(!rig.secrets.hasSecret(for: old))
        #expect(rig.secrets.protection(for: rig.passwordKey) == rig.computer.passwordProtection)
        #expect(try await rig.secrets.unlockedSecret(for: rig.passwordKey, access: SecretAccess { _ in true }, reason: "") == "new")
        #expect(owner.asked == 0)
    }

    /// It is never filed by address, so it doesn't hold up another one.
    @Test func aPasswordFiledByComputerThatOnlyTheOwnerCanReadStaysAsItIs() async throws {
        let rig = try Rig()
        let old = SecretKey(computerID: rig.computer.id, kind: .remoteDesktopPassword)
        let protection = SecretProtection(requiresUserPresence: true)
        try rig.secrets.setSecret("saved", for: old, protection: protection)
        let editor = try #require(rig.library.editor(for: rig.computer.id))
        editor.address = "new-mac.local"
        let saved = try #require(await editor.save())
        #expect(rig.library.editor(for: saved.id)?.hasPassword == false)
        #expect(rig.secrets.protection(for: old) == protection)
    }

    // MARK: Deleted or duplicated

    /// Its passwords went with it, and so did what the Mac had proved: MiniBook asks again.
    @Test func aComputerDeletedMeanwhileIsSavedAgainWithoutItsPasswords() async throws {
        let rig = try Rig()
        try rig.secrets.setSecret("old", for: rig.passwordKey)
        try rig.secrets.setSecret("1", for: .provenIdentity(for: rig.computer))
        let editor = try #require(rig.library.editor(for: rig.computer.id))
        rig.library.delete(rig.computer.id)
        #expect(rig.library.isEmpty)
        editor.configuration.name = "Studio Mac"
        editor.tunnelPassword = "typed"
        let saved = try #require(await editor.save())
        #expect(rig.saved == saved && saved.name == "Studio Mac" && saved.host == "studio-mac.local")
        #expect(rig.library.items.count == 1)
        #expect(try rig.secrets.secret(for: rig.passwordKey) == nil)
        #expect(try rig.secrets.secret(for: rig.sshKey) == "typed")
    }

    @Test func aDuplicateIsOfWhatIsSaved() async throws {
        let rig = try Rig()
        let editor = try #require(rig.library.editor(for: rig.computer.id))
        editor.configuration.name = "Not saved"
        editor.password = "not-saved"
        try rig.elsewhere { $0.username = "jamie" }
        try rig.secrets.setSecret("remembered", for: rig.passwordKey)
        rig.library.duplicate(rig.computer.id)
        #expect(rig.library.items.map(\.configuration.displayName) == ["Studio", "Studio Copy"])
        #expect(rig.library.items.allSatisfy { $0.configuration.username == "jamie" })
        #expect(rig.saved?.name == "Studio")
        #expect(try rig.secrets.secret(for: rig.passwordKey) == "remembered")

        // An edit to one is no edit to the other.
        let copy = try #require(rig.library.items.last?.configuration)
        let copyEditor = try #require(rig.library.editor(for: copy.id))
        copyEditor.password = "copy"
        _ = try #require(await copyEditor.save())
        #expect(try rig.secrets.secret(for: rig.passwordKey) == "remembered")
    }
}
