// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import CoreGraphics
import Foundation
import RemoteDesktopCore
import RemoteDesktopInteraction
import Testing
@testable import MiniBookKit

@Suite struct SharedKeyLayoutTests {
    @Test(arguments: [0.0, 28.0, 84.0])
    func narrowerAccessoryKeepsItsKeysAndLeavesTheRestToThePad(left: Double) {
        let size = ViewSize(width: 450, height: 297)
        let keyboard = SharedKeyLayout(width: 366)
        let row = SharedKeyLayout(width: 366, originX: left)
        let pad = DeckLayout(sharedKeysIn: size, row: row)
        let notch = row.notch(in: size.width)
        #expect(pad.keyFrames.map(\.frame) == [row.shift])
        for (key, original) in [(row.shift, keyboard.shift), (row.paste, keyboard.paste)] {
            #expect(abs(key.midX - original.midX - left) < 0.001)
            #expect(key.size == original.size)
            #expect(notch.contains(key.center))
            #expect(!pad.trackpadRegions.contains { $0.contains(key.center) })
        }
        var deck = DeckTouchRecognizer()
        (deck.regions, deck.keys, deck.keyFrames, deck.showsKeys) = (pad.trackpadRegions, pad.keys, pad.keyFrames, true)
        func claims(_ point: ViewPoint) -> Bool { deck.claims(point) }
        #expect(claims(row.shift.center))
        #expect(!claims(row.paste.center))
        #expect(!claims(ViewPoint(x: row.shift.maxX + 1, y: 22)))
        #expect(!claims(ViewPoint(x: notch.minX + 1, y: 22)))
        #expect(claims(ViewPoint(x: notch.minX - 1, y: 22)))
        #expect(claims(ViewPoint(x: row.paste.midX, y: notch.maxY + 1)))
        #expect(claims(ViewPoint(x: 436, y: 120)))
        if notch.maxX < size.width {
            #expect(!claims(ViewPoint(x: notch.maxX - 1, y: 22)))
            #expect(claims(ViewPoint(x: notch.maxX + 1, y: 22)))
            #expect(claims(ViewPoint(x: 436, y: 22)))
        }
    }

    @Test(arguments: [0.0, 28.0])
    func withoutPasteThePadReclaimsItsSpaceAndShiftStaysPut(inset: Double) {
        let size = ViewSize(width: 386, height: 300)
        let row = SharedKeyLayout(width: size.width - 2 * inset, originX: inset)
        let practice = SharedKeyLayout(width: size.width - 2 * inset, originX: inset, showsPaste: false)
        let pad = DeckLayout(sharedKeysIn: size, row: practice)
        #expect(pad.keyFrames.map(\.frame) == [row.shift])
        #expect(!practice.notch(in: size.width).contains(row.paste.center))
        #expect(pad.trackpadRegions.contains { $0.contains(row.paste.center) })
        #expect(!pad.trackpadRegions.contains { $0.contains(row.shift.center) })
    }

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
        #expect(samples.map(\.phase) == [.began, .moved])
        #expect(samples.first?.location == paste)
        #expect(samples.last?.location == ViewPoint(x: paste.x, y: paste.y + 12))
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

        model.pointing { model.pointerMoved(to: ViewPoint(x: 140, y: 120)) }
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
        #expect(ModifierSuggestion.suggestions(for: [.leftOption, .leftShift], on: .mac).count == 2)
        for kind in [DesktopKind.mac, .omarchy] { #expect(ModifierSuggestion.suggestions(for: [], on: kind).isEmpty) }
        #expect(ModifierSuggestion.suggestions(for: .leftCommand, on: .other).isEmpty)
    }

    /// What Ctrl does is up to the app in front, which is not known: in a terminal Ctrl-C stops what is running.
    @Test func omarchyIsPromisedNothingForCtrl() async throws {
        for modifiers in [KeyModifiers.leftControl, [.leftControl, .leftShift], [.leftControl, .leftOption]] {
            #expect(ModifierSuggestion.suggestions(for: modifiers, on: .omarchy).isEmpty)
        }
        var scenario = fastScenario()
        scenario.desktopEnvironment = .hyprland
        let fixture = try Fixture([scenario]), model = try await fixture.connectedModel()
        defer { model.disconnect() }
        #expect(model.desktopKind == .omarchy)
        model.setInputPanel(.trackpad)
        model.tapModifier(.control)
        #expect(model.modifierSuggestions.isEmpty)
        // The keys themselves go out as ever.
        model.perform(Shortcut(id: "c", title: "C", category: .editing, modifiers: [], key: .c))
        let keys = fixture.backend.sessions[0].receivedInput.compactMap(\.key)
        #expect(keys.contains { $0.key == .c && $0.modifiers.hasControl })
        #expect(model.clipboard.sendCount == 0, "nothing of this device's clipboard goes with it")
    }

    @Test func aPointerThatGlidesOnIsNotPointing() async throws {
        let model = try await Fixture().connectedModel()
        defer { model.disconnect() }
        model.setInputMode(.trackpad)
        model.setInputPanel(.trackpad)
        flick(model)
        model.tapModifier(.command)
        let armed = model.uiState.pointer
        try await waitUntil { model.uiState.pointer.x > armed.x + 5 }
        #expect(!model.modifierSuggestions.isEmpty)
        try await waitUntil { model.stageTrackpad.isIdle }
        #expect(!model.modifierSuggestions.isEmpty)
        model.pointing { model.pointerMoved(to: ViewPoint(x: 60, y: 60)) }
        #expect(model.modifierSuggestions.isEmpty)
    }

    @Test func aStepThatMovesNothingIsNotPointingEither() async throws {
        let fixture = try Fixture(), model = try await fixture.connectedModel()
        defer { model.disconnect() }
        model.setInputPanel(.trackpad)
        model.tapModifier(.command)
        model.pointing {}
        #expect(!model.modifierSuggestions.isEmpty)
        // Someone moves the computer's own mouse.
        fixture.backend.sessions[0].simulateRemotePointerMove(to: PixelPoint(x: 40, y: 40))
        try await waitUntil { model.uiState.pointer == PixelPoint(x: 40, y: 40) }
        #expect(!model.modifierSuggestions.isEmpty)
    }
}

/// The ring around the pointer.
@MainActor @Suite struct DragMarkTests {
    /// A finger held still until the press is long, by the session's own timer, and then moved.
    private func drag(_ model: SessionModel, on surface: SessionModel.TouchSurface = .stage) async throws {
        var isLong = false
        model.onFeedback = { if $0 == .longPress { isLong = true } }
        touch(model, .began, x: 200, on: surface)
        #expect(!model.uiState.isDragging)
        try await waitUntil { isLong }
        for x in [220.0, 240, 260] { touch(model, .moved, x: x, on: surface) }
    }

    private func touch(_ model: SessionModel, _ phase: TouchSample.Phase, x: Double, on surface: SessionModel.TouchSurface = .stage) {
        model.handleTouches([TouchSample(id: 1, phase: phase, location: ViewPoint(x: x, y: 150), timestamp: ProcessInfo.processInfo.systemUptime)], on: surface)
    }

    @Test(arguments: [SessionModel.TouchSurface.stage, .deck], [TouchSample.Phase.ended, .cancelled])
    func itIsOneSessionsAndGoesWithTheFinger(surface: SessionModel.TouchSurface, end: TouchSample.Phase) async throws {
        let one = try await Fixture().connectedModel(), other = try await Fixture().connectedModel()
        defer { one.disconnect(); other.disconnect() }
        try await drag(one, on: surface)
        #expect(one.uiState.isDragging && !other.uiState.isDragging)
        // Neither a click nor a finger that comes and goes in the other one ends it.
        other.pointerButtons(.primary, at: ViewPoint(x: 50, y: 50))
        other.pointerButtons([], at: ViewPoint(x: 50, y: 50))
        touch(other, .began, x: 90)
        touch(other, .cancelled, x: 90)
        #expect(one.uiState.isDragging && !other.uiState.isDragging)
        touch(one, end, x: 260, on: surface)
        #expect(!one.uiState.isDragging)
    }

    @Test(arguments: [0, 1, 2]) func itEndsWithoutTheFingerToo(way: Int) async throws {
        let fixture = try Fixture(), model = try await fixture.connectedModel()
        defer { model.disconnect() }
        try await drag(model)
        #expect(model.uiState.isDragging)
        switch way {
        case 0: model.cancelGestures()
        case 1: model.releaseAllInput()
        default:
            model.disconnect()
            try await waitUntil { model.phase != .connected }
        }
        #expect(!model.uiState.isDragging)
    }

    /// The button is where it ends up before what happened on the way is told.
    @Test func aDragThatIsAlreadyOverLeavesNoRing() throws {
        let ui = try Fixture().makeModel().uiState
        ui.noted(.dragBegan, isHolding: false)
        #expect(!ui.isDragging)
        ui.noted(.click, isHolding: true)
        #expect(!ui.isDragging)
        ui.noted(.dragBegan, isHolding: true)
        #expect(ui.isDragging)
        ui.pointerDragEnded()
        #expect(!ui.isDragging)
    }
}

@MainActor @Suite struct OverviewPictureTests {
    private nonisolated static func image(_ width: Int) -> CGImage? {
        CGContext(data: nil, width: width, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage()
    }

    @Test func itIsReadElsewhereAndBelongsToItsDisplay() async {
        let picture = OverviewPicture()
        await picture.load(DisplayID(1), shown: { DisplayID(1) }) {
            #expect(!Thread.isMainThread)
            return Self.image(3)
        }
        #expect(picture.image(of: DisplayID(1))?.width == 3)
        #expect(picture.image(of: DisplayID(2)) == nil && picture.image(of: nil) == nil)
        await picture.load(DisplayID(1), shown: { DisplayID(2) }) { Self.image(4) }
        #expect(picture.image(of: DisplayID(1)) == nil, "it went meanwhile")
    }

    /// The caller does something else before the slow read-back is done, which takes its thread for a while as a real
    /// one does.
    @Test(arguments: [false, true]) func whatComesLateIsDropped(isCleared: Bool) async {
        let picture = OverviewPicture(), (started, start) = AsyncStream.makeStream(of: Void.self)
        async let slow: Void = picture.load(DisplayID(1), shown: { DisplayID(1) }) {
            start.finish()
            Thread.sleep(forTimeInterval: 0.3)
            return Self.image(3)
        }
        for await _ in started {}
        #expect(picture.image(of: DisplayID(1)) == nil)
        if isCleared { picture.clear() } else { await picture.load(DisplayID(1), shown: { DisplayID(1) }) { Self.image(5) } }
        await slow
        #expect(picture.image(of: DisplayID(1))?.width == (isCleared ? nil : 5))
    }
}

@MainActor @Suite struct AccessoryDiscoveryTests {
    @Test func whatAScriptAttachesIsReportedWhenItSays() async throws {
        let none = AccessoryDiscovery(arguments: ["-MiniBookUITestMode"])
        none.start()
        #expect(none.attached == [])
        let now = AccessoryDiscovery(arguments: ["-MiniBookUITestMode", "-MiniBookAccessories", "keyboard,pointer"])
        now.start()
        #expect(now.attached == [.keyboard, .pointer] && !now.isSettled)
        let late = AccessoryDiscovery(arguments: ["-MiniBookAccessories", "pointer", "-MiniBookAccessoryDelay", "100"])
        late.start()
        #expect(late.attached == [])
        try await waitUntil { late.attached == .pointer }
        try await waitUntil { late.isSettled }
    }

    @Test func aMouseFoundAMomentLaterWasThereFromTheStart() throws {
        let fixture = try Fixture()
        fixture.makeModel().setInputPanel(.trackpad)
        let model = fixture.makeModel()
        model.setInputContext(isBook: false, accessories: [], isDiscovering: true)
        #expect(model.uiState.inputPanel == .trackpad)
        model.setInputContext(isBook: false, accessories: .pointer, isDiscovering: true)
        #expect(model.uiState.inputPanel == .hidden)
        #expect(SessionPreferences(defaults: fixture.defaults).inputPanel == .trackpad)
        model.setInputContext(isBook: false, accessories: .pointer)
        model.setInputContext(isBook: false, accessories: [])
        #expect(model.uiState.inputPanel == .hidden, "unplugged later, nothing moves")
    }

    @Test(arguments: ["settled", "chosen", "pointed"]) func aMouseThatComesLaterMovesNothing(after event: String) async throws {
        let fixture = try Fixture()
        fixture.makeModel().setInputPanel(.trackpad)
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        model.setInputContext(isBook: false, accessories: [], isDiscovering: true)
        switch event {
        case "settled": model.setInputContext(isBook: false, accessories: [])
        case "chosen": model.setInputPanel(.systemKeyboard)
        default: model.pointing { model.pointerMoved(to: ViewPoint(x: 140, y: 120)) }
        }
        let panel = model.uiState.inputPanel
        model.setInputContext(isBook: false, accessories: .pointer, isDiscovering: event != "settled")
        #expect(model.uiState.inputPanel == panel && panel != .hidden)
    }
}

@MainActor @Suite struct InputPanelContextTests {
    private func saved(_ fixture: Fixture) -> InputPanel { SessionPreferences(defaults: fixture.defaults).inputPanel }

    @Test(arguments: [false, true])
    func openingInALaptopUsesTheOriginalDevicesWhenUnfolded(hadPointer: Bool) throws {
        let fixture = try Fixture()
        fixture.makeModel().setInputPanel(.trackpad)
        let model = fixture.makeModel()
        model.setDeckDocked(true)
        model.setInputContext(isBook: false, accessories: [], isDiscovering: true)
        model.setInputContext(isBook: false, accessories: hadPointer ? .pointer : [])
        let later: InputAccessories = hadPointer ? [] : .pointer
        model.setInputContext(isBook: false, accessories: later)
        #expect(model.uiState.inputPanel == .trackpad)
        model.setDeckDocked(false)
        model.setInputContext(isBook: false, accessories: later)
        #expect(model.uiState.inputPanel == (hadPointer ? .hidden : .trackpad))
        #expect(saved(fixture) == .trackpad)
        let next = fixture.makeModel()
        next.setInputContext(isBook: false, accessories: later)
        #expect(next.uiState.inputPanel == (hadPointer ? .trackpad : .hidden))
    }

    @Test func theDockedViewCanReportItsDevicesBeforeTheFold() throws {
        let fixture = try Fixture()
        fixture.makeModel().setInputPanel(.trackpad)
        let model = fixture.makeModel()
        model.setInputContext(isBook: false, accessories: .pointer, isDocked: true)
        #expect(model.uiState.inputPanel == .trackpad)
        model.setDeckDocked(true)
        model.setDeckDocked(false)
        model.setInputContext(isBook: false, accessories: [])
        #expect(model.uiState.inputPanel == .hidden)
    }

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

    /// Nothing is kept free for a panel, and nothing else is rearranged.
    @Test func aKeyboardWithAMouseLeavesAllTheRoomToTheDesktop() throws {
        let fixture = try Fixture()
        fixture.makeModel().setInputPanel(.trackpad)
        let model = fixture.makeModel()
        model.setUprightPanel(height: 319)
        let isCollapsed = model.uiState.areControlsCollapsed, place = model.uiState.controlStripPosition, isFull = model.uiState.isFullScreen
        model.setInputContext(isBook: false, accessories: [.keyboard, .pointer])
        #expect(model.uiState.inputPanel == .hidden && model.uiState.inputInsets == .zero && model.uiState.viewport.obstructionInsets == .zero)
        #expect(model.uiState.areControlsCollapsed == isCollapsed && model.uiState.controlStripPosition == place && model.uiState.isFullScreen == isFull)
        // One tap away, and remembered for both together only.
        model.toggleInputPanel()
        #expect(model.uiState.inputPanel == .trackpad)
        let mouse = fixture.makeModel(), both = fixture.makeModel(), book = fixture.makeModel()
        mouse.setInputContext(isBook: false, accessories: .pointer)
        both.setInputContext(isBook: false, accessories: [.keyboard, .pointer])
        book.setInputContext(isBook: true, accessories: [.keyboard, .pointer])
        #expect(mouse.uiState.inputPanel == .hidden && both.uiState.inputPanel == .trackpad && book.uiState.inputPanel == .trackpad)
        // Folded like a laptop the lower pane keeps its panel.
        let laptop = fixture.makeModel()
        laptop.setDeckDocked(true)
        laptop.setInputContext(isBook: false, accessories: [.keyboard, .pointer])
        #expect(laptop.uiState.deckSurface != nil)
    }

    /// iOS can take a phone's keyboard away by itself.
    @Test func aKeyboardThatWasTakenIsStillTheChoice() throws {
        let fixture = try Fixture(), model = fixture.makeModel()
        model.setInputContext(isBook: false, accessories: [])
        model.setInputPanel(.systemKeyboard)
        model.keyboardWentAway()
        #expect(model.uiState.inputPanel == .hidden)
        // Nor does anything else that is saved meanwhile lose it.
        model.setFullScreen(true)
        #expect(saved(fixture) == .systemKeyboard)
        #expect(fixture.makeModel().uiState.inputPanel == .systemKeyboard)
        model.setInputContext(isBook: true, accessories: [])
        model.setInputContext(isBook: false, accessories: [])
        #expect(model.uiState.inputPanel == .systemKeyboard, "and it comes back with the next turn")

        model.keyboardWentAway()
        model.toggleInputPanel()
        #expect(model.uiState.inputPanel == .systemKeyboard)
        model.setInputPanel(.hidden)
        #expect(saved(fixture) == .hidden, "that is a choice")
        let next = fixture.makeModel()
        next.setInputContext(isBook: false, accessories: [])
        #expect(next.uiState.inputPanel == .hidden)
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
