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

    /// Which rows a Mac's keyboard has is for the next layout to go by, also after the panels were closed.
    @Test func theRowOnTopIsRememberedForTheNextLayout() throws {
        let model = try Fixture().makeModel()
        func layout(aspect: CGFloat, panel: SessionLayout.Panel? = .keyboard) -> SessionLayout {
            let keyboard = DeckLayout.keyboardReach(in: ViewSize(width: 669, height: 951), bottomInset: 34, choice: .keyboard)
            let screen = SessionLayout.Screen(size: CGSize(width: 669, height: 951), safe: ViewInsets(top: 82, bottom: 34), keyboard: keyboard,
                                              aspect: aspect, hasOwnKeyboard: true)
            return SessionLayout(screen, panel: panel, contents: ToolbarContents(), hasAppRow: true, last: model.uiState.topRow)
        }
        // Just wide enough for both rows, unless the function keys have gone.
        #expect(model.uiState.topRow == nil && layout(aspect: 1.525).topRow?.replacesKeys == false)
        for aspect in [0.7, 1.525] as [CGFloat] {
            model.keepTopRow(layout(aspect: aspect).topRow)
            #expect(model.uiState.topRow?.replacesKeys == true)
        }
        #expect(layout(aspect: 1.525, panel: nil).topRow == nil)
        model.keepTopRow(layout(aspect: 1.525, panel: nil).topRow)
        #expect(layout(aspect: 1.525).topRow?.replacesKeys == true)
        model.keepTopRow(layout(aspect: 1.6).topRow)
        #expect(layout(aspect: 1.525).topRow?.replacesKeys == false)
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

    /// Held like a book or folded like a laptop and back, with the keyboard still attached.
    @Test(arguments: ["book", "laptop"], [false, true]) func foldingBringsUpNoKeyboardByItself(_ fold: String, detachesFolded: Bool) throws {
        let fixture = try Fixture(), model = fixture.makeModel()
        model.setLargeScreen(.duo)
        model.setInputContext(isBook: false, accessories: [])
        model.setDeckPage(.keyboard)
        model.setInputContext(isBook: false, accessories: .keyboard)
        #expect(model.uiState.inputPanel == .hidden)
        var attached = InputAccessories.keyboard
        if fold == "book" { model.setInputContext(isBook: true, accessories: attached) } else {
            model.setDeckDocked(true)
            // Another page there is for there alone.
            model.setDeckPage(.trackpad)
        }
        #expect(SessionPreferences(defaults: fixture.defaults).inputPanel == .systemKeyboard)
        if detachesFolded {
            attached = []
            model.setInputContext(isBook: fold == "book", accessories: attached)
        }
        if fold == "laptop" { model.setDeckDocked(false) }
        model.setInputContext(isBook: false, accessories: attached)
        #expect(model.uiState.inputPanel == (detachesFolded ? .systemKeyboard : .hidden))
        #expect(SessionPreferences(defaults: fixture.defaults).inputPanel == .systemKeyboard)
        model.setInputContext(isBook: false, accessories: [])
        #expect(model.uiState.deckSurface == .keyboard)
        let next = fixture.makeModel()
        next.setLargeScreen(.duo)
        next.setInputContext(isBook: false, accessories: [])
        #expect(next.uiState.deckSurface == .keyboard)
    }

    /// What the person asks for while it is attached is theirs, folded and back.
    @Test func aKeyboardAskedForComesBackAfterAFold() throws {
        for isBook in [false, true] {
            let model = try Fixture().makeModel()
            model.setLargeScreen(.duo)
            model.setInputContext(isBook: false, accessories: .keyboard)
            model.setDeckPage(.keyboard)
            if isBook { model.setInputContext(isBook: true, accessories: .keyboard) } else { model.setDeckDocked(true) }
            if !isBook { model.setDeckDocked(false) }
            model.setInputContext(isBook: false, accessories: .keyboard)
            #expect(model.uiState.deckSurface == .keyboard)
        }
    }

    /// iOS can report the keyboard first and the mouse a moment later. With a mouse nothing opens by itself.
    @Test(arguments: [false, true]) func turningTheKeyboardOffBesideAMouseOpensNothing(oneByOne: Bool) throws {
        let fixture = try Fixture(), first = fixture.makeModel()
        first.setLargeScreen(.pad)
        first.setInputContext(isBook: false, accessories: [])
        first.setDeckPage(.keyboard)
        let model = fixture.makeModel()
        model.setLargeScreen(.pad)
        if oneByOne { model.setInputContext(isBook: false, accessories: .keyboard, isDiscovering: true) }
        model.setInputContext(isBook: false, accessories: [.keyboard, .pointer], isDiscovering: true)
        model.setInputContext(isBook: false, accessories: [.keyboard, .pointer])
        #expect(model.uiState.inputPanel == .hidden)
        model.setInputContext(isBook: false, accessories: .pointer)
        #expect(model.uiState.inputPanel == .hidden)
        #expect(SessionPreferences(defaults: fixture.defaults).inputPanel == .systemKeyboard)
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

    // MARK: The switch beside the toolbar

    private func shows(_ model: SessionModel) -> Bool { model.showsKeyboardSwitch }

    @Test func theFirstKeyboardOnEachScreenHasTheSwitchUntilDone() throws {
        let fixture = try Fixture(), model = fixture.makeModel()
        for screen in LargeScreen.allCases {
            model.setInputPanel(.hidden)
            #expect(!shows(model))
            model.setLargeScreen(screen)
            #expect(!shows(model), "no keyboard is open")
            model.setDeckPage(.keyboard)
            #expect(shows(model) && model.uiState.keyboardChoice == .keyboard)
            // It stays while the keyboard under it changes, and changes nothing else.
            model.setKeyboardChoice(.system, isOnSwitch: true)
            #expect(shows(model) && model.uiState.keyboardChoice == .system && model.shownPage == .keyboard)
            model.setKeyboardChoice(.keyboard, isOnSwitch: true)
            #expect(shows(model) && model.uiState.deckSurface == .keyboard)
            model.endKeyboardSwitch()
            #expect(!shows(model) && model.uiState.deckSurface == .keyboard)
            for model in [model, fixture.makeModel()] {
                model.setLargeScreen(screen)
                model.setInputPanel(.hidden)
                #expect(!shows(model))
                model.setDeckPage(.keyboard)
                #expect(!shows(model), "Done is for good")
            }
        }
    }

    @Test func closedWithoutDoneItComesBackOnce() throws {
        let fixture = try Fixture()
        for time in 1...4 {
            // In a session of its own each time.
            let model = fixture.makeModel()
            model.setLargeScreen(.duo)
            #expect(model.uiState.keyboardChoice == (time == 1 ? .keyboard : .system))
            model.setDeckPage(.keyboard)
            #expect(shows(model) == (time <= 2), "time \(time)")
            if time == 1 { model.setKeyboardChoice(.system, isOnSwitch: true) }
            model.setDeckPage(.trackpad)
            #expect(!shows(model))
        }
        let pad = fixture.makeModel()
        pad.setLargeScreen(.pad)
        pad.setDeckPage(.keyboard)
        #expect(shows(pad), "the iPad has its own")
    }

    /// iOS can take its keyboard away by itself, right after it was chosen as well. The switch comes back with it however
    /// often that happens, until Done, and then no more.
    @Test func aKeyboardThatIOSTakesAwayDoesNotUseItUp() throws {
        let fixture = try Fixture(), model = fixture.makeModel()
        model.setLargeScreen(.pad)
        model.setDeckPage(.keyboard)
        #expect(shows(model))
        model.setKeyboardChoice(.system, isOnSwitch: true)
        for time in 1...4 {
            #expect(shows(model), "time \(time)")
            model.keyboardWentAway()
            #expect(!shows(model) && model.uiState.inputPanel == .hidden && model.uiState.keyboardChoice == .system)
            model.setDeckPage(.keyboard)
        }
        #expect(shows(model))
        model.keyboardWentAway()
        let next = fixture.makeModel()
        next.setLargeScreen(.pad)
        next.setDeckPage(.keyboard)
        #expect(shows(next), "nor in another session")
        next.endKeyboardSwitch()
        next.keyboardWentAway()
        next.setDeckPage(.keyboard)
        #expect(!shows(next))
    }

    /// Nor does a hardware keyboard, however often it is attached, or a session left with the switch showing.
    @Test func whatThePersonDidNotCloseDoesNotUseItUp() throws {
        let fixture = try Fixture()
        for _ in 1...3 {
            let model = fixture.makeModel()
            model.setLargeScreen(.pad)
            model.setInputContext(isBook: false, accessories: [])
            model.setDeckPage(.keyboard)
            for _ in 1...3 {
                #expect(shows(model))
                model.setInputContext(isBook: false, accessories: .keyboard)
                #expect(!shows(model) && model.uiState.inputPanel == .hidden)
                model.setInputContext(isBook: false, accessories: [])
            }
            #expect(shows(model))
        }
        let model = fixture.makeModel()
        model.setLargeScreen(.pad)
        for time in 1...3 {
            model.setDeckPage(.keyboard)
            #expect(shows(model) == (time <= 2))
            model.setInputPanel(.hidden)
        }
    }

    @Test func aChoiceInAMenuNeedsNoSwitch() throws {
        for choice in KeyboardChoice.allCases {
            for isShowing in [false, true] {
                let fixture = try Fixture(), model = fixture.makeModel()
                model.setLargeScreen(.pad)
                if isShowing {
                    model.setDeckPage(.keyboard)
                    #expect(shows(model))
                }
                model.setKeyboardChoice(choice)
                #expect(!shows(model) && model.uiState.keyboardChoice == choice)
                let next = fixture.makeModel()
                next.setLargeScreen(.pad)
                next.setDeckPage(.keyboard)
                #expect(!shows(next))
            }
        }
    }

    /// Chosen in More, MiniBook's keyboard is there as More closes. iOS's comes up over it.
    @Test(arguments: LargeScreen.allCases) func aChoiceInMoreWaitsOnlyForIOSsKeyboard(on screen: LargeScreen) async throws {
        let model = try await Fixture().connectedModel()
        defer { model.disconnect() }
        model.setLargeScreen(screen)
        model.setKeyboardChoice(.system)
        for (choice, waits) in [(KeyboardChoice.keyboard, false), (.system, true), (.keyboardAndTrackpad, false)] {
            model.openMore()
            #expect(model.controls.isMoreOpen)
            model.setKeyboardChoice(choice)
            #expect(!model.controls.isMoreOpen && model.uiState.isMoreGivingWay == waits && model.uiState.inputPanel == .systemKeyboard)
        }
    }

    /// Shut, folded or with a hardware keyboard there is none, and the turn is not used up by a fold.
    @Test func itNeedsAScreenWithAChoice() throws {
        let model = try Fixture().makeModel()
        model.setDeckPage(.keyboard)
        #expect(!shows(model), "an iPhone, or a shut Duo")
        model.setLargeScreen(.duo)
        #expect(shows(model))
        model.setDeckDocked(true)
        #expect(!shows(model))
        model.setDeckDocked(false)
        #expect(shows(model))
        model.setLargeScreen(nil)
        #expect(!shows(model))
        model.setLargeScreen(.duo)
        #expect(shows(model))

        let typing = try Fixture().makeModel()
        typing.setLargeScreen(.pad)
        typing.setInputContext(isBook: false, accessories: .keyboard)
        typing.setDeckPage(.keyboard)
        #expect(typing.uiState.deckSurface == .keyboard && !shows(typing))
    }

    @Test func aSessionThatOnlyShowsTheDesktopHasNoSwitch() throws {
        var fixture = try Fixture()
        fixture.computer.observeOnly = true
        let model = fixture.makeModel()
        model.setLargeScreen(.pad)
        model.setDeckPage(.keyboard)
        #expect(!shows(model))
    }
}
