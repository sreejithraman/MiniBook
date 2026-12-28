// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopInteraction
import Testing
@testable import MiniBookKit

@Suite struct SharedKeyLayoutTests {
    @Test(arguments: [359.0, 386.0, 424.0, 900.0])
    func shiftAndPasteStandInTheSamePlaceOnBothPanels(width: Double) {
        let row = SharedKeyLayout(width: width), pad = DeckLayout(sharedKeysIn: ViewSize(width: width, height: 300))
        #expect(pad.keyFrames.map(\.frame) == [row.shift])
        #expect(abs(row.paste.maxX - width) < 0.001)
        #expect(row.escape.minX >= 0 && row.escape.maxX < row.tab.minX && row.tab.maxX < row.direction.minX && row.direction.maxX < row.shift.minX)
        #expect([row.escape, row.tab, row.direction, row.shift, row.paste].allSatisfy { $0.width >= 44 && $0.height >= 44 })
        // Everything else on the pad is trackpad, up to the two keys, and neither key is.
        for key in [row.shift, row.paste] { #expect(!pad.trackpadRegions.contains { $0.contains(key.center) }) }
        for key in [row.escape, row.tab, row.direction] { #expect(pad.trackpadRegions.contains { $0.contains(key.center) }) }
    }
}

@Suite struct SharedKeyTouchTests {
    private let layout = DeckLayout(sharedKeysIn: ViewSize(width: 386, height: 300))

    private func recognizer() -> DeckTouchRecognizer {
        var deck = DeckTouchRecognizer()
        (deck.regions, deck.keys, deck.keyFrames, deck.keyUnit, deck.showsKeys) = (layout.trackpadRegions, layout.keys, layout.keyFrames, layout.keyUnit, true)
        return deck
    }

    private func touch(_ deck: inout DeckTouchRecognizer, _ phase: TouchSample.Phase, _ point: ViewPoint, at time: Double, id: Int = 1) -> [DeckTouchRecognizer.Effect] {
        deck.admit([TouchSample(id: id, phase: phase, location: point, timestamp: time)], tapSlop: 10, hitTested: true)
    }

    private var shift: ViewPoint { layout.keys.center }

    @Test func aTapOnShiftLatchesIt() {
        var deck = recognizer()
        #expect(touch(&deck, .began, shift, at: 0).isEmpty)
        #expect(touch(&deck, .ended, shift, at: 0.1) == [.modifierTapped(SharedKeyLayout.shiftKey)])
    }

    @Test(arguments: [0.05, 0.25]) func aStrokeAcrossShiftOnlyMovesThePointer(time: Double) {
        var deck = recognizer()
        _ = touch(&deck, .began, shift, at: 0)
        let moved = ViewPoint(x: shift.x - 14, y: shift.y)
        var effects = touch(&deck, .moved, moved, at: time)
        effects += touch(&deck, .ended, moved, at: time + 0.1)
        #expect(effects.count == 2)
        for effect in effects { if case .trackpad = effect {} else { Issue.record("sent \(effect)") } }
        #expect(!deck.isTracking && deck.growth == 0)
    }

    /// The control hands its finger over from where it came down.
    @Test func aStrokeFromPasteIsTheTrackpads() {
        var deck = recognizer()
        let paste = SharedKeyLayout(width: 386).paste.center
        let isClaimed = deck.claims(paste)
        #expect(!isClaimed)
        #expect(touch(&deck, .began, paste, at: 0).isEmpty)
        guard case .trackpad(let samples)? = touch(&deck, .moved, ViewPoint(x: paste.x, y: paste.y + 12), at: 0.05).first else {
            Issue.record("not the trackpad's")
            return
        }
        #expect(samples.map(\.phase) == [.began])
    }

    @Test func aCancelledFingerLeavesShiftAsItWas() {
        var deck = recognizer()
        _ = touch(&deck, .began, shift, at: 0)
        #expect(touch(&deck, .cancelled, shift, at: 0.1).isEmpty)
        #expect(deck.pressedKeys.isEmpty)
    }

    @Test func shiftHeldByOneFingerAppliesToWhatAnotherPoints() {
        var deck = recognizer()
        let pad = ViewPoint(x: 100, y: 200)
        _ = touch(&deck, .began, shift, at: 0)
        _ = touch(&deck, .began, pad, at: 0.05, id: 2)
        #expect(touch(&deck, .moved, ViewPoint(x: 150, y: 200), at: 0.1, id: 2).first == .keyDown(SharedKeyLayout.shiftKey))
        _ = touch(&deck, .ended, ViewPoint(x: 150, y: 200), at: 0.2, id: 2)
        #expect(touch(&deck, .ended, shift, at: 0.3) == [.keyUp(SharedKeyLayout.shiftKey)])
    }
}

@Suite struct DirectionSlideTests {
    private func slide(_ offsets: [(Double, Double)]) -> [DirectionSlide.Direction?] {
        var slide = DirectionSlide()
        return offsets.compactMap { slide.move(to: ViewVector(dx: $0.0, dy: $0.1)) ? .some(slide.direction) : nil }
    }

    @Test func itPressesAtOnceTurnsAndStopsInTheMiddle() {
        #expect(slide([(3, 2), (-14, 1), (-30, 4), (0, -30), (1, 1), (0, 20), (25, 5)]) == [.left, .up, nil, .down, .right])
    }

    @Test func aFingerAtTheEdgeDoesNotPressAgainAndAgain() {
        #expect(slide([(13, 0), (11, 0), (13, 0), (10, 0), (12.5, 0)]) == [.right])
        #expect(slide([(20, 18), (18, 20), (20, 19), (19, 20)]) == [.right], "nor on the diagonal")
    }

    @Test func onlyAFingerThatStayedIsATap() {
        var slide = DirectionSlide()
        _ = slide.move(to: ViewVector(dx: 5, dy: 5))
        #expect(!slide.hasSlid)
        _ = slide.move(to: ViewVector(dx: 15, dy: 0))
        _ = slide.move(to: .zero)
        #expect(slide.hasSlid && slide.direction == nil)
    }
}

@MainActor @Suite struct SharedInputTests {
    @Test func aHeldDirectionRepeatsUntilItIsLetGo() async throws {
        let model = try await Fixture().connectedModel()
        model.holdArrow(.left, after: nil)
        #expect(model.hasHeldKeys && model.inputTally.keyPresses == 1)
        try await waitUntil { model.inputTally.keyPresses >= 3 }
        model.holdArrow(.up, after: .left)
        let turned = model.inputTally.keyPresses
        model.holdArrow(nil, after: .up)
        #expect(!model.hasHeldKeys)
        try await Task.sleep(for: KeyboardState.repeatDelay + .milliseconds(200))
        #expect(model.inputTally.keyPresses == turned)
    }

    @Test func aDirectionUsesUpAModifierForOneKeyAndKeepsALockedOne() async throws {
        let model = try await Fixture().connectedModel()
        model.tapModifier(.shift)
        model.tapModifier(.command)
        model.tapModifier(.command)
        model.holdArrow(.right, after: nil)
        model.holdArrow(nil, after: .right)
        #expect(model.uiState.modifiers.state(of: .shift) == .off)
        #expect(model.uiState.modifiers.state(of: .command) == .locked)
    }

    @Test func suggestionsFollowTheModifiersUntilThePersonPoints() async throws {
        let model = try await Fixture().connectedModel()
        model.tapModifier(.command)
        #expect(model.modifierSuggestions.isEmpty, "with no panel to press the next key on")
        model.setInputPanel(.trackpad)
        #expect(model.modifierSuggestions.map(\.id).contains("editing.copy"))
        #expect(model.uiState.modifiers.invitesShift)
        model.tapModifier(.shift)
        #expect(model.modifierSuggestions.map(\.id) == ["selection.lineStart", "selection.lineEnd", "selection.top", "selection.bottom"])
        #expect(!model.uiState.modifiers.invitesShift)

        model.uiState.pointer = PixelPoint(x: 40, y: 40)
        #expect(model.modifierSuggestions.isEmpty)
        #expect(model.uiState.modifiers.isActive(.command) && model.uiState.modifiers.isActive(.shift), "pointing keeps them for the click")
        model.tapModifier(.shift)
        model.tapModifier(.shift)
        #expect(!model.modifierSuggestions.isEmpty, "another combination is offered afresh")
        model.perform(model.modifierSuggestions[0])
        #expect(model.uiState.modifiers.isEmpty && model.modifierSuggestions.isEmpty)
    }

    @Test func modifiersSurviveASwapOfPanels() async throws {
        let model = try await Fixture().connectedModel()
        model.setInputPanel(.systemKeyboard)
        model.tapModifier(.shift)
        model.setTrackpadInKeyboard(true)
        #expect(model.uiState.modifiers.state(of: .shift) == .oneShot)
        model.setTrackpadInKeyboard(false)
        #expect(model.uiState.modifiers.state(of: .shift) == .oneShot)
    }

    @Test func omarchyHasItsOwnSuggestionsAndAnUnknownComputerNone() {
        #expect(ModifierSuggestion.suggestions(for: .leftCommand, on: .omarchy).map(\.omarchy) == [.terminal, .menu, .fullScreen, .close])
        #expect(ModifierSuggestion.suggestions(for: [.leftControl, .leftShift], on: .omarchy).count == 2)
        for kind in [DesktopKind.mac, .omarchy] { #expect(ModifierSuggestion.suggestions(for: [], on: kind).isEmpty) }
        #expect(ModifierSuggestion.suggestions(for: .leftCommand, on: .other).isEmpty)
    }
}

@MainActor @Suite struct InputPanelContextTests {
    private func saved(_ fixture: Fixture) -> InputPanel { SessionPreferences(defaults: fixture.defaults).inputPanel }

    @Test func aBookStartsSplitAndRemembersAHiddenTrackpad() throws {
        let fixture = try Fixture(), model = fixture.makeModel()
        model.setInputContext(isBook: false, accessories: [])
        #expect(model.uiState.inputPanel == .hidden)
        model.setInputContext(isBook: true, accessories: [])
        #expect(model.uiState.inputPanel == .trackpad)
        // Anything else that is saved meanwhile does not carry the book's trackpad along.
        model.setFullScreen(true)
        #expect(saved(fixture) == .hidden)
        model.setInputContext(isBook: false, accessories: [])
        #expect(model.uiState.inputPanel == .hidden)

        model.setInputContext(isBook: true, accessories: [])
        model.setInputPanel(.hidden)
        model.setInputContext(isBook: false, accessories: [])
        model.setInputPanel(.systemKeyboard)
        model.setInputContext(isBook: true, accessories: [])
        #expect(model.uiState.inputPanel == .hidden)
        #expect(saved(fixture) == .systemKeyboard)
        let next = fixture.makeModel()
        next.setInputContext(isBook: true, accessories: .pointer)
        #expect(next.uiState.inputPanel == .hidden, "also in the next session, and before a mouse has a say")
        next.setInputPanel(.trackpad)
        next.setInputContext(isBook: false, accessories: [])
        next.setInputContext(isBook: true, accessories: [])
        #expect(next.uiState.inputPanel == .trackpad)
    }

    @Test func aBookTurnedIntoALaptopAndBackKeepsBothChoices() throws {
        let fixture = try Fixture(), model = fixture.makeModel()
        model.setInputPanel(.systemKeyboard)
        model.setInputContext(isBook: false, accessories: [])
        model.setInputContext(isBook: true, accessories: [])
        model.setDeckDocked(true)
        #expect(model.uiState.deckSurface == .keyboard)
        model.setInputContext(isBook: false, accessories: [])
        model.setDeckDocked(false)
        #expect(model.uiState.inputPanel == .systemKeyboard)
        model.setInputContext(isBook: true, accessories: [])
        #expect(model.uiState.inputPanel == .trackpad)
        #expect(saved(fixture) == .systemKeyboard)
    }

    @Test func aMouseAtTheStartHidesTheTrackpadUntilItIsWanted() throws {
        let fixture = try Fixture()
        fixture.makeModel().setInputPanel(.trackpad)
        for accessories in [InputAccessories.pointer, [.keyboard, .pointer]] {
            let model = fixture.makeModel()
            model.setInputContext(isBook: false, accessories: accessories)
            #expect(model.uiState.inputPanel == .hidden)
            model.toggleInputPanel()
            #expect(model.uiState.inputPanel == .trackpad)
            let next = fixture.makeModel()
            next.setInputContext(isBook: false, accessories: accessories)
            #expect(next.uiState.inputPanel == .trackpad, "an explicit choice wins")
            next.setInputPanel(.hidden)
            #expect(saved(fixture) == .trackpad, "what there is without a mouse stays")
        }
    }

    @Test func aKeyboardAloneOrOneThatComesLaterChangesNothing() throws {
        let fixture = try Fixture()
        fixture.makeModel().setInputPanel(.trackpad)
        let model = fixture.makeModel()
        model.setInputContext(isBook: false, accessories: .keyboard)
        #expect(model.uiState.inputPanel == .trackpad)
        model.setInputContext(isBook: false, accessories: [.keyboard, .pointer])
        #expect(model.uiState.inputPanel == .trackpad)
    }

    /// The app can go while the device is held like a book.
    @Test func aBookLeftBehindDoesNotHoldTheNextSession() throws {
        let fixture = try Fixture()
        fixture.makeModel().setInputContext(isBook: true, accessories: [])
        let model = fixture.makeModel()
        #expect(model.uiState.inputPanel == .hidden)
        model.setInputContext(isBook: false, accessories: [])
        model.setInputPanel(.trackpad)
        #expect(saved(fixture) == .trackpad)
    }
}

@Suite struct WindowZoomTests {
    private func viewport() -> ViewportModel {
        ViewportModel(viewSize: ViewSize(width: 400, height: 300), contentSize: PixelSize(width: 2000, height: 1200), deviceScale: 2)
    }

    @Test func aWholeWindowIsInSightAndCentred() {
        var viewport = viewport()
        let window = ViewRect(x: 600, y: 300, width: 800, height: 400)
        viewport.show(window, wholeHeight: true, focus: .zero)
        let (from, to) = (viewport.viewPoint(for: PixelPoint(x: window.minX, y: window.minY)), viewport.viewPoint(for: PixelPoint(x: window.maxX, y: window.maxY)))
        #expect(abs(from.x - 8) < 0.01 && abs(to.x - 392) < 0.01)
        #expect(from.y >= 8 && to.y <= 292 && abs(from.y + to.y - 300) < 0.01)
    }

    @Test func aTallWindowsWidthKeepsThePointerInSightAndStopsAtItsEdges() {
        let window = ViewRect(x: 200, y: 100, width: 500, height: 1000)
        for y in [120.0, 600, 1080] {
            var viewport = viewport()
            viewport.show(window, wholeHeight: false, focus: PixelPoint(x: 300, y: y))
            #expect(abs(viewport.scale - 384.0 / 500) < 0.0001)
            let at = viewport.viewPoint(for: PixelPoint(x: 300, y: y))
            #expect(at.y >= 8 && at.y <= 292)
            #expect(viewport.viewPoint(for: PixelPoint(x: 0, y: window.minY)).y <= 8.01)
            #expect(viewport.viewPoint(for: PixelPoint(x: 0, y: window.maxY)).y >= 291.99)
        }
    }
}
