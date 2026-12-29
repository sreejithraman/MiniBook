// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing
@testable import MiniBookKit

/// What the computer editor shows about its fields, and what it keeps while a setting can't be had.
@MainActor
@Suite struct EditorFormTests {
    private let library: LibraryModel
    private let repository: ComputerRepository

    init() throws {
        repository = ComputerRepository(container: try ComputerRepository.makeContainer(inMemory: true))
        library = LibraryModel(
            repository: repository, secrets: InMemorySecretStore(), discovery: SimulatedDiscoveryProvider(computers: []), clock: FixedClock()
        )
    }

    private func editor(_ change: (inout ComputerConfiguration) -> Void = { _ in }) throws -> ComputerEditorModel {
        var computer = ComputerConfiguration(name: "Studio", host: "studio-mac.local", username: "alex")
        change(&computer)
        repository.save(computer, now: Date(timeIntervalSince1970: 0))
        return try #require(library.editor(for: computer.id))
    }

    @Test func theAwayAddressMovesBelowTheAddressOnlyOnceItIsSettled() throws {
        #expect(try editor { $0.awayHost = "studio.tail1234.ts.net" }.showsAwayAddressBelowAddress)
        let editor = try editor()
        #expect(!editor.showsAwayAddressBelowAddress)
        editor.settleAwayAddress()
        #expect(!editor.showsAwayAddressBelowAddress, "nothing was entered")
        editor.awayAddress = "studio.tail1234.ts.net"
        #expect(!editor.showsAwayAddressBelowAddress, "the field stays put while someone types in it")
        editor.settleAwayAddress()
        editor.awayAddress = ""
        #expect(editor.showsAwayAddressBelowAddress, "also while it is cleared")
        #expect(!editor.hasChanges, "where the field is shown is no change to the computer")
    }

    /// `saved` is what is stored with the tunnel on: what was entered, or what was there if that can't be used.
    @Test(arguments: [
        ("studio.tail1234.ts.net", "studio.tail1234.ts.net", true), ("other.example.com", "other.example.com", true),
        ("other.example.com:5900", "other.example.com", true), ("", "", true), (" ", "", true),
        ("not an address", "studio.tail1234.ts.net", false), ("other.example.com:5999", "studio.tail1234.ts.net", false),
    ])
    func anAwayAddressIsSavedBehindATunnelIfItIsValid(typed: String, saved: String, isValid: Bool) async throws {
        let editor = try editor { $0.awayHost = "studio.tail1234.ts.net" }
        editor.awayAddress = typed
        #expect(editor.canSave == isValid)
        editor.configuration.tunnel.isEnabled = true
        #expect(editor.canSave && editor.awayAddressProblem == nil)
        #expect(try #require(await editor.save()).awayHost == saved)
        #expect(repository.record(id: editor.configuration.id)?.configuration.awayHost == saved)
        #expect(editor.awayAddress == typed)
        editor.configuration.tunnel.isEnabled = false
        #expect(editor.canSave == isValid && (editor.awayAddressProblem == nil) == isValid)
    }

    @Test(arguments: [false, true]) func aNewComputersAwayAddressReturnsAfterATunnel(isSuggested: Bool) async throws {
        let name = "studio-mac.tail1234.ts.net"
        let editor = ComputerEditorModel(
            configuration: ComputerConfiguration(), isNew: true, repository: repository, secrets: InMemorySecretStore(), clock: InstantClock(),
            network: NetworkSurroundings(hasTailscaleAddress: { true }, fullTailscaleName: { _ in name }), onSave: {}
        )
        editor.address = "studio-mac.local"
        if isSuggested {
            await editor.lookUpTailscaleName(of: editor.address)
            editor.useAwayName()
        } else {
            editor.awayAddress = name
        }
        editor.configuration.tunnel.isEnabled = true
        let saved = try #require(await editor.save())
        #expect(saved.tunnel.isEnabled && saved.awayHost == name)

        let again = try #require(library.editor(for: saved.id))
        #expect(!again.hasChanges)
        again.configuration.tunnel.isEnabled = false
        #expect(again.awayAddress == name && again.showsAwayAddressBelowAddress && again.canSave)
        #expect(try #require(await again.save()).awayHost == name)
    }

    @Test func aNewComputerWithAnUnusableAwayAddressHasNoneBehindATunnel() async throws {
        let editor = library.editorForNewComputer()
        editor.address = "studio-mac.local"
        editor.awayAddress = "not an address"
        #expect(!editor.canSave)
        editor.configuration.tunnel.isEnabled = true
        #expect(try #require(await editor.save()).awayHost.isEmpty)
    }

    /// Also an address this version can't read.
    @Test(arguments: ["", "studio.tail1234.ts.net", "fd7a:115c:a1e0::1", "not an address"])
    func turningATunnelOnAndOffLeavesTheAwayAddressAlone(stored: String) async throws {
        let first = try editor { $0.awayHost = stored }
        first.configuration.tunnel.isEnabled = true
        #expect(try #require(await first.save()).awayHost == stored)
        let second = try #require(library.editor(for: first.configuration.id))
        #expect(!second.hasChanges)
        second.configuration.tunnel.isEnabled = false
        #expect(second.awayAddress == stored)
        second.configuration.tunnel.isEnabled = true
        #expect(!second.hasChanges)
        #expect(try #require(await second.save()).awayHost == stored)
    }

    /// The away address takes the port of the first one, which can change while it is hidden.
    @Test(arguments: [("5999", "5900"), ("", "5999")])
    func aHiddenAwayAddressIsCheckedAgainstTheCurrentPort(before: String, after: String) async throws {
        for inAddress in [false, true] {
            let editor = try editor { $0.awayHost = "studio.tail1234.ts.net" }
            editor.portText = before
            editor.awayAddress = "other.example.com:5999"
            let wasValid = before == "5999"
            #expect(editor.canSave == wasValid)
            editor.configuration.tunnel.isEnabled = true
            if inAddress { editor.address = "studio-mac.local:\(after)" } else { editor.portText = after }
            #expect(try #require(await editor.save()).awayHost == (wasValid ? "studio.tail1234.ts.net" : "other.example.com"))
            editor.configuration.tunnel.isEnabled = false
            #expect(editor.canSave != wasValid)
        }
    }

    /// Only a valid edit replaces what another window saved meanwhile, as for every other setting.
    @Test(arguments: [
        ("studio.tail1234.ts.net", "elsewhere.example.com"), ("not an address", "elsewhere.example.com"),
        ("other.example.com:5999", "elsewhere.example.com"), ("other.example.com", "other.example.com"), ("", ""),
    ])
    func anotherWindowsChangesStayBehindATunnel(typed: String, saved: String) async throws {
        let editor = try editor { $0.awayHost = "studio.tail1234.ts.net" }
        editor.awayAddress = typed
        editor.configuration.tunnel.isEnabled = true
        var elsewhere = try #require(repository.record(id: editor.configuration.id)).configuration
        elsewhere.awayHost = "elsewhere.example.com"
        elsewhere.name = "Renamed"
        repository.save(elsewhere, now: Date(timeIntervalSince1970: 1))
        let result = try #require(await editor.save())
        #expect(result.tunnel.isEnabled && result.awayHost == saved && result.name == "Renamed")
    }

    /// Closing the form would lose it, whether or not saving would keep it.
    @Test(arguments: ["other.example.com", "", "not an address", "other.example.com:5999"])
    func aHiddenAwayAddressIsStillADraft(typed: String) throws {
        let editor = try editor { $0.awayHost = "studio.tail1234.ts.net"; $0.tunnel.isEnabled = true }
        #expect(!editor.hasChanges)
        editor.configuration.tunnel.isEnabled = false
        editor.awayAddress = typed
        editor.configuration.tunnel.isEnabled = true
        #expect(editor.hasChanges)
        #expect(repository.record(id: editor.configuration.id)?.configuration.awayHost == "studio.tail1234.ts.net")
        editor.awayAddress = "studio.tail1234.ts.net"
        #expect(!editor.hasChanges)
    }

    @Test func clearingTheAwayAddressRemovesIt() async throws {
        let editor = try editor { $0.awayHost = "studio.tail1234.ts.net" }
        editor.awayAddress = " "
        #expect(try #require(await editor.save()).awayHost.isEmpty)
    }

    @Test(arguments: ["0", "70000", "ssh"]) func aPortThatIsNoneIsExplainedWhereItWasTyped(port: String) throws {
        let editor = try editor()
        #expect(editor.portProblem == nil && editor.tunnelPortProblem == nil)
        editor.portText = port
        #expect(editor.portProblem != nil && editor.tunnelPortProblem == nil && !editor.canSave)
        editor.portText = ""
        editor.tunnelPortText = port
        #expect(editor.portProblem == nil && editor.tunnelPortProblem != nil && !editor.canSave)
    }

    @Test func onlyAValidMACAddressCountsAsConfigured() throws {
        let editor = try editor()
        #expect(!editor.isWakeConfigured)
        editor.wakeAddressText = "3c:22:fb"
        #expect(!editor.isWakeConfigured && !editor.isWakeAddressValid)
        editor.wakeAddressText = "3c:22:fb:5d:9a:10"
        #expect(editor.isWakeConfigured)
    }

    @Test func deletionNamesTheComputerAsItIsSaved() throws {
        let editor = try editor()
        editor.configuration.name = "Something else"
        #expect(editor.savedName == "Studio")
    }

    @Test func choicesReturnOnceHighPerformanceCanBeHadAgain() throws {
        var computer = ComputerConfiguration(host: "studio-mac.local", mode: .highPerformance)
        computer.prefersRetina = false
        computer.hasSecondaryDisplay = true
        let chosen = computer
        #expect(computer.highPerformanceRestriction == nil)
        computer.tunnel.isEnabled = true
        #expect(computer.highPerformanceRestriction == .tunnel && computer.effectiveMode == .standard)
        #expect(!computer.allowsAudio && !computer.allowsFittedDisplay)
        computer.tunnel.isEnabled = false
        #expect(computer == chosen && computer.effectiveMode == .highPerformance)
        computer.mode = .standard
        #expect(computer.highPerformanceRestriction == .standardMode)
        computer.backendID = BackendID.vnc
        #expect(computer.highPerformanceRestriction == .vncServer)
    }

    /// The explanation and the restriction itself must never disagree.
    @Test(arguments: ComputerConfiguration.Mode.allCases, [false, true])
    func aRestrictionIsGivenExactlyWhereThereIsOne(mode: ComputerConfiguration.Mode, isTunnelled: Bool) {
        for backend in [BackendID.vnc, BackendID.appleScreenSharing] {
            var computer = ComputerConfiguration(host: "studio-mac.local", backendID: backend, mode: mode)
            computer.tunnel.isEnabled = isTunnelled
            #expect((computer.highPerformanceRestriction == nil) == computer.allowsAudio)
            #expect((computer.highPerformanceRestriction == nil) == computer.allowsFittedDisplay)
        }
    }
}
