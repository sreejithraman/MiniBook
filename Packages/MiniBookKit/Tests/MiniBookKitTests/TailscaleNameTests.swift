// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import Synchronization
import Testing
@testable import MiniBookKit

private let address = "100.101.102.103"
private let fullName = "studio-mac.tail1234.ts.net"

@Suite struct TailscaleNamesTests {
    private func resolver(_ hosts: [String: [String]], names: [String: String]) -> TailscaleNames.Resolver {
        TailscaleNames.Resolver(addresses: { hosts[$0] ?? [] }, name: { names[$0] })
    }

    @Test(arguments: [address, "studio-mac", "studio-mac.local", "studio-mac.local."])
    func anAddressOrShortNameLeadsToTheFullName(host: String) {
        let resolver = resolver(
            [address: [address], "studio-mac": ["fd7a:115c:a1e0::1", address], fullName: [address], "Studio-Mac.tail1234.ts.net": [address]],
            names: [address: "Studio-Mac.tail1234.ts.net."]
        )
        #expect(TailscaleNames.fullName(for: host, resolver: resolver) == fullName)
    }

    @Test func aNameThatLeadsElsewhereIsNotUsed() {
        let names = [address: fullName]
        #expect(TailscaleNames.fullName(for: address, resolver: resolver([address: [address], fullName: ["100.64.0.9"]], names: names)) == nil)
        #expect(TailscaleNames.fullName(for: address, resolver: resolver([address: [address]], names: names)) == nil)
    }

    @Test func onlyTailscaleAddressesAndNamesCount() {
        #expect(TailscaleNames.fullName(for: "nas", resolver: resolver(["nas": ["192.168.1.9"], fullName: ["192.168.1.9"]], names: ["192.168.1.9": fullName])) == nil)
        #expect(TailscaleNames.fullName(for: address, resolver: resolver([address: [address], "cgn.example.net": [address]], names: [address: "cgn.example.net"])) == nil)
    }
}

@Suite struct TailscaleStatusTests {
    @Test func tailscaleIsOnlyCalledOffWhereItWasSeenConnected() throws {
        let suite = "MiniBookKitTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let (up, down) = (NetworkSurroundings(hasTailscaleAddress: { true }), NetworkSurroundings(hasTailscaleAddress: { false }))
        #expect(down.tailscaleStatus(remembering: defaults) == .unknown)
        #expect(up.tailscaleStatus(remembering: defaults) == .connected)
        #expect(down.tailscaleStatus(remembering: defaults) == .off)
    }
}

@MainActor
@Suite struct TailscaleEditorTests {
    private let secrets = InMemorySecretStore()
    private let repository: ComputerRepository

    init() throws {
        repository = ComputerRepository(container: try ComputerRepository.makeContainer(inMemory: true))
    }

    private func editor(
        _ computer: ComputerConfiguration, isConnected: Bool = true, owner: OwnerAuthentication = .simulated
    ) -> ComputerEditorModel {
        repository.save(computer, now: Date(timeIntervalSince1970: 0))
        let network = NetworkSurroundings(hasTailscaleAddress: { isConnected }, fullTailscaleName: { _ in fullName })
        return ComputerEditorModel(
            configuration: computer, isNew: false, repository: repository, secrets: secrets, clock: InstantClock(), owner: owner, network: network, onSave: {}
        )
    }

    @Test(arguments: [address, "studio-mac"])
    func theFullNameIsOfferedForAnAddressOrShortName(host: String) async {
        let editor = editor(ComputerConfiguration(host: host))
        await editor.lookUpTailscaleName(of: editor.address)
        #expect(editor.suggestedFullName == fullName)
        #expect(editor.suggestedAwayName == nil)
        editor.useFullName()
        #expect(editor.address == fullName)
        #expect(editor.suggestedFullName == nil)
    }

    @Test func aNameAtHomeGetsTheTailscaleOneAsItsAwayAddress() async {
        let editor = editor(ComputerConfiguration(host: "studio-mac.local"))
        await editor.lookUpTailscaleName(of: editor.address)
        #expect(editor.suggestedFullName == nil)
        #expect(editor.suggestedAwayName == fullName)
        editor.useAwayName()
        #expect(editor.suggestedAwayName == nil)
        let saved = await editor.save()
        #expect(saved?.host == "studio-mac.local")
        #expect(saved?.awayHost == fullName)
    }

    @Test(arguments: [fullName, "192.168.1.40", "studio.example.com"])
    func nothingIsOfferedForOtherAddresses(host: String) async {
        let editor = editor(ComputerConfiguration(host: host))
        await editor.lookUpTailscaleName(of: editor.address)
        #expect(editor.suggestedFullName == nil)
        #expect(editor.suggestedAwayName == nil)
    }

    @Test func nothingIsAskedWhileTailscaleIsNotConnected() async {
        let editor = editor(ComputerConfiguration(host: address), isConnected: false)
        await editor.lookUpTailscaleName(of: editor.address)
        #expect(editor.suggestedFullName == nil)
    }

    @Test func theFullNameIsOfferedForAShortAwayAddressToo() async {
        var computer = ComputerConfiguration(host: "studio-mac.local")
        computer.awayHost = "studio-mac"
        let editor = editor(computer)
        await editor.lookUpTailscaleName(of: editor.awayAddress)
        #expect(editor.suggestedFullAwayName == fullName)
        #expect(editor.suggestedFullName == nil)
        #expect(editor.suggestedAwayName == nil)
        editor.useAwayName()
        #expect(editor.suggestedFullAwayName == nil)
        let saved = await editor.save()
        #expect(saved?.host == "studio-mac.local")
        #expect(saved?.awayHost == fullName)
    }

    @Test func anOfferForAnAddressSinceChangedIsGone() async {
        let editor = editor(ComputerConfiguration(host: address))
        await editor.lookUpTailscaleName(of: editor.address)
        editor.address = "100.64.0.9"
        #expect(editor.suggestedFullName == nil)
    }

    @Test func aMacThatProvedItselfKeepsItsPasswordUnderItsFullName() async throws {
        let computer = ComputerConfiguration(host: address, username: "demo")
        try secrets.setSecret("secret", for: .remoteDesktopPassword(for: computer))
        try secrets.setSecret("1", for: .provenIdentity(for: computer))
        try secrets.setSecret("1", for: .encryptedBefore(for: computer))
        let editor = editor(computer)
        await editor.lookUpTailscaleName(of: editor.address)
        editor.useFullName()
        let saved = try #require(await editor.save())
        #expect(try secrets.secret(for: .remoteDesktopPassword(for: saved)) == "secret")
        #expect(try secrets.secret(for: .provenIdentity(for: saved)) != nil, "it must prove itself before the password is used")
        #expect(try secrets.secret(for: .encryptedBefore(for: saved)) != nil)
        for old in [SecretKey.remoteDesktopPassword(for: computer), .provenIdentity(for: computer), .encryptedBefore(for: computer)] {
            #expect(try secrets.secret(for: old) == nil)
        }
    }

    /// Without the proof, whatever the name leads to might be sent the password.
    @Test func aComputerThatNeverProvedItselfDoesNotTakeItsPasswordAlong() async throws {
        let computer = ComputerConfiguration(host: address, username: "demo")
        try secrets.setSecret("secret", for: .remoteDesktopPassword(for: computer))
        let editor = editor(computer)
        await editor.lookUpTailscaleName(of: editor.address)
        editor.useFullName()
        let saved = try #require(await editor.save())
        #expect(try secrets.secret(for: .remoteDesktopPassword(for: saved)) == nil)
    }

    @Test func anotherAddressTypedAfterTheOfferDoesNotTakeThePasswordAlong() async throws {
        let computer = ComputerConfiguration(host: address, username: "demo")
        try secrets.setSecret("secret", for: .remoteDesktopPassword(for: computer))
        try secrets.setSecret("1", for: .provenIdentity(for: computer))
        let editor = editor(computer)
        await editor.lookUpTailscaleName(of: editor.address)
        editor.useFullName()
        editor.address = "other.tail1234.ts.net"
        let saved = try #require(await editor.save())
        #expect(try secrets.secret(for: .remoteDesktopPassword(for: saved)) == nil)
        #expect(try secrets.secret(for: .provenIdentity(for: saved)) == nil)
    }

    /// The password is neither lost nor left where the computer no longer is.
    @Test func aRenameTheOwnerDoesNotUnlockIsNotSaved() async throws {
        let computer = ComputerConfiguration(host: address, username: "demo")
        let locked = SecretProtection(requiresUserPresence: true)
        try secrets.setSecret("secret", for: .remoteDesktopPassword(for: computer), protection: locked)
        try secrets.setSecret("1", for: .provenIdentity(for: computer))
        let editor = editor(computer, owner: OwnerAuthentication(check: { .faceID }, makeAccess: { .denied }))
        await editor.lookUpTailscaleName(of: editor.address)
        editor.useFullName()
        #expect(await editor.save() == nil)
        #expect(editor.problem != nil)
        #expect(repository.record(id: computer.id)?.configuration.host == address)
        #expect(secrets.hasSecret(for: .remoteDesktopPassword(for: computer)))
        #expect(secrets.hasSecret(for: .provenIdentity(for: computer)))
    }

    /// A password without the mark would be sent to whatever the new name leads to.
    @Test(arguments: [SecretKey.Kind.provenIdentity, .encryptedBefore, .remoteDesktopPassword])
    func aRenameThatCannotBeStoredWholeIsNotSaved(failing: SecretKey.Kind) async throws {
        let computer = ComputerConfiguration(host: address, username: "demo")
        let store = FullStore()
        let keys: [SecretKey] = [.remoteDesktopPassword(for: computer), .provenIdentity(for: computer), .encryptedBefore(for: computer)]
        for key in keys { try store.setSecret("1", for: key) }
        repository.save(computer, now: Date(timeIntervalSince1970: 0))
        let editor = ComputerEditorModel(
            configuration: computer, isNew: false, repository: repository, secrets: store, clock: InstantClock(),
            network: NetworkSurroundings(hasTailscaleAddress: { true }, fullTailscaleName: { _ in fullName }), onSave: {}
        )
        await editor.lookUpTailscaleName(of: editor.address)
        editor.useFullName()
        store.refuses(failing)
        #expect(await editor.save() == nil)
        #expect(editor.problem != nil)
        #expect(repository.record(id: computer.id)?.configuration.host == address)
        var renamed = computer
        renamed.host = fullName
        for key in keys { #expect(store.hasSecret(for: key)) }
        for key in [SecretKey.remoteDesktopPassword(for: renamed), .provenIdentity(for: renamed), .encryptedBefore(for: renamed)] {
            #expect(!store.hasSecret(for: key))
        }
    }

    @Test func anAwayAddressTakesNoPortOfItsOwn() {
        var computer = ComputerConfiguration(host: "studio-mac.local")
        computer.port = 5901
        let editor = editor(computer)
        editor.awayAddress = "\(fullName):5999"
        #expect(!editor.canSave)
        #expect(editor.awayAddressProblem?.contains("same port") == true)
        editor.awayAddress = "\(fullName):5901"
        #expect(editor.canSave)
        #expect(editor.resolved().awayHost == fullName)
    }

    /// Its SSH password is not in the form, but Password Security is about it as well.
    @Test func passwordSecurityAppliesToTheAwaySSHPassword() async throws {
        var computer = ComputerConfiguration(host: "studio-mac.local")
        computer.awayHost = fullName
        let awaySSH = SecretKey.sshPassword(for: computer, server: Endpoint(host: fullName, port: 22))
        try secrets.setSecret("ssh", for: awaySSH)
        let first = editor(computer)
        #expect(first.hasPassword)
        first.configuration.passwordProtection.requiresUserPresence = true
        let saved = try #require(await first.save())
        #expect(throws: SecretStoreError.authenticationRequired) { try secrets.secret(for: awaySSH) }

        let declined = editor(saved, owner: OwnerAuthentication(check: { .faceID }, makeAccess: { .denied }))
        declined.configuration.passwordProtection.requiresUserPresence = false
        #expect(await declined.save() == nil)
        #expect(declined.problem != nil)

        let agreed = editor(saved)
        agreed.configuration.passwordProtection.requiresUserPresence = false
        _ = try #require(await agreed.save())
        #expect(try secrets.secret(for: awaySSH) == "ssh")
    }

    @Test func anAwayAddressIsCheckedAndForgottenWithItsPassword() async throws {
        var computer = ComputerConfiguration(host: "studio-mac.local")
        computer.awayHost = fullName
        let awaySSH = SecretKey.sshPassword(for: computer, server: Endpoint(host: fullName, port: 22))
        try secrets.setSecret("ssh", for: awaySSH)
        let editor = editor(computer)
        editor.awayAddress = "not an address"
        #expect(!editor.canSave)
        editor.configuration.tunnel.isEnabled = true
        #expect(editor.canSave, "a tunnel has no use for it, and it is not on screen")
        editor.configuration.tunnel.isEnabled = false
        editor.awayAddress = ""
        #expect(editor.hasChanges)
        #expect(await editor.save()?.awayHost == "")
        #expect(try secrets.secret(for: awaySSH) == nil)
    }

    @Test func deletingAComputerRemovesItsAwaySecrets() throws {
        var computer = ComputerConfiguration(host: "studio-mac.local")
        computer.awayHost = fullName
        let awaySSH = SecretKey.sshPassword(for: computer, server: Endpoint(host: fullName, port: 22))
        try secrets.setSecret("ssh", for: awaySSH)
        secrets.removeAllSecrets(for: computer)
        #expect(try secrets.secret(for: awaySSH) == nil)
    }
}

/// A Keychain that stops storing one kind of secret.
private final class FullStore: SecretStore {
    private let base = InMemorySecretStore()
    private let refused = Mutex<SecretKey.Kind?>(nil)

    func refuses(_ kind: SecretKey.Kind) { refused.withLock { $0 = kind } }
    func secret(for key: SecretKey, access: SecretAccess?) throws -> String? { try base.secret(for: key, access: access) }
    func setSecret(_ secret: String, for key: SecretKey, protection: SecretProtection) throws {
        if refused.withLock({ $0 }) == key.kind { throw SecretStoreError.storeFailure(code: -25299) }
        try base.setSecret(secret, for: key, protection: protection)
    }
    func removeSecret(for key: SecretKey) throws { try base.removeSecret(for: key) }
    func names(of kind: SecretKey.Kind) throws -> [String] { try base.names(of: kind) }
}

@MainActor
@Suite struct NearbyEndpointTests {
    private func library(_ found: [DiscoveredComputer], remoteName: String?) async throws -> (LibraryModel, ComputerConfiguration) {
        let repository = ComputerRepository(container: try ComputerRepository.makeContainer(inMemory: true))
        let computer = ComputerConfiguration(host: address)
        repository.save(computer, now: Date(timeIntervalSince1970: 0))
        repository.recordConnection(id: computer.id, mode: .standard, remoteName: remoteName, at: Date(timeIntervalSince1970: 1))
        let library = LibraryModel(
            repository: repository, secrets: InMemorySecretStore(),
            discovery: SimulatedDiscoveryProvider(computers: found, delay: .milliseconds(1)), clock: SystemClock()
        )
        library.startDiscovery()
        let saved = library
        try await waitUntil { saved.discovered.count + (saved.items.first?.isOnline == true ? 1 : 0) > 0 }
        try await Task.sleep(for: .milliseconds(50))
        return (library, computer)
    }

    private func machine(_ name: String, host: String) -> DiscoveredComputer {
        DiscoveredComputer(name: name, host: host, port: 5900, backendID: BackendID.appleScreenSharing)
    }

    @Test func theMachineWithTheMacsNameIsWhereItSeemsToBe() async throws {
        let (library, computer) = try await library([machine("Kitchen", host: "kitchen.local"), machine("Studio Mac", host: "studio-mac.local")], remoteName: "Studio Mac")
        #expect(library.nearbyEndpoint(of: computer) == Endpoint(host: "studio-mac.local", port: 5900))
        library.stopDiscovery()
    }

    @Test func twoMachinesWithItsNameAreNone() async throws {
        let (library, computer) = try await library([machine("Studio Mac", host: "a.local"), machine("Studio Mac", host: "b.local")], remoteName: "Studio Mac")
        #expect(library.nearbyEndpoint(of: computer) == nil)
        library.stopDiscovery()
    }
}
