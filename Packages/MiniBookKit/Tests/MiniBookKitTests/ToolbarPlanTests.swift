// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopInteraction
import RemoteDesktopSimulated
import Testing
@testable import MiniBookKit

/// How the toolbar's zones give way as it gets shorter.
@Suite struct ToolbarPlanTests {
    /// A Mac with one display, six pinned keys, its Apps page and names as long as the design allowed for.
    private let mac = ToolbarContents(computerLength: 150, desktopLength: 118, pinnedCount: 6, pageCount: 3, hasDesktopPage: true,
                                      hasPaste: true)

    private func plan(_ length: CGFloat, _ contents: ToolbarContents? = nil, vertical: Bool = false) -> ToolbarPlan {
        ToolbarPlan.fitting(length, contents: contents ?? mac, vertical: vertical)
    }

    /// Each rung with the least room it fits in, longest first.
    private static let rungs: [(length: CGFloat, plan: ToolbarPlan)] = [
        (941, ToolbarPlan(pinnedCount: 6)),
        (897, ToolbarPlan(pinnedCount: 4, showsKeys: true)),
        (853, ToolbarPlan(pinnedCount: 3, showsKeys: true)),
        (681, ToolbarPlan(showsNames: false, pinnedCount: 3, showsKeys: true)),
        (549, ToolbarPlan(showsNames: false, showsKeys: true)),
        (505, ToolbarPlan(showsNames: false, showsKeys: true, showsTouchMode: false)),
        (461, ToolbarPlan(showsNames: false, showsComputer: false, showsKeys: true, showsTouchMode: false)),
        (417, ToolbarPlan(showsNames: false, showsComputer: false, showsZoom: false, showsKeys: true, showsTouchMode: false)),
        (373, ToolbarPlan(showsNames: false, showsComputer: false, showsZoom: false, showsKeys: true, showsTouchMode: false,
                          showsDesktopPage: false)),
        (355, ToolbarPlan(showsNames: false, showsComputer: false, showsZoom: false, showsKeys: true, showsTouchMode: false,
                          showsDesktopPage: false, isTight: true)),
        (349, ToolbarPlan(showsNames: false, showsComputer: false, showsZoom: false, showsKeys: true, isKeysFolded: true,
                          showsTouchMode: false, showsDesktopPage: false, isTight: true)),
        (296, ToolbarPlan(showsNames: false, showsComputer: false, showsZoom: false, showsTouchMode: false, showsDesktopPage: false,
                          isTight: true)),
        (290, ToolbarPlan(showsNames: false, showsComputer: false, showsZoom: false, showsTouchMode: false, showsDesktopPage: false,
                          isTight: true, isJoined: true)),
    ]

    @Test func aKeptButtonMovesFromWhereItCanBeReached() {
        let pins = SessionCommandCatalog.defaultPins(for: .mac)
        let last = ToolbarButton.pinned(pins[pins.count - 1])
        #expect(plan(1000).origin(of: last, in: mac, pins: pins) == last)
        #expect(plan(550).origin(of: last, in: mac, pins: pins) == .keys)
        #expect(plan(320).origin(of: last, in: mac, pins: pins) == .more)
        #expect(plan(320).origin(of: .zoom, in: mac, pins: pins) == .more)
        #expect(plan(320).origin(of: .page(.apps), in: mac, pins: pins) == .desktop)
        #expect(plan(320).origin(of: .page(.trackpad), in: mac, pins: pins) == .page(.trackpad))
    }

    @Test func eachRungHoldsDownToItsOwnLength() {
        #expect(ToolbarPlan.ladder(for: mac, vertical: false) == Self.rungs.map(\.plan))
        for (index, rung) in Self.rungs.enumerated() {
            #expect(rung.plan.length(of: mac) == rung.length)
            #expect(plan(rung.length) == rung.plan)
            if index > 0 { #expect(plan(Self.rungs[index - 1].length - 1) == rung.plan) }
        }
        #expect(plan(100) == Self.rungs[12].plan)
    }

    @Test(arguments: [
        ("iPad Pro 13″ landscape", 1352, 0), ("iPad Pro 11″ landscape", 1186, 0), ("iPad Pro 13″ portrait", 1008, 0),
        ("iPhone Duo open", 927, 1), ("iPad Pro 11″ portrait", 810, 3), ("iPhone 17 Pro landscape", 726, 3),
        ("iPhone 17 Pro portrait", 378, 8), ("iPhone Duo folded, bottom edge", 358, 9), ("iPhone 13 mini", 351, 10),
        ("320 points across, with Display Zoom", 296, 11),
    ])
    func devicesLandOnTheirRungs(_ device: String, length: CGFloat, rung: Int) {
        #expect(plan(length) == Self.rungs[rung].plan, "\(device)")
    }

    /// Buttons that are elsewhere too go before any islands join.
    @Test func allButTheNarrowestPhonesHaveThreeIslands() {
        for length in stride(from: 1400.0, through: 355, by: -1) {
            #expect(!plan(length).isJoined && !plan(length).isKeysFolded)
        }
        for length in stride(from: 1400.0, through: 290, by: -1) { #expect(plan(length).length(of: mac) <= length) }
    }

    @Test func aSideEdgeHasNoNames() {
        #expect(!plan(2000, vertical: true).showsNames)
        #expect(plan(2000, vertical: true).pinnedCount == 6)
        // The folded Duo's side.
        #expect(plan(480, vertical: true) == Self.rungs[6].plan)
    }

    @Test func displaysAndATransferTakeAButtonEach() {
        var contents = mac
        contents.hasDisplays = true
        #expect(plan(985, contents).pinnedCount == 6 && plan(985, contents).showsDisplays)
        #expect(plan(984, contents).pinnedCount == 4)
        // They go with the computer menu, to More.
        #expect(!plan(378, contents).showsDisplays && plan(378, contents).showsKeys)
        contents.isTransferring = true
        #expect(plan(1029, contents).pinnedCount == 6 && plan(1028, contents).pinnedCount == 4)
        // On a phone held upright the keys make room for the progress.
        #expect(!plan(378, contents).showsKeys && !plan(378, contents).isJoined && plan(417, contents).showsKeys)
    }

    /// Whatever else gives way, and only where there is something to paste into.
    @Test func pasteHasItsRoomAtEveryLength() {
        var without = mac
        without.hasPaste = false
        for (rung, other) in zip(ToolbarPlan.ladder(for: mac, vertical: false), ToolbarPlan.ladder(for: without, vertical: false)) {
            #expect(rung == other && rung.length(of: mac) == rung.length(of: without) + ToolbarPlan.button)
        }
    }

    /// It has an Apps page, and no Desktop zone that opens it too.
    @Test func aMacOverPlainVNCKeepsItsPageForLonger() {
        let vnc = ToolbarContents(computerLength: 150, pinnedCount: 3, pageCount: 3, hasDesktopPage: true, hasPaste: true)
        #expect(plan(378, vnc).showsDesktopPage && plan(378, vnc).showsKeys)
        // The narrowest of today's phones.
        #expect(plan(346, vnc).showsDesktopPage && plan(346, vnc).showsKeys && !plan(346, vnc).isKeysFolded)
        #expect(!plan(345, vnc).showsDesktopPage)
        let page = ToolbarButton.page(.apps)
        #expect(plan(346, vnc).origin(of: page, in: vnc, pins: []) == page)
        #expect(plan(345, vnc).origin(of: page, in: vnc, pins: []) == .more)
        var transferring = vnc
        transferring.isTransferring = true
        #expect(plan(378, transferring).origin(of: page, in: transferring, pins: []) == .more)
    }

    @Test func fewKeysGoStraightToTheKeysButton() {
        let vnc = ToolbarContents(computerLength: 150, pinnedCount: 3)
        #expect(ToolbarPlan.ladder(for: vnc, vertical: false).allSatisfy { !$0.showsKeys || $0.pinnedCount == 0 })
        #expect(plan(1000, vnc).pinnedCount == 3)
        // Without a Desktop zone, no page has another way to it.
        let keepsDesktopPage = ToolbarPlan.ladder(for: vnc, vertical: false).allSatisfy { $0.showsDesktopPage }
        #expect(keepsDesktopPage)
        // Only watching, there is nothing to pin and no page to choose.
        let watching = ToolbarContents(computerLength: 150, pageCount: 0)
        for length in stride(from: 1000.0, through: 100, by: -10) {
            #expect(!plan(length, watching).showsKeys)
        }
    }

    @Test func theLaptopRowKeepsTheComputerMenu() {
        var contents = mac
        contents.isLaptopRow = true
        for length in stride(from: 1000.0, through: 290, by: -1) {
            let plan = plan(length, contents)
            #expect(plan.showsComputer && plan.length(of: contents) <= length)
            #expect(plan.isJoined == (length < 296))
            // Zoom first, then Keys.
            #expect(plan.showsKeys || plan.pinnedCount > 0 || !plan.showsZoom)
        }
        #expect(plan(461, contents).showsZoom && !plan(460, contents).showsZoom)
        #expect(plan(417, contents).showsDesktopPage && !plan(416, contents).showsDesktopPage && !plan(355, contents).isKeysFolded)
        #expect(plan(1000, contents).showsNames && plan(1000, contents).pinnedCount == 6)
    }

    // MARK: Desktop zone

    @Test func aSlideStepsEveryThirtyPoints() {
        #expect([-61, -60, -30, -29, 0, 29, 30, 59, 60].map { DesktopSlide.steps($0) } == [-2, -2, -1, 0, 0, 0, 1, 1, 2])
    }

    @Test func workspacesStopAtTheEnds() {
        let numbers = [1, 2, 3, 4, 5, 8]
        #expect(DesktopSlide.workspace(0, along: numbers, from: 2) == 2)
        #expect(DesktopSlide.workspace(4, along: numbers, from: 2) == 8)
        #expect(DesktopSlide.workspace(9, along: numbers, from: 2) == 8)
        #expect(DesktopSlide.workspace(-9, along: numbers, from: 2) == 1)
        // Without SSH nobody knows the current one, so a press alone chooses nothing.
        #expect(DesktopSlide.workspace(0, along: numbers, from: nil) == nil)
        #expect(DesktopSlide.workspace(-1, along: numbers, from: nil) == nil)
        #expect(DesktopSlide.workspace(1, along: numbers, from: nil) == 1)
        #expect(DesktopSlide.workspace(2, along: [], from: 3) == nil)
    }

    @Test func moreWorkspacesThanFitShowThoseAroundTheFinger() {
        let numbers = Array(1...10)
        #expect(DesktopSlide.window(of: numbers, around: 6, count: 10) == numbers)
        #expect(DesktopSlide.window(of: numbers, around: 1, count: 5) == [1, 2, 3, 4, 5])
        #expect(DesktopSlide.window(of: numbers, around: 6, count: 5) == [4, 5, 6, 7, 8])
        #expect(DesktopSlide.window(of: numbers, around: 10, count: 5) == [6, 7, 8, 9, 10])
        #expect(DesktopSlide.window(of: numbers, around: nil, count: 5) == [1, 2, 3, 4, 5])
    }
}

/// ⌘Tab under a sliding finger, as it reaches the Mac.
@MainActor
@Suite(.timeLimit(.minutes(10))) struct AppSwitchTests {
    private func keys(_ session: SimulatedSession) -> [String] {
        session.receivedInput.compactMap(\.key).map { key in
            let name = switch key.key {
            case .leftCommand: "⌘"
            case .leftShift: "⇧"
            case .tab: "⇥"
            case .escape: "⎋"
            default: "?"
            }
            return name + (key.phase == .down ? "↓" : "↑")
        }
    }

    /// The time the Mac takes to show its switcher, if a test passes it itself.
    private func untilTheSwitcherShows() -> StillClock { StillClock(runs: true) { $0 == SessionModel.switcherDelay ? .held : .usual } }

    private func connected(clock: (any AppClock)? = nil) async throws -> (SessionModel, SimulatedSession) {
        var fixture = try Fixture()
        if let clock { fixture.clock = clock }
        let model = try await fixture.connectedModel()
        return (model, try #require(fixture.backend.sessions.first))
    }

    @Test func theSlideHoldsCommandAndLiftingLetsGo() async throws {
        let (model, session) = try await connected()
        defer { model.disconnect() }
        model.beginAppSwitch()
        #expect(model.appSwitchOffset == 1)
        #expect(keys(session) == ["⌘↓", "⇥↓", "⇥↑"])
        model.moveAppSwitch(to: 3)
        model.moveAppSwitch(to: 3)
        #expect(keys(session) == ["⌘↓", "⇥↓", "⇥↑", "⇥↓", "⇥↑", "⇥↓", "⇥↑"])
        model.moveAppSwitch(to: 2)
        #expect(keys(session).suffix(4) == ["⇧↓", "⇥↓", "⇥↑", "⇧↑"])
        #expect(!keys(session).contains("⌘↑"))
        let tabs = session.receivedInput.compactMap(\.key).filter { $0.key == .tab }
        #expect(tabs.allSatisfy { $0.modifiers.hasCommand })
        #expect(tabs.map(\.modifiers.hasShift) == [false, false, false, false, false, false, true, true])
        // A modifier's own event has the others only.
        let flags = session.receivedInput.compactMap(\.key).filter { $0.key != .tab }.map(\.modifiers)
        #expect(flags == [[], .leftCommand, .leftCommand])
        model.finishAppSwitch()
        #expect(keys(session).last == "⌘↑" && keys(session).count { $0 == "⌘↑" } == 1)
        #expect(model.appSwitchOffset == nil && !model.hasHeldKeys)
    }

    /// Escape closes the Mac's switcher, but only with ⌘ still down.
    @Test func aCancelledSlideClosesTheSwitcher() async throws {
        let clock = untilTheSwitcherShows()
        let (model, session) = try await connected(clock: clock)
        defer { model.disconnect() }
        model.beginAppSwitch()
        model.moveAppSwitch(to: 2)
        try await clock.runOut(SessionModel.switcherDelay)
        try await settle()
        model.cancelAppSwitch()
        #expect(keys(session).dropFirst(5) == ["⎋↓", "⎋↑", "⌘↑"])
        // With Option or Shift it is another shortcut.
        #expect(session.receivedInput.compactMap(\.key).filter { $0.key == .escape }.map(\.modifiers) == [.leftCommand, .leftCommand])
        #expect(model.appSwitchOffset == nil && !model.hasHeldKeys)
        let count = keys(session).count
        model.cancelAppSwitch()
        model.finishAppSwitch()
        #expect(keys(session).count == count)
    }

    /// The Mac takes no Escape before its switcher shows, and would switch as ⌘ comes up.
    @Test func aSlideCancelledBeforeTheSwitcherShowsKeepsCommandDownUntilItDoes() async throws {
        let clock = untilTheSwitcherShows()
        let (model, session) = try await connected(clock: clock)
        defer { model.disconnect() }
        model.beginAppSwitch()
        model.cancelAppSwitch()
        #expect(model.appSwitchOffset == nil)
        // The slide is over for the finger.
        model.moveAppSwitch(to: 2)
        model.finishAppSwitch()
        model.cancelAppSwitch()
        try await settle()
        #expect(keys(session) == ["⌘↓", "⇥↓", "⇥↑"])
        try await clock.runOut(SessionModel.switcherDelay)
        try await waitUntil { keys(session).last == "⌘↑" }
        #expect(keys(session).dropFirst(3) == ["⎋↓", "⎋↑", "⌘↑"])
        #expect(model.appSwitchOffset == nil && !model.hasHeldKeys)
    }

    /// Its ⌘ is still down, and the switcher on its way.
    @Test func aNewSlideTakesOverFromOneBeingCancelled() async throws {
        let clock = untilTheSwitcherShows()
        let (model, session) = try await connected(clock: clock)
        defer { model.disconnect() }
        model.beginAppSwitch()
        model.moveAppSwitch(to: 2)
        model.cancelAppSwitch()
        model.beginAppSwitch()
        #expect(model.appSwitchOffset == 1)
        #expect(keys(session).dropFirst(5) == ["⇧↓", "⇥↓", "⇥↑", "⇧↑"])
        try await clock.runOut(SessionModel.switcherDelay)
        try await settle()
        #expect(model.appSwitchOffset == 1)
        model.finishAppSwitch()
        #expect(keys(session).dropFirst(9) == ["⌘↑"])
    }

    /// As the finger comes back to where it began, too.
    @Test func aSlideCancelledOnTheAppInFrontStillClosesTheSwitcher() async throws {
        let (model, session) = try await connected()
        defer { model.disconnect() }
        model.beginAppSwitch()
        model.moveAppSwitch(to: 0)
        let count = keys(session).count
        model.cancelAppSwitch()
        try await waitUntil { keys(session).last == "⌘↑" }
        #expect(keys(session).dropFirst(count) == ["⎋↓", "⎋↑", "⌘↑"])
    }

    @Test func disconnectingDuringASlideSwitchesNothingAndLeavesNoKeyDown() async throws {
        let (model, session) = try await connected()
        model.beginAppSwitch()
        model.disconnect()
        #expect(keys(session).suffix(3) == ["⎋↓", "⎋↑", "⌘↑"] && session.receivedInput.last == .releaseAll)
        #expect(keys(session).count { $0.hasSuffix("↓") } == keys(session).count { $0.hasSuffix("↑") })
        #expect(model.appSwitchOffset == nil && !model.hasHeldKeys)
    }

    private static let calledOff = ["⌘↓", "⇥↓", "⇥↑", "⎋↓", "⎋↑", "⌘↑"]

    @Test func lettingGoOfEverythingEndsTheSlideAtOnce() async throws {
        let (model, session) = try await connected(clock: untilTheSwitcherShows())
        defer { model.disconnect() }
        model.beginAppSwitch()
        model.releaseAllInput()
        #expect(keys(session) == Self.calledOff && session.receivedInput.last == .releaseAll)
        #expect(model.appSwitchOffset == nil)
    }

    /// A swipe up from the bottom begins on the toolbar as often as not. The app still runs for the moment
    /// this takes, unless it goes to the background sooner.
    @Test(arguments: [false, true]) func leavingTheAppLetsGoOfCommandWithoutSwitching(toTheBackground: Bool) async throws {
        let clock = untilTheSwitcherShows()
        let (model, session) = try await connected(clock: clock)
        defer { model.disconnect() }
        model.beginAppSwitch()
        model.sceneDidResignActive()
        #expect(model.appSwitchOffset == nil)
        try await settle()
        #expect(keys(session) == ["⌘↓", "⇥↓", "⇥↑"])
        if toTheBackground {
            model.sceneDidEnterBackground()
        } else {
            try await clock.runOut(SessionModel.switcherDelay)
            try await waitUntil { session.receivedInput.last == .releaseAll }
        }
        #expect(keys(session) == Self.calledOff && session.receivedInput.last == .releaseAll)
    }

    @Test func leavingTheAppOnceTheSwitcherShowsLetsGoAtOnce() async throws {
        let clock = untilTheSwitcherShows()
        let (model, session) = try await connected(clock: clock)
        defer { model.disconnect() }
        model.beginAppSwitch()
        try await clock.runOut(SessionModel.switcherDelay)
        try await settle()
        model.sceneDidResignActive()
        #expect(keys(session) == Self.calledOff && session.receivedInput.last == .releaseAll)
    }

    @Test func aLatchedShiftDoesNotTurnTheSlideAround() async throws {
        let (model, session) = try await connected()
        defer { model.disconnect() }
        model.tapModifier(.shift)
        model.beginAppSwitch()
        #expect(model.uiState.modifiers.isEmpty)
        #expect(session.receivedInput.compactMap(\.key).filter { $0.key == .tab }.allSatisfy { !$0.modifiers.hasShift })
        model.finishAppSwitch()
    }

    /// A slide holds a ⌘ of its own, whatever a keyboard holds, and in whichever order they come up.
    @Test func keysHeldOnAKeyboardNeitherTurnTheSlideAroundNorEndIt() async throws {
        let (model, session) = try await connected()
        defer { model.disconnect() }
        model.keyDown(.leftShift, source: .hardware)
        model.keyDown(.leftCommand, source: .hardware)
        model.beginAppSwitch()
        #expect(keys(session) == ["⇧↓", "⌘↓", "⌘↑", "⇧↑", "⌘↓", "⇥↓", "⇥↑"])
        model.keyUp(.leftCommand, source: .hardware)
        model.synchronizeHardwareModifiers([])
        model.moveAppSwitch(to: 2)
        #expect(model.appSwitchOffset == 2)
        let tabs = session.receivedInput.compactMap(\.key).filter { $0.key == .tab }
        #expect(tabs.allSatisfy { $0.modifiers.hasCommand && !$0.modifiers.hasShift })
        model.finishAppSwitch()
        #expect(keys(session).last == "⌘↑" && !model.hasHeldKeys)
    }

    /// ⌘ is down for the slide alone. A key pressed meanwhile goes to the app that was in front, as
    /// itself.
    @Test(arguments: [KeyCode.leftShift, .rightCommand, .q]) func anotherKeyEndsTheSlideWithoutSwitching(_ key: KeyCode) async throws {
        let (model, session) = try await connected()
        defer { model.disconnect() }
        model.beginAppSwitch()
        model.moveAppSwitch(to: 2)
        let count = session.receivedInput.count
        model.keyDown(key, source: .hardware)
        #expect(model.appSwitchOffset == nil)
        let sent = session.receivedInput.dropFirst(count).compactMap(\.key)
        #expect(sent.map(\.key) == [.escape, .escape, .leftCommand, key])
        #expect(sent.last?.modifiers.hasCommand == false)
        model.moveAppSwitch(to: 3)
        model.finishAppSwitch()
        #expect(session.receivedInput.count == count + sent.count)
    }

    @Test func aShortcutDuringTheSlideHasItsOwnCommand() async throws {
        let (model, session) = try await connected()
        defer { model.disconnect() }
        model.beginAppSwitch()
        let count = session.receivedInput.count
        model.perform(try #require(ShortcutCatalog.shortcut(withID: "system.spotlight")))
        let sent = session.receivedInput.dropFirst(count).compactMap(\.key)
        #expect(sent.map(\.key) == [.escape, .escape, .leftCommand, .leftCommand, .space])
        #expect(model.appSwitchOffset == nil)
    }

    /// Also one that coasts on as the slide begins, which would end it at once.
    @Test func aScrollDuringTheSlideEndsItWithoutCommand() async throws {
        let (model, session) = try await connected()
        defer { model.disconnect() }
        let point = ViewPoint(x: 200, y: 150)
        func scrolls() -> [ScrollEvent] {
            session.receivedInput.compactMap { if case .scroll(let scroll) = $0 { scroll } else { nil } }
        }
        model.setInputMode(.trackpad)
        for step in 0...6 {
            model.handleTouches([1, 2].map { id in
                TouchSample(id: id, phase: step == 0 ? .began : step == 6 ? .ended : .moved,
                            location: ViewPoint(x: Double(id * 50), y: Double(60 + min(5, step) * 20)), timestamp: Double(step) * 0.016)
            }, on: .stage)
        }
        let before = scrolls().count
        model.beginAppSwitch()
        #expect(scrolls().dropFirst(before).last?.momentumPhase == .cancelled)
        let coasted = scrolls().count
        try await Task.sleep(for: .milliseconds(100))
        #expect(model.appSwitchOffset == 1 && scrolls().count == coasted)
        model.pointerScrolled(by: ViewVector(dx: 0, dy: -10), at: point, phase: .none)
        #expect(model.appSwitchOffset == nil && keys(session).last == "⌘↑")
        #expect(scrolls().count > coasted && scrolls().allSatisfy { !$0.modifiers.hasCommand })
    }

    @Test func nothingSwitchesWhileOnlyWatching() async throws {
        let (model, session) = try await connected()
        model.disconnect()
        let count = keys(session).count
        model.beginAppSwitch()
        #expect(model.appSwitchOffset == nil && keys(session).count == count)
    }
}
