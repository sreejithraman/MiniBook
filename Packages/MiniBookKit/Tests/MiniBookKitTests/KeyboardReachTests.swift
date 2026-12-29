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

    /// The first keyboard is where iOS 27 puts it, as measured on simulated iPhones: 667 points of height less where the
    /// row of keys began, and so on. Turning the phone and back asks for the same window again.
    @Test(arguments: [(375.0, 667.0, 0.0, 341.0), (393, 852, 34, 409), (402, 874, 34, 409), (440, 956, 34, 428),
                      (466, 678, 34, 373)])
    func theFirstHeightIsWhatWasMeasured(width: Double, height: Double, bottom: Double, reach: Double) {
        let window = ViewSize(width: width, height: height)
        var reaches = KeyboardReaches()
        #expect(reaches.reach(in: window, bottomInset: bottom) == reach)
        // On its side it has another, which is not this one's.
        reaches.note(260, in: ViewSize(width: height, height: width), bottomInset: 21)
        #expect(reaches.reach(in: window, bottomInset: bottom) == reach)
        // One that is measured counts for more, also where it is not what was expected.
        reaches.note(reach + 5, in: window, bottomInset: bottom)
        #expect(reaches.reach(in: window, bottomInset: bottom) == reach + 5)
    }

    @Test func theOuterDisplayUsesItsOwnSavedKeyboardHeight() {
        let outer = ViewSize(width: 466, height: 678)
        var reaches = KeyboardReaches()
        reaches.note(349, in: outer, bottomInset: 34)
        let saved = KeyboardReaches(saved: reaches.saved)
        #expect(saved.reach(in: outer, bottomInset: 34) == 349)
        #expect(saved.reach(in: outer, bottomInset: 0) == 341)
        #expect(saved.reach(in: ViewSize(width: 466, height: 956), bottomInset: 34) == 428)
    }

    /// Every iPhone held upright keeps a trackpad worth having, on an estimate too.
    @Test(arguments: [(320.0, 568.0, 0.0, 20.0), (375, 667, 0, 20), (375, 812, 34, 50), (393, 852, 34, 59), (402, 874, 34, 62),
                      (430, 932, 34, 59), (440, 956, 34, 62), (466, 678, 34, 82)])
    func thePanelIsAsTallAsTheKeyboardAndStillATrackpad(width: Double, height: Double, bottom: Double, top: Double) throws {
        let window = ViewSize(width: width, height: height), room = height - top - bottom
        let reach = KeyboardReaches.estimate(in: window, bottomInset: bottom)
        let panel = DeckLayout.panelHeight(asKeyboardUpTo: reach, bottomInset: bottom, availableHeight: room, showsApps: false)
        #expect(panel == reach - SharedKeyLayout.toolbarRise - bottom)
        #expect(panel >= 200 && panel <= room * 0.62)
        // With a Mac's apps above the trackpad it is as tall, and there is a row of Spaces, a row of apps and the page's
        // keys, each big enough to tap, and the least trackpad.
        #expect(DeckLayout.panelHeight(asKeyboardUpTo: reach, bottomInset: bottom, availableHeight: room, showsApps: true) == panel)
        let deck = panel - DeckLayout.verticalMargin
        let cards = try #require(WorkspaceMapLayout.cardsHeight(inDeckOf: deck) ?? DeckLayout.compactAppsHeight(inDeckOf: deck))
        let layout = DeckLayout(in: ViewSize(width: width - 16, height: deck), mapHeight: cards + WorkspaceMapLayout.rowSpacing + WorkspaceMapLayout.actionsHeight)
        #expect(layout.trackpadRegions[0].height >= 96 - 0.01 && layout.trackpadRegions[0].maxY <= deck + 0.01)
        // Where the whole page needs a button, it is in the trackpad's corner and leaves most of it.
        let button = DeckLayout.fullPageButton(in: layout.trackpadRegions[0])
        #expect(button.maxX == layout.trackpadRegions[0].maxX && button.y == layout.trackpadRegions[0].y && button.height >= 44)
        #expect(button.width * button.height < layout.trackpadRegions[0].width * layout.trackpadRegions[0].height * 0.2)
        let map = ViewSize(width: width - 16, height: cards - WorkspaceMapLayout.rowSpacing - MacMapLayout.appsHeight(of: cards))
        for spaces in [1, 4, 8, 16] {
            let grid = MacMapLayout(spaces: spaces, aspect: 1512 / 982, in: map)
            #expect(grid.card.height >= 44 && grid.card.width >= 44 && grid.card.height * Double(grid.rows) <= map.height + 0.01)
            // None is left out: the rest are on pages to turn to.
            #expect(grid.pages * grid.columns * grid.rows >= spaces)
        }
    }

    @Test func aKeyboardTooTallOrTooLowLeavesTheDesktopAndTheTrackpadTheirRoom() {
        #expect(DeckLayout.panelHeight(asKeyboardUpTo: 700, bottomInset: 34, availableHeight: 778, showsApps: false) == 778 * 0.62)
        #expect(DeckLayout.panelHeight(asKeyboardUpTo: 260, bottomInset: 34, availableHeight: 778, showsApps: false) == 200)
        // Apps that would have no room to be tapped keep the usual panel.
        #expect(DeckLayout.panelHeight(asKeyboardUpTo: 310, bottomInset: 0, availableHeight: 647, showsApps: true) == DeckLayout.panelHeight(availableHeight: 647, showsMap: true))
        #expect(DeckLayout.compactAppsHeight(inDeckOf: 251) == nil && DeckLayout.compactAppsHeight(inDeckOf: 252) == 100)
    }

    /// The desktop has as much room, and so its place and its scale, over the keyboard and over the trackpad's toolbar.
    @Test(arguments: [(375.0, 667.0, 0.0, 20.0), (402, 874, 34, 62), (440, 956, 34, 62)])
    func theDesktopHasTheSameRoomOverEither(width: Double, height: Double, bottom: Double, top: Double) {
        let window = ViewSize(width: width, height: height), safe = ViewInsets(top: top, left: 0, bottom: bottom, right: 0)
        let reach = KeyboardReaches.estimate(in: window, bottomInset: bottom)
        for showsApps in [false, true] {
            let panel = DeckLayout.panelHeight(asKeyboardUpTo: reach, bottomInset: bottom, availableHeight: height - top - bottom, showsApps: showsApps) + bottom
            let size = CGSize(width: width, height: height)
            let bar = ControlStripLayout(bounds: ControlStripLayout.bounds(in: size, safe: safe, bottom: panel), position: ControlStripPosition(edge: .bottom),
                                         collapsed: false, contents: ToolbarContents(), rowMargin: 4)
            let picture = bar.fittedInsets(in: size, preserving: ViewInsets(top: top, left: 0, bottom: panel, right: 0)).picture
            #expect(picture.bottom == reach + SharedKeyLayout.toolbarClearance)
            // Seven points into the keyboard's bar, less the one it is raised by, are its own buttons.
            #expect(Double(bar.frame.minY) == height - reach + 4)
        }
    }

    /// From the panel to the keyboard, which says only later how far up it is.
    @MainActor @Test func theDesktopStaysWhileTheKeyboardComes() async throws {
        let model = try await Fixture([fastScenario()]).connectedModel()
        model.setInputPanel(.trackpad)
        model.setDeckOverlap(120)
        model.reservePanel(120, isForKeyboard: false)
        let place = model.uiState.viewport.contentFrame
        model.setInputPanel(.systemKeyboard)
        model.reservePanel(0, isForKeyboard: true)
        #expect(model.uiState.bottomObstruction == 120 && model.uiState.viewport.contentFrame == place)
        model.setKeyboardOverlap(120)
        #expect(model.uiState.viewport.contentFrame == place)
        // Straight to a panel, whose room is there before the keyboard's is given up.
        model.setInputPanel(.trackpad)
        model.setDeckOverlap(120)
        model.reservePanel(120, isForKeyboard: false)
        model.setKeyboardOverlap(model.uiState.panelReserve)
        #expect(model.uiState.viewport.contentFrame == place)
        // Hidden, neither keeps any.
        model.setInputPanel(.hidden)
        model.reservePanel(0, isForKeyboard: false)
        #expect(model.uiState.bottomObstruction == 0 && model.uiState.panelReserve == 0)
    }

    /// The room for a panel comes and goes with it, in the same step, so that no frame has one without the other.
    @MainActor @Test func theRoomChangesInOneStepWithThePanel() async throws {
        let model = try await Fixture([fastScenario()]).connectedModel()
        defer { model.disconnect() }
        model.setUprightPanel(height: 120)
        model.setInputPanel(.trackpad)
        #expect(model.uiState.bottomObstruction == 120)
        model.setInputPanel(.hidden)
        #expect(model.uiState.bottomObstruction == 0)
        // Where a keyboard goes, only iOS and the bar can say.
        model.setInputPanel(.systemKeyboard)
        #expect(model.uiState.bottomObstruction == 0)
        model.setKeyboardOverlap(150)
        model.setInputPanel(.hidden)
        #expect(model.uiState.bottomObstruction == 0)
        model.setInputPanel(.trackpad)
        model.setInputPanel(.systemKeyboard)
        #expect(model.uiState.bottomObstruction == 120, "from the trackpad it is where the keyboard will be")
        // Turned on its side there is no such panel.
        model.setInputPanel(.hidden)
        model.setUprightPanel(height: 0)
        model.setInputPanel(.trackpad)
        #expect(model.uiState.bottomObstruction == 0)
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
