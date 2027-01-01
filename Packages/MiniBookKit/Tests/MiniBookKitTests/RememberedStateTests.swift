// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0
// Modified 2026-12-12 for MiniBook.
// Modified 2026-12-12. Test the laptop deck and session controls.

import Foundation
import RemoteDesktopCore
import RemoteDesktopInteraction
import Testing
@testable import MiniBookKit

@MainActor
@Suite struct RememberedStateTests {
    @Test func aFirstSessionShowsTheWholeInterface() throws {
        let model = try Fixture().makeModel()
        #expect(model.uiState.inputPanel == .hidden)
        #expect(!model.uiState.isKeyboardRequested)
        #expect(model.uiState.deckSurface == nil)
        #expect(!model.uiState.isFullScreen)
        #expect(!model.uiState.areControlsCollapsed)
        #expect(model.uiState.inputMode == .touch)
    }

    @Test func theKeyboardControlShowsAndHidesTheOnScreenInput() throws {
        let fixture = try Fixture()
        let model = fixture.makeModel()
        // With nothing chosen yet, the one in Settings: the system keyboard unless changed.
        model.toggleInputPanel()
        #expect(model.uiState.inputPanel == .systemKeyboard)
        #expect(model.uiState.isKeyboardRequested)
        model.toggleInputPanel()
        #expect(model.uiState.inputPanel == .hidden)
        #expect(!model.uiState.isKeyboardRequested)
        // One chosen from the menu is what the control brings back afterwards.
        model.setInputPanel(.trackpad)
        #expect(model.uiState.deckSurface == .trackpad)
        model.toggleInputPanel()
        #expect(model.uiState.inputPanel == .hidden)
        #expect(model.uiState.deckSurface == nil)
        model.toggleInputPanel()
        #expect(model.uiState.inputPanel == .trackpad)

        var preferences = SessionPreferences(defaults: fixture.defaults)
        preferences.inputPanel = .hidden
        preferences.defaultInputPanel = .deckKeyboard
        preferences.save(to: fixture.defaults)
        let next = fixture.makeModel()
        next.toggleInputPanel()
        #expect(next.uiState.isKeyboardRequested)
        #expect(next.uiState.deckSurface == nil)
    }

    @Test func passwordEntryProtectsTheHiddenStripFromCommands() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        model.setInputPanel(.systemKeyboard)
        model.setPasswordEntryPresented(true)
        #expect(!model.uiState.canShowDesktopOnly)
        model.setControlsCollapsed(true)
        model.showDesktopOnly()
        #expect(!model.uiState.areControlsCollapsed)
        #expect(model.uiState.isKeyboardRequested)
        model.setPasswordEntryPresented(false)
        #expect(model.uiState.canShowDesktopOnly)
    }

    @Test func onlyTheLaptopPaneUsesTheMacKeyboard() throws {
        let fixture = try Fixture()
        var saved = SessionPreferences()
        saved.inputPanel = .deckKeyboard
        saved.save(to: fixture.defaults)
        let model = fixture.makeModel()
        #expect(model.uiState.isKeyboardRequested)
        #expect(!InputPanel.shown.contains(.deckKeyboard))
        #expect(!InputPanel.choices(docked: false).contains(.deckKeyboard))
        model.setInputPanel(.deckKeyboard)
        #expect(model.uiState.isKeyboardRequested)
        model.setDeckDocked(true)
        #expect(model.uiState.deckSurface == .keyboard)
        #expect(!model.uiState.isKeyboardRequested)
        model.setDeckDocked(false)
        #expect(model.uiState.isKeyboardRequested)
    }


    @Test func theNextSessionStartsTheWayTheLastOneWasLeft() throws {
        let fixture = try Fixture()
        let first = fixture.makeModel()
        first.setInputPanel(.systemKeyboard)
        first.setFullScreen(true)
        first.setControlsCollapsed(true)
        first.setScaleToFit(false)
        first.setInputMode(.trackpad)

        let next = fixture.makeModel()
        #expect(next.uiState.inputPanel == .systemKeyboard)
        #expect(next.uiState.isFullScreen)
        #expect(next.uiState.areControlsCollapsed)
        #expect(next.uiState.zoomMode == .actualSize)
        #expect(next.uiState.inputMode == .trackpad)
    }

    @Test func aFittedDesktopKeepsTheMenuAndDockClearOfTheSessionControls() async throws {
        let model = try await Fixture().connectedModel()
        let insets = ViewInsets(top: 68, left: 62, bottom: 76, right: 62)
        let size = CGSize(width: 874, height: 402)
        model.stageLayoutChanged(size: size, safeArea: insets, deviceScale: 3)
        let fitted = model.uiState.viewport.contentFrame
        #expect(fitted.minY >= insets.top && fitted.maxY <= size.height - insets.bottom)
        #expect(fitted.minX >= insets.left && fitted.maxX <= size.width - insets.right)
        model.setFullScreen(true)
        model.stageLayoutChanged(size: size, safeArea: .zero, deviceScale: 3)
        #expect(model.uiState.viewport.contentFrame.height > fitted.height)
        model.setFullScreen(false)
        model.stageLayoutChanged(size: size, safeArea: insets, deviceScale: 3)
        #expect(model.uiState.viewport.contentFrame == fitted)
        model.disconnect()
    }

    @Test(arguments: DisplayEdge.allCases)
    func collapseGivesBackOnlyTheToolbarsSpace(_ edge: DisplayEdge) async throws {
        let model = try await Fixture().connectedModel()
        defer { model.disconnect() }
        // Limit Fit by the axis the toolbar uses. Include a camera, a side panel and a lower obstruction.
        let size = edge == .left || edge == .right ? CGSize(width: 520, height: 870) : CGSize(width: 1120, height: 500)
        let safe = ViewInsets(top: 24, left: 50, bottom: 110, right: 140)
        func stage(collapsed: Bool) -> ViewportModel {
            model.setControlsCollapsed(collapsed)
            let layout = SessionLayout(.init(size: size, safe: safe), panel: nil, position: .init(edge: edge),
                                       collapsed: model.uiState.areControlsCollapsed, contents: ToolbarContents())
            #expect(collapsed || !layout.desktop.intersects(layout.bar))
            model.stageLayoutChanged(size: size, safeArea: layout.insets(in: size), deviceScale: 3)
            return model.uiState.viewport
        }
        let before = stage(collapsed: false)
        let larger = stage(collapsed: true)
        #expect(larger.safeAreaInsets == safe)
        #expect(larger.mode == .fit && larger.scale > before.scale)
        #expect(larger.contentSize == before.contentSize && larger.bounds == before.bounds)
        let point = PixelPoint(x: 30, y: 50)
        let mapped = larger.remotePoint(for: larger.viewPoint(for: point))
        #expect(abs(mapped.x - point.x) < 0.001 && abs(mapped.y - point.y) < 0.001)
        let restored = stage(collapsed: false)
        #expect(restored.safeAreaInsets == before.safeAreaInsets && restored.contentFrame == before.contentFrame)
        model.setZoomMode(.actualSize)
        let actual = stage(collapsed: true)
        #expect(actual.mode == .actualSize && actual.scale == actual.actualSizeScale)
        #expect(stage(collapsed: false).scale == actual.scale)
    }

    @Test func movingOrCollapsingTheToolbarKeepsAManualZoomBelowTheNewFit() async throws {
        let model = try await Fixture([.highPerformance]).connectedModel()
        defer { model.disconnect() }
        let size = CGSize(width: 390, height: 844)
        func stage(_ edge: DisplayEdge, collapsed: Bool) -> ViewportModel {
            let layout = SessionLayout(.init(size: size), panel: nil, position: .init(edge: edge), collapsed: collapsed, contents: ToolbarContents())
            model.stageLayoutChanged(size: size, safeArea: layout.insets(in: size), deviceScale: 3)
            return model.uiState.viewport
        }
        let before = stage(.left, collapsed: false)
        let scale = before.fitScale * 1.1
        model.zoomFromTrackpad(to: scale)
        #expect(model.uiState.viewport.scale == scale)
        let collapsed = stage(.left, collapsed: true)
        #expect(scale < collapsed.minimumScale)
        #expect(collapsed.mode == .free && collapsed.scale == scale)
        for factor in [1, 0.99, 1.01, 1.06] {
            var pinched = collapsed
            pinched.zoom(by: factor, around: pinched.availableRect.center)
            pinched.settle()
            #expect(pinched.scale == scale * max(1, factor))
            #expect(pinched.mode == .free)
        }
        var resized = collapsed
        resized.contentSize = .init(width: 1920, height: 1080)
        #expect(resized.scale == resized.minimumScale)
        #expect(stage(.left, collapsed: false).scale == scale)
        #expect(stage(.bottom, collapsed: false).scale == scale)
        #expect(stage(.left, collapsed: true).scale == scale)
        model.toggleZoom()
        #expect(model.uiState.zoomMode == .fit)
        #expect(model.uiState.viewport.scale == collapsed.fitScale)

        _ = stage(.left, collapsed: false)
        model.zoomFromTrackpad(to: scale)
        _ = stage(.left, collapsed: true)
        model.stepZoom(increasing: false)
        #expect(model.uiState.viewport == collapsed)
        model.stepZoom(increasing: true)
        #expect(model.uiState.viewport.scale == scale * 1.25)
        model.stepZoom(increasing: false)
        #expect(model.uiState.zoomMode == .fit)
        model.stepZoom(increasing: false)
        #expect(model.uiState.viewport.scale == collapsed.fitScale)
        model.stepZoom(increasing: true)
        #expect(model.uiState.viewport.scale == collapsed.fitScale * 1.25)
        model.setZoomMode(.fit)
        #expect(model.uiState.viewport.scale == collapsed.fitScale)
        model.zoomFromTrackpad(to: collapsed.fitScale * 1.2)
        #expect(model.uiState.viewport.scale == collapsed.fitScale * 1.2)
        model.zoomFromTrackpad(to: scale)
        #expect(model.uiState.viewport.mode == .fit)
        #expect(model.uiState.viewport.scale == collapsed.fitScale)
        model.toggleZoom()
        #expect(model.uiState.viewport.scale == collapsed.fitScale * 1.2)
    }

    /// There is nothing to shrink in a laptop's row, and the choice is kept for afterwards.
    @Test(arguments: [true, false])
    func theLaptopRowLeavesTheCollapsedChoiceAlone(_ collapsed: Bool) throws {
        let fixture = try Fixture()
        let model = fixture.makeModel()
        model.setControlsCollapsed(collapsed)
        model.setDeckDocked(true)
        #expect(!model.uiState.canShowDesktopOnly && !SessionCommandCatalog.isAvailable(.collapseControls, in: model.commandContext))
        model.setControlsCollapsed(!collapsed)
        model.setDeckDocked(false)
        #expect(model.uiState.canShowDesktopOnly && model.uiState.areControlsCollapsed == collapsed)
        #expect(SessionPreferences(defaults: fixture.defaults).areControlsCollapsed == collapsed)
    }

    @Test func inAWindowTheSessionIsAlwaysFullScreenAndTheSavedChoiceIsLeftAlone() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        let insets = ViewInsets(top: 60, bottom: 20)
        model.stageLayoutChanged(size: CGSize(width: 700, height: 500), safeArea: insets, deviceScale: 2)
        #expect(!model.uiState.showsFullScreen)

        model.setWindowed(true)
        #expect(model.uiState.showsFullScreen)
        #expect(!model.uiState.isFullScreen)
        #expect(model.uiState.viewport.safeAreaInsets == insets)
        // There is no leaving full screen in a window, and no entering it for later either.
        model.setFullScreen(false)
        #expect(model.uiState.showsFullScreen)
        model.setFullScreen(true)
        #expect(!model.uiState.isFullScreen)
        #expect(!SessionPreferences(defaults: fixture.defaults).isFullScreen)
        model.stageLayoutChanged(size: CGSize(width: 900, height: 640), safeArea: insets, deviceScale: 2)
        #expect(model.uiState.viewport.availableRect.width == 900)
        #expect(model.uiState.viewport.availableRect.height == 560)

        // Back to the whole screen: the title bar returns, as the user had it, over the picture.
        model.setWindowed(false)
        #expect(!model.uiState.showsFullScreen)
        #expect(model.uiState.viewport.safeAreaInsets == insets)

        // A user who chose full screen keeps it through a spell in a window.
        model.setFullScreen(true)
        model.setWindowed(true)
        model.setWindowed(false)
        #expect(model.uiState.isFullScreen)
        #expect(SessionPreferences(defaults: fixture.defaults).isFullScreen)
        model.disconnect()
    }

    @Test func foldedLikeALaptopTheLowerPaneFollowsTheKeyboardControl() throws {
        let fixture = try Fixture()
        let model = fixture.makeModel()
        model.setInputPanel(.systemKeyboard)
        model.setDeckDocked(true)
        // The pane below the fold is always in use: the system keyboard becomes the Mac keyboard.
        #expect(!model.uiState.isKeyboardRequested)
        #expect(model.uiState.inputPanel == .deckKeyboard)
        #expect(model.uiState.deckSurface == .keyboard)
        // The pointer control is the picture's own business; the pane does not follow it.
        model.setInputMode(.trackpad)
        #expect(model.uiState.deckSurface == .keyboard)
        // The two the pane cannot hold cannot be chosen.
        model.setInputPanel(.hidden)
        model.setInputPanel(.systemKeyboard)
        #expect(model.uiState.inputPanel == .deckKeyboard)
        // Unfolded, the panel docking replaced is back, and it was what stayed remembered.
        #expect(SessionPreferences(defaults: fixture.defaults).inputPanel == .systemKeyboard)
        model.setDeckDocked(false)
        #expect(model.uiState.inputPanel == .systemKeyboard)
        #expect(model.uiState.isKeyboardRequested)

        // Docked again, the keyboard control switches between the trackpad and the Mac keyboard only.
        model.setDeckDocked(true)
        model.toggleInputPanel()
        #expect(model.uiState.deckSurface == .trackpad)
        model.toggleInputPanel()
        #expect(model.uiState.deckSurface == .keyboard)
        model.setDeckDocked(false)
    }

    @Test func foldedLikeALaptopNothingAtTheBottomBecomesTheMacKeyboard() throws {
        let fixture = try Fixture()
        let model = fixture.makeModel()
        model.setDeckDocked(true)
        #expect(model.uiState.deckSurface == .keyboard)
        // Switching the lower pane is about that pane only: unfolded, nothing is at the bottom
        // again, and the keyboard control still brings up what it did before.
        model.toggleInputPanel()
        #expect(model.uiState.deckSurface == .trackpad)
        model.setDeckDocked(false)
        #expect(model.uiState.inputPanel == .hidden)
        #expect(SessionPreferences(defaults: fixture.defaults).inputPanel == .hidden)
        #expect(model.panelForKeyboardControl == .systemKeyboard)
        model.toggleInputPanel()
        #expect(model.uiState.inputPanel == .systemKeyboard)
    }

    @Test func foldedLikeALaptopTheTrackpadChosenUnfoldedStaysTheTrackpad() throws {
        let fixture = try Fixture()
        let model = fixture.makeModel()
        model.setInputPanel(.trackpad)
        model.setDeckDocked(true)
        #expect(model.uiState.deckSurface == .trackpad)
    }

    @Test func foldedLikeALaptopTheLowerPaneHoldsWhatWasLastChosenThere() throws {
        let fixture = try Fixture()
        let model = fixture.makeModel()
        model.setDeckDocked(true)
        model.setInputPanel(.trackpad)
        model.setDeckDocked(false)
        // Whatever is at the bottom unfolded, the next fold brings back the trackpad.
        model.setInputPanel(.systemKeyboard)
        model.setDeckDocked(true)
        #expect(model.uiState.deckSurface == .trackpad)
        model.setInputPanel(.deckKeyboard)
        model.setDeckDocked(false)
        model.setInputPanel(.trackpad)
        model.setDeckDocked(true)
        #expect(model.uiState.deckSurface == .keyboard)
        model.setDeckDocked(false)
        #expect(model.uiState.inputPanel == .trackpad)

        // And in the next session.
        #expect(SessionPreferences(defaults: fixture.defaults).dockedInputPanel == .deckKeyboard)
        let next = fixture.makeModel()
        next.setDeckDocked(true)
        #expect(next.uiState.deckSurface == .keyboard)
        next.toggleInputPanel()
        let last = fixture.makeModel()
        last.setInputPanel(.systemKeyboard)
        last.setDeckDocked(true)
        #expect(last.uiState.deckSurface == .trackpad)
    }

    /// Two windows on an iPad each have a session; the choice made in one is the one the other
    /// folds to, even when the other saves its own preferences in between.
    @Test func foldedLikeALaptopTheChoiceMadeInAnotherWindowIsKept() throws {
        let fixture = try Fixture()
        let first = fixture.makeModel()
        let second = fixture.makeModel()
        first.setDeckDocked(true)
        first.setInputPanel(.trackpad)
        first.setDeckDocked(false)
        second.setDeckDocked(true)
        second.setInputPanel(.deckKeyboard)
        first.setFullScreen(true)
        first.setDeckDocked(true)
        #expect(first.uiState.deckSurface == .keyboard)
        #expect(SessionPreferences(defaults: fixture.defaults).dockedInputPanel == .deckKeyboard)
    }

    @Test func desktopOnlySurvivesACompleteLaptopCycle() throws {
        let fixture = try Fixture()
        let model = fixture.makeModel()
        model.setInputPanel(.systemKeyboard)
        model.setZoomMode(.actualSize)
        model.showDesktopOnly()
        #expect(model.uiState.zoomMode == .fit)
        #expect(model.uiState.isFullScreen && model.uiState.areControlsCollapsed)
        #expect(model.uiState.inputPanel == .hidden)

        model.setDeckDocked(true)
        #expect(model.uiState.deckSurface == .keyboard)
        model.toggleInputPanel()
        model.setDeckDocked(false)
        #expect(model.uiState.deckSurface == nil)
        #expect(!model.uiState.isKeyboardRequested)
        #expect(model.uiState.isFullScreen && model.uiState.areControlsCollapsed)
        model.setControlsCollapsed(false)
        model.toggleInputPanel()
        #expect(model.uiState.isKeyboardRequested)
    }

    @Test func theFoldHasItsOwnControlsAndNeverChangesTheUnfoldedDesktop() throws {
        let fixture = try Fixture()
        let model = fixture.makeModel()
        model.setDeckDocked(true)
        #expect(model.uiState.showsFullScreen)
        #expect(!model.uiState.isFullScreen)
        model.setInputPanel(.trackpad)
        model.setDeckDocked(false)
        #expect(!model.uiState.showsFullScreen)
        #expect(!model.uiState.areControlsCollapsed)
        #expect(model.uiState.inputPanel == .hidden)

        model.setFullScreen(true)
        model.setControlsCollapsed(true)
        model.setDeckDocked(true)
        #expect(model.uiState.inputPanel == .trackpad)
        model.setInputPanel(.deckKeyboard)
        model.setDeckDocked(false)
        #expect(model.uiState.isFullScreen && model.uiState.areControlsCollapsed)
        #expect(model.uiState.inputPanel == .hidden)
        let next = fixture.makeModel()
        #expect(next.uiState.isFullScreen && next.uiState.areControlsCollapsed)
        #expect(next.uiState.inputPanel == .hidden)
    }

    @Test(arguments: [InputPanel.trackpad, .systemKeyboard])
    func viewOnlyLeavesTheRememberedInputPanelForTheNextSession(_ panel: InputPanel) throws {
        var fixture = try Fixture()
        fixture.makeModel().setInputPanel(panel)
        fixture.computer.observeOnly = true
        let model = fixture.makeModel()
        model.toggleInputPanel()
        model.setFullScreen(true)
        #expect(model.uiState.inputPanel == .hidden)
        #expect(!model.uiState.isKeyboardRequested)
        #expect(SessionPreferences(defaults: fixture.defaults).inputPanel == panel)
    }

    @Test func anEdgeWithoutAFractionCentresTheToolbar() throws {
        let fixture = try Fixture()
        fixture.defaults.set(DisplayEdge.top.rawValue, forKey: "session.controlsEdge")
        for pose in ToolbarPose.allCases { #expect(fixture.makeModel().uiState.toolbarPlaces[pose]?.position == ControlStripPosition(edge: .top)) }
    }

    @Test func movingTheHandleSurvivesFoldingAndReconnecting() throws {
        let fixture = try Fixture()
        let model = fixture.makeModel()
        #expect(model.uiState.toolbarPlaces.isEmpty)
        model.setControlsCollapsed(true)
        let position = ControlStripPosition(edge: .left, fraction: 0.7)
        model.moveControls(to: position)
        model.setDeckDocked(true)
        model.moveControls(to: ControlStripPosition(edge: .top))
        model.setDeckDocked(false)
        #expect(model.uiState.toolbarPlaces[.upright]?.position == position)
        let next = fixture.makeModel()
        #expect(next.uiState.toolbarPlaces[.upright]?.position == position)
        #expect(next.uiState.areControlsCollapsed)
    }

    /// The toolbar gives way to a high keyboard and goes back, and neither is a place the person chose.
    @Test(arguments: [nil, ControlStripPosition(edge: .right, fraction: 0.5)]) func givingWayToTheKeyboardSavesNoPlace(position: ControlStripPosition?) async throws {
        let fixture = try Fixture([fastScenario()])
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        if let position { model.moveControls(to: position, pose: .shutUpright) }
        let places = model.uiState.toolbarPlaces
        let screen = SessionLayout.Screen(size: CGSize(width: 466, height: 678), safe: ViewInsets(top: 54, bottom: 34, right: 84),
                                          column: .init(edge: .right, width: 84, free: 174..<666, centre: 47.8), keyboard: 300)
        for panel in [SessionLayout.Panel.keyboard, .trackpad] {
            let layout = SessionLayout(screen, panel: panel, position: places[.shutUpright]?.position, contents: ToolbarContents(keyCount: 22), hasAppRow: true,
                                       lastYielded: model.uiState.yieldedToKeyboard)
            #expect(layout.edge == (panel == .keyboard ? .bottom : .right))
            model.keepYielded(layout.yieldsToKeyboard)
            #expect(model.uiState.yieldedToKeyboard?.toolbar == (panel == .keyboard ? true : nil))
            #expect(model.uiState.toolbarPlaces == places && fixture.makeModel().uiState.toolbarPlaces == places)
        }
    }

    @Test func theTrackpadsWidthIsRemembered() throws {
        let fixture = try Fixture()
        let model = fixture.makeModel()
        #expect(model.uiState.sidePanelWidth == nil)
        model.setSidePanelWidth(400, isFinal: false)
        #expect(model.uiState.sidePanelWidth == 400 && fixture.makeModel().uiState.sidePanelWidth == nil)
        model.setSidePanelWidth(420)
        #expect(fixture.makeModel().uiState.sidePanelWidth == 420)
        model.setSidePanelWidth(nil)
        #expect(fixture.makeModel().uiState.sidePanelWidth == nil)
    }

    @Test func pointerMomentumIsHeldInRangeAndReachesAnOpenSession() throws {
        let fixture = try Fixture()
        fixture.defaults.set(9.0, forKey: "input.pointerMomentum")
        #expect(SessionPreferences(defaults: fixture.defaults).pointerMomentum == 2)
        let model = fixture.makeModel()
        #expect(model.stageTrackpad.configuration.pointerMomentum == 2)
        fixture.defaults.set(0.5, forKey: "input.pointerMomentum")
        model.reloadPointerSettings()
        #expect(model.stageTrackpad.configuration.pointerMomentum == 0.5)
        #expect(model.deckTrackpad.configuration.pointerMomentum == 0.5 && model.deckTrackpad.configuration.forwardsGestures)
    }

    @Test func theToolbarsColumnIsRemembered() throws {
        let fixture = try Fixture()
        let model = fixture.makeModel()
        var next: ToolbarPlace? { fixture.makeModel().uiState.toolbarPlaces[.sideways] }
        #expect(model.uiState.toolbarPlaces[.sideways] == nil)

        // Out of the column, back in, and moved while there is none.
        let left = ControlStripPosition(edge: .left)
        model.moveControls(to: left, columnEdge: .right, pose: .sideways)
        #expect(next == ToolbarPlace(position: left, isInColumn: false))
        model.moveControls(to: ControlStripPosition(edge: .right), columnEdge: .right, pose: .sideways)
        #expect(next == ToolbarPlace(position: left), "its place without the column is kept")
        model.moveControls(to: ControlStripPosition(edge: .top), pose: .sideways)
        #expect(next?.isInColumn == true && next?.position?.edge == .top)
    }

    /// Upright and sideways, open and shut.
    @Test func eachWayOfHoldingHasAPlaceOfItsOwn() throws {
        let fixture = try Fixture()
        let model = fixture.makeModel()
        let edges: [(ToolbarPose, DisplayEdge)] = [(.upright, .top), (.sideways, .left), (.shutUpright, .bottom), (.shutSideways, .right)]
        for (index, (pose, edge)) in edges.enumerated() {
            model.moveControls(to: ControlStripPosition(edge: edge, fraction: 0.2), columnEdge: pose == .shutUpright ? .right : nil, pose: pose)
            for uiState in [model.uiState, fixture.makeModel().uiState] {
                #expect(uiState.toolbarPlaces.count == index + 1)
                #expect(uiState.toolbarPlaces[pose] == ToolbarPlace(position: ControlStripPosition(edge: edge, fraction: 0.2), isInColumn: pose != .shutUpright))
            }
        }
    }

    /// Put at the left of an open iPhone Duo held sideways, the toolbar was at the left of an upright one too.
    @Test func aPlaceForSidewaysIsNotForUpright() throws {
        let fixture = try Fixture()
        let model = fixture.makeModel()
        model.moveControls(to: ControlStripPosition(edge: .left), columnEdge: .right, pose: .sideways)
        let upright = SessionLayout.Screen(size: CGSize(width: 669, height: 951), safe: ViewInsets(top: 82, bottom: 34), keyboard: 311)
        let place = fixture.makeModel().uiState.toolbarPlaces[upright.pose] ?? ToolbarPlace()
        #expect(place.position(on: upright) == nil)
        #expect(SessionLayout(upright, panel: .trackpad, position: place.position(on: upright), contents: ToolbarContents()).edge == .bottom)
    }

    /// New, or with any place at a side that an earlier version saved, an open iPhone Duo held upright starts with the toolbar
    /// at the bottom and just above what is open.
    @Test func anOpenUprightDuoStartsAtTheBottomAfterAnyEarlierSide() throws {
        var earlier: [[String: Any]] = [[:], ["session.toolbarInColumn": true], ["session.toolbarInColumn": false]]
        for edge in ["left", "right"] {
            for fraction in [nil, 0, 0.25, 0.5, 1] as [Double?] {
                for column in [nil, true, false] as [Bool?] {
                    var saved: [String: Any] = ["session.controlsEdge": edge]
                    saved["session.controlsFraction"] = fraction
                    saved["session.toolbarInColumn"] = column
                    earlier += [saved, saved.merging(["session.shut.controlsEdge": edge, "session.shut.toolbarInColumn": false]) { $1 }]
                }
            }
        }
        for saved in earlier {
            for collapsed in [false, true] {
                let fixture = try Fixture()
                for (key, value) in saved { fixture.defaults.set(value, forKey: key) }
                fixture.defaults.set(collapsed, forKey: "session.controlsCollapsed")
                // The second one begins after the first has saved everything its own way.
                fixture.makeModel().setInputMode(.trackpad)
                for model in [fixture.makeModel(), fixture.makeModel()] {
                    #expect(model.uiState.areControlsCollapsed == collapsed)
                    for hasOwnKeyboard in [false, true] {
                        let screen = SessionLayout.Screen(size: CGSize(width: 669, height: 951), safe: ViewInsets(top: 82, bottom: 34),
                                                          column: .init(edge: .right, width: 84, free: 124..<939), keyboard: 329, hasOwnKeyboard: hasOwnKeyboard)
                        let place = model.uiState.toolbarPlaces[screen.pose] ?? ToolbarPlace()
                        for panel in [nil, .keyboard, .trackpad, .page, .more] as [SessionLayout.Panel?] {
                            let layout = SessionLayout(screen, panel: panel, position: place.position(on: screen), collapsed: collapsed, contents: ToolbarContents())
                            #expect(layout.edge == .bottom && !layout.isInColumn, "\(saved)")
                            let below = layout.panel?.minY ?? (panel == .keyboard ? 951 - 329 : 951 - 34)
                            #expect(abs(layout.bar.maxY + 8 - below) <= 8, "\(String(describing: panel)): \(layout.bar) above \(below)")
                        }
                    }
                }
            }
        }
    }

    /// Until now there was one place for upright and sideways. At a side it only stays there sideways.
    @Test(arguments: [DisplayEdge.left, .right, .top, .bottom]) func anEarlierPlaceIsCarriedOver(_ edge: DisplayEdge) throws {
        let fixture = try Fixture()
        fixture.defaults.set(edge.rawValue, forKey: "session.controlsEdge")
        fixture.defaults.set(0.25, forKey: "session.controlsFraction")
        fixture.defaults.set(false, forKey: "session.toolbarInColumn")
        fixture.defaults.set("top", forKey: "session.shut.controlsEdge")
        fixture.defaults.set(false, forKey: "session.shut.toolbarInColumn")
        let place = ControlStripPosition(edge: edge, fraction: 0.25), places = fixture.makeModel().uiState.toolbarPlaces
        #expect(places[.sideways] == ToolbarPlace(position: place, isInColumn: false))
        #expect(places[.upright]?.position == (edge.isVertical ? nil : place))
        for pose in [ToolbarPose.shutUpright, .shutSideways] { #expect(places[pose] == ToolbarPlace(position: ControlStripPosition(edge: .top), isInColumn: false)) }

        // A move from then on is for one of them, and the earlier place does not come back.
        fixture.makeModel().moveControls(to: ControlStripPosition(edge: .bottom), pose: .sideways)
        let next = fixture.makeModel().uiState.toolbarPlaces
        #expect(next[.sideways]?.position?.edge == .bottom && next[.upright]?.position == places[.upright]?.position)
    }

    /// Before there were two the one place was for a shut Duo too.
    @Test func thePlaceOfAnOlderVersionIsForTheShutDuoToo() throws {
        let fixture = try Fixture()
        fixture.defaults.set("left", forKey: "session.controlsEdge")
        fixture.defaults.set(0.25, forKey: "session.controlsFraction")
        let left = ToolbarPlace(position: ControlStripPosition(edge: .left, fraction: 0.25), isInColumn: false)
        #expect(fixture.makeModel().uiState.toolbarPlaces[.shutUpright] == left && fixture.makeModel().uiState.toolbarPlaces[.shutSideways] == left)
    }

    /// Updated with a toolbar at a side: that place is for sideways, and one chosen upright lasts through turns and launches.
    @Test(arguments: ["iPhone", "iPad", "open iPhone Duo"], [DisplayEdge.left, .right]) func aSideChosenUprightLasts(on device: String, _ edge: DisplayEdge) throws {
        let fixture = try Fixture()
        fixture.defaults.set(edge.rawValue, forKey: "session.controlsEdge")
        fixture.defaults.set(0.25, forKey: "session.controlsFraction")
        // Saved with every place on a Duo, whose toolbar is otherwise beside the camera.
        if device == "open iPhone Duo" { fixture.defaults.set(edge == .right, forKey: "session.toolbarInColumn") }
        let (upright, sideways): (SessionLayout.Screen, SessionLayout.Screen) = switch device {
        case "iPhone": (.init(size: CGSize(width: 402, height: 874), safe: ViewInsets(top: 62, bottom: 34)),
                        .init(size: CGSize(width: 874, height: 402), safe: ViewInsets(left: 62, bottom: 20, right: 62)))
        case "iPad": (.init(size: CGSize(width: 834, height: 1210), safe: ViewInsets(top: 24, bottom: 20), grip: SessionLayout.grip),
                      .init(size: CGSize(width: 1210, height: 834), safe: ViewInsets(top: 24, bottom: 20), grip: SessionLayout.grip))
        default: (.init(size: CGSize(width: 669, height: 951), safe: ViewInsets(top: 82, bottom: 34)),
                  .init(size: CGSize(width: 951, height: 669), safe: ViewInsets(top: 82, bottom: 34, right: 84), column: .init(edge: .right, width: 84, free: 124..<657)))
        }
        func edges(_ model: SessionModel) -> [DisplayEdge] {
            // Turned and back.
            [upright, sideways, upright, sideways].map { screen in
                let place = model.uiState.toolbarPlaces[screen.pose] ?? ToolbarPlace()
                return SessionLayout(screen, panel: nil, position: place.position(on: screen), contents: ToolbarContents()).edge
            }
        }
        let first = fixture.makeModel()
        #expect(edges(first) == [.bottom, edge, .bottom, edge])
        first.moveControls(to: ControlStripPosition(edge: edge, fraction: 0.75), pose: upright.pose)
        for model in [first, fixture.makeModel(), fixture.makeModel()] {
            #expect(edges(model) == [edge, edge, edge, edge])
            #expect(model.uiState.toolbarPlaces[.upright]?.position?.fraction == 0.75 && model.uiState.toolbarPlaces[.sideways]?.position?.fraction == 0.25)
            model.setInputMode(.trackpad)
        }
    }

    @Test func muteIsRemembered() throws {
        let fixture = try Fixture()
        fixture.makeModel().setAudioMuted(true)
        #expect(SessionPreferences(defaults: fixture.defaults).isAudioMuted)
    }

    @Test func aPinchedZoomIsNotRememberedButTheModeBeforeItIs() throws {
        let fixture = try Fixture()
        let first = fixture.makeModel()
        first.setZoomMode(.actualSize)
        first.uiState.viewport.setMode(.free)
        first.setInputPanel(.trackpad)   // saves again while the zoom is free
        #expect(fixture.makeModel().uiState.zoomMode == .actualSize)
    }

    @Test func aComputerFoundOnTheNetworkIsSavedWhenTheUserKeepsItsPassword() async throws {
        var fixture = try Fixture(savePassword: false)
        fixture.computer = ComputerConfiguration(name: "Found Mac", host: "found.local")
        let model = fixture.makeModel()
        #expect(!model.prompts.isComputerSaved)
        model.start()
        try await waitUntil { model.prompts.pending != nil }
        model.prompts.reply(.credentials(username: "demo", password: "demo"), remember: true)
        try await waitUntil { model.phase == .connected }

        let saved = try #require(fixture.repository.record(id: model.computer.id))
        #expect(saved.configuration.host == "found.local")
        #expect(saved.configuration.username == "demo")
        #expect(saved.lastConnected != nil)
        #expect(try fixture.secrets.secret(for: .remoteDesktopPassword(for: model.computer)) == "demo")
        #expect(model.prompts.isComputerSaved)
        model.disconnect()
    }

    @Test func aComputerFoundOnTheNetworkIsLeftOutWhenTheUserDoesNotKeepIt() async throws {
        var fixture = try Fixture(savePassword: false)
        fixture.computer = ComputerConfiguration(name: "Found Mac", host: "found.local")
        let model = fixture.makeModel()
        model.start()
        try await waitUntil { model.prompts.pending != nil }
        model.prompts.reply(.credentials(username: "demo", password: "demo"), remember: false)
        try await waitUntil { model.phase == .connected }

        #expect(fixture.repository.record(id: model.computer.id) == nil)
        #expect(try fixture.secrets.secret(for: .remoteDesktopPassword(for: model.computer)) == nil)
        model.disconnect()
    }

    @Test func theAddressDemoIsTheDemo() {
        #expect(ComputerConfiguration(host: "demo").isDemoAddress)
        #expect(ComputerConfiguration(host: " Demo ").isDemoAddress)
        #expect(!ComputerConfiguration(host: "demo.local").isDemoAddress)
        #expect(!ComputerConfiguration.demo.isDemoAddress)
    }
}
