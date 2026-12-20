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
            configuration: computer, isNew: false, repository: repository, secrets: secrets, clock: SystemClock(), owner: owner, network: network, onSave: {}
        )
    }

    @Test(arguments: [address, "studio-mac"])
    func theFullNameIsOfferedForAnAddressOrShortName(host: String) async {
        let editor = editor(ComputerConfiguration(host: host))
        await editor.lookUpTailscaleName()
        #expect(editor.suggestedFullName == fullName)
        #expect(editor.suggestedAwayName == nil)
        editor.useFullName()
        #expect(editor.address == fullName)
        #expect(editor.suggestedFullName == nil)
    }

    @Test func aNameAtHomeGetsTheTailscaleOneAsItsAwayAddress() async {
        let editor = editor(ComputerConfiguration(host: "studio-mac.local"))
        await editor.lookUpTailscaleName()
        #expect(editor.suggestedFullName == nil)
        #expect(editor.suggestedAwayName == fullName)
        editor.useAwayName()
        #expect(editor.suggestedAwayName == nil)
        let saved = await editor.save()
        #expect(saved?.host == "studio-mac.local")
        #expect(saved?.awayHost == fullName)
    }

    @Test(arguments: [fullName, "192.168.1.40", "studio.example.com", "localhost"])
    func nothingIsOfferedForOtherAddresses(host: String) async {
        let editor = editor(ComputerConfiguration(host: host))
        await editor.lookUpTailscaleName()
        #expect(editor.suggestedFullName == nil)
        #expect(editor.suggestedAwayName == nil)
    }

    @Test func nothingIsAskedWhileTailscaleIsNotConnected() async {
        let editor = editor(ComputerConfiguration(host: address), isConnected: false)
        await editor.lookUpTailscaleName()
        #expect(editor.suggestedFullName == nil)
    }

    @Test func anOfferForAnAddressSinceChangedIsGone() async {
        let editor = editor(ComputerConfiguration(host: address))
        await editor.lookUpTailscaleName()
        editor.address = "100.64.0.9"
        #expect(editor.suggestedFullName == nil)
    }

    @Test func aMacThatProvedItselfKeepsItsPasswordUnderItsFullName() async throws {
        let computer = ComputerConfiguration(host: address, username: "demo")
        try secrets.setSecret("secret", for: .remoteDesktopPassword(for: computer))
        try secrets.setSecret("1", for: .provenIdentity(for: computer))
        try secrets.setSecret("1", for: .encryptedBefore(for: computer))
        let editor = editor(computer)
        await editor.lookUpTailscaleName()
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
        await editor.lookUpTailscaleName()
        editor.useFullName()
        let saved = try #require(await editor.save())
        #expect(try secrets.secret(for: .remoteDesktopPassword(for: saved)) == nil)
    }

    @Test func anotherAddressTypedAfterTheOfferDoesNotTakeThePasswordAlong() async throws {
        let computer = ComputerConfiguration(host: address, username: "demo")
        try secrets.setSecret("secret", for: .remoteDesktopPassword(for: computer))
        try secrets.setSecret("1", for: .provenIdentity(for: computer))
        let editor = editor(computer)
        await editor.lookUpTailscaleName()
        editor.useFullName()
        editor.address = "other.tail1234.ts.net"
        let saved = try #require(await editor.save())
        #expect(try secrets.secret(for: .remoteDesktopPassword(for: saved)) == nil)
        #expect(try secrets.secret(for: .provenIdentity(for: saved)) == nil)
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
