// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopSimulated
import Testing
@testable import MiniBookKit

@Suite struct ComputerNameTests {
    @Test(arguments: [
        ("  Studio Mac \n", "Studio Mac"),
        ("Studio\tMac\u{2028}2", "Studio Mac 2"),
        ("Studio\u{0}\u{1B} Mac", "Studio Mac"),
        ("\u{202E}Studio\u{2066} Mac\u{2069}\u{200F}", "Studio Mac"),
        ("Stu\u{200B}dio\u{3164}", "Studio"),
        ("Renés Mac", "Renés Mac"),
        ("书房的 Mac", "书房的 Mac"),
        ("👩‍💻", "👩‍💻"),
    ])
    func aNameFromTheNetworkIsCleaned(name: String, shown: String) {
        #expect(ComputerName.cleaned(name) == shown)
    }

    @Test(arguments: [nil, "", " \n", "\u{202E}\u{200B}", "---", "\u{301}\u{301}", "\u{2800}", "localhost", "Localhost.localdomain"])
    func aNameThatSaysNothingIsNone(name: String?) {
        #expect(ComputerName.cleaned(name) == nil)
        #expect(ComputerConfiguration(host: "10.0.0.5").name(learned: name) == "10.0.0.5")
    }

    @Test func aLongNameIsCut() {
        #expect(ComputerName.cleaned(String(repeating: "a", count: 5000)) == String(repeating: "a", count: 64))
        let marked = "Studio " + "a" + String(repeating: "\u{301}", count: 5000)
        #expect(ComputerName.cleaned(marked) == "Studio")
    }

    @Test func aTypedNameWins() {
        #expect(ComputerConfiguration(name: "Desk", host: "10.0.0.5").name(learned: "Studio Mac") == "Desk")
        #expect(ComputerConfiguration(name: "  ", host: "10.0.0.5").name(learned: "Studio Mac") == "Studio Mac")
    }

    private func shown(_ computers: [(ComputerConfiguration, String?)]) -> [String] { ComputerName.shown(for: computers) }

    @Test func computersWithTheSameNameShowTheirAddresses() {
        #expect(shown([
            (ComputerConfiguration(host: "10.0.0.5"), "omarchy"),
            (ComputerConfiguration(host: "10.0.0.6", port: 5901), "Omar\u{200D}chy"),
            (ComputerConfiguration(host: "10.0.0.7"), "Studio Mac"),
        ]) == ["omarchy (10.0.0.5)", "Omar\u{200D}chy (10.0.0.6:5901)", "Studio Mac"])
    }

    @Test func aTypedNameStaysAsItIsBesideTheSameLearnedOne() {
        #expect(shown([
            (ComputerConfiguration(name: "Studio Mac", host: "10.0.0.5"), nil),
            (ComputerConfiguration(host: "10.0.0.6"), "Studio Mac"),
        ]) == ["Studio Mac", "Studio Mac (10.0.0.6)"])
    }

    @Test func accountsOnOneComputerAreNumberedAndNotNamed() {
        #expect(shown([
            (ComputerConfiguration(host: "10.0.0.5", username: "alex"), "Studio Mac"),
            (ComputerConfiguration(host: "10.0.0.5", username: "sam"), "Studio Mac"),
            (ComputerConfiguration(host: "10.0.0.5", username: "kim"), "Studio Mac"),
        ]) == ["Studio Mac (10.0.0.5)", "Studio Mac (10.0.0.5) 2", "Studio Mac (10.0.0.5) 3"])
    }

    /// A computer can call itself what another one is shown as.
    @Test func aNameWithAnAddressInItIsToldFromTheComputerThere() {
        let first = (ComputerConfiguration(host: "a.local"), "Studio"), second = (ComputerConfiguration(host: "b.local"), "Studio")
        let posing = (ComputerConfiguration(host: "c.local"), "STUDIO (a.local)")
        #expect(shown([first, second, posing]) == ["Studio (a.local)", "Studio (b.local)", "STUDIO (a.local) (c.local)"])
        #expect(shown([posing, second, first]) == ["STUDIO (a.local) (c.local)", "Studio (b.local)", "Studio (a.local)"])
    }

    @Test func portsOfAComputerCalledByItsAddressAreToldApart() {
        #expect(shown([
            (ComputerConfiguration(host: "studio.local"), "studio.local"),
            (ComputerConfiguration(host: "studio.local", port: 5901), "studio.local"),
        ]) == ["studio.local", "studio.local:5901"])
    }

    @Test func aTypedNameStaysAsItIsWhateverTheOthersAreShownAs() {
        #expect(shown([
            (ComputerConfiguration(host: "a.local"), "Studio"),
            (ComputerConfiguration(host: "b.local"), "Studio"),
            (ComputerConfiguration(name: "Stúdio (A.local)", host: "d.local"), nil),
            (ComputerConfiguration(name: "Studio (a.local) 2", host: "e.local"), nil),
            (ComputerConfiguration(name: "Studio (a.local) 2", host: "f.local"), nil),
        ]) == ["Studio (a.local) 3", "Studio (b.local)", "Stúdio (A.local)", "Studio (a.local) 2", "Studio (a.local) 2"])
    }

    @Test(arguments: [
        "Studio Mac (10.0.0.5)", "Studio Mac (10.0.0.5:5901) 3", "Now at 10.0.0.5", "Desk (desk.example.com)", "Desk （desk.local） 2",
    ])
    func aNameWithAnAddressInItShowsItsOwn(name: String) {
        #expect(shown([
            (ComputerConfiguration(name: "Studio Mac", host: "10.0.0.5"), nil), (ComputerConfiguration(host: "10.0.0.66"), name),
        ]) == ["Studio Mac", "\(name) (10.0.0.66)"])
    }

    @Test(arguments: ["Alex’s MacBook Pro (2)", "omarchy (wayshare)", "Studio v1.2", "Studio (10.0.0.66)"])
    func aNameWithoutAnotherAddressStaysAsItIs(name: String) {
        #expect(shown([(ComputerConfiguration(name: "Desk", host: "10.0.0.5"), nil), (ComputerConfiguration(host: "10.0.0.66"), name)]) == ["Desk", name])
    }

    /// They get their addresses, and no number: addresses that differ by a dash are two.
    @Test func namesThatDifferByDashesSpacesOrApostrophesShowTheirAddresses() {
        #expect(shown([
            (ComputerConfiguration(host: "mac-a.local"), "Jamie’s MacBook Air"),
            (ComputerConfiguration(host: "maca.local"), "Jamie's MacBook-Air"),
            (ComputerConfiguration(host: "b.local"), "Jamies\u{FFFC}MacBookAir"),
        ]) == ["Jamie’s MacBook Air (mac-a.local)", "Jamie's MacBook-Air (maca.local)", "JamiesMacBookAir (b.local)"])
    }

    @Test func anAddressIsShownWithoutWhatCannotBeSeen() {
        let turned = ComputerConfiguration(host: "\u{202E}lacol\u{200B}.oiduts")
        #expect(shown([(turned, nil), (ComputerConfiguration(host: "a.local"), "Studio"), (turned, "Studio")])
            == ["\u{FFFD}lacol\u{FFFD}.oiduts", "Studio (a.local)", "Studio (\u{FFFD}lacol\u{FFFD}.oiduts)"])
        #expect(turned.host == "\u{202E}lacol\u{200B}.oiduts", "it still connects to the address as it is")
        #expect(shown([(ComputerConfiguration(host: String(repeating: "a", count: 5000)), nil)])[0].count <= 254)
    }

    @Test func aComputerCannotPassForAnothersAddress() {
        #expect(shown([
            (ComputerConfiguration(host: "10.0.0.5"), nil),
            (ComputerConfiguration(host: "10.0.0.6"), "10.0.0.5"),
        ]) == ["10.0.0.5", "10.0.0.5 (10.0.0.6)"])
    }
}

@MainActor
@Suite struct LearnedNameTests {
    private let repository: ComputerRepository
    private let secrets = InMemorySecretStore()

    init() throws {
        repository = ComputerRepository(container: try ComputerRepository.makeContainer(inMemory: true))
    }

    private func library(nearby: [DiscoveredComputer] = []) -> LibraryModel {
        LibraryModel(
            repository: repository, secrets: secrets, discovery: SimulatedDiscoveryProvider(computers: nearby, delay: .milliseconds(5)), clock: FixedClock()
        )
    }

    private func save(_ computer: ComputerConfiguration, learned: String? = nil, at time: TimeInterval = 0, in other: ComputerRepository? = nil) {
        (other ?? repository).save(computer, now: Date(timeIntervalSince1970: time))
        if let learned { connect(computer, name: learned, in: other) }
    }

    private func connect(_ computer: ComputerConfiguration, name: String?, in other: ComputerRepository? = nil) {
        (other ?? repository).recordConnection(id: computer.id, mode: .standard, remoteName: name, at: Date(timeIntervalSince1970: 100))
    }

    @Test func theListFollowsWhatTheComputerSays() {
        let computer = ComputerConfiguration(host: "10.0.0.5")
        save(computer)
        let library = library()
        #expect(library.items.map(\.name) == ["10.0.0.5"])
        for (said, shown) in [("Studio Mac", "Studio Mac"), (nil, "Studio Mac"), ("\u{202E}", "Studio Mac"), ("Attic Mac", "Attic Mac")] {
            connect(computer, name: said)
            library.reload()
            #expect(library.items.map(\.name) == [shown])
        }
        #expect(repository.record(id: computer.id)?.configuration == computer, "the learned name is no part of the settings")
    }

    @Test func clearingATypedNameGoesBackToTheLearnedOne() async throws {
        let computer = ComputerConfiguration(host: "10.0.0.5")
        save(computer, learned: "Studio Mac")
        let library = library()
        let naming = try #require(library.editor(for: computer.id))
        #expect(naming.configuration.name.isEmpty && naming.namePlaceholder == "Studio Mac" && naming.savedName == "Studio Mac")
        #expect(!naming.hasChanges)
        naming.configuration.name = "Desk"
        await naming.save()
        #expect(library.items.map(\.name) == ["Desk"])
        connect(computer, name: "Attic Mac")
        let clearing = try #require(library.editor(for: computer.id))
        clearing.configuration.name = ""
        await clearing.save()
        #expect(library.items.map(\.name) == ["Attic Mac"])
    }

    @Test func anotherAddressIsNotCalledByTheFormerName() async throws {
        let computer = ComputerConfiguration(host: "10.0.0.5")
        save(computer, learned: "Studio Mac")
        let library = library()
        let editor = try #require(library.editor(for: computer.id))
        editor.address = "10.0.0.6"
        #expect(editor.namePlaceholder == "10.0.0.6")
        await editor.save()
        #expect(library.items.map(\.name) == ["10.0.0.6"])
    }

    @Test func aCopyIsNamedAfterTheLearnedName() {
        let computer = ComputerConfiguration(host: "10.0.0.5")
        save(computer, learned: "Studio Mac")
        let library = library()
        library.duplicate(computer.id)
        #expect(library.items.map(\.name) == ["Studio Mac", "Studio Mac Copy"])
    }

    @Test func aNameAdvertisedAtTheAddressServesUntilTheComputerGivesItsOwn() async throws {
        let computer = ComputerConfiguration(host: "studio.local")
        save(computer)
        let library = library(nearby: [
            DiscoveredComputer(name: "Studio\u{202E} Mac", host: "studio.local", port: 5900, backendID: BackendID.appleScreenSharing),
        ])
        library.startDiscovery()
        defer { library.stopDiscovery() }
        try await waitUntil { library.items.first?.isOnline == true }
        #expect(library.items.map(\.name) == ["Studio Mac"])
        connect(computer, name: "Alex’s Mac")
        library.reload()
        #expect(library.items.map(\.name) == ["Alex’s Mac"])
    }

    private static let nearby = DiscoveredComputer(name: "Studio Mac", host: "studio.local", port: 5900, backendID: BackendID.appleScreenSharing)

    @Test func aComputerAddedFromNearbyIsCalledWhatItAdvertisesUntilNamed() async throws {
        let library = library()
        let adding = library.editor(for: Self.nearby)
        #expect(adding.configuration.name.isEmpty && adding.namePlaceholder == "Studio Mac")
        let added = try #require(await adding.save())
        #expect(added.name.isEmpty && library.items.map(\.name) == ["Studio Mac"])

        let naming = try #require(library.editor(for: added.id))
        naming.configuration.name = "Desk"
        await naming.save()
        #expect(library.items.map(\.name) == ["Desk"])
        connect(added, name: "Attic Mac")
        library.reload()
        #expect(library.items.map(\.name) == ["Desk"])

        let clearing = try #require(library.editor(for: added.id))
        #expect(clearing.namePlaceholder == "Attic Mac")
        clearing.configuration.name = ""
        await clearing.save()
        #expect(library.items.map(\.name) == ["Attic Mac"])
        connect(added, name: "Workshop Mac")
        library.reload()
        #expect(library.items.map(\.name) == ["Workshop Mac"])
    }

    @Test func aNameTypedWhileAddingFromNearbyIsKept() async throws {
        let library = library()
        let editor = library.editor(for: Self.nearby)
        editor.configuration.name = "Desk"
        await editor.save()
        #expect(library.items.map(\.name) == ["Desk"])
    }

    @Test func addingFromNearbyUnderAnotherAddressTakesNoName() async throws {
        let library = library()
        let editor = library.editor(for: Self.nearby)
        editor.address = "10.0.0.6"
        #expect(editor.namePlaceholder == "10.0.0.6")
        await editor.save()
        #expect(library.items.map(\.name) == ["10.0.0.6"])
    }

    @Test func aNameSavedFromNearbyBeforeStaysAsItIs() {
        let computer = ComputerConfiguration(name: "Studio Mac", host: "studio.local")
        save(computer, learned: "Attic Mac")
        #expect(library().items.map(\.name) == ["Studio Mac"])
    }

    @Test func aRenameNearbyIsFollowedUntilTheComputerGivesItsOwnName() {
        let mac = library().save(Self.nearby)
        func advertises(_ name: String) -> String {
            repository.learnName(name, id: mac.id)
            return repository.shownName(of: mac)
        }
        #expect(advertises("Attic Mac") == "Attic Mac")
        #expect(advertises("\u{202E}") == "Attic Mac")
        // Not every computer says what it is called.
        connect(mac, name: nil)
        #expect(advertises("Kitchen Mac") == "Kitchen Mac")
        connect(mac, name: "Workshop Mac")
        #expect(advertises("Studio Mac") == "Workshop Mac")
    }

    @Test func anAdvertisedNameHidesNoOtherComputerNearby() async throws {
        let computer = ComputerConfiguration(host: "studio.local")
        save(computer)
        repository.learnName("Attic Mac", id: computer.id)
        let library = library(nearby: [DiscoveredComputer(name: "Attic Mac", host: "attic.local", port: 5900, backendID: BackendID.appleScreenSharing)])
        library.startDiscovery()
        defer { library.stopDiscovery() }
        try await waitUntil { !library.discovered.isEmpty }
        #expect(library.items.map(\.isOnline) == [false])
        #expect(library.nearbyEndpoint(of: computer) == nil)
    }

    /// Where it is, isn't what it is called.
    @Test func theAddressOfOneWithoutANameHidesNoOtherComputer() async throws {
        let computer = ComputerConfiguration(name: "Desk Local", host: "10.0.0.5")
        save(computer)
        let library = library(nearby: BonjourMapping.computers(
            [BonjourService(name: "---", type: "_rfb._tcp", domain: "local."): BonjourAddress(host: "desk.local", port: 5900)],
            backendID: BackendID.appleScreenSharing
        ))
        library.startDiscovery()
        defer { library.stopDiscovery() }
        try await waitUntil { !library.discovered.isEmpty }
        #expect(library.items.map(\.isOnline) == [false])
    }

    @Test func theDeleteQuestionFollowsTheNumbers() throws {
        let computers = (0..<3).map { _ in ComputerConfiguration(host: "10.0.0.5") }
        for (index, computer) in computers.enumerated() { save(computer, learned: "Studio Mac", at: TimeInterval(index)) }
        let library = library()
        let editor = try #require(library.editor(for: computers[2].id))
        #expect(editor.savedName == "Studio Mac (10.0.0.5) 3")
        library.delete(computers[0].id)
        #expect(editor.savedName == "Studio Mac (10.0.0.5) 2")
    }

    @Test func copiesOfComputersWithTheSameNameAreToldApart() {
        let first = ComputerConfiguration(host: "a.local"), second = ComputerConfiguration(host: "b.local")
        save(first, learned: "Studio")
        save(second, learned: "Studio", at: 1)
        let library = library()
        library.duplicate(first.id)
        library.duplicate(second.id)
        #expect(Set(library.items.map(\.name)) == ["Studio (a.local)", "Studio (b.local)", "Studio (a.local) Copy", "Studio (b.local) Copy"])
    }

    /// Nearby shows the address of one whose name can't be shown.
    @Test func anAddressNearbyIsNotTakenForAName() async throws {
        var computer = ComputerConfiguration(host: "studio.example.com")
        computer.awayHost = "studio.local"
        save(computer)
        let library = library(nearby: BonjourMapping.computers(
            [BonjourService(name: "---", type: "_rfb._tcp", domain: "local."): BonjourAddress(host: "studio.local", port: 5900)],
            backendID: BackendID.appleScreenSharing
        ))
        library.startDiscovery()
        defer { library.stopDiscovery() }
        try await waitUntil { library.items.first?.isOnline == true }
        #expect(library.items.map(\.name) == ["studio.example.com"])
    }

    @Test func anotherAddressKeepsNoNameAndAFailedSaveKeepsThemAll() throws {
        var computer = ComputerConfiguration(host: "studio.local")
        save(computer)
        repository.learnName("Studio Mac", id: computer.id)
        computer.host = "attic.local"
        repository.commit = { _ in throw CocoaError(.fileWriteOutOfSpace) }
        #expect(throws: CocoaError.self) { try repository.saveOrUndo(computer, in: repository.saved(id: computer.id)?.computer, now: .now) }
        #expect(library().items.map(\.name) == ["Studio Mac"])
        repository.commit = { try $0.save() }
        repository.save(computer, now: .now)
        #expect(library().items.map(\.name) == ["attic.local"])
        connect(computer, name: nil)
        #expect(library().items.map(\.name) == ["attic.local"])
    }

    @Test func onePortOfAHostIsToldFromAnother() {
        save(ComputerConfiguration(host: "10.0.0.5"), learned: "omarchy")
        save(ComputerConfiguration(host: "10.0.0.5", port: 5901), learned: "omarchy", at: 1)
        #expect(library().items.map(\.name) == ["omarchy (10.0.0.5)", "omarchy (10.0.0.5:5901)"])
    }

    @Test func aNameNearbyDoesNotNameAComputerAtAnotherAddress() async throws {
        save(ComputerConfiguration(host: "studio.example.com"))
        let library = library(nearby: [
            DiscoveredComputer(name: "Someone’s Studio", host: "studio.local", port: 5900, backendID: BackendID.appleScreenSharing),
        ])
        library.startDiscovery()
        defer { library.stopDiscovery() }
        try await waitUntil { library.items.first?.isOnline == true }
        #expect(library.items.map(\.name) == ["studio.example.com"])
    }

    @Test func widgetsSiriAndSearchUseTheNamesInTheList() throws {
        let first = ComputerConfiguration(host: "10.0.0.5"), second = ComputerConfiguration(host: "10.0.0.6")
        save(first, learned: "omarchy")
        save(second, learned: "omarchy", at: 1)
        let directory = try repository.directory()
        #expect(directory.computers.map(\.name) == ["omarchy (10.0.0.5)", "omarchy (10.0.0.6)"])
        #expect(directory.computers.map(\.name) == library().items.map(\.name))
        #expect(directory.computers(matching: "0.6").map(\.id) == [second.id])
        #expect(repository.shownName(of: second) == "omarchy (10.0.0.6)")
    }

    @Test func computersAddedAtOnceSortByTheNamesShown() {
        save(ComputerConfiguration(host: "a.local"), learned: "Workshop")
        save(ComputerConfiguration(host: "b.local"), learned: "Attic")
        #expect(library().items.map(\.name) == ["Attic", "Workshop"])
    }

    @Test func passwordsStayWithTheComputerAsItsNameChanges() throws {
        let computer = ComputerConfiguration(host: "10.0.0.5", username: "alex")
        save(computer)
        try secrets.setSecret("pw", for: .remoteDesktopPassword(for: computer))
        connect(computer, name: "Studio Mac")
        let saved = try #require(repository.record(id: computer.id)?.configuration)
        #expect(try secrets.secret(for: .remoteDesktopPassword(for: saved)) == "pw")
        #expect(library().editor(for: computer.id)?.password == "pw")
        // Another computer that says the same name gets none of it.
        let other = ComputerConfiguration(host: "10.0.0.6", username: "alex")
        save(other, learned: "Studio Mac")
        #expect(library().editor(for: other.id)?.password == "")
    }

    private func fixture(saying name: String, backendID: String = SimulatedBackend.backendID) throws -> Fixture {
        var scenario = fastScenario()
        scenario.remoteName = name
        // TailRemote has no account to ask for.
        if backendID == BackendID.tailRemote { scenario.account = nil }
        var fixture = try Fixture([scenario])
        fixture.backend = RecordingBackend([scenario], id: backendID)
        fixture.computer.name = ""
        fixture.repository.save(fixture.computer, now: Date(timeIntervalSince1970: 0))
        return fixture
    }

    @Test func aSessionTakesTheNameAsItConnects() async throws {
        let fixture = try fixture(saying: "Studio\u{202E} Mac")
        let model = fixture.makeModel()
        #expect(model.title == "test.local" && model.prompts.computerName == "test.local")
        model.start()
        try await waitUntil { model.phase == .connected }
        #expect(model.title == "Studio Mac" && model.prompts.computerName == "Studio Mac")
        #expect(model.computer.name.isEmpty)
        model.disconnect()
        let next = fixture.makeModel()
        #expect(next.title == "Studio Mac" && next.prompts.computerName == "Studio Mac")
    }

    /// Connected to straight from Nearby, and saved from the sign-in sheet.
    @Test func aSessionFromNearbyShowsAndSavesTheNameLearned() async throws {
        var fixture = try fixture(saying: "Attic Mac")
        fixture.repository.delete(id: fixture.computer.id)
        fixture.computer = library().unsavedConfiguration(for: Self.nearby)
        fixture.advertisedName = Self.nearby.name
        let model = fixture.makeModel()
        #expect(model.title == "Studio Mac")
        model.start()
        try await waitUntil { model.prompts.pending != nil }
        #expect(model.prompts.computerName == "Studio Mac (studio.local)")
        model.prompts.reply(.credentials(username: "demo", password: "demo"), remember: true)
        try await waitUntil { model.phase == .connected }
        #expect(model.title == "Attic Mac" && model.prompts.computerName == "Attic Mac")
        let record = try #require(fixture.repository.record(id: fixture.computer.id))
        #expect(record.configuration.name.isEmpty && record.remoteName == "Attic Mac")
        model.disconnect()
    }

    /// Which computer is meant is clear from a name it gave when connected, unless another one could be meant too.
    @Test(arguments: [
        ("test.local", nil, "test.local:5901", nil), ("Attic Mac", nil, "Attic Mac", nil), ("Attic Mac", "Kitchen Mac", "Attic Mac", nil),
        (nil, "Attic Mac", "Attic Mac", "test.local:5901"), ("localhost", "Attic Mac", "Attic Mac", "test.local:5901"),
        ("Studio-Mac", nil, "Studio-Mac", "test.local:5901"), ("At other.local", nil, "At other.local", "test.local:5901"),
        (nil, nil, "test.local:5901", nil),
    ] as [(String?, String?, String, String?)])
    func aQuestionHasTheAddressWhereItIsNeeded(given: String?, advertised: String?, name: String, address: String?) throws {
        var fixture = try fixture(saying: "")
        fixture.computer.port = 5901
        fixture.repository.save(fixture.computer, now: Date(timeIntervalSince1970: 0))
        connect(fixture.computer, name: nil, in: fixture.repository)
        // As an older version kept it, whatever it is.
        try fixture.repository.fetchAll().first?.remoteName = given
        if let advertised { fixture.repository.learnName(advertised, id: fixture.computer.id) }
        save(ComputerConfiguration(host: "other.local"), learned: "Studio Mac", in: fixture.repository)
        let model = fixture.makeModel()
        #expect(model.asked == AskedComputer(name: name, address: address))
        #expect(model.prompts.asked == model.asked)
        #expect(model.prompts.computerName == address.map { "\(name) (\($0))" } ?? name)
    }

    @Test func anotherAddressIsAFirstContact() throws {
        var fixture = try fixture(saying: "")
        connect(fixture.computer, name: "Attic Mac", in: fixture.repository)
        fixture.computer.host = "10.0.0.6"
        fixture.repository.save(fixture.computer, now: Date(timeIntervalSince1970: 0))
        fixture.repository.learnName("Attic Mac", id: fixture.computer.id)
        #expect(fixture.makeModel().asked == AskedComputer(name: "Attic Mac", address: "10.0.0.6"))
    }

    /// Another window, or a look around the network, can change what the others are called.
    @Test func aQuestionFollowsTheOtherComputersDuringASession() async throws {
        let fixture = try fixture(saying: "Studio Mac")
        let other = ComputerConfiguration(host: "other.local")
        save(other, in: fixture.repository)
        let model = try await fixture.connectedModel()
        for (name, address) in [("Attic Mac", nil), ("Studio Mac", "test.local"), ("Kitchen Mac", nil)] as [(String, String?)] {
            fixture.repository.learnName(name, id: other.id)
            #expect(model.asked == AskedComputer(name: "Studio Mac", address: address), "beside \(name)")
            #expect(model.prompts.asked == model.asked && model.title == "Studio Mac")
        }
        model.disconnect()
    }

    @Test func aTunnelsQuestionShowsTheComputersAddressOnce() throws {
        let fixture = try fixture(saying: "")
        let model = fixture.makeModel()
        #expect(model.prompts.tunnelEnd(through: "TEST.local") == nil)
        #expect(model.prompts.tunnelEnd(through: "gateway.local") == AskedComputer(name: "test.local"))
        fixture.repository.learnName("Studio Mac", id: fixture.computer.id)
        let named = fixture.makeModel()
        #expect(named.prompts.tunnelEnd(through: "test.local") == AskedComputer(name: "Studio Mac"))
        #expect(named.prompts.tunnelEnd(through: "gateway.local") == AskedComputer(name: "Studio Mac", address: "test.local"))
    }

    /// The server's address doesn't say which of two desktops on it.
    @Test func aTunnelsQuestionShowsAnUnusualPort() throws {
        var fixture = try fixture(saying: "")
        fixture.computer.port = 5901
        fixture.repository.save(fixture.computer, now: Date(timeIntervalSince1970: 0))
        fixture.repository.learnName("Studio Mac", id: fixture.computer.id)
        let model = fixture.makeModel()
        #expect(model.prompts.tunnelEnd(through: "test.local") == AskedComputer(name: "Studio Mac", address: "test.local:5901"))
    }

    @Test func aLabelStartsWithTheWordsShown() {
        #expect(AskedComputer(name: "Studio Mac").label("Unlock") == "Unlock")
        #expect(AskedComputer(name: "Studio Mac", address: "10.0.0.6").label("Unlock") == "Unlock, Studio Mac (10.0.0.6)")
    }

    @Test func aLongNameMakesRoomForTheAddress() {
        let asked = AskedComputer(name: "Engineering Department Workstation Number Four", address: "engineering-workstation-4.studio.example.com:5901")
        #expect(asked.text == "Engineering Department Workstat… (engineering-workstation-4.studio.example.com:5901)")
    }

    @Test func theOwnerIsAskedWithTheAddressWhereItIsNeeded() async throws {
        let owner = CountingOwner()
        var computer = ComputerConfiguration(host: "10.0.0.5", username: "alex")
        computer.passwordProtection.requiresUserPresence = true
        save(computer)
        repository.learnName("Studio Mac", id: computer.id)
        try secrets.setSecret("pw", for: .remoteDesktopPassword(for: computer), protection: computer.passwordProtection)
        let library = LibraryModel(
            repository: repository, secrets: secrets, discovery: SimulatedDiscoveryProvider(computers: []), clock: FixedClock(), owner: owner.authentication
        )
        for given in [nil, "Studio Mac"] {
            connect(computer, name: given)
            let editor = try #require(library.editor(for: computer.id))
            #expect(await editor.unlockPasswords())
        }
        #expect(owner.reasons == ["Show the saved passwords of “Studio Mac (10.0.0.5)”.", "Show the saved passwords of “Studio Mac”."])
    }

    @Test func aTypedNameStaysTheSessionsTitle() async throws {
        var fixture = try fixture(saying: "Studio Mac")
        fixture.computer.name = "Desk"
        fixture.repository.save(fixture.computer, now: Date(timeIntervalSince1970: 0))
        let model = try await fixture.connectedModel()
        #expect(model.title == "Desk" && model.prompts.computerName == "Desk")
        model.disconnect()
    }

    @Test(arguments: [BackendID.tailRemote, BackendID.vnc])
    func whatIsNotAComputersNameIsNotLearned(backendID: String) async throws {
        var fixture = try fixture(saying: "desk.example.ts.net", backendID: backendID)
        fixture.computer.backendID = backendID
        fixture.repository.save(fixture.computer, now: Date(timeIntervalSince1970: 0))
        fixture.repository.recordConnection(id: fixture.computer.id, mode: .standard, remoteName: "Studio Mac", at: Date(timeIntervalSince1970: 1))
        let model = fixture.makeModel()
        model.start()
        try await waitUntil { model.phase == .connected }
        #expect(model.title == "Studio Mac")
        #expect(fixture.repository.record(id: fixture.computer.id)?.remoteName == "Studio Mac")
        model.disconnect()
    }
}
