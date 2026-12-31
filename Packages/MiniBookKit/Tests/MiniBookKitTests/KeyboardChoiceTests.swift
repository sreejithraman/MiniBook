// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopInteraction
import Testing
@testable import MiniBookKit

/// Which keyboard the keyboard button brings up on a screen with room for MiniBook's own.
@MainActor @Suite struct KeyboardChoiceTests {
    @Test func anOpenDuoAndAnIPadHaveMiniBooksOwnKeyboard() throws {
        for screen in LargeScreen.allCases {
            let model = try Fixture().makeModel()
            model.setLargeScreen(screen)
            #expect(model.uiState.keyboardChoice == .keyboard && model.uiState.deckSurface == nil)
            model.setDeckPage(.keyboard)
            #expect(model.uiState.deckSurface == .keyboard && !model.uiState.isKeyboardRequested && model.shownPage == .keyboard)
            // One tap for each panel.
            model.setDeckPage(.trackpad)
            #expect(model.uiState.deckSurface == .trackpad)
            model.setDeckPage(.keyboard)
            #expect(model.uiState.deckSurface == .keyboard)
        }
    }

    @Test func anIPhoneKeepsTheIOSKeyboard() throws {
        let model = try Fixture().makeModel()
        model.setKeyboardChoice(.keyboardAndTrackpad)
        #expect(model.uiState.inputPanel == .hidden && model.uiState.keyboardChoice == .system)
        model.setDeckPage(.keyboard)
        #expect(model.uiState.isKeyboardRequested && model.uiState.deckSurface == nil)
    }

    /// The Duo and the iPad each remember their own, and choosing one shows it.
    @Test func theChoiceIsRememberedForEachScreen() throws {
        let fixture = try Fixture()
        let model = fixture.makeModel()
        model.setLargeScreen(.duo)
        model.setKeyboardChoice(.keyboardAndTrackpad)
        #expect(model.uiState.deckSurface == .keyboard)
        model.setLargeScreen(.pad)
        #expect(model.uiState.keyboardChoice == .keyboard)
        model.setKeyboardChoice(.system)
        #expect(model.uiState.isKeyboardRequested && model.uiState.deckSurface == nil)

        let next = fixture.makeModel()
        for (screen, choice) in [(LargeScreen.duo, KeyboardChoice.keyboardAndTrackpad), (.pad, .system)] {
            next.setLargeScreen(screen)
            #expect(next.uiState.keyboardChoice == choice)
        }
        // What else is saved leaves them alone.
        next.setInputMode(.trackpad)
        #expect(SessionPreferences(defaults: fixture.defaults).keyboardChoices == [.duo: .keyboardAndTrackpad, .pad: .system])
    }

    /// The open keyboard stays open as the Duo is shut and opened, as the one that screen has.
    @Test func foldingChangesTheKeyboardAndNotThePanel() throws {
        let model = try Fixture().makeModel()
        model.setLargeScreen(.duo)
        model.setDeckPage(.keyboard)
        model.setLargeScreen(nil)
        #expect(model.uiState.isKeyboardRequested && model.uiState.deckSurface == nil)
        model.setLargeScreen(.duo)
        #expect(!model.uiState.isKeyboardRequested && model.uiState.deckSurface == .keyboard)
        // Folded like a laptop it is the pane's, whatever was chosen for the flat screen.
        model.setKeyboardChoice(.system)
        model.setDeckDocked(true)
        #expect(!model.uiState.isKeyboardRequested && model.uiState.deckSurface == .keyboard && !model.uiState.hasOwnKeyboard)
        model.setDeckDocked(false)
        #expect(model.uiState.isKeyboardRequested)
    }

    /// The password field has iOS's keyboard, and MiniBook's own comes back after it.
    @Test func aPasswordFieldBorrowsThePlace() async throws {
        let model = try await Fixture().connectedModel()
        defer { model.disconnect() }
        model.setLargeScreen(.pad)
        model.setDeckPage(.keyboard)
        model.setPasswordEntryPresented(true)
        #expect(model.uiState.deckSurface == nil && model.uiState.isPasswordEntryPresented)
        model.setPasswordEntryPresented(false)
        #expect(model.uiState.deckSurface == .keyboard)
    }

    /// Nothing comes up on the screen by itself while a hardware keyboard is attached.
    @Test func aHardwareKeyboardPutsItAwayUntilThePersonAsks() throws {
        let fixture = try Fixture()
        let first = fixture.makeModel()
        first.setLargeScreen(.pad)
        first.setInputContext(isBook: false, accessories: [])
        first.setDeckPage(.keyboard)

        let model = fixture.makeModel()
        model.setLargeScreen(.pad)
        model.setInputContext(isBook: false, accessories: .keyboard)
        #expect(model.uiState.inputPanel == .hidden && model.uiState.deckSurface == nil)
        #expect(SessionPreferences(defaults: fixture.defaults).inputPanel == .systemKeyboard, "the next session without one opens with the keyboard")
        model.setInputContext(isBook: false, accessories: [])
        #expect(model.uiState.deckSurface == .keyboard, "and so does this one once it is gone")

        model.setInputContext(isBook: false, accessories: .keyboard)
        model.setDeckPage(.keyboard)
        #expect(model.uiState.deckSurface == .keyboard, "it can still be asked for")
        model.setInputContext(isBook: false, accessories: [])
        #expect(model.uiState.deckSurface == .keyboard)
    }

    @Test func aPanelChosenMeanwhileStays() throws {
        let model = try Fixture().makeModel()
        model.setLargeScreen(.pad)
        model.setDeckPage(.keyboard)
        model.setInputContext(isBook: false, accessories: .keyboard)
        model.setDeckPage(.trackpad)
        model.setInputContext(isBook: false, accessories: [])
        #expect(model.uiState.deckSurface == .trackpad)
    }

    /// The menu is More's where the keyboard has no button of its own.
    @Test func moreHasTheChoiceWhereThePanelsShareAButton() throws {
        let context = try Fixture().makeModel().commandContext
        let folded = ToolbarPlan(panels: .folded)
        #expect(SessionCommandCatalog.moreTiles(.collapsed, in: context, hasKeyboardChoice: true).contains(.keyboards))
        #expect(SessionCommandCatalog.moreTiles(folded, in: context, hasKeyboardChoice: true).contains(.keyboards))
        #expect(!SessionCommandCatalog.moreTiles(ToolbarPlan(), in: context, hasKeyboardChoice: true).contains(.keyboards))
        #expect(!SessionCommandCatalog.moreTiles(folded, in: context).contains(.keyboards))
        #expect(SessionCommandCatalog.moreTiles(ToolbarPlan(), in: context, hasKeyboardChoice: true, isLargeText: true).contains(.keyboards), "where a hold shows the button's name")
    }

    /// While its edge is dragged, the trackpad follows the finger at once.
    @Test func theTrackpadsEdgeSaysWhenItIsDragged() throws {
        let model = try Fixture().makeModel()
        model.setSidePanelWidth(320, isFinal: false)
        #expect(model.uiState.isSidePanelDragged)
        model.setSidePanelWidth(330)
        #expect(!model.uiState.isSidePanelDragged && model.uiState.sidePanelWidth == 330)
    }
}
