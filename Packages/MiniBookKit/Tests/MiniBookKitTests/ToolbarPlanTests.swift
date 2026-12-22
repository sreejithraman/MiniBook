// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopSimulated
import Testing
@testable import MiniBookKit

/// How the toolbar's zones give way as it gets shorter.
@Suite struct ToolbarPlanTests {
    /// A Mac with one display, six pinned keys and names as long as the design allowed for.
    private let mac = ToolbarContents(computerLength: 150, desktopLength: 118, pinnedCount: 6)

    private func plan(_ length: CGFloat, _ contents: ToolbarContents? = nil, vertical: Bool = false) -> ToolbarPlan {
        ToolbarPlan.fitting(length, contents: contents ?? mac, vertical: vertical)
    }

    /// Each rung with the least room it fits in, longest first.
    private static let rungs: [(length: CGFloat, plan: ToolbarPlan)] = [
        (853, ToolbarPlan(pinnedCount: 6)),
        (809, ToolbarPlan(pinnedCount: 4, showsKeys: true)),
        (765, ToolbarPlan(pinnedCount: 3, showsKeys: true)),
        (593, ToolbarPlan(showsNames: false, pinnedCount: 3, showsKeys: true)),
        (450, ToolbarPlan(showsNames: false, showsKeys: true)),
        (439, ToolbarPlan(showsNames: false, showsKeys: true, isJoined: true)),
        (395, ToolbarPlan(showsNames: false, showsKeys: true, showsTouchMode: false, isJoined: true)),
        (351, ToolbarPlan(showsNames: false, showsComputer: false, showsKeys: true, showsTouchMode: false, isJoined: true)),
    ]

    @Test func eachRungHoldsDownToItsOwnLength() {
        for (index, rung) in Self.rungs.enumerated() {
            #expect(rung.plan.length(of: mac) == rung.length)
            #expect(plan(rung.length) == rung.plan)
            if index > 0 { #expect(plan(Self.rungs[index - 1].length - 1) == rung.plan) }
        }
    }

    @Test(arguments: [
        ("iPad Pro 13″ landscape", 1352, 0), ("iPad Pro 11″ landscape", 1186, 0), ("iPad Pro 13″ portrait", 1008, 0),
        ("iPhone Duo open", 927, 0), ("iPad Pro 11″ portrait", 810, 1), ("iPhone 17 Pro landscape", 726, 3),
        ("iPhone Duo folded, bottom edge", 442, 5), ("iPhone 17 Pro portrait", 378, 7), ("iPhone 13 mini", 351, 7),
    ])
    func devicesLandOnTheirRungs(_ device: String, length: CGFloat, rung: Int) {
        #expect(plan(length) == Self.rungs[rung].plan, "\(device)")
    }

    /// Shorter than any phone's bar the buttons narrow to keep Zoom. Then Zoom goes, and Keys last.
    @Test func zoomGoesOnlyWhenNarrowButtonsLeaveNoRoomForIt() {
        #expect(plan(350).showsZoom && plan(303).showsZoom)
        #expect(!plan(302).showsZoom && plan(302).showsKeys && plan(267).showsKeys)
        #expect(!plan(266).showsZoom && !plan(266).showsKeys)
        #expect(plan(100) == plan(266))
        // Workspaces and a Mac's apps are a third page. A phone upright still has Zoom.
        let omarchy = ToolbarContents(computerLength: 150, desktopLength: 124, pinnedCount: 6, pageCount: 3)
        #expect(plan(378, omarchy).showsZoom && plan(378, omarchy).showsKeys)
    }

    @Test func aSideEdgeHasNoNames() {
        #expect(!plan(2000, vertical: true).showsNames)
        #expect(plan(2000, vertical: true).pinnedCount == 6)
        // The column under the folded Duo's clock holds two islands.
        #expect(plan(480, vertical: true) == Self.rungs[4].plan)
    }

    @Test func displaysAndATransferTakeAButtonEach() {
        var contents = mac
        contents.hasDisplays = true
        #expect(plan(897, contents).pinnedCount == 6 && plan(897, contents).showsDisplays)
        #expect(plan(896, contents).pinnedCount == 4)
        // They go with the computer menu, to More.
        #expect(!plan(378, contents).showsDisplays)
        contents.isTransferring = true
        #expect(plan(941, contents).pinnedCount == 6 && plan(940, contents).pinnedCount == 4)
    }

    @Test func fewKeysGoStraightToTheKeysButton() {
        let vnc = ToolbarContents(computerLength: 150, pinnedCount: 3)
        #expect(ToolbarPlan.ladder(for: vnc, vertical: false).allSatisfy { !$0.showsKeys || $0.pinnedCount == 0 })
        #expect(plan(1000, vnc).pinnedCount == 3)
        // Only watching, there is nothing to pin and no page to choose.
        let watching = ToolbarContents(computerLength: 150, pageCount: 0)
        for length in stride(from: 1000.0, through: 100, by: -10) {
            #expect(!plan(length, watching).showsKeys)
        }
    }

    @Test func theLaptopRowIsOneStripAndKeepsTheComputerMenu() {
        var contents = mac
        contents.isLaptopRow = true
        for length in stride(from: 1000.0, through: 200, by: -5) {
            let plan = plan(length, contents)
            #expect(plan.isJoined && plan.showsComputer)
            // Zoom first, then Keys.
            #expect(plan.showsKeys || plan.pinnedCount > 0 || !plan.showsZoom)
        }
        // The folded Duo's lower pane.
        let folded = plan(366, contents)
        #expect(folded.showsZoom && folded.showsKeys && !folded.showsTouchMode)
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
@Suite(.timeLimit(.minutes(1))) struct AppSwitchTests {
    private func keys(_ session: SimulatedSession) -> [String] {
        session.receivedInput.compactMap(\.key).map { key in
            let name = switch key.key {
            case .leftCommand: "⌘"
            case .leftShift: "⇧"
            case .tab: "⇥"
            default: "?"
            }
            return name + (key.phase == .down ? "↓" : "↑")
        }
    }

    private func connected() async throws -> (SessionModel, SimulatedSession) {
        let fixture = try Fixture()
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
        model.finishAppSwitch()
        #expect(keys(session).last == "⌘↑" && keys(session).count { $0 == "⌘↑" } == 1)
        #expect(model.appSwitchOffset == nil && !model.hasHeldKeys)
    }

    @Test func aCancelledSlideGoesBackToTheAppInFrontFirst() async throws {
        let (model, session) = try await connected()
        defer { model.disconnect() }
        model.beginAppSwitch()
        model.moveAppSwitch(to: 2)
        model.cancelAppSwitch()
        #expect(keys(session).suffix(7) == ["⇧↓", "⇥↓", "⇥↑", "⇥↓", "⇥↑", "⇧↑", "⌘↑"])
        #expect(model.appSwitchOffset == nil && !model.hasHeldKeys)
        let count = keys(session).count
        model.cancelAppSwitch()
        model.finishAppSwitch()
        #expect(keys(session).count == count)
    }

    @Test func leavingTheAppLetsGoOfCommandWithoutSwitching() async throws {
        let (model, session) = try await connected()
        defer { model.disconnect() }
        model.beginAppSwitch()
        model.releaseAllInput()
        #expect(keys(session) == ["⌘↓", "⇥↓", "⇥↑", "⇧↓", "⇥↓", "⇥↑", "⇧↑", "⌘↑"])
        #expect(model.appSwitchOffset == nil)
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

    /// The Mac takes any ⌘ coming up as the end of it. A Tab after that would be typed.
    @Test func aCommandKeyPressedMeanwhileEndsTheSlideAsItComesUp() async throws {
        let (model, session) = try await connected()
        defer { model.disconnect() }
        model.beginAppSwitch()
        model.keyDown(.rightCommand, source: .hardware)
        model.keyUp(.rightCommand, source: .hardware)
        #expect(model.appSwitchOffset == nil && !model.hasHeldKeys)
        let count = keys(session).count
        model.moveAppSwitch(to: 3)
        model.cancelAppSwitch()
        #expect(keys(session).count == count)
    }

    @Test func nothingSwitchesWhileOnlyWatching() async throws {
        let (model, session) = try await connected()
        model.disconnect()
        let count = keys(session).count
        model.beginAppSwitch()
        #expect(model.appSwitchOffset == nil && keys(session).count == count)
    }
}
