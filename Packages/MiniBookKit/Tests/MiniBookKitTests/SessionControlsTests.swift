// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopInteraction
import RemoteDesktopSimulated
import Testing
@testable import MiniBookKit

/// More and what the title bar and the toolbar leave to it, as a session drives them.
@MainActor
@Suite(.timeLimit(.minutes(10))) struct SessionControlsTests {
    @Test func openingAndClosingMoreSendsNothing() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let session = try #require(fixture.backend.sessions.first)
        model.tapModifier(.option)
        try await settle()
        let count = session.receivedInput.count
        model.openMore()
        #expect(model.controls.isMoreOpen && model.controls.hasFocus && !model.controls.isMoreFromKeysRow)
        model.controls.closeMore()
        #expect(!model.controls.isMoreOpen && !model.controls.hasFocus)
        try await settle()
        #expect(session.receivedInput.count == count)
        #expect(model.uiState.modifiers.state(of: .option, side: .left) == .oneShot, "it stays for the next key")
    }

    /// Its key-up goes to More, so the computer would have it held.
    @Test func aModifierHeldOnAKeyboardIsLetGoOfAsMoreOpens() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let session = try #require(fixture.backend.sessions.first)
        model.keyDown(.leftCommand, source: .hardware)
        model.openMore(fromKeysRow: true)
        #expect(model.controls.isMoreFromKeysRow && !model.hasHeldKeys)
        try await waitUntil { session.receivedInput.compactMap(\.key).last?.phase == .up }
        #expect(session.receivedInput.compactMap(\.key).map(\.key) == [.leftCommand, .leftCommand])
    }

    /// The title's panels, More and the picker take the keyboard: nothing may stay down, or repeat, on the computer.
    @Test(arguments: ["More", "title", "shortcuts"], [false, true])
    func aHeldKeyIsLetGoOfAsAPanelOpens(panel: String, lateUp: Bool) async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let session = try #require(fixture.backend.sessions.first)
        model.tapModifier(.option)
        model.keyDown(.leftShift, source: .hardware)
        model.keyDown(.a, characters: "A", charactersIgnoringModifiers: "a", source: .hardware)
        switch panel {
        case "More": model.openMore()
        case "title": model.setLocalPanelOpen(true)
        default: model.setShortcutsOpen(true)
        }
        #expect(model.controls.hasFocus && !model.hasHeldKeys && model.uiState.modifiers.isEmpty)
        if lateUp {
            model.keyUp(.a, source: .hardware)
            model.keyUp(.leftShift, source: .hardware)
        }
        try await Task.sleep(for: KeyboardState.repeatDelay * 2)
        let keys = session.receivedInput.compactMap(\.key)
        #expect(keys.map(\.key) == [.leftOption, .leftShift, .a, .a, .leftShift, .leftOption])
        #expect(keys.map(\.phase) == [.down, .down, .down, .up, .up, .up])
        model.controls.closeMore()
        model.setLocalPanelOpen(false)
        model.setShortcutsOpen(false)
        model.insertText("q")
        #expect(session.receivedInput.last == .text("q"))
    }

    @Test func aForcedReleaseLeavesLockedAndLaterModifiersAlone() async throws {
        let model = try await Fixture().connectedModel()
        defer { model.disconnect() }
        model.tapModifier(.option)
        model.tapModifier(.command)
        model.tapModifier(.command)
        model.keyDown(.a, source: .hardware)
        model.tapModifier(.shift)
        model.openMore()
        #expect(model.uiState.modifiers.state(of: .option) == .off)
        #expect(model.uiState.modifiers.state(of: .command) == .locked)
        #expect(model.uiState.modifiers.state(of: .shift) == .oneShot)
    }

    @Test func escapeClosesATitlePanelAndOpeningItSendsNothing() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let session = try #require(fixture.backend.sessions.first)
        model.tapModifier(.option)
        try await settle()
        let count = session.receivedInput.count
        model.setLocalPanelOpen(true) { model.setLocalPanelOpen(false) }
        #expect(model.controls.isLocalPanelOpen && model.controls.hasFocus)
        model.controls.escapeLocalPanel()
        #expect(!model.controls.hasFocus)
        try await settle()
        #expect(session.receivedInput.count == count)
        #expect(model.uiState.modifiers.state(of: .option, side: .left) == .oneShot, "it stays for the next key")
    }

    @Test func closingOnePanelLeavesTheOthersKeysAndEscapeAlone() async throws {
        let model = try await Fixture().connectedModel()
        defer { model.disconnect() }
        model.setLocalPanelOpen(true) { model.setLocalPanelOpen(false) }
        model.setShortcutsOpen(true) { model.setShortcutsOpen(false) }
        model.controls.escapeLocalPanel()
        #expect(!model.controls.isShortcutsOpen && model.controls.hasFocus)
        model.controls.escapeLocalPanel()
        #expect(!model.controls.hasFocus)

        model.setShortcutsOpen(true) { model.setShortcutsOpen(false) }
        model.setLocalPanelOpen(false)
        #expect(model.controls.hasFocus)
        model.controls.escapeLocalPanel()
        #expect(!model.controls.isShortcutsOpen && !model.controls.hasFocus)
    }

    @Test func shortcutsReleasesHeldKeysAndKeepsTheNextKeyLocalUntilEscape() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let session = try #require(fixture.backend.sessions.first)
        model.keyDown(.leftShift, source: .hardware)
        model.setShortcutsOpen(true) { model.setShortcutsOpen(false) }
        #expect(model.controls.isLocalPanelOpen && !model.hasHeldKeys)
        model.keyUp(.leftShift, source: .hardware)
        model.controls.escapeLocalPanel()
        #expect(!model.controls.hasFocus)
        // A key kept local by the input view can be released after dismissal.
        model.keyUp(.a, source: .hardware)
        model.keyDown(.a, source: .hardware)
        model.keyUp(.a, source: .hardware)
        try await waitUntil { session.receivedInput.compactMap(\.key).count >= 4 }
        try await settle()
        let keys = session.receivedInput.compactMap(\.key)
        #expect(keys.map(\.key) == [.leftShift, .leftShift, .a, .a])
        #expect(keys.map(\.phase) == [.down, .up, .down, .up])
    }

    @Test func moreHasTheConnectionOnlyWhileTheTitleIsHidden() async throws {
        let model = try await Fixture().connectedModel()
        defer { model.disconnect() }
        func more() -> [SessionCommand] { SessionCommandCatalog.moreMenu(ToolbarPlan(), in: model.commandContext).flatMap(\.commands) }
        #expect(!more().contains(.connection) && more().contains(.files))
        model.controls.titleOffers = [.connection, .files, .view]
        #expect(!more().contains(.files))
        model.controls.isTitleHidden = true
        #expect(more().contains(.connection) && more().contains(.files))
    }

    /// One place shows it: Files in the title, or the way to Files that is in reach.
    @Test func transfersAreShownOnMoreOnlyWhileTheTitleHasNoFiles() async throws {
        let model = try await Fixture().connectedModel()
        defer { model.disconnect() }
        #expect(!model.marksMoreWithTransfers)
        model.transfers.activityLinger = .seconds(600)
        _ = model.transfers.upload(URL(filePath: "/nowhere/\(UUID().uuidString)"))
        try await waitUntil { model.transfers.hasActivity }
        #expect(model.marksMoreWithTransfers)
        model.controls.titleOffers = [.connection, .files]
        #expect(!model.marksMoreWithTransfers)
        model.controls.isTitleHidden = true
        #expect(model.marksMoreWithTransfers)
    }

    /// The outcome goes by itself after a moment, and a failure has to be seen.
    @Test func aFailedTransferStaysMarkedUntilItIsReviewed() async throws {
        let model = try await Fixture().connectedModel()
        defer { model.disconnect() }
        model.controls.hasUnreviewedTransferFailure = true
        #expect(!model.transfers.hasActivity && model.marksMoreWithTransfers)
        model.controls.titleOffers = [.files]
        #expect(!model.marksMoreWithTransfers)
        model.controls.isTitleHidden = true
        #expect(model.marksMoreWithTransfers)
        model.controls.hasUnreviewedTransferFailure = false
        #expect(!model.marksMoreWithTransfers)
    }

    @Test func onlyAHiddenTitleLeavesNotSecureToMore() async throws {
        let model = try await Fixture().connectedModel()
        defer { model.disconnect() }
        #expect(!model.marksMoreAsNotSecure)
        model.controls.isTitleHidden = true
        #expect(model.marksMoreAsNotSecure == !model.isSessionEncrypted)
    }

    @Test func eachSessionHasControlsOfItsOwn() async throws {
        let one = try await Fixture().connectedModel(), other = try await Fixture().connectedModel()
        defer {
            one.disconnect()
            other.disconnect()
        }
        one.openMore()
        #expect(one.controls === one.controls && one.controls.isMoreOpen && !other.controls.isMoreOpen)
    }

    @Test func theDesktopsPageLeadsThePanelsAFingerSlidesAlong() async throws {
        let model = try await Fixture().connectedModel()
        defer { model.disconnect() }
        #expect(Set(model.slidePages) == Set(model.deckPages) && Array(model.slidePages.suffix(2)) == [.keyboard, .trackpad])
    }
}
