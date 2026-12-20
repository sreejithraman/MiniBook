// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopSimulated
import Testing
@testable import MiniBookKit

@Suite struct ComputerKindTests {
    @Test(arguments: [
        ("MacBookAir10,1", .macBook), ("MacBookPro18,3", .macBook), ("MacBook10,1@ECOLOR=225,225,223", .macBook),
        ("Mac14,2", .macBook), ("Mac17,5", .macBook),
        ("iMac21,1", .iMac), ("iMacPro1,1", .iMac), ("Mac16,3", .iMac),
        ("Macmini9,1", .macMini), ("Mac16,10", .macMini),
        ("Mac13,1", .macStudio), ("Mac15,14", .macStudio),
        ("MacPro7,1", .macPro), ("Mac14,8", .macPro),
        // A Mac newer than the list.
        ("Mac99,1", .mac),
    ] as [(String, ComputerKind)])
    func aMacsModelSaysWhichMacItIs(model: String, kind: ComputerKind) {
        #expect(ComputerKind(model: model) == kind)
    }

    // Servers that pretend to be a Mac for the Finder's sake are not one.
    @Test(arguments: ["", "Xserve", "RackMac", "iPhone17,1", "Synology DS920+", "MacSamba", "Macintosh", "MacPro", "MacBookPro", "TimeCapsule8,119"])
    func otherModelsAreNoMac(model: String) {
        #expect(ComputerKind(model: model) == nil)
    }

    @Test func aSessionShowsAMacOrAnOmarchyDesktop() {
        func info(_ desktop: DesktopEnvironment?) -> SessionInfo {
            SessionInfo(backendID: "", mode: .standard, remoteName: "", securityDescription: "", isTunnelled: false, desktopEnvironment: desktop)
        }
        #expect(ComputerKind.shown(by: info(nil), over: BackendID.appleScreenSharing) == .mac)
        #expect(ComputerKind.shown(by: info(.hyprland), over: BackendID.appleScreenSharing) == .omarchy)
        // Plain VNC reaching a Mac says nothing about it.
        #expect(ComputerKind.shown(by: info(nil), over: BackendID.vnc) == nil)
    }

    @Test func learningOnlyThatItIsAMacKeepsWhichMac() {
        #expect(ComputerKind.mac.replacing(.macStudio) == .macStudio)
        #expect(ComputerKind.mac.replacing(nil) == .mac)
        #expect(ComputerKind.mac.replacing(.omarchy) == .mac)
        #expect(ComputerKind.omarchy.replacing(.macStudio) == .omarchy)
        #expect(ComputerKind.macBook.replacing(.macStudio) == .macBook)
    }
}

@MainActor
@Suite struct ComputerKindMemoryTests {
    @Test func aConnectionRecordsTheKindAndANewAddressForgetsIt() throws {
        let repository = ComputerRepository(container: try ComputerRepository.makeContainer(inMemory: true))
        var computer = ComputerConfiguration(name: "Studio", host: "studio.local")
        repository.save(computer, now: Date(timeIntervalSince1970: 0))
        #expect(repository.record(id: computer.id)?.kind == nil)
        repository.setKind(.macStudio, id: computer.id)
        repository.recordConnection(id: computer.id, mode: .standard, kind: .mac, at: Date(timeIntervalSince1970: 10))
        #expect(repository.record(id: computer.id)?.kind == .macStudio)
        repository.recordConnection(id: computer.id, mode: .standard, at: Date(timeIntervalSince1970: 20))
        #expect(repository.record(id: computer.id)?.kind == .macStudio, "a session that shows nothing keeps it")
        repository.recordConnection(id: computer.id, mode: .standard, kind: .omarchy, at: Date(timeIntervalSince1970: 30))
        #expect(repository.record(id: computer.id)?.kind == .omarchy)
        computer.name = "Renamed"
        repository.save(computer, now: Date(timeIntervalSince1970: 40))
        #expect(repository.record(id: computer.id)?.kind == .omarchy)
        computer.host = "other.local"
        repository.save(computer, now: Date(timeIntervalSince1970: 50))
        #expect(repository.record(id: computer.id)?.kind == nil, "another address may be another machine")
    }

    @Test func aMacNearbySaysWhichMacASavedComputerIs() async throws {
        let studio = DiscoveredComputer(name: "Studio", host: "studio.local", port: 5900, backendID: BackendID.appleScreenSharing, kind: .macStudio)
        let laptop = DiscoveredComputer(name: "Jamie’s MacBook Air", host: "jamies-macbook-air.local", port: 5900, backendID: BackendID.appleScreenSharing, kind: .macBook)
        let desktop = DiscoveredComputer(name: "Omarchy", host: "omarchy.local", port: 5900, backendID: BackendID.appleScreenSharing, kind: .macMini)
        let repository = ComputerRepository(container: try ComputerRepository.makeContainer(inMemory: true))
        let library = LibraryModel(
            repository: repository, secrets: InMemorySecretStore(),
            discovery: SimulatedDiscoveryProvider(computers: [studio, laptop, desktop], delay: .milliseconds(5)), clock: FixedClock()
        )
        let saved = ComputerConfiguration(name: "Studio", host: "studio.tail1234.ts.net")
        repository.save(saved, now: Date(timeIntervalSince1970: 0))
        repository.recordConnection(id: saved.id, mode: .standard, kind: .mac, at: Date(timeIntervalSince1970: 1))
        // A session showed this one is an Omarchy desktop: a Mac that goes by its name does not change that.
        let linux = ComputerConfiguration(name: "Omarchy", host: "100.101.102.103")
        repository.save(linux, now: Date(timeIntervalSince1970: 2))
        repository.recordConnection(id: linux.id, mode: .standard, kind: .omarchy, at: Date(timeIntervalSince1970: 3))
        library.reload()
        library.startDiscovery()
        defer { library.stopDiscovery() }

        // A VNC server that only shares a nearby Mac's name stays unknown.
        let server = ComputerConfiguration(name: "Studio", host: "100.101.102.104", backendID: BackendID.vnc)
        repository.save(server, now: Date(timeIntervalSince1970: 4))
        library.reload()
        try await waitUntil { library.items.first { $0.id == saved.id }?.record.kind == .macStudio }
        #expect(library.items.first { $0.id == server.id }?.record.kind == nil)
        #expect(repository.record(id: saved.id)?.kind == .macStudio, "remembered for when it is away")
        #expect(library.items.first { $0.id == linux.id }?.record.kind == .omarchy)
        // A machine saved straight from the list keeps what it said it was.
        try await waitUntil { library.discovered.contains(laptop) }
        let added = library.save(laptop)
        #expect(repository.record(id: added.id)?.kind == .macBook)
    }

    @Test func aSessionLearnsItIsAnOmarchyDesktop() async throws {
        var scenario = fastScenario()
        scenario.desktopEnvironment = .hyprland
        let fixture = try Fixture([scenario])
        fixture.repository.setKind(.macMini, id: fixture.computer.id)
        let model = try await fixture.connectedModel()
        #expect(model.kind == .omarchy)
        #expect(fixture.repository.record(id: fixture.computer.id)?.kind == .omarchy)
        model.disconnect()
    }

    @Test func aSessionThatShowsNothingKeepsWhatWasKnown() async throws {
        let fixture = try Fixture()
        fixture.repository.setKind(.macMini, id: fixture.computer.id)
        let model = try await fixture.connectedModel()
        #expect(model.kind == .macMini)
        #expect(fixture.repository.record(id: fixture.computer.id)?.kind == .macMini)
        model.disconnect()
    }
}
