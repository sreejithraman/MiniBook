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
    /// A Mac with six pinned keys, its Desktop zone and names as long as the design allowed for.
    private let mac = ToolbarContents(desktopLength: 118, pinnedCount: 6, hasPaste: true)
    private let omarchy = ToolbarContents(desktopLength: 130, pinnedCount: 6, hasPaste: true)
    /// Without a Desktop zone.
    private let other = ToolbarContents(pinnedCount: 3, hasPaste: true)

    private func plan(_ length: CGFloat, _ contents: ToolbarContents? = nil, vertical: Bool = false) -> ToolbarPlan {
        ToolbarPlan.fitting(length, contents: contents ?? mac, vertical: vertical)
    }

    @Test(arguments: [
        ("iPad Pro 13″ landscape", 1352, ToolbarPlan(pinnedCount: 6)),
        ("iPad Pro 11″ landscape", 1186, ToolbarPlan(pinnedCount: 6)),
        ("iPad Pro 13″ portrait", 1008, ToolbarPlan(pinnedCount: 6)),
        ("iPad Pro 11″ portrait", 810, ToolbarPlan(pinnedCount: 3, showsKeys: true)),
        ("iPhone 17 Pro landscape", 726, ToolbarPlan(showsNames: false, pinnedCount: 3, showsKeys: true)),
        ("iPhone 17 Pro portrait", 378, ToolbarPlan(showsNames: false, showsZoom: false, showsTouchMode: false, showsPaste: false,
                                                     showsKeys: true, isJoined: true, buttonLength: 352 / 9)),
        ("320 points across, with Display Zoom", 296, ToolbarPlan(showsNames: false, showsZoom: false, showsTouchMode: false, showsPaste: false,
                                                                   showsModifiers: false, showsKeys: true, isJoined: true)),
    ])
    func eachDeviceHasWhatFits(_ device: String, length: CGFloat, expected: ToolbarPlan) {
        #expect(plan(length) == expected, "\(device)")
    }

    @Test func theSharedRowKeepsModifierSlotsAsPinsMoveToTheKeyboard() {
        for width: CGFloat in [308, 332, 363, 390, 416, 470, 600] {
            for count in [0, 1, 2, 6] {
                func row(_ eligible: Int) -> SharedToolbarLayout {
                    let contents = ToolbarContents(desktopLength: 118, pinnedCount: eligible)
                    return SharedToolbarLayout(width: width, contents: contents, trackpadPins: count)
                }
                let pad = row(count)
                for available in 0...count {
                    let keyboard = row(available)
                    let plan = keyboard.plan
                    #expect(plan.showsKeys == (plan.pinnedCount < available || !plan.showsModifiers))
                    #expect(plan.pinnedCount <= available && plan.pinnedCount <= keyboard.leadingSlots + (keyboard.hasTrailingSlot ? 1 : 0))
                    if width >= 332 || count == 0 {
                        #expect(plan.showsModifiers && pad.plan.showsModifiers)
                        #expect(keyboard.leadingSlots == pad.leadingSlots && keyboard.hasTrailingSlot == pad.hasTrailingSlot)
                        #expect(plan.buttonLength == pad.plan.buttonLength && plan.showsNames == pad.plan.showsNames)
                    } else {
                        #expect(plan.showsModifiers == (available == 0))
                    }
                }
            }
        }
    }

    /// The apps, More, the panels and the way to every pin have their room before anything else.
    @Test func theEssentialsAreThereAtEveryLength() {
        for contents in [mac, omarchy, other] {
            for vertical in [false, true] {
                for length in stride(from: 1400.0, through: 290, by: -1) {
                    let plan = plan(length, contents, vertical: vertical)
                    #expect(plan.length(of: contents) <= length + 0.001)
                    #expect(plan.showsKeys == (plan.pinnedCount < contents.pinnedCount || !plan.showsModifiers))
                    #expect(plan.buttonLength >= 36 && (plan.buttonLength == 44 || plan.isJoined))
                    #expect(!vertical || !plan.showsNames)
                }
            }
        }
    }

    @Test func aLongerToolbarNeverHasLess() {
        var last = plan(290)
        for length in stride(from: 291.0, through: 1400, by: 1) {
            let next = plan(length)
            #expect(next.showsModifiers || !last.showsModifiers)
            #expect(next.showsZoom || !last.showsZoom)
            #expect(next.showsPaste || !last.showsPaste)
            #expect(next.showsTouchMode || !last.showsTouchMode)
            #expect(next.showsNames || !last.showsNames)
            #expect(!next.isJoined || last.isJoined)
            last = next
        }
        #expect(last == ToolbarPlan(pinnedCount: 6))
    }

    @Test func theModifiersGoBehindShortcutsTogetherAndLast() {
        for length in stride(from: 1400.0, through: 350, by: -1) { #expect(plan(length).showsModifiers) }
        let least = plan(296)
        #expect(!least.showsModifiers && least.showsKeys && least.buttonLength == 44)
    }

    @Test func thereIsNoShortcutsButtonWithoutOverflow() {
        var contents = mac
        #expect(!plan(1352).showsKeys)
        contents.pinnedCount = 0
        #expect(!plan(378, contents).showsKeys && plan(378, contents).pinnedCount == 0)
        // One pin needs no more room than the button that would hide it.
        contents.pinnedCount = 1
        #expect(plan(378, contents).pinnedCount == 1 && !plan(378, contents).showsKeys)
    }

    // MARK: Shortcuts and the narrowest rows

    /// The room on phones 320, 375 and 402 points across, and either side of where a row changes.
    private static let narrow: [CGFloat] = [296, 297, 331, 332, 340, 349, 350, 351, 358, 359, 378]

    /// Shortcuts is for pinned commands without a button. It never opens with only the modifiers.
    @Test(arguments: [0, 1, 2, 3, 6, 12])
    func shortcutsAlwaysHasAPinnedCommand(_ pins: Int) {
        for var contents in [mac, omarchy, other] {
            contents.pinnedCount = pins
            for length in stride(from: 1400.0, through: 296, by: -1) {
                let plan = plan(length, contents)
                #expect(plan.showsKeys == (plan.pinnedCount < pins), "\(length)")
                #expect(plan.showsModifiers || plan.showsKeys, "\(length)")
                #expect(plan.buttonLength >= 36 && plan.length(of: contents) <= length + 0.001, "\(length)")
            }
        }
    }

    @Test(arguments: narrow)
    func withNothingPinnedTheModifiersStayOnTheToolbar(_ length: CGFloat) {
        for var contents in [mac, omarchy, other] {
            contents.pinnedCount = 0
            let plan = plan(length, contents)
            #expect(plan.showsModifiers && !plan.showsKeys && plan.pinnedCount == 0)
        }
    }

    /// Eight buttons of 36 points and the ends of the bar are 296 points. The gaps give way, not the buttons.
    @Test func theDividersGiveWayBeforeTheModifiersDo() {
        var contents = mac
        contents.pinnedCount = 0
        #expect(plan(296, contents).buttonLength == 36 && plan(296, contents).dividerLength == 0)
        #expect(plan(305, contents).buttonLength == 36 && plan(305, contents).dividerLength == 4.5)
        #expect(plan(314, contents).buttonLength == 36 && plan(314, contents).dividerLength == ToolbarPlan.divider)
        #expect(plan(378, contents).buttonLength == 44 && plan(378, contents).dividerLength == ToolbarPlan.divider)
    }

    @Test func onePinnedCommandIsBesideTheModifiersOrBehindShortcutsWithThem() {
        var contents = mac
        contents.pinnedCount = 1
        for length: CGFloat in [332, 351, 359, 378] {
            let plan = plan(length, contents)
            #expect(plan.pinnedCount == 1 && plan.showsModifiers && !plan.showsKeys, "\(length)")
        }
        for length: CGFloat in [296, 331] {
            let plan = plan(length, contents)
            #expect(plan.pinnedCount == 0 && !plan.showsModifiers && plan.showsKeys && plan.buttonLength == 44, "\(length)")
        }
    }

    /// Below the narrowest row 36-point buttons cannot all fit. Shortcuts is then the only way to the modifiers.
    @Test func theModifiersCanBeReachedWhereTheirButtonsCannotFit() {
        var contents = mac
        contents.pinnedCount = 0
        for length in stride(from: 295.0, through: 200, by: -1) {
            for vertical in [false, true] {
                let plan = plan(length, contents, vertical: vertical)
                #expect(!plan.showsModifiers && plan.showsKeys)
            }
        }
    }

    @Test(arguments: [0, 1, 2, 3, 6])
    func aWiderRowNeverPutsTheModifiersAwayAgain(_ pins: Int) {
        var contents = mac
        contents.pinnedCount = pins
        var last = plan(200, contents)
        for length in stride(from: 201.0, through: 1400, by: 1) {
            let next = plan(length, contents)
            #expect(next.showsModifiers || !last.showsModifiers, "\(length)")
            #expect(!last.showsModifiers || !next.showsKeys || last.showsKeys, "\(length)")
            last = next
        }
        #expect(last.pinnedCount == pins && !last.showsKeys)
    }

    @Test func aKeptButtonMovesFromWhereItCanBeReached() {
        let pins = SessionCommandCatalog.defaultPins(for: .mac)
        let last = ToolbarButton.pinned(pins[pins.count - 1])
        #expect(plan(1352).origin(of: last, in: mac, pins: pins) == last)
        #expect(plan(378).origin(of: last, in: mac, pins: pins) == .keys)
        #expect(plan(378).origin(of: .zoom, in: mac, pins: pins) == .more && plan(1352).origin(of: .zoom, in: mac, pins: pins) == .zoom)
        #expect(plan(378).origin(of: .connection, in: mac, pins: pins) == .more)
        #expect(plan(378).origin(of: .page(.apps), in: mac, pins: pins) == .desktop)
        #expect(plan(378).origin(of: .page(.apps), in: other, pins: pins) == .more)
        #expect(plan(378).origin(of: .page(.trackpad), in: mac, pins: pins) == .page(.trackpad))
    }

    @Test func watchingOnlyThereIsNothingToSendWith() {
        let watching = ToolbarContents(pageCount: 0, keptButton: .page(.keyboard))
        #expect(watching.keptButton == .nothing && !watching.hasModifiers)
        for length in stride(from: 1000.0, through: 100, by: -10) {
            let plan = plan(length, watching)
            #expect(!plan.showsKeys && !plan.showsModifiers && plan.pinnedCount == 0)
        }
    }

    @Test func theLaptopRowHasNoEndToHideOrCollapseWith() {
        var contents = mac
        contents.isLaptopRow = true
        let row = ToolbarPlan(pinnedCount: 6)
        #expect(row.length(of: mac) - row.length(of: contents) == 44)
        for length in stride(from: 1000.0, through: 260, by: -1) { #expect(plan(length, contents).length(of: contents) <= length + 0.001) }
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

    @Test(arguments: [false, true], ["early lift", "early cancel", "late lift", "late cancel"])
    func aSlideCannotOpenBehindPendingText(success: Bool, end: String) async throws {
        let fixture = try Fixture()
        var preferences = SessionPreferences(defaults: fixture.defaults)
        preferences.clipboardMode = .off
        preferences.save(to: fixture.defaults)
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        var reply: CheckedContinuation<String?, Never>?
        defer { reply?.resume(returning: nil) }
        model.pasteFromDevice(changeCount: nil) { await withCheckedContinuation { reply = $0 } }
        try await waitUntil { reply != nil }
        model.beginAppSwitch()
        model.moveAppSwitch(to: 2)
        #expect(model.appSwitchOffset == nil && model.banner?.needsAttention == true)
        func finish() {
            if end.hasSuffix("cancel") { model.cancelAppSwitch() } else { model.finishAppSwitch() }
        }
        if end.hasPrefix("early") { finish() }
        model.insertText("after")
        reply?.resume(returning: success ? "plain" : nil)
        reply = nil
        try await waitUntil { session.receivedInput.last == .text("after") }
        if end.hasPrefix("late") { finish() }
        #expect(session.receivedInput == (success ? [.text("plain"), .text("after")] : [.text("after")]))
        model.beginAppSwitch()
        model.moveAppSwitch(to: 2)
        model.finishAppSwitch()
        #expect(keys(session) == ["⌘↓", "⇥↓", "⇥↑", "⇥↓", "⇥↑", "⌘↑"])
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
