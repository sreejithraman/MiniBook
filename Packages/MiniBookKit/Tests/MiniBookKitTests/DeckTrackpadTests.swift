// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0
// Modified 2026-12-12 for MiniBook.
// Modified 2026-12-12. Test the laptop deck and session controls.

import Foundation
import RemoteDesktopCore
import RemoteDesktopInteraction
import Testing
@testable import MiniBookKit

/// The deck's surface in each layout, in points: the deck less the margin around the surface.
private enum Surface {
    static let duoLaptopPose = ViewSize(width: 657, height: 420)
    static let duoOpenUpright = ViewSize(width: 657, height: 366)
    static let duoOpenOnItsSide = ViewSize(width: 939, height: 283)
    static let duoClosedUpright = ViewSize(width: 454, height: 274)
    static let duoClosedOnItsSide = ViewSize(width: 666, height: 256)
    static let iPadUpright = ViewSize(width: 1012, height: 366)
    static let iPadOnItsSide = ViewSize(width: 1354, height: 366)
    static let iPhoneUpright = ViewSize(width: 381, height: 350)
    static let iPhoneOnItsSide = ViewSize(width: 840, height: 256)

    static let all = [
        duoLaptopPose, duoOpenUpright, duoOpenOnItsSide, duoClosedUpright, duoClosedOnItsSide,
        iPadUpright, iPadOnItsSide, iPhoneUpright, iPhoneOnItsSide,
    ]
}

private func intersects(_ a: ViewRect, _ b: ViewRect) -> Bool {
    a.minX < b.maxX && b.minX < a.maxX && a.minY < b.maxY && b.minY < a.maxY
}

/// The height of a full row of keys, and the width of a one-unit key's cell, in `layout`.
private func cell(of layout: DeckLayout) -> (width: Double, height: Double) {
    let weights = layout.keyboard.rows.reduce(0) { $0 + $1.heightFactor }
    let gaps = DeckLayout.keySpacing * Double(layout.keyboard.rows.count - 1)
    return (
        (layout.keys.width + DeckLayout.keySpacing) / layout.keyboard.unitWidth,
        min(DeckLayout.maximumRowHeight, (layout.keys.height - gaps) / weights)
    )
}

@Suite struct DeckLayoutTests {
    @Test(arguments: [Surface.duoLaptopPose, Surface.duoOpenUpright, Surface.iPadUpright, Surface.iPadOnItsSide,
                      Surface.iPhoneUpright, ViewSize(width: 657, height: 360)])
    func theKeyboardLeavesOneContinuousTrackpadBelowSpace(size: ViewSize) throws {
        let layout = DeckLayout(in: size)
        #expect(layout.trackpadRegions.count == 1)
        let pad = try #require(layout.trackpadRegions.last)
        #expect(layout.keys.minY == 0 && layout.keys.width == size.width)
        #expect(pad.minY > layout.keys.maxY && pad.maxY == size.height)
        #expect(pad.width == size.width && pad.height >= 90)
        #expect(cell(of: layout).height >= 38)
        #expect(layout.keyboard == .ansi)
    }

    @Test(arguments: [ViewSize(width: 657, height: 365), ViewSize(width: 370, height: 251)])
    func theLaptopKeepsTheTrackpadEvenOnAShortLowerPane(size: ViewSize) throws {
        let layout = DeckLayout(in: size, docked: true)
        let pad = try #require(layout.trackpadRegions.first)
        #expect(layout.trackpadRegions.count == 1)
        #expect(pad.minY >= layout.keys.maxY + DeckLayout.keySpacing)
        #expect(pad.height >= 64 && pad.width == size.width)
        #expect(cell(of: layout).height >= 30)
        #expect(layout.keyboard == (size.height > 300 ? .ansi : .ansiCompact))
        for key in layout.keyFrames {
            #expect(!intersects(key.frame, pad))
        }
    }

    /// The workspace strip stands in for the function row, which leaves the keys full height.
    @Test func underTheWorkspaceStripTheKeysHaveNoFunctionRow() throws {
        let size = ViewSize(width: 653, height: 345)
        let layout = DeckLayout(in: size, docked: true, functionRow: false)
        let pad = try #require(layout.trackpadRegions.first)
        #expect(layout.keyboard == .ansiCompact)
        #expect(cell(of: layout).height >= 40)
        #expect(pad.height >= 88 && pad.width == size.width)
    }

    @Test(arguments: [Surface.iPhoneUpright, ViewSize(width: 402, height: 764),
                      ViewSize(width: 600, height: 350), ViewSize(width: 800, height: 200),
                      ViewSize(width: 834, height: 1120)])
    func aNarrowOrUprightWindowKeepsTheTrackpadBelowTheDesktop(size: ViewSize) {
        #expect(DeckLayout.sidePanelWidth(in: size) == nil)
    }

    @Test(arguments: [ViewSize(width: 620, height: 370), ViewSize(width: 734, height: 380),
                      ViewSize(width: 1174, height: 750), ViewSize(width: 1366, height: 990)])
    func aWideWindowLeavesRoomForTheToolbarAndPadSideBySide(size: ViewSize) throws {
        let width = try #require(DeckLayout.sidePanelWidth(in: size))
        #expect((310...420).contains(width))
        #expect(size.width - width >= 310)
    }

    @Test func theTrackpadsEdgeCanBeDraggedWithinLimits() {
        let size = ViewSize(width: 859, height: 629)
        #expect(DeckLayout.sidePanelWidth(in: size, preferred: 400) == 400)
        #expect(DeckLayout.sidePanelWidth(in: size, preferred: 50) == 68)
        #expect(DeckLayout.sidePanelWidth(in: size, preferred: 50, showsMap: true) == 310)
        #expect(DeckLayout.sidePanelWidth(in: size, preferred: 400, showsMap: true) == 400)
        #expect(DeckLayout.sidePanelWidth(in: size, preferred: 5000) == 549)
        #expect(DeckLayout.sidePanelWidth(in: size, preferred: .nan) == 310)
        // Past a fold it always has the whole pane, and upright it is below the desktop.
        #expect(DeckLayout.sidePanelWidth(in: ViewSize(width: 870, height: 800), bookFold: 428..<440, preferred: 320) == 430)
        #expect(DeckLayout.sidePanelWidth(in: ViewSize(width: 663, height: 942), preferred: 320) == nil)
    }

    @Test func theToolbarsPartOfTheColumnIsClearOfTheCamera() {
        #expect(DeckLayout.freeSpan(height: 663, occluded: [29..<66, 0..<82]) == 86..<651)
        #expect(DeckLayout.freeSpan(height: 663, occluded: [581..<663]) == 12..<577)
        // The Dynamic Island is in the middle, and what is left on either side is too short.
        #expect(DeckLayout.freeSpan(height: 402, occluded: [138..<264]) == nil)
        #expect(DeckLayout.freeSpan(height: 663, occluded: []) == 12..<651)
    }

    @Test func bookPlacesTheTrackpadBeyondTheHingeWhenBothPanesFit() {
        let size = ViewSize(width: 870, height: 800)
        #expect(DeckLayout.sidePanelWidth(in: size, bookFold: 428..<440) == 430)
        #expect(DeckLayout.sidePanelWidth(in: size, bookFold: 309..<321) == nil)
        #expect(DeckLayout.sidePanelWidth(in: size, bookFold: 549..<561) == nil)
    }

    @Test(arguments: [Surface.iPhoneOnItsSide, Surface.duoOpenOnItsSide])
    func aShortWideDeckGivesItsExcessWidthToAColumn(size: ViewSize) {
        let layout = DeckLayout(in: size)
        #expect(layout.trackpadRegions.count == 1)
        let column = layout.trackpadRegions[0]
        #expect(column.minX > layout.keys.maxX && column.maxX == size.width && column.height == size.height)
        #expect(column.width >= DeckLayout.minimumColumn)
        // The rows are as tall as without the column, and the keys nearer to square.
        let whole = (width: (size.width + DeckLayout.keySpacing) / layout.keyboard.unitWidth, height: cell(of: layout).height)
        let narrowed = cell(of: layout)
        #expect(whole.width / whole.height > DeckLayout.wideKeyRatio)
        #expect(narrowed.width / narrowed.height < whole.width / whole.height)
        #expect(narrowed.width >= narrowed.height)
    }

    @Test(arguments: [Surface.duoClosedUpright, Surface.duoClosedOnItsSide])
    func aDeckWithNothingToSpareIsAllKeys(size: ViewSize) {
        let layout = DeckLayout(in: size)
        #expect(layout.trackpadRegions.isEmpty)
        #expect(layout.keys == ViewRect(size: size))
    }

    @Test(arguments: Surface.all)
    func everythingLiesOnTheSurfaceAndNothingOverlapsTheKeys(size: ViewSize) {
        let layout = DeckLayout(in: size)
        let surface = ViewRect(size: size)
        func isInside(_ rect: ViewRect) -> Bool {
            rect.minX >= 0 && rect.minY >= 0 && rect.maxX <= surface.maxX + 0.001 && rect.maxY <= surface.maxY + 0.001
        }
        #expect(isInside(layout.keys))
        for region in layout.trackpadRegions {
            #expect(isInside(region))
            #expect(!intersects(region, layout.keys))
        }
    }

    @Test func aShortDeckDropsTheFunctionRow() {
        #expect(DeckLayout(in: ViewSize(width: 657, height: 250)).keyboard == .ansi)
        #expect(DeckLayout(in: ViewSize(width: 657, height: 249)).keyboard == .ansiCompact)
    }

    /// A key on an iPad is already close to a real one's width; a column would only take from it.
    @Test(arguments: [
        ViewSize(width: 1012, height: 366), ViewSize(width: 1354, height: 366),
        ViewSize(width: 822, height: 366), ViewSize(width: 1182, height: 366),
        ViewSize(width: 732, height: 366), ViewSize(width: 1121, height: 322),
    ])
    func noIPadFillingItsScreenGetsAColumn(size: ViewSize) {
        let layout = DeckLayout(in: size)
        #expect(layout.keys.width == size.width)
    }
}

/// The same touches for the same seed (SplitMix64).
private struct Seeded: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

@Suite struct DeckTouchRecognizerTests {
    /// The deck of an iPhone Duo folded like a laptop: a single pad below the keys.
    private let layout = DeckLayout(in: ViewSize(width: 657, height: 420))

    private func recognizer(showsKeys: Bool = true) -> DeckTouchRecognizer {
        var recognizer = DeckTouchRecognizer()
        recognizer.regions = layout.trackpadRegions
        recognizer.keys = layout.keys
        recognizer.keyFrames = layout.keyFrames
        recognizer.keyUnit = layout.keyUnit
        recognizer.showsKeys = showsKeys
        return recognizer
    }

    private func frame(_ id: String) -> ViewRect {
        layout.keyFrames.first { $0.key.id == id }!.frame
    }

    private func on(_ id: String, dx: Double = 0, dy: Double = 0) -> ViewPoint {
        frame(id).center + ViewVector(dx: dx, dy: dy)
    }

    private func sample(_ phase: TouchSample.Phase, _ point: ViewPoint, at time: Double, finger id: Int = 1) -> TouchSample {
        TouchSample(id: id, phase: phase, location: point, timestamp: time)
    }

    private func send(_ recognizer: inout DeckTouchRecognizer, _ samples: TouchSample...) -> [DeckTouchRecognizer.Effect] {
        recognizer.admit(samples, tapSlop: 10, hitTested: true)
    }

    /// The keys among `effects`, as "down a", "up a" and "tap leftCommand".
    private func keys(_ effects: [DeckTouchRecognizer.Effect]) -> [String] {
        effects.compactMap { effect in
            switch effect {
            case .keyDown(let key): "down \(key.id)"
            case .keyUp(let key): "up \(key.id)"
            case .modifierTapped(let key): "tap \(key.id)"
            case .trackpad: nil
            }
        }
    }

    private func trackpad(_ effects: [DeckTouchRecognizer.Effect]) -> [TouchSample] {
        effects.flatMap { effect -> [TouchSample] in
            if case .trackpad(let samples) = effect { samples } else { [] }
        }
    }

    // MARK: The map of workspaces

    /// The map reads its own touches: a window is dragged on it.
    @Test func aFingerFromBelowTheMapHasTheWholeDeckAndOneOnTheMapStaysTheMaps() {
        let layout = DeckLayout(in: ViewSize(width: 386, height: 375), mapHeight: 264)
        var deck = DeckTouchRecognizer()
        deck.regions = layout.trackpadRegions
        deck.keys = layout.keys
        deck.showsKeys = true
        deck.acceptsKeys = false
        let onMap = ViewPoint(x: 100, y: 120), onPad = ViewPoint(x: 100, y: 320)
        #expect(layout.trackpadRegions == [ViewRect(x: 0, y: 270, width: 386, height: 105)])
        let claimsMap = deck.claims(onMap), claimsPad = deck.claims(onPad)
        #expect(!claimsMap && claimsPad)
        _ = send(&deck, sample(.began, onPad, at: 0))
        #expect(deck.growth == 0)
        _ = send(&deck, sample(.moved, ViewPoint(x: 100, y: 270), at: 0.05))
        #expect(deck.growth > 0 && deck.growth < 1, "the map fades as the finger nears it")
        #expect(trackpad(send(&deck, sample(.moved, onMap, at: 0.1))).map(\.phase) == [.moved])
        #expect(deck.growth == 1)
        // A second finger joins in to scroll, instead of pressing a window.
        let claimsMapNow = deck.claims(onMap)
        #expect(claimsMapNow)
        #expect(trackpad(send(&deck, sample(.began, ViewPoint(x: 200, y: 120), at: 0.2, finger: 2))).map(\.phase) == [.began])
        _ = send(&deck, sample(.ended, ViewPoint(x: 200, y: 120), at: 0.3, finger: 2))
        _ = send(&deck, sample(.ended, onMap, at: 0.3))
        let claimsMapAfter = deck.claims(onMap)
        #expect(deck.growth == 0 && !claimsMapAfter)
    }

    // MARK: Typing

    @Test func aKeyGoesDownAndUpWhenItsFingerLifts() {
        var deck = recognizer()
        #expect(send(&deck, sample(.began, on("a"), at: 0)).isEmpty, "nothing is sent while it could still be the trackpad")
        #expect(deck.pressedKeys == ["a"])
        #expect(keys(send(&deck, sample(.ended, on("a"), at: 0.1))) == ["down a", "up a"])
        #expect(deck.pressedKeys.isEmpty)
    }

    @Test func aFingerThatWobblesOnItsKeyStillTypesIt() {
        var deck = recognizer()
        _ = send(&deck, sample(.began, on("a"), at: 0))
        #expect(send(&deck, sample(.moved, on("a", dx: 8, dy: 6), at: 0.05)).isEmpty)
        #expect(keys(send(&deck, sample(.ended, on("a", dx: 8, dy: 6), at: 0.1))) == ["down a", "up a"])
    }

    @Test func aFingerHeldStillHoldsItsKeyAndStaysAKey() {
        var deck = recognizer()
        _ = send(&deck, sample(.began, on("a"), at: 0))
        #expect(deck.nextDeadline == DeckTouchRecognizer.holdDelay)
        #expect(deck.advance(to: 0.2).isEmpty)
        #expect(keys(deck.advance(to: 0.3)) == ["down a"])
        #expect(deck.nextDeadline == nil)
        let slid = send(&deck, sample(.moved, on("a", dx: 120), at: 0.5))
        #expect(slid.isEmpty, "a key that is held does not become the trackpad")
        #expect(deck.growth == 0)
        #expect(keys(send(&deck, sample(.ended, on("a", dx: 120), at: 0.6))) == ["up a"])
    }

    @Test func overlappingKeysGoDownInTheOrderTheyWereTouched() {
        var deck = recognizer()
        _ = send(&deck, sample(.began, on("a"), at: 0, finger: 1))
        _ = send(&deck, sample(.began, on("s"), at: 0.05, finger: 2))
        #expect(keys(send(&deck, sample(.ended, on("s"), at: 0.08, finger: 2))) == ["down a", "down s", "up s"])
        #expect(keys(send(&deck, sample(.ended, on("a"), at: 0.1, finger: 1))) == ["up a"])
    }

    // MARK: Modifiers

    @Test(arguments: ["leftCommand", "rightCommand", "leftOption", "leftControl", "rightShift", "function"])
    func aModifierHeldAppliesToEveryKeyTappedMeanwhile(modifier: String) {
        var deck = recognizer()
        _ = send(&deck, sample(.began, on(modifier), at: 0, finger: 1))
        #expect(deck.nextDeadline == DeckTouchRecognizer.holdDelay)
        #expect(keys(deck.advance(to: 0.3)) == ["down \(modifier)"])
        for (finger, key) in [(2, "c"), (3, "v"), (4, "f3")] {
            let time = Double(finger)
            _ = send(&deck, sample(.began, on(key), at: time, finger: finger))
            #expect(keys(send(&deck, sample(.ended, on(key), at: time + 0.05, finger: finger))) == ["down \(key)", "up \(key)"])
        }
        #expect(deck.pressedKeys == [modifier])
        #expect(keys(send(&deck, sample(.ended, on(modifier), at: 5, finger: 1))) == ["up \(modifier)"])
    }

    /// A chord faster than a hold takes to begin.
    @Test func aModifierGoesDownAheadOfAKeyTappedAtOnce() {
        var deck = recognizer()
        _ = send(&deck, sample(.began, on("leftCommand"), at: 0, finger: 1))
        _ = send(&deck, sample(.began, on("c"), at: 0.05, finger: 2))
        #expect(keys(send(&deck, sample(.ended, on("c"), at: 0.1, finger: 2))) == ["down leftCommand", "down c", "up c"])
        #expect(keys(send(&deck, sample(.ended, on("leftCommand"), at: 0.15, finger: 1))) == ["up leftCommand"], "used, so not a tap")
    }

    @Test func aModifierTappedAloneLatchesWhenItLifts() {
        var deck = recognizer()
        _ = send(&deck, sample(.began, on("leftShift"), at: 0))
        #expect(keys(send(&deck, sample(.ended, on("leftShift"), at: 0.29))) == ["tap leftShift"])
    }

    /// Whether or not the timer ran in time.
    @Test(arguments: [true, false])
    func aModifierHeldAloneIsLetGoAndNotLatched(timerRan: Bool) {
        var deck = recognizer()
        _ = send(&deck, sample(.began, on("leftShift"), at: 0))
        var effects = timerRan ? deck.advance(to: 0.3) : []
        effects += send(&deck, sample(.ended, on("leftShift"), at: 0.31))
        #expect(keys(effects) == ["down leftShift", "up leftShift"])
    }

    @Test func aModifierThatDriftedAloneForLongSendsNothing() {
        var deck = recognizer()
        _ = send(&deck, sample(.began, on("leftShift"), at: 0))
        _ = send(&deck, sample(.moved, on("leftShift", dx: 14), at: 0.1))
        #expect(deck.advance(to: 0.3).isEmpty)
        #expect(send(&deck, sample(.ended, on("leftShift", dx: 14), at: 0.5)).isEmpty)
    }

    @Test(arguments: [true, false])
    func modifiersTappedTogetherAllLatch(firstLiftsFirst: Bool) {
        var deck = recognizer()
        _ = send(&deck, sample(.began, on("leftCommand"), at: 0, finger: 1))
        _ = send(&deck, sample(.began, on("leftShift"), at: 0.02, finger: 2))
        let lifts = [sample(.ended, on("leftCommand"), at: 0.1, finger: 1), sample(.ended, on("leftShift"), at: 0.1, finger: 2)]
        let effects = (firstLiftsFirst ? lifts : lifts.reversed()).flatMap { send(&deck, $0) }
        #expect(Set(keys(effects)) == ["tap leftCommand", "tap leftShift"] && effects.count == 2)
    }

    @Test func modifiersHeldTogetherEachLastAsLongAsTheirFinger() {
        var deck = recognizer()
        _ = send(&deck, sample(.began, on("leftCommand"), at: 0, finger: 1))
        _ = send(&deck, sample(.began, on("leftShift"), at: 0.1, finger: 2))
        #expect(keys(deck.advance(to: 0.4)) == ["down leftCommand", "down leftShift"])
        _ = send(&deck, sample(.began, on("z"), at: 1, finger: 3))
        #expect(keys(send(&deck, sample(.ended, on("z"), at: 1.05, finger: 3))) == ["down z", "up z"])
        #expect(keys(send(&deck, sample(.ended, on("leftShift"), at: 1.2, finger: 2))) == ["up leftShift"])
        _ = send(&deck, sample(.began, on("z"), at: 1.4, finger: 4))
        #expect(keys(send(&deck, sample(.ended, on("z"), at: 1.45, finger: 4))) == ["down z", "up z"])
        #expect(keys(send(&deck, sample(.ended, on("leftCommand"), at: 1.6, finger: 1))) == ["up leftCommand"])
    }

    @Test func aModifierTappedWhileAnotherIsHeldLatches() {
        var deck = recognizer()
        _ = send(&deck, sample(.began, on("leftCommand"), at: 0, finger: 1))
        _ = deck.advance(to: 0.3)
        _ = send(&deck, sample(.began, on("leftShift"), at: 1, finger: 2))
        #expect(keys(send(&deck, sample(.ended, on("leftShift"), at: 1.1, finger: 2))) == ["tap leftShift"])
    }

    /// What counts is that the modifier was down when the key was touched, as on a hardware keyboard.
    @Test(arguments: [0.1, 1])
    func keysTouchedUnderAModifierKeepItWhenItLiftsFirst(landed: Double) {
        var deck = recognizer()
        _ = send(&deck, sample(.began, on("leftCommand"), at: 0, finger: 1))
        var effects = landed > 0.3 ? deck.advance(to: 0.3) : []
        _ = send(&deck, sample(.began, on("c"), at: landed, finger: 2))
        _ = send(&deck, sample(.began, on("v"), at: landed + 0.01, finger: 3))
        effects += send(&deck, sample(.ended, on("leftCommand"), at: landed + 0.05, finger: 1))
        #expect(keys(effects) == ["down leftCommand"])
        #expect(deck.pressedKeys == ["c", "v"])
        _ = send(&deck, sample(.began, on("x"), at: landed + 0.06, finger: 4))
        #expect(keys(send(&deck, sample(.ended, on("c"), at: landed + 0.1, finger: 2))) == ["down c", "up c"])
        // X was touched after the modifier lifted.
        #expect(keys(send(&deck, sample(.ended, on("x"), at: landed + 0.15, finger: 4))) == ["down v", "up leftCommand", "down x", "up x"])
        #expect(keys(send(&deck, sample(.ended, on("v"), at: landed + 0.2, finger: 3))) == ["up v"])
    }

    @Test(arguments: [true, false])
    func aModifierAndItsKeyLiftingInOneEventAreAChord(modifierFirst: Bool) {
        var deck = recognizer()
        _ = send(&deck, sample(.began, on("function"), at: 0, finger: 1))
        _ = send(&deck, sample(.began, on("f3"), at: 0.1, finger: 2))
        let modifier = sample(.ended, on("function"), at: 0.2, finger: 1), key = sample(.ended, on("f3"), at: 0.2, finger: 2)
        let lifted = deck.admit(modifierFirst ? [modifier, key] : [key, modifier], tapSlop: 10, hitTested: true)
        #expect(keys(lifted) == ["down function", "down f3", "up f3", "up function"])
    }

    @Test func aModifierPressedAgainBeforeItsFirstChordIsSentGoesUpInBetween() {
        var deck = recognizer()
        _ = send(&deck, sample(.began, on("leftCommand"), at: 0, finger: 1))
        _ = deck.advance(to: 0.3)
        _ = send(&deck, sample(.began, on("c"), at: 1, finger: 2))
        #expect(send(&deck, sample(.ended, on("leftCommand"), at: 1.05, finger: 1)).isEmpty)
        _ = send(&deck, sample(.began, on("leftCommand"), at: 1.1, finger: 3))
        _ = send(&deck, sample(.began, on("v"), at: 1.15, finger: 4))
        #expect(keys(send(&deck, sample(.ended, on("v"), at: 1.2, finger: 4)))
            == ["down c", "up leftCommand", "down leftCommand", "down v", "up v"])
        #expect(keys(send(&deck, sample(.ended, on("leftCommand"), at: 1.25, finger: 3))) == ["up leftCommand"])
        #expect(keys(send(&deck, sample(.ended, on("c"), at: 1.3, finger: 2))) == ["up c"])
    }

    /// The modifier's key-up waits for a key only as long as that key can still be sent.
    @Test func aLiftedModifierDoesNotOutlastAKeyThatIsHeldOrWandersOff() {
        var held = recognizer()
        _ = send(&held, sample(.began, on("leftCommand"), at: 0, finger: 1))
        _ = held.advance(to: 0.3)
        _ = send(&held, sample(.began, on("c"), at: 1, finger: 2))
        _ = send(&held, sample(.ended, on("leftCommand"), at: 1.1, finger: 1))
        #expect(held.nextDeadline == 1.3)
        #expect(keys(held.advance(to: 1.3)) == ["down c", "up leftCommand"])
        #expect(held.nextDeadline == nil)

        var wandered = recognizer()
        _ = send(&wandered, sample(.began, on("leftCommand"), at: 0, finger: 1))
        _ = wandered.advance(to: 0.3)
        _ = send(&wandered, sample(.began, on("c"), at: 1, finger: 2))
        _ = send(&wandered, sample(.moved, on("c", dx: 14), at: 1.05, finger: 2))
        #expect(send(&wandered, sample(.ended, on("leftCommand"), at: 1.1, finger: 1)).isEmpty)
        #expect(wandered.nextDeadline == 1.3)
        #expect(keys(wandered.advance(to: 1.3)) == ["up leftCommand"])
        #expect(wandered.nextDeadline == nil)

        var slid = recognizer()
        _ = send(&slid, sample(.began, on("leftCommand"), at: 0, finger: 1))
        _ = slid.advance(to: 0.3)
        _ = send(&slid, sample(.began, on("c"), at: 1, finger: 2))
        _ = send(&slid, sample(.ended, on("leftCommand"), at: 1.05, finger: 1))
        let effects = send(&slid, sample(.moved, on("c", dx: 60), at: 1.1, finger: 2))
        #expect(keys(effects) == ["up leftCommand"] && trackpad(effects).map(\.phase) == [.began])
    }

    @Test func aHeldModifierStaysDownWhileAnotherFingerUsesTheTrackpad() {
        var deck = recognizer()
        _ = send(&deck, sample(.began, on("leftCommand"), at: 0, finger: 1))
        _ = deck.advance(to: 0.3)
        let pad = ViewPoint(x: layout.trackpadRegions[0].midX, y: layout.trackpadRegions[0].midY)
        #expect(trackpad(send(&deck, sample(.began, pad, at: 1, finger: 2))).map(\.phase) == [.began])
        #expect(keys(send(&deck, sample(.ended, pad, at: 1.1, finger: 2))).isEmpty)
        #expect(deck.pressedKeys == ["leftCommand"])
        #expect(keys(send(&deck, sample(.ended, on("leftCommand"), at: 1.5, finger: 1))) == ["up leftCommand"])
    }

    /// A quick ⌘-click, even with a finger that has drifted on ⌘.
    @Test(arguments: [0.0, 14])
    func aTrackpadTapUnderAModifierIsMadeWithIt(drift: Double) {
        var deck = recognizer()
        _ = send(&deck, sample(.began, on("leftCommand"), at: 0, finger: 1))
        _ = send(&deck, sample(.moved, on("leftCommand", dx: drift), at: 0.05, finger: 1))
        let pad = ViewPoint(x: layout.trackpadRegions[0].midX, y: layout.trackpadRegions[0].midY)
        #expect(keys(send(&deck, sample(.began, pad, at: 0.1, finger: 2))).isEmpty)
        let click = send(&deck, sample(.ended, pad, at: 0.15, finger: 2))
        #expect(keys(click) == ["down leftCommand"] && trackpad(click).count == 1)
        if case .trackpad = click.first { Issue.record("the click went ahead of the modifier") }
        #expect(keys(send(&deck, sample(.ended, on("leftCommand", dx: drift), at: 0.2, finger: 1))) == ["up leftCommand"])
    }

    /// A thumb that rests on the trackpad, or taps it a little later, leaves a modifier's tap a tap.
    @Test func aModifierTappedWhileAFingerIsOnTheTrackpadLatches() {
        let pad = ViewPoint(x: layout.trackpadRegions[0].midX, y: layout.trackpadRegions[0].midY)
        for trackpadFirst in [true, false] {
            var deck = recognizer()
            let lands = [sample(.began, pad, at: 0, finger: 2), sample(.began, on("leftCommand"), at: 0, finger: 1)]
            for touch in trackpadFirst ? lands : lands.reversed() { _ = send(&deck, touch) }
            #expect(keys(send(&deck, sample(.ended, on("leftCommand"), at: 0.1, finger: 1))) == ["tap leftCommand"])
            #expect(keys(send(&deck, sample(.ended, pad, at: 0.15, finger: 2))).isEmpty)
        }
    }

    /// Scrolling already when ⇧ is touched says nothing about ⇧.
    @Test func aModifierTappedDuringAnEarlierStrokeLatches() {
        var deck = recognizer()
        let pad = ViewPoint(x: layout.trackpadRegions[0].midX, y: layout.trackpadRegions[0].midY)
        _ = send(&deck, sample(.began, pad, at: 0, finger: 1))
        _ = send(&deck, sample(.moved, pad + ViewVector(dx: 20, dy: 0), at: 0.1, finger: 1))
        _ = send(&deck, sample(.began, on("leftShift"), at: 0.2, finger: 2))
        #expect(keys(send(&deck, sample(.moved, pad + ViewVector(dx: 40, dy: 0), at: 0.25, finger: 1))).isEmpty)
        #expect(keys(send(&deck, sample(.ended, on("leftShift"), at: 0.3, finger: 2))) == ["tap leftShift"])
    }

    /// The modifier lifts first, or with the click's finger: its key-up follows the click.
    @Test(arguments: [true, false])
    func aHeldModifierLiftedDuringATrackpadTapStillGoesWithIt(together: Bool) {
        var deck = recognizer()
        let pad = ViewPoint(x: layout.trackpadRegions[0].midX, y: layout.trackpadRegions[0].midY)
        _ = send(&deck, sample(.began, on("leftCommand"), at: 0, finger: 1))
        _ = deck.advance(to: 0.3)
        _ = send(&deck, sample(.began, pad, at: 1, finger: 2))
        let modifier = sample(.ended, on("leftCommand"), at: 1.1, finger: 1), click = sample(.ended, pad, at: 1.1, finger: 2)
        let effects: [DeckTouchRecognizer.Effect]
        if together {
            effects = send(&deck, modifier, click)
        } else {
            #expect(send(&deck, modifier).isEmpty)
            #expect(deck.nextDeadline == 1 + GestureConfiguration().longPressDuration, "a finger that stays is not tapping")
            effects = send(&deck, click)
        }
        #expect(keys(effects) == ["up leftCommand"] && trackpad(effects).map(\.phase) == [.ended])
        if case .trackpad = effects.last { Issue.record("the modifier went up ahead of the click") }
    }

    /// The trackpad takes a finger for a tap for longer than a key does.
    @Test func aSlowTrackpadTapKeepsAModifierThatLiftsFirst() {
        var deck = recognizer()
        let pad = ViewPoint(x: layout.trackpadRegions[0].midX, y: layout.trackpadRegions[0].midY)
        _ = send(&deck, sample(.began, on("leftCommand"), at: 0, finger: 1))
        _ = deck.advance(to: 0.3)
        _ = send(&deck, sample(.began, pad, at: 1, finger: 2))
        #expect(send(&deck, sample(.ended, on("leftCommand"), at: 1.1, finger: 1)).isEmpty)
        #expect(deck.advance(to: 1.4).isEmpty)
        let click = send(&deck, sample(.ended, pad, at: 1.44, finger: 2))
        #expect(keys(click) == ["up leftCommand"] && trackpad(click).map(\.phase) == [.ended])
        if case .trackpad = click.last { Issue.record("the modifier went up ahead of the click") }
        #expect(deck.nextDeadline == nil)
    }

    /// A finger that drifted on its key may still be tapping it: with ⌘ about to go, it types it now.
    @Test func aKeyWhoseFingerDriftedKeepsAModifierThatLiftsFirst() {
        var deck = recognizer()
        _ = send(&deck, sample(.began, on("leftCommand"), at: 0, finger: 1))
        _ = deck.advance(to: 0.3)
        _ = send(&deck, sample(.began, on("c"), at: 1, finger: 2))
        _ = send(&deck, sample(.moved, on("c", dx: 14), at: 1.02, finger: 2))
        #expect(send(&deck, sample(.ended, on("leftCommand"), at: 1.05, finger: 1)).isEmpty)
        _ = send(&deck, sample(.began, on("x"), at: 1.08, finger: 3))
        #expect(keys(send(&deck, sample(.ended, on("x"), at: 1.12, finger: 3))) == ["down c", "up c", "up leftCommand", "down x", "up x"])
        #expect(send(&deck, sample(.ended, on("c", dx: 14), at: 1.15, finger: 2)).isEmpty, "typed already")
        #expect(deck.nextDeadline == nil && deck.pressedKeys.isEmpty)
    }

    @Test func theKeysComeBackUnderAHeldModifierOnceTheTrackpadsFingerLifts() {
        var deck = recognizer()
        _ = send(&deck, sample(.began, on("leftCommand"), at: 0, finger: 1))
        _ = deck.advance(to: 0.3)
        _ = send(&deck, sample(.began, on("g"), at: 1, finger: 2))
        _ = send(&deck, sample(.moved, on("g", dx: 60), at: 1.1, finger: 2))
        #expect(deck.growth == 1)
        _ = send(&deck, sample(.ended, on("g", dx: 60), at: 1.2, finger: 2))
        #expect(deck.growth == 0)
        _ = send(&deck, sample(.began, on("c"), at: 1.5, finger: 3))
        #expect(keys(send(&deck, sample(.ended, on("c"), at: 1.55, finger: 3))) == ["down c", "up c"])
    }

    @Test func aCancelledOrAbandonedModifierIsLetGoAndNeverLatched() {
        var pending = recognizer()
        _ = send(&pending, sample(.began, on("leftCommand"), at: 0))
        #expect(send(&pending, sample(.cancelled, on("leftCommand"), at: 0.1)).isEmpty)

        var held = recognizer()
        _ = send(&held, sample(.began, on("leftCommand"), at: 0))
        _ = held.advance(to: 0.3)
        #expect(keys(send(&held, sample(.cancelled, on("leftCommand"), at: 0.5))) == ["up leftCommand"])

        var abandoned = recognizer()
        _ = send(&abandoned, sample(.began, on("leftCommand"), at: 0, finger: 1))
        _ = send(&abandoned, sample(.began, on("leftShift"), at: 0, finger: 2))
        _ = abandoned.advance(to: 0.3)
        _ = send(&abandoned, sample(.began, on("c"), at: 1, finger: 3))
        _ = send(&abandoned, sample(.ended, on("leftShift"), at: 1.05, finger: 2))
        #expect(Set(keys(abandoned.reset())) == ["up leftCommand", "up leftShift"])
        #expect(abandoned.nextDeadline == nil)
        #expect(send(&abandoned, sample(.ended, on("leftCommand"), at: 1.2, finger: 1)).isEmpty)
    }

    /// Whatever the fingers do, a key goes down before it comes up, and once they have all lifted
    /// nothing is left down.
    @Test(arguments: 0..<200)
    func nothingStaysDownOnceEveryFingerHasLifted(seed: UInt64) {
        var random = Seeded(state: seed)
        var deck = recognizer()
        var down: Set<String> = [], fingers: [Int: ViewPoint] = [:]
        var time = 0.0, nextFinger = 0
        func apply(_ effects: [DeckTouchRecognizer.Effect]) {
            for effect in effects {
                switch effect {
                case .keyDown(let key): #expect(down.insert(key.id).inserted, "\(key.id) went down twice")
                case .keyUp(let key): #expect(down.remove(key.id) != nil, "\(key.id) came up without going down")
                case .modifierTapped(let key): #expect(!down.contains(key.id), "\(key.id) was tapped while held")
                case .trackpad: break
                }
            }
        }
        func advance() {
            while let due = deck.nextDeadline, due <= time {
                apply(deck.advance(to: due))
                if let next = deck.nextDeadline { #expect(next > due, "the timer would spin") }
            }
        }
        let ids = ["leftCommand", "leftShift", "function", "leftOption", "a", "s", "c", "f3", "space"]
        for _ in 0..<120 {
            time += Double.random(in: 0.005...0.2, using: &random)
            advance()
            let finger = fingers.keys.sorted().randomElement(using: &random)
            switch Int.random(in: 0..<11, using: &random) {
            case 10: apply(deck.makeWayForOtherInput(at: time))
            case 0..<4 where fingers.count < 5:
                // Two fingers do not fit on one key.
                let free = ids.filter { id in !fingers.values.contains { frame(id).contains($0) } && !down.contains(id) }
                guard let id = free.randomElement(using: &random) else { continue }
                nextFinger += 1
                fingers[nextFinger] = on(id)
                apply(send(&deck, sample(.began, on(id), at: time, finger: nextFinger)))
            case 4..<6:
                guard let finger, var point = fingers[finger] else { continue }
                point.x += Double.random(in: -14...14, using: &random)
                fingers[finger] = point
                apply(send(&deck, sample(.moved, point, at: time, finger: finger)))
            case 6..<10:
                guard let finger, let point = fingers.removeValue(forKey: finger) else { continue }
                apply(send(&deck, sample(Int.random(in: 0..<8, using: &random) == 0 ? .cancelled : .ended, point, at: time, finger: finger)))
            default: continue
            }
        }
        for (finger, point) in fingers.sorted(by: { $0.key < $1.key }) {
            time += 0.05
            advance()
            apply(send(&deck, sample(.ended, point, at: time, finger: finger)))
        }
        #expect(down.isEmpty)
        #expect(deck.nextDeadline == nil && deck.pressedKeys.isEmpty)
    }

    /// Fingers that stay put: every key goes down in the order they landed, with each modifier whose finger
    /// was down when it was touched, and none whose finger had lifted by then.
    @Test(arguments: 0..<200)
    func everyKeyHasTheModifiersHeldWhenItWasTouched(seed: UInt64) {
        struct Touch { var id: String, landed: Int, lifted = Int.max }
        var random = Seeded(state: seed)
        var deck = recognizer()
        var touches: [Int: Touch] = [:], fingers: [Int] = [], down: [String: Int] = [:]
        var time = 0.0, step = 0, lastKey = 0
        let modifiers = ["leftCommand", "leftShift", "function", "leftOption"]
        let ids = modifiers + ["a", "s", "c", "f3", "space"]
        func apply(_ effects: [DeckTouchRecognizer.Effect]) {
            for effect in effects {
                guard case .keyDown(let key) = effect else {
                    if case .keyUp(let key) = effect { down[key.id] = nil }
                    continue
                }
                // The first touch of this key not yet sent.
                let finger = touches.filter { $0.value.id == key.id && $0.key > (sent[key.id] ?? 0) }.keys.min()!
                sent[key.id] = finger
                down[key.id] = finger
                guard !modifiers.contains(key.id), let touch = touches[finger] else { continue }
                #expect(finger > lastKey, "\(key.id) went down out of turn")
                lastKey = finger
                for modifier in modifiers {
                    let held = touches.values.contains { $0.id == modifier && $0.landed < touch.landed && $0.lifted > touch.landed }
                    #expect((down[modifier] != nil) == held, "\(modifier) with \(key.id)")
                }
            }
        }
        var sent: [String: Int] = [:]
        for _ in 0..<150 {
            step += 1
            time += Double.random(in: 0.005...0.2, using: &random)
            while let due = deck.nextDeadline, due <= time { apply(deck.advance(to: due)) }
            if fingers.count < 5, Bool.random(using: &random) {
                guard let id = ids.filter({ id in !fingers.contains { touches[$0]?.id == id } }).randomElement(using: &random) else { continue }
                let finger = touches.count + 1
                touches[finger] = Touch(id: id, landed: step)
                fingers.append(finger)
                apply(send(&deck, sample(.began, on(id), at: time, finger: finger)))
            } else if let finger = fingers.randomElement(using: &random), let id = touches[finger]?.id {
                fingers.removeAll { $0 == finger }
                touches[finger]?.lifted = step
                let effects = send(&deck, sample(.ended, on(id), at: time, finger: finger))
                for case .modifierTapped(let key) in effects { sent[key.id] = finger }
                apply(effects)
            }
        }
        #expect(lastKey > 10)
    }

    @Test func aTouchBetweenTwoKeysTypesNothing() {
        var deck = recognizer()
        let gap = ViewPoint(x: frame("a").maxX + DeckLayout.keySpacing / 2, y: frame("a").midY)
        _ = send(&deck, sample(.began, gap, at: 0))
        #expect(send(&deck, sample(.ended, gap, at: 0.1)).isEmpty)
    }

    @Test func aCancelledTouchOnAKeyTypesNothingAndAResetLetsHeldKeysGo() {
        var deck = recognizer()
        _ = send(&deck, sample(.began, on("a"), at: 0, finger: 1))
        #expect(send(&deck, sample(.cancelled, on("a"), at: 0.1, finger: 1)).isEmpty)
        _ = send(&deck, sample(.began, on("b"), at: 1, finger: 2))
        _ = deck.advance(to: 1.3)
        #expect(keys(deck.reset()) == ["up b"])
        #expect(send(&deck, sample(.ended, on("b"), at: 1.5, finger: 2)).isEmpty)
    }

    // MARK: The trackpad from the keys

    @Test func aFingerThatSlidesFromAKeyIsTheTrackpadsAndTypesNothing() {
        var deck = recognizer()
        _ = send(&deck, sample(.began, on("g"), at: 0))
        #expect(send(&deck, sample(.moved, on("g", dx: layout.keyUnit * 0.8), at: 0.05)).isEmpty, "less than a key's width is a sloppy tap")
        let effects = send(&deck, sample(.moved, on("g", dx: layout.keyUnit + 4), at: 0.1))
        #expect(keys(effects).isEmpty)
        #expect(trackpad(effects) == [sample(.began, on("g", dx: layout.keyUnit + 4), at: 0.1)], "the trackpad starts where the finger is")
        #expect(deck.growth == 1)
        #expect(deck.pressedKeys.isEmpty)
        #expect(trackpad(send(&deck, sample(.moved, on("g", dx: 80), at: 0.15))).map(\.phase) == [.moved])
        let lift = send(&deck, sample(.ended, on("g", dx: 80), at: 0.2))
        #expect(trackpad(lift).map(\.phase) == [.ended] && keys(lift).isEmpty)
        #expect(deck.growth == 0)
    }

    @Test func twoFingersMovingOnTheKeysAreTheTrackpads() {
        var deck = recognizer()
        _ = send(&deck, sample(.began, on("f"), at: 0, finger: 1))
        _ = send(&deck, sample(.began, on("j"), at: 0.02, finger: 2))
        let effects = send(&deck,
            sample(.moved, on("f", dy: 12), at: 0.1, finger: 1),
            sample(.moved, on("j", dy: 12), at: 0.1, finger: 2))
        #expect(keys(effects).isEmpty)
        #expect(Set(trackpad(effects).map(\.id)) == [1, 2])
        #expect(trackpad(effects).allSatisfy { $0.phase == .began })
        #expect(deck.growth == 1)
    }

    @Test func oneFingerMovingALittleBesideAnotherIsStillTyping() {
        var deck = recognizer()
        _ = send(&deck, sample(.began, on("f"), at: 0, finger: 1))
        _ = send(&deck, sample(.began, on("j"), at: 0.02, finger: 2))
        #expect(send(&deck, sample(.moved, on("j", dy: 12), at: 0.08, finger: 2)).isEmpty)
        #expect(keys(send(&deck, sample(.ended, on("f"), at: 0.1, finger: 1))) == ["down f", "up f"])
        #expect(keys(send(&deck, sample(.ended, on("j", dy: 12), at: 0.12, finger: 2))) == ["down j", "up j"])
    }

    /// Holding Space while dragging pans in many Mac apps.
    @Test func aHeldKeyStaysDownWhileAnotherFingerSlidesAsTheTrackpad() {
        var deck = recognizer()
        _ = send(&deck, sample(.began, on("space"), at: 0, finger: 1))
        #expect(keys(deck.advance(to: 0.3)) == ["down space"])
        _ = send(&deck, sample(.began, on("g"), at: 0.6, finger: 2))
        let slid = send(&deck, sample(.moved, on("g", dx: 60), at: 0.65, finger: 2))
        #expect(keys(slid).isEmpty && trackpad(slid).map(\.phase) == [.began])
        #expect(deck.pressedKeys == ["space"])
        _ = send(&deck, sample(.ended, on("g", dx: 60), at: 0.8, finger: 2))
        #expect(keys(send(&deck, sample(.ended, on("space"), at: 0.9, finger: 1))) == ["up space"])
    }

    @Test func aSlideFromBetweenTwoKeysIsTheTrackpads() {
        var deck = recognizer()
        let gap = ViewPoint(x: frame("a").maxX + DeckLayout.keySpacing / 2, y: frame("a").midY)
        _ = send(&deck, sample(.began, gap, at: 0))
        #expect(trackpad(send(&deck, sample(.moved, gap + ViewVector(dx: 60, dy: 0), at: 0.1))).map(\.phase) == [.began])
    }

    @Test func aSlowDragFromAKeyIsNeverHeldAndBecomesTheTrackpads() {
        var deck = recognizer()
        _ = send(&deck, sample(.began, on("f"), at: 0))
        _ = send(&deck, sample(.moved, on("f", dx: 15), at: 0.1))
        #expect(deck.nextDeadline == nil, "a finger that has moved is not holding its key")
        #expect(deck.advance(to: 0.3).isEmpty)
        #expect(send(&deck, sample(.moved, on("f", dx: 20), at: 0.35)).isEmpty)
        let effects = send(&deck, sample(.moved, on("f", dx: DeckTouchRecognizer.minimumSlide + 2), at: 0.45))
        #expect(keys(effects).isEmpty && trackpad(effects).map(\.phase) == [.began])
    }

    @Test func aFingerThatWandersOnItsKeyAndLiftsLateSendsNothing() {
        var deck = recognizer()
        _ = send(&deck, sample(.began, on("f"), at: 0))
        _ = send(&deck, sample(.moved, on("f", dx: 14), at: 0.1))
        #expect(send(&deck, sample(.ended, on("f", dx: 14), at: 0.5)).isEmpty)
    }

    /// A modifier is held for as long as its chord takes, and drifts meanwhile.
    @Test func aHeldModifierAndAWobblingTapAreStillTyping() {
        var deck = recognizer()
        _ = send(&deck, sample(.began, on("leftShift"), at: 0, finger: 1))
        _ = send(&deck, sample(.moved, on("leftShift", dx: 12), at: 0.5, finger: 1))
        _ = send(&deck, sample(.began, on("a"), at: 0.6, finger: 2))
        let wobble = send(&deck,
            sample(.moved, on("leftShift", dx: 14), at: 0.65, finger: 1),
            sample(.moved, on("a", dx: 11), at: 0.65, finger: 2))
        #expect(wobble.isEmpty && deck.growth == 0)
        #expect(keys(send(&deck, sample(.ended, on("a", dx: 11), at: 0.7, finger: 2))) == ["down leftShift", "down a", "up a"])
    }

    @Test func fingersThatMovedAtDifferentTimesAreNotMovingTogether() {
        var deck = recognizer()
        _ = send(&deck, sample(.began, on("f"), at: 0, finger: 1))
        _ = send(&deck, sample(.began, on("j"), at: 0.01, finger: 2))
        #expect(send(&deck, sample(.moved, on("f", dx: 12), at: 0.05, finger: 1)).isEmpty)
        #expect(send(&deck, sample(.moved, on("j", dx: 12), at: 0.1, finger: 2)).isEmpty)
        #expect(deck.growth == 0)
    }

    @Test func aFingerLiftingAsTheTrackpadGrowsIsTypedNotClicked() {
        var deck = recognizer()
        _ = send(&deck, sample(.began, on("g"), at: 0, finger: 1))
        _ = send(&deck, sample(.began, on("k"), at: 0.02, finger: 2))
        let effects = send(&deck,
            sample(.moved, on("g", dx: 60), at: 0.1, finger: 1),
            sample(.ended, on("k"), at: 0.1, finger: 2))
        #expect(keys(effects) == ["down k", "up k"])
        #expect(trackpad(effects).map(\.id) == [1], "only the finger still down joins the trackpad")
    }

    @Test func keysTakeNoTouchesWhileTheyCannotBeUsed() {
        var deck = recognizer()
        deck.acceptsKeys = false
        let keyClaimed = deck.claims(on("a"))
        #expect(!keyClaimed)
        let bandClaimed = deck.claims(ViewPoint(x: 100, y: layout.trackpadRegions[0].midY))
        #expect(bandClaimed, "the trackpad beside them still works")
    }

    // MARK: The trackpad beside the keys

    @Test func aFingerFromBesideTheKeysGrowsTheTrackpadAsItNearsThemAndKeepsItOnceThere() {
        var deck = recognizer()
        let band = layout.trackpadRegions[0]
        var point = ViewPoint(x: band.midX, y: band.maxY - 6)
        #expect(trackpad(send(&deck, sample(.began, point, at: 0))).count == 1)
        point.y = layout.keys.maxY + DeckTouchRecognizer.approachDistance / 2
        _ = send(&deck, sample(.moved, point, at: 0.05))
        #expect(deck.growth == 0.5)
        point.y = layout.keys.maxY - 1
        _ = send(&deck, sample(.moved, point, at: 0.1))
        #expect(deck.growth == 1)
        let joined = send(&deck, sample(.began, on("q"), at: 0.15, finger: 2))
        #expect(trackpad(joined).map(\.phase) == [.began], "a finger landing where the keys were joins")
        _ = send(&deck, sample(.ended, point, at: 0.2), sample(.ended, on("q"), at: 0.2, finger: 2))
        #expect(deck.growth == 0)
    }

    @Test func aFingerRestingOnAKeyJoinsWhenTheTrackpadGrowsFromBesideIt() {
        var deck = recognizer()
        _ = send(&deck, sample(.began, on("j"), at: 0, finger: 1))
        let band = layout.trackpadRegions[0]
        _ = send(&deck, sample(.began, ViewPoint(x: 100, y: band.maxY - 4), at: 0.01, finger: 2))
        let reached = send(&deck, sample(.moved, ViewPoint(x: 100, y: layout.keys.maxY - 1), at: 0.1, finger: 2))
        #expect(deck.growth == 1)
        #expect(trackpad(reached).contains { $0.id == 1 && $0.phase == .began })
        #expect(deck.advance(to: 0.5).isEmpty, "its key is not held")
        #expect(keys(send(&deck, sample(.ended, on("j"), at: 0.6, finger: 1))).isEmpty)
    }

    /// UIKit asks the deck's view whether it claims a touch before it delivers it: the last finger
    /// of a grown trackpad can lift in between.
    @Test func aFingerClaimedWhileTheTrackpadHadGrownIsItsEvenIfItShrankSince() {
        var deck = recognizer()
        _ = send(&deck, sample(.began, on("g"), at: 0, finger: 1))
        _ = send(&deck, sample(.moved, on("g", dx: 60), at: 0.1, finger: 1))
        let claimed = deck.claims(on("q"))
        #expect(claimed)
        _ = send(&deck, sample(.ended, on("g", dx: 60), at: 0.2, finger: 1))
        let landed = send(&deck, sample(.began, on("q"), at: 0.2, finger: 2))
        #expect(trackpad(landed).map(\.phase) == [.began])
        #expect(keys(send(&deck, sample(.ended, on("q"), at: 0.25, finger: 2))).isEmpty)
    }

    @Test func aTapBesideTheKeysIsTheTrackpadsAndDoesNotGrowIt() {
        var deck = recognizer()
        let point = ViewPoint(x: 100, y: layout.trackpadRegions[0].midY)
        #expect(trackpad(send(&deck, sample(.began, point, at: 0))).count == 1)
        #expect(trackpad(send(&deck, sample(.ended, point, at: 0.05))).count == 1)
        #expect(deck.growth == 0)
    }

    @Test func aFingerThatLiftsTakesItsApproachWithIt() {
        var deck = recognizer()
        let band = layout.trackpadRegions[0]
        _ = send(&deck, sample(.began, ViewPoint(x: 100, y: band.maxY - 4), at: 0, finger: 1))
        _ = send(&deck, sample(.began, ViewPoint(x: 300, y: band.maxY - 4), at: 0, finger: 2))
        let near = ViewPoint(x: 300, y: layout.keys.maxY + DeckTouchRecognizer.approachDistance / 2)
        _ = send(&deck, sample(.moved, near, at: 0.05, finger: 2))
        #expect(deck.growth == 0.5)
        _ = send(&deck, sample(.ended, near, at: 0.1, finger: 2))
        #expect(deck.growth == 0)
    }

    @Test func theTrackpadAloneIsAllTrackpad() {
        var deck = recognizer(showsKeys: false)
        let claimed = deck.claims(on("a"))
        #expect(claimed)
        #expect(trackpad(send(&deck, sample(.began, on("a"), at: 0))).count == 1)
        #expect(trackpad(send(&deck, sample(.ended, on("a"), at: 0.4))).count == 1)
        #expect(deck.advance(to: 1).isEmpty)
    }
}

@MainActor
@Suite struct DeckTrackpadSessionTests {
    @Test(arguments: [false, true], [false, true])
    func oneMoveFromASharedKeyPointsWithoutClicking(inKeyboard: Bool, paste: Bool) async throws {
        let fixture = try Fixture(), model = try await fixture.connectedModel()
        defer { model.disconnect() }
        model.setInputPanel(inKeyboard ? .systemKeyboard : .trackpad)
        if inKeyboard { model.setTrackpadInKeyboard(true) }
        let size = ViewSize(width: 386, height: 300), row = SharedKeyLayout(width: size.width)
        model.setDeckLayout(DeckLayout(sharedKeysIn: size), showsKeys: true)
        model.pointerMoved(to: ViewPoint(x: 200, y: 150))
        model.tapModifier(.command)
        let session = fixture.backend.sessions[0], before = model.uiState.pointer
        let count = session.receivedInput.count
        let start = (paste ? row.paste : row.shift).center
        let end = ViewPoint(x: start.x - 14, y: start.y)
        for (phase, point, time) in [(TouchSample.Phase.began, start, 0.0), (.moved, end, 0.05), (.ended, end, 0.15)] {
            model.handleTouches([TouchSample(id: 1, phase: phase, location: point, timestamp: time)], on: .deck, hitTested: true)
        }
        let sent = session.receivedInput.dropFirst(count)
        #expect(model.uiState.pointer.x < before.x)
        #expect(!sent.isEmpty && sent.allSatisfy { $0.pointer?.buttons.isEmpty == true })
        #expect(model.uiState.modifiers.state(of: .command) == .oneShot)
        #expect(model.clipboard.sendCount == 0)
    }

    /// The deck as on an iPhone Duo folded like a laptop, with the Mac keyboard up.
    private func keyboardUp(_ fixture: Fixture) async throws -> (SessionModel, DeckLayout) {
        let model = try await fixture.connectedModel()
        model.setDeckDocked(true)
        let layout = DeckLayout(in: ViewSize(width: 657, height: 420))
        model.setDeckLayout(layout, showsKeys: true)
        return (model, layout)
    }

    private func touch(_ model: SessionModel, _ phase: TouchSample.Phase, _ point: ViewPoint, _ time: inout Double, finger id: Int = 1) {
        time += 0.01
        model.handleTouches([TouchSample(id: id, phase: phase, location: point, timestamp: time)], on: .deck)
    }

    @Test func theFingerThatGrowsTheTrackpadGoesOnMovingThePointerInEvenSteps() async throws {
        let fixture = try Fixture()
        let (model, layout) = try await keyboardUp(fixture)
        let band = layout.trackpadRegions[0]
        var time = 1.0
        var point = ViewPoint(x: band.midX, y: band.midY)
        touch(model, .began, point, &time)
        var positions: [Double] = []
        var reachedKeys: Int?
        // Straight up, out of the band and on across the keys.
        for step in 0..<60 {
            point.y -= 2
            touch(model, .moved, point, &time)
            positions.append(model.uiState.pointer.y)
            if reachedKeys == nil, point.y <= layout.keys.maxY { reachedKeys = step }
        }
        let crossing = try #require(reachedKeys)
        #expect(crossing > 12 && crossing < 48)
        #expect(model.uiState.deckTrackpadGrowth == 1)
        #expect(try #require(positions.last) > 0, "the pointer has not run into the top of the display")
        let steps = zip(positions, positions.dropFirst()).map { $1 - $0 }[(crossing - 6)...(crossing + 6)]
        let first = try #require(steps.first)
        #expect(first < 0)
        #expect(steps.allSatisfy { abs($0 - first) < 0.001 }, "no jump and no pause where the keys begin")
        touch(model, .ended, point, &time)
        #expect(model.uiState.deckTrackpadGrowth == 0)
        #expect(fixture.backend.sessions[0].receivedInput.compactMap(\.key).isEmpty)
        model.disconnect()
    }

    @Test func aSecondFingerOverTheKeysTurnsTheStrokeIntoAScroll() async throws {
        let fixture = try Fixture()
        let (model, layout) = try await keyboardUp(fixture)
        let session = fixture.backend.sessions[0]
        let band = layout.trackpadRegions[0]
        var time = 1.0
        var first = ViewPoint(x: 200, y: band.midY)
        touch(model, .began, first, &time)
        for _ in 0..<20 {
            first.y -= 5
            touch(model, .moved, first, &time)
        }
        #expect(model.uiState.deckTrackpadGrowth == 1)
        var second = ViewPoint(x: 300, y: layout.keys.midY)
        #expect(model.deckTrackpadClaims(second))
        touch(model, .began, second, &time, finger: 2)
        for _ in 0..<20 {
            first.y -= 4
            second.y -= 4
            time += 0.01
            model.handleTouches([
                TouchSample(id: 1, phase: .moved, location: first, timestamp: time),
                TouchSample(id: 2, phase: .moved, location: second, timestamp: time),
            ], on: .deck)
        }
        #expect(session.receivedInput.contains { if case .scroll = $0 { true } else { false } })
        #expect(session.receivedInput.compactMap(\.key).isEmpty)
        touch(model, .ended, first, &time, finger: 1)
        touch(model, .ended, second, &time, finger: 2)
        #expect(model.uiState.deckTrackpadGrowth == 0)
        // With every finger up, a touch on the keys types again.
        touch(model, .began, second, &time, finger: 3)
        touch(model, .ended, second, &time, finger: 3)
        try await waitUntil { !session.receivedInput.compactMap(\.key).isEmpty }
        model.disconnect()
    }

    @Test func legendsIncludeHardwareShiftAndCapitalizeOnlyLettersWithCapsLock() async throws {
        let fixture = try Fixture()
        let (model, layout) = try await keyboardUp(fixture)
        defer { model.disconnect() }
        let digit = try #require(layout.keyboard.key(withID: "digit1"))
        let letter = try #require(layout.keyboard.key(withID: "a"))
        model.keyDown(.rightShift, source: .hardware)
        #expect(model.deckLegend(for: digit) == "!")
        model.keyUp(.rightShift, source: .hardware)
        model.setCapsLock(true)
        #expect(model.deckLegend(for: digit) == "1")
        #expect(model.deckLegend(for: letter) == "A")
        model.setCapsLock(false)
        #expect(model.deckLegend(for: letter) == "a")
    }

    @Test func omarchyMenuKeySendsOneChordAndLeavesLeftSuperAvailable() async throws {
        var scenario = fastScenario()
        scenario.desktopEnvironment = .hyprland
        let fixture = try Fixture([scenario])
        let (model, layout) = try await keyboardUp(fixture)
        defer { model.disconnect() }
        let menu = try #require(layout.keyFrames.first { $0.key.key == .rightCommand }).frame.center
        let left = try #require(layout.keyboard.key(withID: "leftCommand"))
        let session = fixture.backend.sessions[0]
        var time = 1.0
        touch(model, .began, menu, &time)
        touch(model, .cancelled, menu, &time)
        #expect(session.receivedInput.compactMap(\.key).isEmpty)
        touch(model, .began, menu, &time)
        touch(model, .ended, menu, &time)
        try await waitUntil { session.receivedInput.compactMap(\.key).last?.phase == .up }
        let chord = session.receivedInput.compactMap(\.key)
        #expect(chord.map(\.key) == [.leftCommand, .space, .space, .leftCommand])
        #expect(chord.map(\.phase) == [.down, .down, .up, .up])
        #expect(model.uiState.modifiers.activeModifiers.isEmpty)
        model.pressDeckKey(left)
        #expect(model.uiState.modifiers.activeModifiers == .leftCommand)
    }

    @Test func feedbackWaitsForACommittedKeyAndSkipsCancelledTouches() async throws {
        let fixture = try Fixture()
        let (model, layout) = try await keyboardUp(fixture)
        defer { model.disconnect() }
        let key = try #require(layout.keyFrames.first { $0.key.id == "a" }).frame.center
        let shift = try #require(layout.keyFrames.first { $0.key.id == "leftShift" }).frame.center
        var feedback: [KeyCode] = []
        model.onDeckKey = { feedback.append($0) }
        var time = 1.0
        touch(model, .began, key, &time)
        touch(model, .cancelled, key, &time)
        touch(model, .began, shift, &time)
        #expect(feedback.isEmpty)
        touch(model, .ended, shift, &time)
        touch(model, .began, key, &time)
        #expect(feedback == [.leftShift])
        touch(model, .ended, key, &time)
        #expect(feedback == [.leftShift, .a])
    }

    @Test func overlappingFingersOnSpaceGiveFeedbackOnlyForTheAcceptedPress() async throws {
        let fixture = try Fixture()
        let (model, layout) = try await keyboardUp(fixture)
        defer { model.disconnect() }
        let space = try #require(layout.keyFrames.first { $0.key.id == "space" }).frame.center
        let session = fixture.backend.sessions[0]
        var feedback: [KeyCode] = []
        model.onDeckKey = { feedback.append($0) }
        var time = 1.0
        touch(model, .began, space, &time, finger: 1)
        touch(model, .began, space, &time, finger: 2)
        touch(model, .ended, space, &time, finger: 2)
        touch(model, .ended, space, &time, finger: 1)
        try await waitUntil { session.receivedInput.compactMap(\.key).count >= 2 }
        #expect(session.receivedInput.compactMap(\.key).map(\.phase) == [.down, .up])
        #expect(feedback == [.space])
    }

    @Test func aTapOnAKeyTypesItAndMovesNothing() async throws {
        let fixture = try Fixture()
        let (model, layout) = try await keyboardUp(fixture)
        let session = fixture.backend.sessions[0]
        let a = try #require(layout.keyFrames.first { $0.key.id == "a" }).frame.center
        let before = model.uiState.pointer
        var time = 1.0
        touch(model, .began, a, &time)
        #expect(session.receivedInput.compactMap(\.key).isEmpty, "nothing is sent while the finger is down")
        touch(model, .ended, a, &time)
        try await waitUntil { session.receivedInput.compactMap(\.key).count >= 2 }
        let keys = session.receivedInput.compactMap(\.key)
        #expect(keys.map(\.key) == [.a, .a] && keys.map(\.phase) == [.down, .up])
        #expect(model.uiState.pointer == before)
        model.disconnect()
    }

    @Test func aSlideThatStartsOnTheKeysMovesThePointerAndTypesNothing() async throws {
        let fixture = try Fixture()
        let (model, layout) = try await keyboardUp(fixture)
        let session = fixture.backend.sessions[0]
        model.onDeckKey = { _ in Issue.record("Slide produced key feedback") }
        var point = try #require(layout.keyFrames.first { $0.key.id == "d" }).frame.center
        let before = model.uiState.pointer
        var time = 1.0
        touch(model, .began, point, &time)
        for _ in 0..<12 {
            point.x += 8
            touch(model, .moved, point, &time)
        }
        #expect(model.uiState.deckTrackpadGrowth == 1)
        touch(model, .ended, point, &time)
        #expect(model.uiState.pointer.x > before.x)
        #expect(session.receivedInput.compactMap(\.key).isEmpty)
        model.disconnect()
    }

    @Test func choosingAPanelDockingAndThePasswordFieldShrinkTheTrackpadBack() async throws {
        let fixture = try Fixture()
        let (model, layout) = try await keyboardUp(fixture)
        let band = layout.trackpadRegions[0]
        var time = 1.0
        func grow() {
            var point = ViewPoint(x: band.midX, y: band.midY)
            touch(model, .began, point, &time)
            for _ in 0..<15 {
                point.y -= 6
                touch(model, .moved, point, &time)
            }
        }
        grow()
        #expect(model.uiState.deckTrackpadGrowth == 1)
        model.setDeckDocked(false)
        #expect(model.uiState.deckTrackpadGrowth == 0)
        model.setDeckDocked(true)

        grow()
        #expect(model.uiState.deckTrackpadGrowth == 1)
        model.setPasswordEntryPresented(true)
        #expect(model.uiState.deckTrackpadGrowth == 0)
        model.setPasswordEntryPresented(false)

        grow()
        #expect(model.uiState.deckTrackpadGrowth == 1)
        model.setInputPanel(.trackpad)
        #expect(model.uiState.deckTrackpadGrowth == 0)
        model.setDeckLayout(layout, showsKeys: false)
        #expect(model.deckTrackpadClaims(layout.keys.center), "the deck shows the trackpad alone")
        model.disconnect()
    }
}
