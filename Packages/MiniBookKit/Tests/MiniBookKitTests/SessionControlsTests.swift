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
        #expect(model.controls.isMoreOpen && model.controls.hasFocus)
        model.controls.closeMore()
        #expect(!model.controls.isMoreOpen && !model.controls.hasFocus)
        try await settle()
        #expect(session.receivedInput.count == count)
        #expect(model.uiState.modifiers.state(of: .option, side: .left) == .oneShot, "it stays for the next key")
    }

    // MARK: More in the panels' place

    /// What was there is there again: the keyboard, the trackpad or nothing.
    @Test(arguments: [InputPanel.systemKeyboard, .trackpad, .hidden])
    func closingMoreBringsBackThePanelItWasIn(_ panel: InputPanel) async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        model.setInputPanel(panel)
        let page = model.deckPage
        model.setKeyboardHeight(300, in: ViewSize(width: 400, height: 800))
        model.openMore()
        #expect(model.shownPage == nil && model.deckPage == page && model.uiState.inputPanel == panel)
        #expect(!model.uiState.isKeyboardRequested, "the system keyboard makes room")
        #expect(model.uiState.keyboardHeight == nil)
        model.controls.escapeLocalPanel()
        #expect(model.shownPage == page && model.uiState.inputPanel == panel)
        #expect(model.uiState.isKeyboardRequested == (panel == .systemKeyboard))
        // It is what the next session opens with, not More.
        #expect(SessionPreferences(defaults: fixture.defaults).inputPanel == panel)
    }

    /// Only the system keyboard comes up over it.
    @Test func moreStaysInSightUntilTheKeyboardCoversIt() async throws {
        let model = try await Fixture().connectedModel()
        defer { model.disconnect() }
        model.setInputPanel(.trackpad)
        model.openMore()
        model.controls.closeMore()
        #expect(!model.uiState.isMoreGivingWay)
        model.setInputPanel(.systemKeyboard)
        model.openMore()
        #expect(!model.uiState.isMoreGivingWay)
        model.controls.closeMore()
        #expect(model.uiState.isMoreGivingWay && !model.controls.hasFocus)
        model.controls.moreGaveWay()
        #expect(!model.uiState.isMoreGivingWay)
        // Straight to another panel there is nothing to wait for, unless that is the keyboard.
        model.openMore()
        model.setDeckPage(.trackpad)
        #expect(!model.controls.isMoreOpen && !model.uiState.isMoreGivingWay && model.shownPage == .trackpad)
        model.openMore()
        model.setDeckPage(.keyboard)
        #expect(model.uiState.isMoreGivingWay && model.shownPage == .keyboard)
        model.setInputPanel(.hidden)
        #expect(!model.uiState.isMoreGivingWay)
        model.openMore()
        model.setInputPanel(.systemKeyboard)
        #expect(model.uiState.isMoreGivingWay && model.shownPage == .keyboard)
    }

    /// The button of the panel that took More's place has VoiceOver's focus, also if More came from that panel.
    @Test func voiceOverGoesBackToMoreOnlyWhereNothingTookItsPlace() async throws {
        let model = try await Fixture().connectedModel()
        defer { model.disconnect() }
        model.setInputPanel(.systemKeyboard)
        for leave in [{ model.setDeckPage(.keyboard) }, { model.setDeckPage(.trackpad) }, { model.setInputPanel(.hidden) }] {
            model.openMore()
            leave()
            #expect(!model.controls.isMoreOpen && model.controls.moreReturns == 0)
        }
        model.openMore()
        model.controls.escapeLocalPanel()
        #expect(model.controls.moreReturns == 1)
        model.controls.closeMore()
        #expect(model.controls.moreReturns == 1)
    }

    /// Its field is where More is, and takes the keyboard.
    @Test func thePasswordFieldTakesMoresPlace() async throws {
        let model = try await Fixture().connectedModel()
        defer { model.disconnect() }
        model.setInputPanel(.systemKeyboard)
        model.openMore()
        model.setPasswordEntryPresented(true)
        #expect(model.uiState.isPasswordEntryPresented && !model.controls.hasFocus && !model.uiState.isMoreGivingWay)
    }

    @Test func moreIsNotThereAgainAfterReconnecting() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        model.setInputPanel(.systemKeyboard)
        model.openMore()
        model.disconnect()
        try await waitUntil { !model.phase.showsRemoteDisplay }
        #expect(!model.controls.isMoreOpen && !model.controls.hasFocus && !model.uiState.isMoreGivingWay)
        model.reconnect()
        try await waitUntil { model.phase.showsRemoteDisplay }
        #expect(!model.controls.isMoreOpen && model.shownPage == .keyboard)
    }

    /// Escape is for what is in front.
    @Test func escapeLeavesMoreForLast() async throws {
        let model = try await Fixture().connectedModel()
        defer { model.disconnect() }
        model.openMore()
        model.setShortcutsOpen(true) { model.setShortcutsOpen(false) }
        model.controls.escapeLocalPanel()
        #expect(!model.controls.isShortcutsOpen && model.controls.isMoreOpen)
        model.controls.escapeLocalPanel()
        #expect(!model.controls.isMoreOpen)
    }

    /// Also the one that More is in the place of.
    @Test func choosingAPanelLeavesMoreForIt() async throws {
        let model = try await Fixture().connectedModel()
        defer { model.disconnect() }
        for from in [DeckPage.keyboard, .trackpad] {
            for to in [DeckPage.keyboard, .trackpad] {
                model.setDeckPage(from)
                model.openMore()
                model.setDeckPage(to)
                #expect(model.shownPage == to && !model.controls.isMoreOpen, "\(from) \(to)")
            }
        }
    }

    /// Folded or shut, the app may put another panel under it.
    @Test func moreStaysOpenThroughAFold() async throws {
        let model = try await Fixture().connectedModel()
        defer { model.disconnect() }
        model.setInputPanel(.systemKeyboard)
        model.openMore()
        for (isBook, isDocked) in [(true, false), (false, true), (false, false)] {
            model.setDeckDocked(isDocked)
            model.setInputContext(isBook: isBook, accessories: [], isDiscovering: false, isDocked: isDocked)
            #expect(model.controls.isMoreOpen && !model.uiState.isKeyboardRequested)
        }
        model.controls.closeMore()
        #expect(model.shownPage == .keyboard)
    }

    /// Its key-up goes to More, so the computer would have it held.
    @Test func aModifierHeldOnAKeyboardIsLetGoOfAsMoreOpens() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let session = try #require(fixture.backend.sessions.first)
        model.keyDown(.leftCommand, source: .hardware)
        model.openMore()
        #expect(!model.hasHeldKeys)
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

    @Test func moreHasFilesOnlyWhileTheTitleDoesNot() async throws {
        let model = try await Fixture().connectedModel()
        defer { model.disconnect() }
        func more() -> [SessionCommand] { SessionCommandCatalog.more(ToolbarPlan(), in: model.commandContext) }
        #expect(more().contains(.files))
        model.controls.titleOffers = [.connection, .files, .view]
        #expect(!more().contains(.files))
        model.controls.isTitleHidden = true
        #expect(more().contains(.files) && more().contains(.view) == model.commandContext.capabilities.contains(.displayChoice))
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

}
