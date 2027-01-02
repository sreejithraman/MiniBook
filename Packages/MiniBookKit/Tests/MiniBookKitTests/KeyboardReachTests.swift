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
        for reach in [0, 149, 800, .nan, .infinity] {
            let isKept = reaches.note(reach, in: phone, bottomInset: 34)
            #expect(!isKept)
        }
        #expect(KeyboardReaches(saved: reaches.saved) == reaches)
        #expect(KeyboardReaches(saved: [[402, 874, 34], [402, 874, 34, 9000], [.nan, 1, 1, 400], []]).saved.isEmpty)
        #expect(KeyboardReaches(saved: Array(repeating: [402, 874, 34, 420], count: 5000)).saved.count == 1)
    }

    /// The first keyboard is where iOS 27 puts it, as measured on simulated devices. Turning the phone and back asks for the same window again.
    @Test(arguments: [(375.0, 667.0, 0.0, 216.0), (393, 852, 34, 301), (402, 874, 34, 301), (440, 956, 34, 306),
                      (466, 678, 34, 262), (669, 951, 34, 311), (756, 1158, 20, 302)])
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
        #expect(saved.reach(in: outer, bottomInset: 0) == 262)
        #expect(saved.reach(in: ViewSize(width: 466, height: 956), bottomInset: 34) == 306)
    }

    @Test func theMacsActionsStayAboveTheTrackpadWhenThePhoneTurns() throws {
        for size in [CGSize(width: 320, height: 568), CGSize(width: 568, height: 320), CGSize(width: 320, height: 568)] {
            let upright = size.width < size.height
            let reach = KeyboardReaches.estimate(in: ViewSize(width: size.width, height: size.height), bottomInset: 0)
            let screen = SessionLayout.Screen(size: size, safe: ViewInsets(top: upright ? 20 : 0), keyboard: reach, aspect: 1.6)
            let page = SessionLayout(screen, panel: .page, position: .init(edge: .bottom), contents: ToolbarContents(), hasAppRow: true)
            let panel = try #require(page.panel)
            let margins = SessionLayout.PanelMargins(of: panel, on: screen)
            let height = panel.height - 16 - margins.bottom
            let row = page.showsAppRow && WorkspaceMapLayout.keepsAppRow(inDeckOf: height)
            let deck = height - (row ? SessionLayout.appRow : 0)
            #expect(row == upright)
            if !upright { #expect(panel.height == 162 && margins.bottom == 0 && height == 146) }
            let cards = try #require(MacMapLayout.height(inDeckOf: deck) ?? WorkspaceMapLayout.appsHeight(inDeckOf: deck))
            let pad = DeckLayout(in: ViewSize(width: panel.width - 16, height: deck),
                                 mapHeight: cards + WorkspaceMapLayout.rowSpacing + WorkspaceMapLayout.actionsHeight)
            #expect(upright ? cards >= 44 : cards == 0)
            #expect(pad.trackpadRegions.first.map { $0.height >= DeckLayout.minimumPadHeight } == true)
        }
    }

    /// Every iPhone held upright keeps a trackpad worth having, on an estimate too.
    @Test(arguments: [(320.0, 568.0, 0.0, 20.0), (375, 667, 0, 20), (375, 812, 34, 50), (393, 852, 34, 59), (402, 874, 34, 62),
                      (430, 932, 34, 59), (440, 956, 34, 62)])
    func thePanelIsAsTallAsTheKeyboardAndStillATrackpad(width: Double, height: Double, bottom: Double, top: Double) throws {
        let window = ViewSize(width: width, height: height)
        let reach = KeyboardReaches.estimate(in: window, bottomInset: bottom)
        let layout = SessionLayout(SessionLayout.Screen(size: CGSize(width: width, height: height), safe: ViewInsets(top: top, bottom: bottom), keyboard: reach),
                                   panel: .trackpad, contents: ToolbarContents(), hasAppRow: true)
        let panel = try #require(layout.panel)
        #expect(panel.height >= reach && panel.height <= height * 0.62)
        // Under the row of apps there is a row of Spaces and one of the page's keys, each big enough to tap, and the least
        // trackpad.
        let deck = panel.height - SessionLayout.appRow - max(bottom - 12, 8)
        let cards = try #require(MacMapLayout.height(inDeckOf: deck))
        let pad = DeckLayout(in: ViewSize(width: width - 16, height: deck), mapHeight: cards + WorkspaceMapLayout.rowSpacing + WorkspaceMapLayout.actionsHeight).trackpadRegions[0]
        #expect(pad.height >= DeckLayout.minimumPadHeight - 0.01 && pad.maxY <= deck + 0.01)
        let map = ViewSize(width: width - 16, height: cards)
        for spaces in [1, 4, 8, 16] {
            let row = MacMapLayout(spaces: spaces, in: map)
            #expect(row.card.height >= 44 && row.card.width >= 44 && row.card.height <= map.height + 0.01)
            // None is left out: the rest are on pages to turn to.
            #expect(row.pages * row.columns >= spaces)
        }
        #expect(pad.height >= 96 - 0.01)
        // What there is to say instead of them has its room too.
        #expect(WorkspaceMapLayout.cardsHeight(inDeckOf: deck) ?? DeckLayout.compactAppsHeight(inDeckOf: deck) != nil)
    }

    /// An Omarchy desktop's workspaces and their six buttons are on every iPhone held upright, in a panel as tall as the
    /// others, on an estimate and with the keyboards measured since. An iPhone with a Home button has no room for a trackpad.
    @Test(arguments: [(320.0, 568.0, 0.0, 20.0), (375, 667, 0, 20), (375, 812, 34, 50), (393, 852, 34, 59), (402, 874, 34, 62),
                      (430, 932, 34, 59), (440, 956, 34, 62)], [0.0, 13, 18, 44])
    func theMapOfWorkspacesFitsInThePanel(phone: (width: Double, height: Double, bottom: Double, top: Double), taller: Double) throws {
        let reach = KeyboardReaches.estimate(in: ViewSize(width: phone.width, height: phone.height), bottomInset: phone.bottom) + taller
        let screen = SessionLayout.Screen(size: CGSize(width: phone.width, height: phone.height), safe: ViewInsets(top: phone.top, bottom: phone.bottom),
                                          keyboard: reach, risen: reach)
        let layouts = [SessionLayout.Panel.page, .trackpad, .keyboard].map { SessionLayout(screen, panel: $0, contents: ToolbarContents(), hasAppRow: true) }
        #expect(Set(layouts.map(\.slot)).count == 1 && Set(layouts.map(\.desktop)).count == 1 && Set(layouts.map(\.panel)).count == 1)

        let deck = try #require(layouts[0].panel).height - 16 - max(0, phone.bottom - 14)
        let cards = try #require(WorkspaceMapLayout.workspacesHeight(inDeckOf: deck))
        let size = ViewSize(width: phone.width - 16, height: deck)
        let layout = DeckLayout(in: size, mapHeight: cards + WorkspaceMapLayout.rowSpacing + WorkspaceMapLayout.actionsHeight)
        #expect(layout.keys.maxY <= deck + 0.01)
        if let pad = layout.trackpadRegions.first {
            #expect(pad.height >= DeckLayout.minimumPadHeight && abs(pad.maxY - deck) < 0.01 && pad.minY >= layout.keys.maxY)
        } else {
            #expect(phone.bottom == 0 && abs(layout.keys.maxY - deck) < 0.01)
        }
        #expect(phone.bottom == 0 || layout.trackpadRegions.first.map { $0.height >= 80 } == true)
        #expect((size.width - 5 * 2) / 6 >= 44)
        let map = WorkspaceMapLayout(workspaces: Array(1...5), current: 1, empty: [4, 5], in: ViewSize(width: size.width, height: cards))
        #expect(map.cards.count == 5)
        let window = HyprlandState.Window(id: "0xa", label: "Foot", title: "Terminal", place: .init(frame: ViewRect(x: 0, y: 0, width: 1, height: 1)))
        for card in map.cards {
            #expect(card.frame.width >= 44 && card.frame.height >= 44 && card.frame.maxY <= cards + 0.01)
            if card.workspace <= 3 {
                let tiles = WorkspaceTiles(for: [window], focused: nil, in: card.frame.size)
                let target = try #require(tiles.tiles.first).target
                #expect(target.height >= 44 && target.minY >= WorkspaceMapLayout.headerHeight && target.maxY <= card.frame.height)
            }
        }
    }

    /// Until iOS has said how far up it goes on the other screen, what the last one had moves nothing there.
    @MainActor @Test func aHeightFromBeforeTheFoldIsNotUsedAfterIt() throws {
        let model = try Fixture().makeModel()
        model.setKeyboardHeight(311, in: wide)
        #expect(model.uiState.keyboardHeight(in: wide) == 311 && model.uiState.keyboardHeight(in: phone) == nil)
        // A hardware keyboard leaves none on either.
        model.setKeyboardHeight(0, in: wide)
        #expect(model.uiState.keyboardHeight(in: phone) == 0)
    }

    /// Low enough for the keyboard to be there.
    @MainActor private func isCovered(_ model: SessionModel, at time: TimeInterval) -> Bool { model.uiState.keyboardCover.refuses(100, in: wide, at: time) }

    @MainActor private func usesChanged(_ model: SessionModel, at time: TimeInterval) { model.systemKeyboardUseChanged(in: wide, bottomInset: 20, at: time) }

    @MainActor private func note(_ model: SessionModel, _ report: KeyboardReport, isAtRest: Bool = true, at time: TimeInterval) {
        model.noteKeyboard(report, in: wide, isAtRest: isAtRest, at: time)
    }

    @MainActor private func modelWithKeyboard() throws -> SessionModel {
        let model = try Fixture().makeModel()
        model.setLargeScreen(.pad)
        model.setKeyboardChoice(.system)
        try #require(model.uiState.usesSystemKeyboard)
        usesChanged(model, at: 1)
        note(model, .up(311), isAtRest: false, at: 1.1)
        note(model, .up(311), at: 1.5)
        return model
    }

    @MainActor @Test func keyboardCoverageFollowsPresentation() throws {
        let model = try Fixture().makeModel()
        #expect(!isCovered(model, at: 1))
        model.setLargeScreen(.pad)
        model.setKeyboardChoice(.system)
        usesChanged(model, at: 1)
        #expect(isCovered(model, at: 1) && isCovered(model, at: 1.9) && !isCovered(model, at: 2), "it may never come")
        #expect(model.uiState.keyboardCover.arrivedAt == nil)
        note(model, .gone, at: 1.05)
        #expect(isCovered(model, at: 1.1), "the last one's")
        note(model, .up(311), isAtRest: false, at: 3)
        #expect(isCovered(model, at: 60) && model.uiState.keyboardCover.arrivedAt == nil)
        note(model, .up(311), at: 3.4)
        #expect(isCovered(model, at: 60) && model.uiState.keyboardCover.arrivedAt == 3.4)
        let cover = model.uiState.keyboardCover
        #expect(!cover.refuses(312, in: wide, at: 60), "above it")
        #expect(!cover.refuses(100, in: ViewSize(width: wide.height, height: wide.width), at: 60), "turned, with no word of it since")
        note(model, .floating, at: 70)
        #expect(isCovered(model, at: 69.9) && !isCovered(model, at: 70))
    }

    /// Whatever is chosen in its place, until it has gone or a second has passed without word of it.
    @MainActor @Test(arguments: ["typing elsewhere", "taken away", "trackpad", "own keyboard", "hidden", "More", "hardware keyboard"])
    func keyboardCoverageFollowsDismissal(how: String) throws {
        for isTold in [true, false] {
            let model = try modelWithKeyboard()
            switch how {
            case "typing elsewhere": model.noteKeyboardLeft(at: 10)
            case "taken away": model.keyboardWentAway()
            case "trackpad": model.setInputPanel(.trackpad)
            case "own keyboard": model.setKeyboardChoice(.keyboard)
            case "hidden": model.setInputPanel(.hidden)
            case "More": model.uiState.isMoreOpen = true
            default: model.uiState.hasHardwareKeyboard = true
            }
            if how != "typing elsewhere" {
                try #require(!model.uiState.usesSystemKeyboard)
                usesChanged(model, at: 10)
            }
            #expect(isCovered(model, at: 10.9) && !isCovered(model, at: 11))
            // A second word of its leaving gives it no more time.
            model.noteKeyboardLeft(at: 10.5)
            #expect(!isCovered(model, at: 11))
            guard isTold else { continue }
            note(model, .gone, isAtRest: false, at: 10.1)
            #expect(isCovered(model, at: 10.3))
            note(model, .gone, at: 10.4)
            #expect(isCovered(model, at: 10.39) && !isCovered(model, at: 10.4))
        }
    }

    @MainActor @Test(arguments: [InputPanel.hidden, .trackpad, .systemKeyboard])
    func keyboardCoverageIncludesThePasswordField(panel: InputPanel) throws {
        let model = try Fixture().makeModel()
        model.setLargeScreen(.pad)
        model.setKeyboardChoice(.keyboard)
        model.setInputPanel(panel)
        try #require(!model.uiState.usesSystemKeyboard)
        model.uiState.isPasswordEntryPresented = true
        usesChanged(model, at: 1)
        #expect(isCovered(model, at: 1.5))
        // The desktop gives up the typing for it.
        model.noteKeyboardLeft(at: 1.1)
        note(model, .up(311), at: 1.5)
        #expect(isCovered(model, at: 60))
        model.uiState.isPasswordEntryPresented = false
        usesChanged(model, at: 60)
        #expect(isCovered(model, at: 60.5) && !isCovered(model, at: 61))
    }

    /// A field in a sheet.
    @MainActor @Test func coverageIgnoresOtherKeyboards() throws {
        let model = try Fixture().makeModel()
        note(model, .up(311), at: 1)
        #expect(isCovered(model, at: 1.5) && !isCovered(model, at: 2))
        note(model, .gone, isAtRest: false, at: 10)
        #expect(isCovered(model, at: 10.2))
        note(model, .gone, at: 10.4)
        #expect(!isCovered(model, at: 10.4))
    }

    /// As iOS 27 reported them while an iPhone 17 Pro turned upright again. The keyboard stayed, and no more came.
    @Test func aTurningPhoneIsNotTakenForOneWithoutAKeyboard() {
        let upright = ViewSize(width: 402, height: 874), side = ViewSize(width: 874, height: 402)
        func report(_ y: Double, _ width: Double, _ height: Double, isHide: Bool = false, in window: ViewSize) -> KeyboardReport {
            KeyboardReport(frame: ViewRect(x: 0, y: y, width: width, height: height), isHide: isHide, view: ViewRect(size: window), screen: window, canFloat: false)
        }
        #expect(report(402, 874, 0, in: upright) == .outdated)
        #expect(report(402, 874, 0, isHide: true, in: upright) == .outdated)
        #expect(report(222, 874, 180, in: upright) == .outdated)
        #expect(report(874, 402, 0, isHide: true, in: side) == .outdated)
        #expect(report(222, 402, 180, in: side) == .outdated)
        #expect(report(573, 402, 301, in: upright) == .up(301))
        #expect(report(222, 874, 180, in: side) == .up(180))
        // Taken away for good, or never there with a hardware keyboard.
        #expect(report(874, 402, 0, isHide: true, in: upright) == .gone)
        #expect(report(874, 402, 301, in: upright) == .gone)
        #expect(report(0, 0, 0, isHide: true, in: upright) == .gone)
        // An iPhone Duo opened upright: as wide as the new screen, and as far down as the old one.
        #expect(report(669, 669, 226, in: ViewSize(width: 669, height: 951)) == .outdated)
    }

    /// As an iPad Pro reported them: the keyboard is in its new place before the view is, and the old one is shrunk first.
    @Test func aTurningIPadsKeyboardIsNotFloating() {
        let upright = ViewSize(width: 1032, height: 1376), side = ViewSize(width: 1376, height: 1032)
        func report(_ y: Double, _ width: Double, _ height: Double, x: Double = 0, isHide: Bool = false, on screen: ViewSize, view: ViewRect? = nil) -> KeyboardReport {
            KeyboardReport(frame: ViewRect(x: x, y: y, width: width, height: height), isHide: isHide, view: view ?? ViewRect(size: screen), screen: screen, canFloat: true)
        }
        #expect(report(1009, 1032, 367, on: upright, view: ViewRect(x: 0, y: 0, width: 1304.5, height: 1103)) == .outdated)
        #expect(report(1009, 1032, 367, on: upright) == .up(367))
        #expect(report(1032, 1376, 0, isHide: true, on: upright, view: ViewRect(size: side)) == .outdated)
        #expect(report(774, 1032, 0, isHide: true, on: upright) == .outdated)
        #expect(report(687, 1032, 345, on: upright) == .outdated)
        #expect(report(1032, 774, 0, isHide: true, on: side) == .outdated)
        #expect(report(498.75, 774, 275.25, on: side) == .outdated)
        // The new one as it starts to come up. The rest is not always told.
        #expect(report(1353, 1032, 23, on: upright) == .outdated)
        #expect(report(1376, 1032, 0, isHide: true, on: upright) == .gone)
        // The bar iOS can show at the bottom with a hardware keyboard.
        #expect(report(1321, 1032, 55, on: upright) == .up(55))
        // Small and over the desktop, or undocked.
        #expect(report(800, 320, 260, x: 600, on: upright) == .floating)
        #expect(report(600, 1032, 367, on: upright) == .floating)
        // In a window that ends above the bottom of the screen, and in one that the keyboard does not reach.
        #expect(report(1009, 1032, 367, on: upright, view: ViewRect(x: 200, y: 300, width: 700, height: 900)) == .up(191))
        #expect(report(1009, 1032, 367, on: upright, view: ViewRect(x: 200, y: 100, width: 700, height: 800)) == .gone)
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
        let saved = fixture.defaults.dictionaryRepresentation()["session.keyboardHeights"] as? [[Double]]
        fixture.computer = .demo
        let demo = fixture.makeModel()
        #expect(demo.computer.isDemo && demo.uiState.keyboardReaches.measured(in: phone, bottomInset: 34) == nil)
        demo.noteKeyboardReach(450, in: phone, bottomInset: 34)
        #expect(demo.uiState.keyboardReaches.measured(in: phone, bottomInset: 34) == 450)
        #expect(saved != nil && fixture.defaults.array(forKey: "session.keyboardHeights") as? [[Double]] == saved)
        #expect(fixture.makeModel().uiState.keyboardReaches.measured(in: phone, bottomInset: 34) == nil)
    }
}
