// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import SwiftData
import Synchronization
import Testing
@testable import MiniBookKit

/// Saving an editor while the Keychain or the list of computers stops taking changes part of the way.
@MainActor
@Suite struct EditorSaveFailureTests {
    /// Fails the changes counted in ``failing``, from 0 since ``fail(_:)``.
    private final class Failing: SecretStore {
        let base = InMemorySecretStore()
        private let state = Mutex((count: 0, failing: Set<Int>()))
        func fail(_ failing: some Sequence<Int>) { state.withLock { $0 = (0, Set(failing)) } }
        var count: Int { state.withLock { $0.count } }
        /// Called on the main actor after each change, made or not.
        let afterChange = Mutex<(@MainActor @Sendable () -> Void)?>(nil)
        /// Those that can't be read for now, whoever asks.
        let unreadable = Mutex(Set<SecretKey>())
        /// What happens on the main actor before a read elsewhere.
        let beforeReadingElsewhere = Mutex<(@MainActor @Sendable () -> Void)?>(nil)

        private func change(_ make: () throws -> Void, otherwise: () throws -> Void = {}) throws {
            let fails = state.withLock { state in
                defer { state.count += 1 }
                return state.failing.contains(state.count)
            }
            defer { if let after = afterChange.withLock({ $0 }) { MainActor.assumeIsolated { after() } } }
            guard fails else { return try make() }
            try otherwise()
            throw SecretStoreError.storeFailure(code: -34)
        }

        func secret(for key: SecretKey, access: SecretAccess?) throws -> String? {
            if !Thread.isMainThread, let first = beforeReadingElsewhere.withLock({ $0 }) {
                DispatchQueue.main.sync { MainActor.assumeIsolated { first() } }
            }
            if unreadable.withLock({ $0.contains(key) }) { throw SecretStoreError.storeFailure(code: -25308) }
            return try base.secret(for: key, access: access)
        }
        func setSecret(_ secret: String, for key: SecretKey, protection: SecretProtection, access: SecretAccess?) throws {
            // Replaced without the owner, the former one may be gone.
            try change { try base.setSecret(secret, for: key, protection: protection, access: access) } otherwise: {
                if access == nil { try base.removeSecret(for: key) }
            }
        }
        func removeSecret(for key: SecretKey) throws { try change { try base.removeSecret(for: key) } }
        func revision(of key: SecretKey, access: SecretAccess?) throws -> SecretRevision? { try base.revision(of: key, access: access) }
        func names(of kind: SecretKey.Kind) throws -> [String] { try base.names(of: kind) }
    }

    private struct Rig {
        let store = Failing()
        let owner = CountingOwner()
        let repository: ComputerRepository
        let library: LibraryModel
        let computer: ComputerConfiguration
        var keys: [SecretKey] { [.remoteDesktopPassword(for: computer), .sshPassword(for: computer, server: computer.tunnelServer)] }
        var directKey: SecretKey {
            var direct = computer
            direct.tunnel.isEnabled = false
            return .remoteDesktopPassword(for: direct)
        }
        /// Reads whatever is stored.
        private let everything = SecretAccess { _ in true }

        /// Through its tunnel, a computer has a password of its own beside the direct one.
        @MainActor init(_ protection: SecretProtection = .standard, isTunnelled: Bool = false, in container: ModelContainer? = nil) async throws {
            repository = ComputerRepository(container: try container ?? ComputerRepository.makeContainer(inMemory: true))
            var computer = ComputerConfiguration(name: "Studio", host: "studio-mac.local", username: "alex")
            computer.passwordProtection = protection
            computer.tunnel.isEnabled = isTunnelled
            self.computer = computer
            repository.save(computer, now: Date(timeIntervalSince1970: 0))
            library = LibraryModel(
                repository: repository, secrets: store, discovery: SimulatedDiscoveryProvider(computers: []), clock: FixedClock(), owner: owner.authentication
            )
            for key in keys { try store.setSecret("saved", for: key, protection: protection) }
            if isTunnelled {
                try store.setSecret("saved directly", for: directKey, protection: protection)
                try store.setSecret("saved for ssh", for: keys[1], protection: protection)
            }
            store.fail([])
            _ = await everything.authenticate(reason: "")
        }

        @MainActor init(requiresOwner: Bool) async throws { try await self.init(SecretProtection(requiresUserPresence: requiresOwner)) }

        @MainActor var saved: ComputerConfiguration? { repository.record(id: computer.id)?.configuration }
        func password(_ key: SecretKey) -> String? { try? store.base.secret(for: key, access: everything) }
        @MainActor func editor() throws -> ComputerEditorModel { try #require(library.editor(for: computer.id)) }
        @MainActor func failToSaveComputers(_ fails: Bool, afterSaving: @escaping () -> Void = {}) {
            repository.commit = {
                if fails { throw CocoaError(.fileWriteOutOfSpace) }
                try $0.save()
                afterSaving()
            }
        }
        @MainActor func failToReadComputers(_ fails: Bool) {
            repository.fetch = { if fails { throw CocoaError(.fileReadCorruptFile) } else { try $0.fetch($1) } }
        }
    }

    // MARK: Every step

    private nonisolated static let protections: [SecretProtection] = [
        .standard, .thisDeviceOnly, SecretProtection(requiresUserPresence: true),
        SecretProtection(requiresUserPresence: true, includedInBackups: false),
    ]

    private enum Edit: CaseIterable {
        case nothing, typesOne, typesBoth, typesAndClears, moves, movesAndTypes, leavesTunnel, typesAndLeavesTunnel, clearsAndLeavesTunnel
        /// To an address that has a password of the computer's from before, kept in another way.
        case returns, returnsAndTypes
        var isTunnelled: Bool { [.typesOne, .typesAndClears, .leavesTunnel, .typesAndLeavesTunnel, .clearsAndLeavesTunnel].contains(self) }
        @MainActor func apply(to editor: ComputerEditorModel) {
            if [.typesOne, .typesBoth, .typesAndClears, .movesAndTypes, .typesAndLeavesTunnel, .returnsAndTypes].contains(self) { editor.password = "typed" }
            if self == .clearsAndLeavesTunnel { editor.password = "" }
            if self == .typesBoth { editor.tunnelPassword = "typed too" }
            if self == .typesAndClears { editor.tunnelPassword = "" }
            if [.moves, .movesAndTypes, .returns, .returnsAndTypes].contains(self) { editor.address = "other-mac.local" }
            if [.leavesTunnel, .typesAndLeavesTunnel, .clearsAndLeavesTunnel].contains(self) { editor.configuration.tunnel.isEnabled = false }
        }
        /// What it makes of the passwords, `nil` for one it clears.
        func edited(from before: ComputerConfiguration, to after: ComputerConfiguration) -> [SecretKey: String?] {
            var edited: [SecretKey: String?] = [:]
            if [.typesOne, .typesBoth, .typesAndClears, .movesAndTypes, .typesAndLeavesTunnel, .returnsAndTypes].contains(self) {
                edited[.remoteDesktopPassword(for: after)] = .some("typed")
            }
            if self == .clearsAndLeavesTunnel { edited[.remoteDesktopPassword(for: before)] = .some(nil) }
            if self == .typesBoth { edited[.sshPassword(for: after, server: after.tunnelServer)] = .some("typed too") }
            if self == .typesAndClears { edited[.sshPassword(for: before, server: before.tunnelServer)] = .some(nil) }
            return edited
        }
    }

    private struct Run {
        /// How a password from before is kept.
        var leftover: SecretProtection?
        /// The changes of passwords that fail, counted from 0.
        var failing: [Int] = []
        var savesComputer = true
        var readsComputer = true
    }

    /// Whatever fails, and wherever the app is ended: no password is kept less strictly than the saved
    /// computer says. Until the computer is saved each is the one it was, and then only those edited change,
    /// and those of a former address go. That stays so while the rest is tried again.
    @Test(arguments: protections, protections)
    func noPasswordIsLostOrKeptLessStrictlyThanTheComputerSays(before: SecretProtection, after: SecretProtection) async throws {
        let container = try ComputerRepository.makeContainer(inMemory: true)
        for edit in Edit.allCases {
            // Once without a failure, to count the changes. Then each fails alone, and with all that follow.
            var runs = [.returns, .returnsAndTypes].contains(edit) ? [.standard, SecretProtection(requiresUserPresence: true, includedInBackups: false)].map { Run(leftover: $0) } : [Run()]
            while !runs.isEmpty {
                let run = runs.removeFirst()
                let rig = try await Rig(before, isTunnelled: edit.isTunnelled, in: container)
                defer { rig.repository.delete(id: rig.computer.id) }
                if let leftover = run.leftover {
                    var there = rig.computer
                    there.host = "other-mac.local"
                    try rig.store.setSecret("left over", for: .remoteDesktopPassword(for: there), protection: leftover)
                    try rig.store.setSecret("1", for: .encryptedBefore(for: there), protection: leftover.withoutUserPresence)
                }
                let editor = try rig.editor()
                #expect(await editor.unlockPasswords())
                edit.apply(to: editor)
                editor.configuration.passwordProtection = after
                let label: Comment = "\(edit), \(run.failing.count > 1 ? "failing from \(run.failing[0])" : "failing \(run.failing)"), \(run)"
                let place = editor.resolved()
                let edited = edit.edited(from: rig.computer, to: place)
                let allKeys = rig.computer.passwordKeys.union(place.passwordKeys)
                let original = allKeys.reduce(into: [SecretKey: String]()) { $0[$1] = rig.password($1) }
                #expect(original.count == (edit.isTunnelled || run.leftover != nil ? 3 : 2))
                func isSame(_ one: String?, _ other: String?) -> Bool { one.map { Array($0.utf8) } == other.map { Array($0.utf8) } }
                func check() {
                    guard run.readsComputer, let saved = rig.saved else { return }
                    for key in allKeys {
                        // One for another address isn't in use.
                        if run.leftover == nil || saved.passwordKeys.contains(key), let kept = rig.store.base.protection(for: key) {
                            #expect(kept.requiresUserPresence || !saved.passwordProtection.requiresUserPresence, label)
                            #expect(!kept.includedInBackups || saved.passwordProtection.includedInBackups, label)
                        }
                        let password = rig.password(key)
                        if isSame(password, original[key]) { continue }
                        // With the same address and Password Security, what is saved doesn't tell whether it was.
                        #expect(saved == place, label)
                        // Typed over one only the owner reads, with the same Password Security, it goes in without them.
                        if run.leftover == nil, before == after, before.requiresUserPresence, password == nil, edited[key] != nil { continue }
                        #expect(edited[key].map { isSame(password, $0) } ?? (password == nil && !saved.passwordKeys.contains(key)), label)
                    }
                }
                rig.store.fail(run.failing)
                rig.store.afterChange.withLock { $0 = { check() } }
                rig.failToSaveComputers(!run.savesComputer) { check() }
                rig.failToReadComputers(!run.readsComputer)
                var result = await editor.save()
                rig.failToReadComputers(false)
                check()
                #expect((result == nil) == (editor.problem != nil), label)
                if !run.savesComputer || !run.readsComputer {
                    #expect(rig.saved == rig.computer && editor.problem == "MiniBook couldn’t save your changes. Try again later.", label)
                    #expect(editor.hasChanges || edit == .nothing && before == after, label)
                }
                if !run.readsComputer { #expect(rig.store.count == 0, label) }
                if run.failing.isEmpty, run.savesComputer, run.readsComputer {
                    #expect(result != nil, label)
                    let count = rig.store.count
                    runs += (0 ..< count).flatMap { [Run(leftover: run.leftover, failing: [$0]), Run(leftover: run.leftover, failing: Array($0 ..< 99))] }
                        + [Run(leftover: run.leftover, savesComputer: false), Run(leftover: run.leftover, failing: Array(0 ..< 99), savesComputer: false), Run(leftover: run.leftover, readsComputer: false)]
                }
                // Saving again finishes it, once everything works. The first may fail as well.
                rig.failToSaveComputers(false) { check() }
                for failing in [[0], []] where result == nil {
                    rig.store.fail(failing)
                    result = await editor.save()
                    check()
                }
                #expect(result != nil && editor.problem == nil, label)
                let saved = try #require(rig.saved)
                #expect(saved == place, label)
                for key in saved.markKeys {
                    if let kept = rig.store.base.protection(for: key) { #expect(kept == after.withoutUserPresence, label) }
                }
                for key in saved.passwordKeys {
                    #expect(isSame(rig.password(key), edited[key] ?? original[key]), label)
                    if let kept = rig.store.base.protection(for: key) { #expect(kept == after, label) }
                }
            }
        }
    }

    @Test func interruptedPasswordMoveStaysWithScreenSharingThroughRetryAndDeletion() async throws {
        let rig = try await Rig()
        var saved = rig.computer
        saved.awayHost = "studio-mac.tail1234.ts.net"
        rig.repository.save(saved, now: Date())
        rig.repository.setKind(.mac, id: saved.id)
        let legacy = SecretKey(computerID: saved.id, kind: .remoteDesktopPassword)
        let sharingKey = SecretKey.remoteDesktopPassword(for: saved)
        try rig.store.removeSecret(for: sharingKey)
        try rig.store.setSecret("saved", for: legacy)
        rig.store.fail([0])
        let edit = ComputerEditorModel(configuration: saved, kind: .mac, isNew: false,
            repository: rig.repository, secrets: rig.store, clock: InstantClock(),
            network: .simulated(tailscale: .connected, tailRemoteMac: true), onSave: {})
        #expect(rig.password(legacy) == "saved")
        await edit.lookUpComputer()
        edit.useDetectedTailRemote = true
        let direct = try #require(await edit.save())
        let remoteKey = SecretKey.remoteDesktopPassword(for: direct.connection)
        var fixture = try Fixture()
        var success = fastScenario()
        success.account = nil
        var offline = success
        offline.failure = (.reachingHost, .unreachable(host: saved.awayHost, detail: ""))
        fixture.vnc = RecordingBackend([offline, success], id: BackendID.tailRemote)
        let session = SessionModel(computer: direct, dependencies: .init(
            ladder: fixture.ladder, secrets: rig.store, pasteboard: fixture.pasteboard,
            clock: fixture.clock, repository: rig.repository, defaults: fixture.defaults))
        session.start()
        defer { session.disconnect() }
        try await waitUntil { if case .failed = session.phase { return true }; return false }
        session.perform(.retry)
        try await waitUntil { session.phase == .connected }
        #expect(fixture.backend.attempts == 0 && fixture.vnc?.hosts == [saved.awayHost, saved.awayHost])
        #expect(session.prompts.pending == nil && rig.password(remoteKey) == nil)
        #expect(rig.password(legacy) == nil && rig.password(sharingKey) == "saved")
        let back = try rig.editor()
        back.useDetectedTailRemote = false
        #expect(back.password == "saved")
        _ = try #require(await back.save())
        rig.library.delete(saved.id)
        #expect([legacy, sharingKey, remoteKey].allSatisfy { rig.password($0) == nil })
    }

    /// Passwords filed by computer alone that couldn't be filed by address when the editor opened are filed
    /// before Password Security changes, or it doesn't.
    @Test(arguments: protections.flatMap { before in
        protections.filter { $0 != before }.map { (before, $0) }
    })
    func passwordsFiledByComputerTakeANewPasswordSecurity(before: SecretProtection, after: SecretProtection) async throws {
        // Once without a failure, to count the changes. Then each fails alone, or the computer isn't saved.
        var runs = [Run()]
        while !runs.isEmpty {
            let run = runs.removeFirst()
            let rig = try await Rig(before)
            let legacy = [SecretKey.Kind.remoteDesktopPassword, .tunnelPassword].map { SecretKey(computerID: rig.computer.id, kind: $0) }
            for (key, old) in zip(rig.keys, legacy) {
                try rig.store.removeSecret(for: key)
                try rig.store.setSecret("saved", for: old, protection: .standard)
            }
            rig.store.fail(0 ... 99)
            let editor = try rig.editor()
            #expect(legacy.allSatisfy { rig.password($0) == "saved" })
            editor.configuration.passwordProtection = after
            rig.store.fail(run.failing)
            let label: Comment = "\(run)"
            func check() {
                for (key, old) in zip(rig.keys, legacy) { #expect(rig.password(key) == "saved" || rig.password(old) == "saved", label) }
                guard let saved = rig.saved else { return }
                // One still filed by computer was kept as it is before, but not once the computer has changed.
                for key in saved == rig.computer ? rig.keys : rig.keys + legacy {
                    guard let kept = rig.store.base.protection(for: key) else { continue }
                    let required = saved.passwordProtection
                    #expect((kept.requiresUserPresence || !required.requiresUserPresence) && (!kept.includedInBackups || required.includedInBackups), label)
                }
            }
            rig.store.afterChange.withLock { $0 = { check() } }
            rig.failToSaveComputers(!run.savesComputer) { check() }
            let result = await editor.save()
            check()
            #expect((result == nil) == (editor.problem != nil), label)
            if run.failing.isEmpty, run.savesComputer {
                runs += (0 ..< rig.store.count).map { Run(failing: [$0]) } + [Run(savesComputer: false)]
            }
            rig.store.fail([])
            rig.failToSaveComputers(false) { check() }
            if result == nil { #expect(await editor.save() != nil, label) }
            #expect(rig.keys.allSatisfy { rig.password($0) == "saved" && rig.store.base.protection(for: $0) == after }, label)
            #expect(legacy.allSatisfy { rig.password($0) == nil }, label)
        }
    }

    /// One deleted meanwhile comes back with the form's Password Security, whatever is still there for it.
    @Test(arguments: [true, false])
    func aComputerSavedAgainAfterItWasDeletedKeepsItsPasswordsAsItSays(failsToSave: Bool) async throws {
        let rig = try await Rig(requiresOwner: true)
        let editor = try rig.editor()
        rig.repository.delete(id: rig.computer.id)
        for key in rig.keys { try rig.store.setSecret("left over", for: key, protection: .standard) }
        editor.configuration.name = "Renamed"
        func check() {
            guard let saved = rig.saved else { return }
            #expect(rig.keys.allSatisfy { rig.store.base.protection(for: $0) == saved.passwordProtection })
        }
        rig.store.fail(failsToSave ? [1] : [])
        rig.failToSaveComputers(false) { check() }
        #expect(await (editor.save() == nil) == failsToSave)
        #expect((rig.saved == nil) == failsToSave)
        rig.store.fail([])
        if failsToSave { #expect(await editor.save() != nil) }
        check()
        #expect(rig.saved?.name == "Renamed" && rig.keys.allSatisfy { rig.password($0) == "left over" })
    }

    /// Only one that is locked there asks for the owner.
    @Test(arguments: [true, false])
    func anAddressWithALockedPasswordAsksForTheOwner(isLocked: Bool) async throws {
        let rig = try await Rig()
        var there = rig.computer
        there.host = "other-mac.local"
        let key = SecretKey.remoteDesktopPassword(for: there)
        if isLocked { try rig.store.setSecret("left over", for: key, protection: SecretProtection(requiresUserPresence: true)) }
        let editor = try rig.editor()
        editor.address = there.host
        rig.owner.agrees = false
        #expect(await (editor.save() == nil) == isLocked)
        #expect(rig.owner.asked == (isLocked ? 1 : 0) && rig.saved?.host == (isLocked ? rig.computer.host : there.host))
        guard isLocked else { return }
        rig.owner.agrees = true
        #expect(await editor.save() != nil)
        #expect(rig.password(key) == "left over" && rig.store.base.protection(for: key) == .standard)

        // Without a passcode there is nobody to ask, and nobody can read it.
        let other = try await Rig()
        there = other.computer
        there.host = "other-mac.local"
        try other.store.setSecret("left over", for: .remoteDesktopPassword(for: there), protection: SecretProtection(requiresUserPresence: true))
        other.owner.check = .unavailable
        other.owner.agrees = false
        let another = try other.editor()
        another.address = there.host
        #expect(await another.save()?.host == there.host)
    }

    // MARK: Trying again

    /// The password that was cleared, not the one the form has come to be about.
    @Test func tryingAgainRemovesThePasswordThatWasCleared() async throws {
        let rig = try await Rig(isTunnelled: true)
        let editor = try rig.editor()
        editor.password = ""
        editor.configuration.tunnel.isEnabled = false
        rig.store.fail(0 ... 99)
        #expect(await editor.save() == nil)
        #expect(rig.saved?.tunnel.isEnabled == false && rig.password(rig.keys[0]) == "saved" && editor.hasChanges)
        rig.store.fail([])
        #expect(await editor.save() != nil)
        #expect(rig.password(rig.keys[0]) == nil && rig.password(rig.directKey) == "saved directly")
    }

    /// One that went with its former address is cleared, so one saved there since stays.
    @Test func tryingAgainLeavesAPasswordSavedSince() async throws {
        let rig = try await Rig(isTunnelled: true)
        let editor = try rig.editor()
        editor.password = ""
        editor.configuration.tunnel.isEnabled = false
        rig.store.fail([0])
        let first = await editor.save()
        #expect(rig.password(rig.keys[0]) == nil)
        let other = try rig.editor()
        other.configuration.tunnel.isEnabled = true
        other.password = "new"
        #expect(await other.save() != nil)
        if first == nil { _ = await editor.save() }
        #expect(rig.password(rig.keys[0]) == "new" && rig.password(rig.directKey) == "saved directly")
        #expect(first != nil && editor.problem == nil, "nothing was left to do")
    }

    @Test func tryingAgainKeepsWhatWasSaved() async throws {
        let rig = try await Rig()
        let editor = try rig.editor()
        editor.wakeAddressText = "3c:22:fb:5d:9a:10"
        editor.configuration.name = " Renamed "
        editor.password = "typed"
        rig.store.fail([0])
        #expect(await editor.save() == nil)
        let once = try #require(rig.saved)
        #expect(once.wakeAddress != nil && once.name == "Renamed")
        #expect(editor.savedName == "Renamed", "deleting it now asks about the name it was saved with")
        #expect(await editor.save() == once)
        #expect(rig.password(rig.keys[0]) == "typed")
    }

    /// What was seen nearby is about the address it was seen at, not the one typed instead.
    @Test func tryingAgainGivesAnotherAddressNothingSeenNearby() async throws {
        let rig = try await Rig()
        let nearby = DiscoveredComputer(name: "Attic Mac", host: "attic.local", port: 5900, backendID: BackendID.appleScreenSharing, kind: .macMini)
        let editor = rig.library.editor(for: nearby)
        editor.address = "10.0.0.6"
        editor.password = "typed"
        rig.store.fail([0])
        #expect(await editor.save() == nil)
        #expect(editor.savedName == "10.0.0.6" && editor.namePlaceholder == "10.0.0.6")
        #expect(editor.automaticKind == nil)
        let saved = try #require(await editor.save())
        #expect(rig.library.items.map(\.name) == ["Studio", "10.0.0.6"])
        #expect(rig.repository.record(id: saved.id)?.kind == nil)
    }

    /// One that can't be read is not taken for one that was deleted, and saved again as it was.
    @Test func aComputerThatCannotBeReadIsNotSavedOver() async throws {
        let rig = try await Rig()
        let editor = try rig.editor()
        editor.configuration.passwordProtection.requiresUserPresence = true
        let other = try rig.editor()
        other.configuration.passwordProtection.includedInBackups = false
        let saved = try #require(await other.save())
        rig.store.fail([])
        rig.failToReadComputers(true)
        #expect(await editor.save() == nil)
        #expect(editor.problem == "MiniBook couldn’t save your changes. Try again later." && editor.hasChanges)
        rig.failToReadComputers(false)
        #expect(rig.store.count == 0 && rig.saved == saved)

        // One that was deleted is saved again.
        rig.library.delete(rig.computer.id)
        #expect(rig.saved == nil)
        #expect(await editor.save() != nil)
        #expect(rig.repository.records().count == 1)
    }

    /// Reading it fails once: undoing a save that fails then must not take it for a new computer.
    @Test func undoingNeverDeletesAComputerThatWasThere() async throws {
        let rig = try await Rig()
        let editor = try rig.editor()
        editor.configuration.name = "Renamed"
        rig.failToSaveComputers(true)
        for failing in 0 ... 3 {
            var count = 0
            rig.repository.fetch = {
                defer { count += 1 }
                if count == failing { throw CocoaError(.fileReadCorruptFile) }
                return try $0.fetch($1)
            }
            #expect(await editor.save() == nil)
            rig.failToReadComputers(false)
            #expect(rig.repository.records().map(\.configuration) == [rig.computer])
        }
    }

    // MARK: What the user is told

    /// Nothing is saved, and the passwords may only have become stricter.
    @Test(arguments: [true, false])
    func aSaveThatStopsBeforeTheComputerSaysSo(failsAtThePasswords: Bool) async throws {
        let rig = try await Rig(requiresOwner: false)
        let editor = try rig.editor()
        editor.configuration.name = "Renamed"
        editor.configuration.passwordProtection.requiresUserPresence = true
        if failsAtThePasswords { rig.store.fail([1]) } else { rig.failToSaveComputers(true) }
        #expect(await editor.save() == nil)
        #expect(editor.problem == "MiniBook couldn’t save your changes. Try again later.")
        #expect(editor.hasChanges && rig.saved == rig.computer && rig.library.records.map(\.configuration) == [rig.computer] && rig.owner.asked == 0)
        for key in rig.keys { #expect(rig.password(key) == "saved") }
    }

    @Test func aNewComputerThatCannotBeSavedIsNotInTheList() async throws {
        let rig = try await Rig()
        let editor = rig.library.editorForNewComputer()
        editor.address = "new-mac.local"
        editor.password = "typed"
        rig.failToSaveComputers(true)
        #expect(await editor.save() == nil)
        #expect(editor.problem != nil && rig.repository.records().count == 1)
        rig.failToSaveComputers(false)
        let saved = try #require(await editor.save())
        #expect(rig.repository.records().count == 2 && rig.password(.remoteDesktopPassword(for: saved)) == "typed")
    }

    /// The passwords are still locked, which the next sign-in ends without another question.
    @Test func turningTheOwnerCheckOffIsFinishedAtTheNextSignIn() async throws {
        let rig = try await Rig(requiresOwner: true)
        let editor = try rig.editor()
        editor.configuration.passwordProtection.requiresUserPresence = false
        rig.store.fail(0 ... 99)
        #expect(await editor.save() == nil)
        #expect(editor.problem == "Your changes were saved, but “Require Face ID” still applies to some passwords. MiniBook will try again when you next connect.")
        #expect(rig.saved?.passwordProtection == .standard && !editor.hasChanges)
        for key in rig.keys { #expect(rig.password(key) == "saved" && rig.store.base.protection(for: key)?.requiresUserPresence == true) }

        // Until then they are locked in an editor, not missing.
        rig.store.fail([])
        let again = try rig.editor()
        #expect(again.isPasswordLocked && again.isTunnelPasswordLocked)
        #expect(await again.unlockPasswords())
        #expect(again.password == "saved" && again.tunnelPassword == "saved" && !again.hasChanges)

        let saved = try #require(rig.saved)
        let request = CredentialRequest(context: .remoteDesktop(host: saved.host), kind: .passwordOnly)
        for asked in [1, 0] {
            let before = rig.owner.asked
            let session = PromptBroker(computer: saved, secrets: rig.store, access: rig.owner.authentication.makeAccess())
            session.protectionForRemembering = { _ in saved.passwordProtection }
            #expect(await session.resolve(.credentials(request)) == .credentials(username: "alex", password: "saved"))
            #expect(rig.owner.asked == before + asked)
        }
        #expect(rig.store.base.protection(for: rig.keys[0]) == .standard)
    }

    /// The rest is saved, and what was typed or cleared can be tried again.
    @Test(arguments: [true, false])
    func aPasswordThatCannotBeUpdatedIsToldApartFromTheRest(types: Bool) async throws {
        let rig = try await Rig()
        let editor = try rig.editor()
        editor.configuration.name = "Renamed"
        editor.password = types ? "typed" : ""
        rig.store.fail([0])
        #expect(await editor.save() == nil)
        #expect(editor.problem == "Your other changes were saved, but MiniBook couldn’t update every saved password. Try again later.")
        #expect(rig.saved?.name == "Renamed" && rig.password(rig.keys[0]) == "saved")
        #expect(editor.password == (types ? "typed" : "") && editor.hasChanges)
        #expect(await editor.save() != nil)
        #expect(rig.password(rig.keys[0]) == (types ? "typed" : nil))
    }

    /// To change one again that the new Password Security has just locked, the owner is asked, once.
    @Test func turningTheOwnerCheckOnAsksForATypedPasswordOnly() async throws {
        let rig = try await Rig(requiresOwner: false)
        let editor = try rig.editor()
        editor.password = "typed"
        editor.configuration.passwordProtection.requiresUserPresence = true
        rig.owner.agrees = false
        #expect(await editor.save() == nil)
        #expect(rig.owner.asked == 1 && editor.problem != nil && rig.saved == rig.computer && rig.store.count == 0)
        rig.owner.agrees = true
        #expect(await editor.save() != nil)
        #expect(rig.owner.asked == 2 && rig.password(rig.keys[0]) == "typed")

        // Nothing else needs them, but to include passwords in backups once they are locked.
        for (before, asked) in [(SecretProtection.standard, 0), (.thisDeviceOnly, 1)] {
            let other = try await Rig(before)
            let another = try other.editor()
            another.configuration.passwordProtection = SecretProtection(requiresUserPresence: true)
            #expect(await another.save() != nil)
            #expect(other.owner.asked == asked)
        }
    }

    // MARK: Passwords that look the same

    @Test func aPasswordThatOnlyLooksTheSameIsAnother() async throws {
        let (decomposed, composed) = ("caf" + "e\u{301}", "caf\u{e9}")
        #expect(decomposed == composed && Array(decomposed.utf8) != Array(composed.utf8))
        let rig = try await Rig()
        try rig.store.setSecret(decomposed, for: rig.keys[0], protection: .standard)
        let editor = try rig.editor()
        editor.password = composed
        #expect(editor.hasChanges)
        #expect(await editor.save() != nil)
        #expect(rig.password(rig.keys[0]).map { Array($0.utf8) } == Array(composed.utf8))
    }

    // MARK: Other failures

    /// The computer asks for the owner however a password is kept.
    @Test func passwordsKeptLessStrictlyStillAskTheOwner() async throws {
        let rig = try await Rig(requiresOwner: true)
        for key in rig.keys { try rig.store.setSecret("saved", for: key, protection: .standard) }
        rig.owner.agrees = false
        let editor = try rig.editor()
        #expect(editor.isPasswordLocked && editor.password.isEmpty && editor.isTunnelPasswordLocked && editor.tunnelPassword.isEmpty)
        #expect(await !editor.unlockPasswords())
        let broker = PromptBroker(computer: rig.computer, secrets: rig.store, access: rig.owner.authentication.makeAccess())
        let request = CredentialRequest(context: .remoteDesktop(host: rig.computer.host), kind: .passwordOnly)
        let answer = Task { await broker.resolve(.credentials(request)) }
        try await waitUntil { broker.pending != nil }
        #expect(rig.owner.asked == 2)
        broker.cancelPending()
        _ = await answer.value
        rig.owner.agrees = true
        #expect(await broker.resolve(.credentials(request)) == .credentials(username: "alex", password: "saved"))
    }

    /// One left locked by a change that couldn't be finished asks the owner in a session that is already
    /// open too, whenever the app was away. Not even while nothing can be read is it taken for another.
    @Test(arguments: [true, false])
    func aPasswordLeftLockedIsAskedForInAnOpenSession(isSessionOpen: Bool) async throws {
        let rig = try await Rig(requiresOwner: false)
        let session = PromptBroker(computer: rig.computer, secrets: rig.store, access: rig.owner.authentication.makeAccess())
        let request = CredentialRequest(context: .remoteDesktop(host: rig.computer.host), kind: .passwordOnly)
        func signIn() async { #expect(await session.resolve(.credentials(request)) == .credentials(username: "alex", password: "saved")) }
        if isSessionOpen { await signIn() }
        try rig.store.setSecret("saved", for: rig.keys[0], protection: SecretProtection(requiresUserPresence: true))
        if !isSessionOpen { await signIn() }
        #expect(rig.owner.asked == (isSessionOpen ? 0 : 1))
        #expect(isSessionOpen || session.requiresOwner)
        rig.store.unreadable.withLock { $0 = Set(rig.keys) }
        session.lockProtectedSecrets()
        #expect(session.knownCredentials(for: .remoteDesktop(host: "")) == nil)
        rig.store.unreadable.withLock { $0 = [] }
        rig.owner.agrees = false
        let asked = rig.owner.asked
        #expect(await session.loginPassword() == nil)
        #expect(rig.owner.asked == asked + 1)
    }

    /// The same with the Keychain's own way of failing, once it is full.
    @Test(arguments: [true, false])
    func noPasswordIsLostWhenTheKeychainIsFull(requiresOwner: Bool) async throws {
        let keychain = MadeUpKeychain()
        let store = KeychainSecretStore(service: "test", items: keychain.calls)
        let repository = ComputerRepository(container: try ComputerRepository.makeContainer(inMemory: true))
        var computer = ComputerConfiguration(name: "Studio", host: "studio-mac.local", username: "alex")
        computer.passwordProtection.requiresUserPresence = requiresOwner
        repository.save(computer, now: Date(timeIntervalSince1970: 0))
        let keys = [SecretKey.remoteDesktopPassword(for: computer), .sshPassword(for: computer, server: computer.tunnelServer)]
        for key in keys { try store.setSecret("saved", for: key, protection: computer.passwordProtection) }
        let owner = OwnerAuthentication(check: { .faceID }, makeAccess: {
            SecretAccess { _ in
                keychain.ownerAgrees = true
                return true
            }
        })
        let library = LibraryModel(
            repository: repository, secrets: store, discovery: SimulatedDiscoveryProvider(computers: []), clock: FixedClock(), owner: owner
        )
        let editor = try #require(library.editor(for: computer.id))
        editor.configuration.passwordProtection.requiresUserPresence.toggle()
        keychain.spaceLeft = 1
        #expect(await editor.save() == nil)
        // Turning it on stops; turning it off is only left to finish.
        #expect(editor.problem != nil && repository.record(id: computer.id)?.configuration.passwordProtection == (requiresOwner ? .standard : computer.passwordProtection))
        #expect(keychain.ownerAgrees == requiresOwner)
        keychain.ownerAgrees = true
        for key in keys { #expect(try store.secret(for: key) == "saved") }
    }

    /// Without a passcode there is nobody to ask, so what the owner is asked for stays out of reach until
    /// the computer is saved without it.
    @Test func aPasswordStaysLockedOnADeviceWithoutAPasscodeUntilTheComputerIsSaved() async throws {
        let rig = try await Rig(requiresOwner: true)
        for key in rig.keys { try rig.store.setSecret("saved", for: key, protection: .standard) }
        rig.owner.check = .unavailable
        rig.owner.agrees = false
        let editor = try rig.editor()
        #expect(editor.isPasswordLocked && editor.password.isEmpty)
        #expect(await !editor.unlockPasswords())
        #expect(await editor.save()?.passwordProtection == .standard)
        #expect(rig.library.editor(for: rig.computer.id)?.password == "saved")
    }

    /// One the Keychain fails to read could not be put back, so new Password Security waits for it.
    @Test func passwordSecurityDoesNotChangeWhileAReplacedPasswordCannotBeRead() async throws {
        let rig = try await Rig(requiresOwner: false)
        rig.owner.check = .unavailable
        let editor = try rig.editor()
        editor.password = "typed"
        editor.configuration.passwordProtection.includedInBackups = false
        rig.store.unreadable.withLock { $0 = [rig.keys[0]] }
        #expect(await editor.save() == nil)
        #expect(editor.problem != nil && rig.saved == rig.computer)
        rig.store.unreadable.withLock { $0 = [] }
        for key in rig.keys { #expect(rig.password(key) == "saved") }
        _ = try #require(await editor.save())
        #expect(rig.password(rig.keys[0]) == "typed")
    }

    /// Without a passcode nobody can read the one for the former address, which goes with it.
    @Test func anAddressChangesOnADeviceWithoutAPasscode() async throws {
        let rig = try await Rig(requiresOwner: true)
        rig.owner.check = .unavailable
        rig.owner.agrees = false
        let editor = try rig.editor()
        editor.address = "other-mac.local"
        #expect(await editor.save()?.host == "other-mac.local")
        #expect(rig.keys.allSatisfy { !rig.store.hasSecret(for: $0) })
    }

    /// A password kept less strictly than the computer says is not read once the owner's agreement ended.
    @Test(arguments: [true, false])
    func aPasswordIsReadWhileTheOwnersAgreementLasts(isSigningIn: Bool) async throws {
        let rig = try await Rig(requiresOwner: true)
        for key in rig.keys { try rig.store.setSecret("saved", for: key, protection: .standard) }
        let access = rig.owner.authentication.makeAccess()
        let session = PromptBroker(computer: rig.computer, secrets: rig.store, access: access)
        rig.store.beforeReadingElsewhere.withLock { $0 = { session.lockProtectedSecrets() } }
        if isSigningIn {
            let request = CredentialRequest(context: .remoteDesktop(host: rig.computer.host), kind: .passwordOnly)
            #expect(await session.resolve(.credentials(request)) == .credentials(username: "alex", password: "saved"))
        } else {
            #expect(await session.loginPassword() == "saved")
        }
        #expect(access.isGranted && rig.owner.asked == 1)
    }
}
