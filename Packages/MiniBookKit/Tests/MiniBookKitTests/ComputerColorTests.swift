// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopSimulated
import SwiftData
import Testing
@testable import MiniBookKit

/// The colour a computer has in the Computers widget.
@MainActor
@Suite struct ComputerColorTests {
    /// The app's own wiring, around a library with one computer.
    private struct Setup {
        var fixture: Fixture
        var environment: AppEnvironment
        @MainActor var library: LibraryModel { environment.library }
        var id: UUID { fixture.computer.id }

        @MainActor init() throws {
            fixture = try Fixture()
            environment = AppEnvironment(
                options: LaunchOptions(), registry: BackendRegistry(), transports: SimulatedTransportFactory(), secrets: fixture.secrets,
                discovery: SimulatedDiscoveryProvider(), pasteboard: InMemoryPasteboard(), clock: SystemClock(), defaults: fixture.defaults,
                repository: fixture.repository
            )
        }

        /// What the computer said in a session.
        @MainActor func tell(_ hex: String) { fixture.defaults.set(hex, forKey: SessionModel.desktopAccentKey(of: id)) }
        @MainActor func shown(_ id: UUID? = nil) throws -> String? {
            try fixture.repository.directory().computers(for: [id ?? self.id]).first?.color.hex
        }
        @MainActor func choose(_ color: ComputerColor?) async throws {
            let editor = try #require(library.editor(for: id))
            editor.configuration.chosenColor = color
            #expect(editor.hasChanges)
            _ = try #require(await editor.save())
        }
    }

    @Test func aChoiceWinsOverTheComputersOwnColorAndAutomaticBringsItBack() async throws {
        let setup = try Setup()
        setup.fixture.repository.setKind(.macStudio, id: setup.id)
        #expect(try setup.shown() == DesktopColor.macBlue.hex)
        setup.tell("#7daea3")
        #expect(try setup.shown() == "#7daea3")
        try await setup.choose(.orange)
        #expect(try setup.shown() == ComputerColor.orange.color.hex)
        let editor = try #require(setup.library.editor(for: setup.id))
        #expect(editor.configuration.chosenColor == .orange && editor.automaticColor.hex == "#7daea3")
        try await setup.choose(nil)
        #expect(try setup.shown() == "#7daea3")
    }

    /// Its card takes the colour of its theme once the library is back on screen, and keeps one that was chosen.
    @Test func aCardFollowsItsComputersTheme() async throws {
        let setup = try Setup()
        let library = setup.library
        #expect(library.items.first?.color == nil)
        setup.tell("#7daea3")
        library.reload()
        #expect(library.items.first?.color?.hex == "#7daea3")
        try await setup.choose(.graphite)
        #expect(library.items.first?.color == ComputerColor.graphite.color)
        try await setup.choose(nil)
        #expect(library.items.first?.color?.hex == "#7daea3")
    }

    @Test func withoutAColorOfItsOwnAComputerHasItsKinds() throws {
        for (kind, color) in [(nil, .macBlue), (.macMini, .macBlue), (.omarchy, .omarchyGreen)] as [(ComputerKind?, DesktopColor)] {
            #expect(ComputerSummary(id: UUID(), name: "", kind: kind).color == color)
        }
    }

    /// Another address may be another machine, so its own colour goes, from the widget too. The choice stays.
    @Test func aNewAddressForgetsTheComputersColorAndKeepsTheChoice() async throws {
        let setup = try Setup()
        setup.tell("#7daea3")
        var published: [String?] = []
        setup.fixture.repository.onChange { published.append(try? setup.shown()) }
        let editor = try #require(setup.library.editor(for: setup.id))
        editor.address = "elsewhere.local"
        #expect(editor.automaticColor == .macBlue, "Automatic promises only what it will show")
        _ = try #require(await editor.save())
        #expect(published.last == DesktopColor.macBlue.hex)
        try await setup.choose(.pink)
        let moving = try #require(setup.library.editor(for: setup.id))
        moving.address = "third.local"
        _ = try #require(await moving.save())
        #expect(try setup.shown() == ComputerColor.pink.color.hex)
    }

    @Test func aDuplicateKeepsTheChoiceAndEachWindowLeavesTheOthers() async throws {
        let setup = try Setup()
        let renaming = try #require(setup.library.editor(for: setup.id))
        try await setup.choose(.green)
        renaming.configuration.name = "Renamed"
        _ = try #require(await renaming.save())
        #expect(try setup.shown() == ComputerColor.green.color.hex)
        setup.library.duplicate(setup.id)
        let copy = try #require(setup.library.items.last?.id)
        #expect(copy != setup.id)
        #expect(try setup.shown(copy) == ComputerColor.green.color.hex)
    }

    /// Computers saved before there was a choice load as they were, and a colour added by a later version
    /// costs neither the computer nor, unless edited, the choice.
    @Test func otherVersionsLibrariesLoad() async throws {
        let setup = try Setup()
        let repository = setup.fixture.repository
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(setup.fixture.computer)) as? [String: Any])
        #expect(json["color"] == nil, "Automatic is stored as none, as before there was a choice")
        json["color"] = "teal"
        repository.save(try JSONDecoder().decode(ComputerConfiguration.self, from: JSONSerialization.data(withJSONObject: json)), now: Date())
        #expect(try setup.shown() == DesktopColor.macBlue.hex)
        let editor = try #require(setup.library.editor(for: setup.id))
        #expect(!editor.hasChanges)
        editor.configuration.name = "Renamed"
        _ = try #require(await editor.save())
        let kept = try #require(repository.record(id: setup.id)).configuration
        #expect(try (JSONSerialization.jsonObject(with: JSONEncoder().encode(kept)) as? [String: Any])?["color"] as? String == "teal")
    }
}
