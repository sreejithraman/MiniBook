// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing
@testable import MiniBookKit

/// What Siri, Shortcuts, widgets and controls can find of the library.
@Suite struct ComputerDirectoryTests {
    private static let studio = ComputerSummary(id: UUID(), name: "Studio Mac", kind: .macStudio, lastConnected: Date(timeIntervalSince1970: 30))
    private static let laptop = ComputerSummary(id: UUID(), name: "Alex’s MacBook", kind: .macBook)
    private static let omarchy = ComputerSummary(id: UUID(), name: "Workstation", kind: .omarchy, lastConnected: Date(timeIntervalSince1970: 50))
    private static let server = ComputerSummary(id: UUID(), name: "Ubuntu Server", lastConnected: Date(timeIntervalSince1970: 30))
    private let directory = ComputerDirectory([studio, laptop, omarchy, server])

    @Test func findsComputersByIdentifierInTheOrderAsked() {
        let gone = UUID()
        #expect(directory.computers(for: [Self.server.id, gone, Self.studio.id]) == [Self.server, Self.studio],
                "a computer deleted since is left out, not replaced")
        #expect(directory.computers(for: []).isEmpty)
    }

    @Test func searchesNamesIgnoringCaseAndAccents() {
        #expect(directory.computers(matching: "mac") == [Self.studio, Self.laptop])
        #expect(directory.computers(matching: "ALEX'S").isEmpty, "a different apostrophe is a different name")
        #expect(directory.computers(matching: "alex’s") == [Self.laptop])
        #expect(directory.computers(matching: "wörk") == [Self.omarchy])
        #expect(directory.computers(matching: "  ").isEmpty)
    }

    @Test func namesThatStartWithTheSearchComeFirst() {
        let macMini = ComputerSummary(id: UUID(), name: "Mac mini", kind: .macMini)
        let directory = ComputerDirectory([Self.studio, macMini])
        #expect(directory.computers(matching: "mac") == [macMini, Self.studio])
    }

    @Test func suggestsTheMostRecentlyConnectedFirst() {
        #expect(directory.mostRecentFirst == [Self.omarchy, Self.studio, Self.server, Self.laptop],
                "ties keep the library's order; never-connected computers come last")
    }

    @Test func aKindAddedLaterStillReads() throws {
        let json = #"{"computers":[{"id":"\#(Self.studio.id)","name":"Future","kindRaw":"visionPro"}]}"#
        let directory = try JSONDecoder().decode(ComputerDirectory.self, from: Data(json.utf8))
        #expect(directory.computers.map(\.name) == ["Future"])
        #expect(directory.computers.first?.kind == nil)
        #expect(directory.computers.first?.color == .neutral, "nor does it pass for a Mac")
    }

    @Test func roundTripsThroughAFile() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ComputerDirectoryTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "Library/Computers.json")
        #expect(ComputerDirectory.read(from: url).computers.isEmpty, "nothing written yet reads as no computers")
        try directory.write(to: url)
        #expect(ComputerDirectory.read(from: url) == directory)
        try Data("not json".utf8).write(to: url)
        #expect(ComputerDirectory.read(from: url).computers.isEmpty)
    }
}

@MainActor
@Suite struct ComputerDirectoryPublisherTests {
    @Test func publishesWhatTheLibraryHoldsAndNothingThatReachesIt() throws {
        let repository = ComputerRepository(container: try ComputerRepository.makeContainer(inMemory: true))
        let folder = FileManager.default.temporaryDirectory.appending(path: "ComputerDirectoryPublisherTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "Computers.json")
        var published: [ComputerDirectory] = []
        let publisher = ComputerDirectoryPublisher(repository: repository, fileURL: url) { published.append($0) }
        repository.onChange { publisher.update() }

        var studio = ComputerConfiguration(name: "Studio Mac", host: "studio.local", username: "alex")
        repository.save(studio, now: Date(timeIntervalSince1970: 10))
        repository.save(ComputerConfiguration(host: "10.0.0.7"), now: Date(timeIntervalSince1970: 20))
        repository.recordConnection(id: studio.id, mode: .standard, kind: .macStudio, at: Date(timeIntervalSince1970: 40))
        #expect(published.count == 3)
        let directory = ComputerDirectory.read(from: url)
        #expect(directory.computers.map(\.name) == ["Studio Mac", "10.0.0.7"], "a computer without a name goes by its address, as in the library")
        #expect(directory.computers.first?.kind == .macStudio)
        #expect(directory.computers.first?.lastConnected == Date(timeIntervalSince1970: 40))
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(!text.contains("studio.local") && !text.contains("alex"), "a named computer's address and its account stay in the app")

        repository.setThumbnail(Data([1]), id: studio.id)
        #expect(published.count == 3, "a change the directory does not hold publishes nothing")

        studio.name = "Studio"
        repository.save(studio, now: Date(timeIntervalSince1970: 50))
        repository.delete(id: studio.id)
        #expect(ComputerDirectory.read(from: url).computers.map(\.name) == ["10.0.0.7"])
        #expect(published.last == ComputerDirectory.read(from: url))
    }

    @Test func twoAccountsOnOneComputerAreToldApartWithoutNamingThem() throws {
        let repository = ComputerRepository(container: try ComputerRepository.makeContainer(inMemory: true))
        let url = FileManager.default.temporaryDirectory.appending(path: "ComputerDirectoryPublisherTests-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        for (index, username) in ["alex", "sam"].enumerated() {
            let computer = ComputerConfiguration(host: "10.0.0.5", username: username)
            repository.save(computer, now: Date(timeIntervalSince1970: TimeInterval(index)))
            repository.recordConnection(id: computer.id, mode: .standard, remoteName: "Studio Mac", at: Date(timeIntervalSince1970: 10))
        }
        ComputerDirectoryPublisher(repository: repository, fileURL: url) { _ in }.update()
        #expect(ComputerDirectory.read(from: url).computers.map(\.name) == ["Studio Mac (10.0.0.5)", "Studio Mac (10.0.0.5) 2"])
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(!text.contains("alex") && !text.contains("sam"))
    }

    @Test func picksUpWhereTheLastLaunchLeftOff() throws {
        let repository = ComputerRepository(container: try ComputerRepository.makeContainer(inMemory: true))
        repository.save(ComputerConfiguration(name: "Desk", host: "desk.local"), now: Date(timeIntervalSince1970: 10))
        let folder = FileManager.default.temporaryDirectory.appending(path: "ComputerDirectoryPublisherTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "Computers.json")
        try repository.directory().write(to: url)
        var changes = 0
        let publisher = ComputerDirectoryPublisher(repository: repository, fileURL: url) { _ in changes += 1 }
        publisher.update()
        #expect(changes == 0, "the copy on disk is already current")
    }

    @Test func everyObserverHearsOfAChange() throws {
        let repository = ComputerRepository(container: try ComputerRepository.makeContainer(inMemory: true))
        var heard: [String] = []
        repository.onChange { heard.append("first") }
        repository.onChange { heard.append("second") }
        repository.save(ComputerConfiguration(host: "desk.local"), now: Date(timeIntervalSince1970: 10))
        #expect(heard == ["first", "second"])
    }
}
