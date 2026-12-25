// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopSimulated
import SwiftData
import Synchronization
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

    @Test(arguments: [
        ("Mac16,10\n", .macMini), ("MacBookPro18,3", .macBook), ("Welcome back.\n  Mac13,1 \n\n", .macStudio), ("Mac99,1\n", .mac),
        // Linux's sysctl, a virtual Mac, and nothing at all.
        ("sysctl: cannot stat /proc/sys/hw/model: No such file or directory\n", nil), ("VirtualMac2,1\n", nil), ("Synology DS920+\n", nil), ("", nil),
    ] as [(String, ComputerKind?)])
    func aMacsAnswerOverSSHSaysWhichMacItIs(output: String, kind: ComputerKind?) {
        #expect(ComputerKind(modelOutput: output) == kind)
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

    @Test func theMachineAtItsAddressSpeaksForItOverOneThatSharesItsName() async throws {
        let namesake = DiscoveredComputer(name: "Studio", host: "other.local", port: 5900, backendID: BackendID.appleScreenSharing, kind: .macBook)
        let atItsAddress = DiscoveredComputer(name: "Office", host: "studio.local", port: 5900, backendID: BackendID.appleScreenSharing, kind: .macStudio)
        let repository = ComputerRepository(container: try ComputerRepository.makeContainer(inMemory: true))
        let saved = ComputerConfiguration(name: "Studio", host: "studio.local")
        repository.save(saved, now: Date(timeIntervalSince1970: 0))
        repository.setKind(.macMini, id: saved.id)
        // Saved under another address: only its name ties it to a machine here, which does not say
        // which Mac a Mac already known to be one is.
        let away = ComputerConfiguration(name: "Studio", host: "studio.tail1234.ts.net")
        repository.save(away, now: Date(timeIntervalSince1970: 1))
        repository.setKind(.macMini, id: away.id)
        let library = LibraryModel(
            repository: repository, secrets: InMemorySecretStore(),
            discovery: SimulatedDiscoveryProvider(computers: [namesake, atItsAddress], delay: .milliseconds(5)), clock: FixedClock()
        )
        library.reload()
        library.startDiscovery()
        defer { library.stopDiscovery() }
        try await waitUntil { library.items.first { $0.id == saved.id }?.record.kind == .macStudio }
        #expect(repository.record(id: saved.id)?.kind == .macStudio)
        #expect(repository.record(id: away.id)?.kind == .macMini)
    }

    /// A session can learn what a computer is while the library is still showing what it knew
    /// before; a Mac nearby that goes by the same name must not undo that.
    @Test func aMacNearbyDoesNotUndoWhatASessionShowed() async throws {
        let namesake = DiscoveredComputer(name: "Studio", host: "studio.local", port: 5900, backendID: BackendID.appleScreenSharing, kind: .macStudio)
        let repository = ComputerRepository(container: try ComputerRepository.makeContainer(inMemory: true))
        let saved = ComputerConfiguration(name: "Studio", host: "studio.tail1234.ts.net")
        repository.save(saved, now: Date(timeIntervalSince1970: 0))
        repository.setKind(.mac, id: saved.id)
        let library = LibraryModel(
            repository: repository, secrets: InMemorySecretStore(),
            discovery: SimulatedDiscoveryProvider(computers: [namesake], delay: .milliseconds(5)), clock: FixedClock()
        )
        library.reload()
        repository.recordConnection(id: saved.id, mode: .standard, kind: .omarchy, at: Date(timeIntervalSince1970: 1))
        library.startDiscovery()
        defer { library.stopDiscovery() }
        try await waitUntil { library.items.first?.record.kind == .omarchy }
        #expect(repository.record(id: saved.id)?.kind == .omarchy)
    }

    /// What a Mac said nearby is kept by every way of saving it, even once it is out of sight.
    @Test func everyWayOfSavingAFoundMacKeepsWhatItIs() async throws {
        let laptop = DiscoveredComputer(name: "Jamie’s MacBook Air", host: "jamies-macbook-air.local", port: 5900, backendID: BackendID.appleScreenSharing, kind: .macBook)
        let repository = ComputerRepository(container: try ComputerRepository.makeContainer(inMemory: true))
        let library = LibraryModel(repository: repository, secrets: InMemorySecretStore(), discovery: SimulatedDiscoveryProvider(computers: []), clock: FixedClock())
        let added = try #require(await library.editor(for: laptop).save())
        #expect(repository.record(id: added.id)?.kind == .macBook)
        library.duplicate(added.id)
        #expect(library.items.map(\.record.kind) == [.macBook, .macBook])

        let moved = library.editor(for: laptop)
        moved.address = "other.local"
        let elsewhere = try #require(await moved.save())
        #expect(repository.record(id: elsewhere.id)?.kind == nil, "another address may be another machine")
    }

    @Test func savingAFoundMacWhileSigningInKeepsWhichMacItIs() async throws {
        var fixture = try Fixture(savePassword: false)
        fixture.backend = RecordingBackend([fastScenario()], id: BackendID.appleScreenSharing)
        fixture.computer = ComputerConfiguration(name: "Kitchen iMac", host: "kitchen-imac.local")
        fixture.kind = .iMac
        let model = fixture.makeModel()
        #expect(model.kind == .iMac)
        model.start()
        try await waitUntil { model.prompts.pending != nil }
        model.prompts.reply(.credentials(username: "demo", password: "demo"), remember: true)
        try await waitUntil { model.phase == .connected }
        #expect(model.kind == .iMac)
        #expect(fixture.repository.record(id: model.computer.id)?.kind == .iMac)
        model.disconnect()
    }

    @Test func applesProtocolShowsAMacAndKeepsWhichMac() async throws {
        var fixture = try Fixture()
        fixture.backend = RecordingBackend([fastScenario()], id: BackendID.appleScreenSharing)
        let first = try await fixture.connectedModel()
        #expect(first.kind == .mac)
        #expect(fixture.repository.record(id: fixture.computer.id)?.kind == .mac)
        first.disconnect()

        fixture.repository.setKind(.macMini, id: fixture.computer.id)
        let second = try await fixture.connectedModel()
        #expect(second.kind == .macMini)
        #expect(fixture.repository.record(id: fixture.computer.id)?.kind == .macMini)
        second.disconnect()
    }

    @Test func theDemoIsAMac() throws {
        var fixture = try Fixture()
        fixture.computer = .demo
        #expect(fixture.makeModel().kind == .mac)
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

/// What the user says a computer is, over what MiniBook learned.
@MainActor
@Suite struct ChosenKindTests {
    private func library(_ repository: ComputerRepository, nearby: [DiscoveredComputer] = []) -> LibraryModel {
        LibraryModel(
            repository: repository, secrets: InMemorySecretStore(),
            discovery: SimulatedDiscoveryProvider(computers: nearby, delay: .milliseconds(5)), clock: FixedClock()
        )
    }

    private func emptyRepository() throws -> ComputerRepository {
        ComputerRepository(container: try ComputerRepository.makeContainer(inMemory: true))
    }

    @Test func aChoiceWinsOverEverythingLearnedAndAutomaticBringsItBack() async throws {
        let repository = try emptyRepository()
        let computer = ComputerConfiguration(name: "Studio", host: "studio.local")
        repository.save(computer, now: Date(timeIntervalSince1970: 0))
        let nearby = DiscoveredComputer(name: "Studio", host: "studio.local", port: 5900, backendID: BackendID.appleScreenSharing, kind: .macStudio)
        let library = library(repository, nearby: [nearby])
        let choosing = try #require(library.editor(for: computer.id))
        #expect(choosing.configuration.chosenKind == nil && choosing.automaticKind == nil)
        choosing.configuration.chosenKind = .omarchy
        #expect(choosing.hasChanges)
        _ = try #require(await choosing.save())

        repository.recordConnection(id: computer.id, mode: .standard, kind: .mac, at: Date(timeIntervalSince1970: 1))
        library.startDiscovery()
        defer { library.stopDiscovery() }
        try await waitUntil { library.items.first?.record.kind == .macStudio }
        #expect(library.items.first?.record.shownKind == .omarchy)
        #expect(try repository.directory().computers.first?.kind == .omarchy, "as widgets, Siri and controls show it")

        let returning = try #require(library.editor(for: computer.id))
        #expect(returning.configuration.chosenKind == .omarchy && returning.automaticKind == .macStudio)
        returning.configuration.chosenKind = nil
        _ = try #require(await returning.save())
        #expect(library.items.first?.record.shownKind == .macStudio)
        #expect(try repository.directory().computers.first?.kind == .macStudio)
    }

    /// Another address may be another machine, so what was learned goes. What the user said stays.
    @Test func aChoiceOutlivesANewAddress() async throws {
        let repository = try emptyRepository()
        let computer = ComputerConfiguration(name: "Studio", host: "studio.local")
        repository.save(computer, now: Date(timeIntervalSince1970: 0))
        repository.setKind(.macStudio, id: computer.id)
        let editor = try #require(library(repository).editor(for: computer.id))
        #expect(editor.automaticKind == .macStudio)
        editor.address = "mini.local"
        #expect(editor.automaticKind == nil, "Automatic promises only what it will show")
        editor.configuration.chosenKind = .macMini
        _ = try #require(await editor.save())
        let record = try #require(repository.record(id: computer.id))
        #expect(record.kind == nil && record.shownKind == .macMini)
    }

    @Test func aNewComputerAndADuplicateKeepTheChoice() async throws {
        let repository = try emptyRepository()
        let library = library(repository)
        let found = DiscoveredComputer(name: "Den", host: "den.local", port: 5900, backendID: BackendID.appleScreenSharing, kind: .macMini)
        let editor = library.editor(for: found)
        #expect(editor.automaticKind == .macMini)
        editor.configuration.chosenKind = .macPro
        let saved = try #require(await editor.save())
        library.duplicate(saved.id)
        #expect(library.items.map(\.record.shownKind) == [.macPro, .macPro])
        #expect(library.items.map(\.record.kind) == [.macMini, .macMini])
        let copyID = try #require(library.items.last?.id)
        let copy = try #require(library.editor(for: copyID))
        copy.configuration.chosenKind = nil
        _ = try #require(await copy.save())
        #expect(library.items.map(\.record.shownKind) == [.macPro, .macMini])
    }

    @Test func eachWindowsEditLeavesTheOthersChoice() async throws {
        let repository = try emptyRepository()
        let computer = ComputerConfiguration(name: "Studio", host: "studio.local")
        repository.save(computer, now: Date(timeIntervalSince1970: 0))
        let library = library(repository)
        let renaming = try #require(library.editor(for: computer.id))
        let choosing = try #require(library.editor(for: computer.id))
        choosing.configuration.chosenKind = .iMac
        _ = try #require(await choosing.save())
        renaming.configuration.name = "Studio Mac"
        _ = try #require(await renaming.save())
        #expect(repository.record(id: computer.id)?.shownKind == .iMac)

        let renamingAgain = try #require(library.editor(for: computer.id))
        let returning = try #require(library.editor(for: computer.id))
        returning.configuration.chosenKind = nil
        _ = try #require(await returning.save())
        renamingAgain.configuration.name = "Studio"
        let saved = try #require(await renamingAgain.save())
        #expect(saved.chosenKind == nil && saved.name == "Studio", "Automatic is a choice too, and not undone")
    }

    /// A library from before there was a choice, on disk: nothing in it changes until one is made,
    /// which is there at the next launch.
    @Test func anExistingLibraryOpensUnchangedAndKeepsAChoice() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ChosenKindTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func launch() throws -> ComputerRepository {
            ComputerRepository(container: try ModelContainer(for: SavedComputer.self, configurations: ModelConfiguration(url: folder.appending(path: "Library.store"))))
        }
        // As 1.1 stored it.
        let id = UUID()
        let stored = Data(#"""
            {"id":"\#(id.uuidString)","name":"Studio","host":"studio.local","backendID":"apple-screen-sharing","username":"alex","mode":"automatic",\
            "quality":"adaptive","display":"fitToDevice","tunnel":{"isEnabled":false,"host":"","port":22,"username":""},"audioEnabled":true,\
            "clipboardEnabled":true,"observeOnly":false,"isDemo":false}
            """#.replacingOccurrences(of: "\\\n", with: "").utf8)
        do {
            let repository = try launch()
            let context = repository.container.mainContext
            let model = SavedComputer(configuration: ComputerConfiguration(id: id, name: "Studio", host: "studio.local"), createdAt: Date(timeIntervalSince1970: 0))
            model.configurationData = stored
            model.kindRaw = "macStudio"
            context.insert(model)
            try context.save()
        }
        do {
            let repository = try launch()
            let record = try #require(repository.record(id: id))
            #expect(record.configuration.name == "Studio" && record.configuration.username == "alex")
            #expect(record.configuration.chosenKind == nil && record.shownKind == .macStudio)
            #expect(try repository.fetchAll().first?.configurationData == stored)
            var configuration = record.configuration
            configuration.chosenKind = .macBook
            repository.save(configuration, now: Date(timeIntervalSince1970: 1))
        }
        let repository = try launch()
        let record = try #require(repository.record(id: id))
        #expect(record.shownKind == .macBook && record.kind == .macStudio)
    }

    /// A kind added by a later version costs neither the computer nor, unless edited, the choice.
    @Test func aChoiceFromALaterVersionIsKept() async throws {
        let repository = try emptyRepository()
        let computer = ComputerConfiguration(name: "Studio", host: "studio.local")
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(computer)) as? [String: Any])
        json["icon"] = "visionPro"
        let later = try JSONDecoder().decode(ComputerConfiguration.self, from: JSONSerialization.data(withJSONObject: json))
        repository.save(later, now: Date())
        repository.setKind(.mac, id: computer.id)
        #expect(repository.record(id: computer.id)?.shownKind == .mac)
        let editor = try #require(library(repository).editor(for: computer.id))
        #expect(!editor.hasChanges)
        editor.configuration.name = "Renamed"
        _ = try #require(await editor.save())
        let kept = try #require(repository.record(id: computer.id))
        let saved = try JSONSerialization.jsonObject(with: JSONEncoder().encode(kept.configuration)) as? [String: Any]
        #expect(saved?["icon"] as? String == "visionPro")
    }

    /// A picture changes no session: a Mac shown as Omarchy still has its Apps page, and an unknown
    /// computer shown as a Mac gets none.
    @Test func aChoiceDoesNotChangeHowASessionWorks() async throws {
        var mac = try Fixture()
        mac.repository.setKind(.macStudio, id: mac.computer.id)
        mac.computer.chosenKind = .omarchy
        mac.repository.save(mac.computer, now: Date(timeIntervalSince1970: 0))
        let model = try await mac.connectedModel()
        #expect(model.shownKind == .omarchy && model.kind == .macStudio)
        #expect(model.showsAppsPage && !model.showsWorkspaceStrip)
        // Nor does it move Remote Login to another menu.
        #expect(model.likelyKind == .macStudio)
        model.disconnect()

        var unknown = try Fixture()
        unknown.computer.chosenKind = .macBook
        unknown.repository.save(unknown.computer, now: Date(timeIntervalSince1970: 0))
        let other = try await unknown.connectedModel()
        #expect(other.shownKind == .macBook && other.kind == nil && !other.showsAppsPage)
        #expect(unknown.repository.record(id: unknown.computer.id)?.kind == nil)
        other.disconnect()
    }

    /// iPad: one window shows the session while another edits its computer.
    @Test func anOpenSessionShowsAChoiceSavedInAnotherWindow() async throws {
        let environment = await AppEnvironment.make(arguments: ["-MiniBookUITestMode"], pasteboard: InMemoryPasteboard())
        let item = try #require(environment.library.items.first)
        let session = environment.sessions.open(item.configuration)
        defer { session.disconnect() }
        let learned = session.kind
        #expect(learned == .macStudio && session.shownKind == learned)
        for choice in [ComputerKind.iMac, nil] {
            let editor = try #require(environment.library.editor(for: item.id))
            editor.configuration.chosenKind = choice
            _ = try #require(await editor.save())
            #expect(session.shownKind == choice ?? learned && session.kind == learned)
        }
    }
}

/// Which Mac it is, asked over SSH once someone has signed in for its files or apps.
@MainActor
@Suite(.timeLimit(.minutes(10))) struct ModelOverSSHTests {
    private struct Refused: Error {}

    private final class Asked: Sendable {
        private let count = Mutex(0)
        var times: Int { count.withLock { $0 } }
        func note() { count.withLock { $0 += 1 } }
    }

    /// A session with a Mac away from its network: all that is known is that it is one.
    private func fixture(kind: ComputerKind? = .mac, asked: Asked = Asked(), answer: @escaping @Sendable () async throws -> String) throws -> (Fixture, ScriptedSSHConnector) {
        var fixture = try Fixture()
        fixture.repository.setKind(kind, id: fixture.computer.id)
        var server = ScriptedSSHConnector.Server()
        server.shell = { command in
            guard command == ComputerKind.modelCommand else { return Data() }
            asked.note()
            return Data(try await answer().utf8)
        }
        let connector = ScriptedSSHConnector(server)
        fixture.ssh = SSHServices(connector: connector, hostKeys: InMemoryKnownHostsStore(), keys: SSHKeyStore(secrets: fixture.secrets))
        return (fixture, connector)
    }

    private func signIn(_ fixture: Fixture) async throws -> SessionModel {
        let model = try await fixture.connectedModel()
        model.files.setBuiltIn(nil)
        model.files.signIn()
        try await waitUntil {
            if model.prompts.pending != nil { model.prompts.reply(.trustHostKey(remember: true)) }
            return model.files.isSignedIn
        }
        return model
    }

    @Test func signingInSaysWhichMacItIs() async throws {
        let asked = Asked()
        let (fixture, _) = try fixture(asked: asked) { "Mac16,10\n" }
        var published: [ComputerKind?] = []
        fixture.repository.onChange { published.append(try? fixture.repository.directory().computers.first?.kind) }
        let first = try await signIn(fixture)
        await first.modelLookup?.value
        #expect(first.kind == .macMini && first.shownKind == .macMini && first.showsAppsPage)
        #expect(fixture.repository.record(id: fixture.computer.id)?.kind == .macMini)
        #expect(published.last == .macMini, "widgets are told")
        first.disconnect()
        let second = try await signIn(fixture)
        #expect(second.modelLookup == nil && asked.times == 1, "known now, and not asked again")
        second.disconnect()
    }

    /// Learned behind a choice, for when it is given up.
    @Test func aChoiceStaysOverWhatIsLearned() async throws {
        var (fixture, _) = try fixture { "Mac16,10\n" }
        fixture.computer.chosenKind = .macPro
        fixture.repository.save(fixture.computer, now: Date(timeIntervalSince1970: 0))
        let model = try await signIn(fixture)
        await model.modelLookup?.value
        let record = try #require(fixture.repository.record(id: fixture.computer.id))
        #expect(record.kind == .macMini && record.shownKind == .macPro && model.shownKind == .macPro)
        model.disconnect()
    }

    /// Nothing signs in, or asks anyone, only to find out.
    @Test func nothingIsAskedWithoutASignIn() async throws {
        let asked = Asked()
        let (fixture, connector) = try fixture(asked: asked) { "Mac16,10\n" }
        let model = try await fixture.connectedModel()
        try await Task.sleep(for: .milliseconds(100))
        #expect(model.modelLookup == nil && asked.times == 0 && connector.logins.isEmpty && model.prompts.pending == nil)
        model.disconnect()
    }

    @Test(arguments: [nil, "", "sysctl: unknown oid 'hw.model'\n", "Standard PC (Q35 + ICH9, 2009)\n"])
    func aFailureSaysNothingAndLeavesWhatIsKnown(answer: String?) async throws {
        let (fixture, _) = try fixture {
            guard let answer else { throw Refused() }
            return answer
        }
        let model = try await signIn(fixture)
        await model.modelLookup?.value
        #expect(model.kind == .mac && fixture.repository.record(id: fixture.computer.id)?.kind == .mac)
        #expect(model.banner == nil && model.phase == .connected && model.files.isSignedIn)
        model.disconnect()
    }

    @Test(arguments: [nil, .omarchy, .macStudio] as [ComputerKind?])
    func onlyAMacOfUnknownModelIsAsked(kind: ComputerKind?) async throws {
        let asked = Asked()
        let (fixture, _) = try fixture(kind: kind, asked: asked) { "Mac16,10\n" }
        let model = try await signIn(fixture)
        #expect(model.modelLookup == nil && asked.times == 0)
        #expect(fixture.repository.record(id: fixture.computer.id)?.kind == kind)
        model.disconnect()
    }

    /// Behind another port may be another machine than the one that answers SSH at the address.
    @Test func aMacOnAnotherPortIsNotAsked() async throws {
        let asked = Asked()
        var (fixture, _) = try fixture(asked: asked) { "Mac16,10\n" }
        fixture.computer.port = 5901
        fixture.repository.save(fixture.computer, now: Date(timeIntervalSince1970: 0))
        fixture.repository.setKind(.mac, id: fixture.computer.id)
        try fixture.secrets.setSecret("demo", for: .remoteDesktopPassword(for: fixture.computer))
        let model = try await signIn(fixture)
        #expect(model.modelLookup == nil && asked.times == 0 && model.kind == .mac)
        model.disconnect()
    }

    /// The answer is of the Mac at the address the session is with.
    @Test func aComputerMovedWhileItsMacIsAskedLearnsNothing() async throws {
        let asked = Asked()
        let answer = AsyncStream<Void>.makeStream()
        let (fixture, _) = try fixture(asked: asked) {
            for await _ in answer.stream {}
            return "Mac16,10\n"
        }
        let model = try await signIn(fixture)
        try await waitUntil { asked.times == 1 }
        var moved = fixture.computer
        moved.host = "moved.local"
        fixture.repository.save(moved, now: Date(timeIntervalSince1970: 1))
        answer.continuation.finish()
        await model.modelLookup?.value
        #expect(fixture.repository.record(id: moved.id)?.kind == nil && model.kind == .mac)
        model.disconnect()
    }
}
