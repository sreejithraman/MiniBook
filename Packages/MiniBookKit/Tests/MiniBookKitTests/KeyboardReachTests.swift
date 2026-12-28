// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopInteraction
import Testing
@testable import MiniBookKit

@Suite struct KeyboardReachTests {
    private let phone = ViewSize(width: 402, height: 874), wide = ViewSize(width: 440, height: 956)

    @Test func eachWindowHasItsOwnHeightAndTheRestAreEstimated() {
        var reaches = KeyboardReaches()
        let estimate = KeyboardReaches.estimate(in: phone, bottomInset: 34)
        #expect(reaches.measured(in: phone, bottomInset: 34) == nil && reaches.reach(in: phone, bottomInset: 34) == estimate)
        let isNews = reaches.note(430, in: phone, bottomInset: 34), isNewsAgain = reaches.note(430.2, in: phone, bottomInset: 34)
        #expect(isNews && !isNewsAgain)
        // Turned, unfolded, resized or without the home indicator, it is another window.
        let others = [(ViewSize(width: 874, height: 402), 34.0), (wide, 34), (ViewSize(width: 402, height: 700), 34), (phone, 0)]
        for (window, inset) in others { #expect(reaches.measured(in: window, bottomInset: inset) == nil) }
        reaches.note(440, in: wide, bottomInset: 34)
        // And back.
        #expect(reaches.reach(in: phone, bottomInset: 34) == 430 && reaches.reach(in: wide, bottomInset: 34) == 440)
        // A taller keyboard took its place.
        reaches.note(460, in: phone, bottomInset: 34)
        #expect(reaches.reach(in: phone, bottomInset: 34) == 460)
    }

    @Test func onlyAFewAreKeptAndOnlyWhatAKeyboardCanBe() {
        var reaches = KeyboardReaches()
        for index in 0..<20 { reaches.note(400, in: ViewSize(width: 380 + Double(index), height: 874), bottomInset: 34) }
        #expect(reaches.saved.count == KeyboardReaches.most)
        #expect(reaches.measured(in: ViewSize(width: 399, height: 874), bottomInset: 34) == 400)
        #expect(reaches.measured(in: ViewSize(width: 380, height: 874), bottomInset: 34) == nil)
        for reach in [0, 150, 800, .nan, .infinity] {
            let isKept = reaches.note(reach, in: phone, bottomInset: 34)
            #expect(!isKept)
        }
        #expect(KeyboardReaches(saved: reaches.saved) == reaches)
        #expect(KeyboardReaches(saved: [[402, 874, 34], [402, 874, 34, 9000], [.nan, 1, 1, 400], []]).saved.isEmpty)
        #expect(KeyboardReaches(saved: Array(repeating: [402, 874, 34, 420], count: 5000)).saved.count == 1)
    }

    /// Every iPhone held upright keeps a trackpad worth having, on an estimate too.
    @Test(arguments: [(320.0, 568.0, 0.0, 20.0), (375, 667, 0, 20), (375, 812, 34, 50), (393, 852, 34, 59), (402, 874, 34, 62), (430, 932, 34, 59), (440, 956, 34, 62)])
    func thePanelIsAsTallAsTheKeyboardAndStillATrackpad(width: Double, height: Double, bottom: Double, top: Double) {
        let window = ViewSize(width: width, height: height), room = height - top - bottom
        let reach = KeyboardReaches.estimate(in: window, bottomInset: bottom)
        let panel = DeckLayout.panelHeight(asKeyboardUpTo: reach, bottomInset: bottom, availableHeight: room, showsMap: false)
        #expect(panel == reach - SharedKeyLayout.toolbarRise - bottom)
        #expect(panel >= 200 && panel <= room * 0.62)
        let map = DeckLayout.panelHeight(asKeyboardUpTo: reach, bottomInset: bottom, availableHeight: room, showsMap: true)
        // Never without room for both, where the usual panel has it.
        #expect(map == panel || map == DeckLayout.panelHeight(availableHeight: room, showsMap: true))
        if map == panel { #expect(WorkspaceMapLayout.cardsHeight(inDeckOf: map - DeckLayout.verticalMargin) != nil) }
    }

    @Test func aKeyboardTooTallOrTooLowLeavesTheDesktopAndTheTrackpadTheirRoom() {
        #expect(DeckLayout.panelHeight(asKeyboardUpTo: 700, bottomInset: 34, availableHeight: 778, showsMap: false) == 778 * 0.62)
        #expect(DeckLayout.panelHeight(asKeyboardUpTo: 260, bottomInset: 34, availableHeight: 778, showsMap: false) == 200)
    }

    @MainActor @Test func theNextSessionStartsWithTheMeasuredHeight() throws {
        var fixture = try Fixture()
        let suite = "MiniBookKitTests.reach.\(UUID().uuidString)"
        fixture.defaults = try #require(UserDefaults(suiteName: suite))
        defer { fixture.defaults.removePersistentDomain(forName: suite) }
        let first = fixture.makeModel()
        first.noteKeyboardReach(431, in: phone, bottomInset: 34)
        #expect(first.uiState.keyboardReaches.measured(in: phone, bottomInset: 34) == 431)
        // Read back from the preferences' own store, as the next launch does.
        fixture.defaults = try #require(UserDefaults(suiteName: suite))
        #expect(fixture.makeModel().uiState.keyboardReaches.measured(in: phone, bottomInset: 34) == 431)
        #expect(fixture.makeModel().uiState.keyboardReaches.measured(in: wide, bottomInset: 34) == nil)
    }

    /// Practice neither reads what real sessions measured nor leaves anything behind.
    @MainActor @Test func theDemoKeepsNothing() throws {
        var fixture = try Fixture()
        fixture.makeModel().noteKeyboardReach(431, in: phone, bottomInset: 34)
        let saved = fixture.defaults.dictionaryRepresentation()["session.keyboardReaches"] as? [[Double]]
        fixture.computer = .demo
        let demo = fixture.makeModel()
        #expect(demo.computer.isDemo && demo.uiState.keyboardReaches.measured(in: phone, bottomInset: 34) == nil)
        demo.noteKeyboardReach(450, in: phone, bottomInset: 34)
        #expect(demo.uiState.keyboardReaches.measured(in: phone, bottomInset: 34) == 450)
        #expect(saved != nil && fixture.defaults.array(forKey: "session.keyboardReaches") as? [[Double]] == saved)
        #expect(fixture.makeModel().uiState.keyboardReaches.measured(in: phone, bottomInset: 34) == nil)
    }
}
