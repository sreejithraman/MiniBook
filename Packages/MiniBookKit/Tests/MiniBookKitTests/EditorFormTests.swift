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

    /// What the hidden field has is neither saved nor lost. It counts again once the tunnel is off.
    @Test(arguments: [
        ("studio.tail1234.ts.net", true), ("other.example.com", true), ("other.example.com:5900", true), ("", true), (" ", true),
        ("not an address", false), ("other.example.com:5999", false),
    ])
    func aTunnelLeavesTheAwayAddressAsItIs(typed: String, isValid: Bool) async throws {
        let editor = try editor { $0.awayHost = "studio.tail1234.ts.net" }
        editor.awayAddress = typed
        #expect(editor.canSave == isValid)
        editor.configuration.tunnel.isEnabled = true
        #expect(editor.canSave && editor.awayAddressProblem == nil)
        let saved = try #require(await editor.save())
        #expect(saved.awayHost == "studio.tail1234.ts.net")
        #expect(repository.record(id: saved.id)?.configuration.awayHost == "studio.tail1234.ts.net")
        #expect(editor.awayAddress == typed)
        editor.configuration.tunnel.isEnabled = false
        #expect(editor.canSave == isValid && (editor.awayAddressProblem == nil) == isValid)
    }

    @Test func aHiddenAwayAddressIsSavedOnceTheTunnelIsOff() async throws {
        let editor = try editor { $0.awayHost = "studio.tail1234.ts.net" }
        editor.awayAddress = "other.example.com"
        editor.configuration.tunnel.isEnabled = true
        editor.configuration.tunnel.isEnabled = false
        #expect(try #require(await editor.save()).awayHost == "other.example.com")
    }

    @Test func anotherWindowsAwayAddressStaysBehindATunnel() async throws {
        let editor = try editor { $0.awayHost = "studio.tail1234.ts.net" }
        editor.awayAddress = "other.example.com"
        editor.configuration.tunnel.isEnabled = true
        var elsewhere = try #require(repository.record(id: editor.configuration.id)).configuration
        elsewhere.awayHost = "elsewhere.example.com"
        repository.save(elsewhere, now: Date(timeIntervalSince1970: 1))
        let saved = try #require(await editor.save())
        #expect(saved.tunnel.isEnabled && saved.awayHost == "elsewhere.example.com")
    }

    /// Closing the form would lose it, though saving leaves it out.
    @Test func aHiddenAwayAddressIsStillADraft() throws {
        let editor = try editor { $0.awayHost = "studio.tail1234.ts.net"; $0.tunnel.isEnabled = true }
        #expect(!editor.hasChanges)
        editor.configuration.tunnel.isEnabled = false
        editor.awayAddress = "other.example.com"
        editor.configuration.tunnel.isEnabled = true
        #expect(editor.hasChanges)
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
