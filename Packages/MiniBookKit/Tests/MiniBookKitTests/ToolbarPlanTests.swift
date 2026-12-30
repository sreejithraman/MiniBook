// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopInteraction
import Testing
@testable import MiniBookKit

/// How the toolbar's sections fold as it gets shorter.
@Suite struct ToolbarPlanTests {
    private let mac = ToolbarContents(keyCount: 22)
    private let watching = ToolbarContents(panelCount: 0)

    private func plan(_ length: CGFloat, _ contents: ToolbarContents? = nil) -> ToolbarPlan { .fitting(length, contents: contents ?? mac) }

    @Test func eachDeviceHasWhatFits() {
        let shown = ToolbarPlan.Section.shown, folded = ToolbarPlan.Section.folded
        let expected: [(String, CGFloat, ToolbarPlan.Section, ToolbarPlan.Section, Bool, Bool)] = [
            ("iPad", 1352, shown, shown, true, true), ("open Duo", 645, shown, shown, true, true),
            ("open Duo on its side", 525, shown, shown, false, true), ("shut Duo", 474, folded, shown, false, true),
            ("iPhone", 378, folded, shown, false, true), ("small iPhone, with Display Zoom", 296, folded, folded, false, false),
        ]
        for (device, length, panels, keys, hasZoom, hasPaste) in expected {
            let plan = plan(length)
            #expect(plan.panels == panels && plan.keys == keys && plan.showsZoom == hasZoom && plan.showsTouchMode == hasZoom && plan.showsPaste == hasPaste, "\(device)")
        }
    }

    /// Six keys, then five, then three, before the next thing folds.
    @Test func eachStepLeavesTheKeysEnoughRoom() {
        for length in stride(from: CGFloat(1400), through: 200, by: -1) {
            let plan = plan(length)
            #expect(plan.length(of: mac) <= max(length, ToolbarPlan.leastLength(for: mac)) + 0.001)
            guard plan.keys == .shown else {
                #expect(plan.visibleKeys == 0 && plan.panels == .folded && !plan.showsPaste)
                continue
            }
            #expect(plan.visibleKeys >= (plan.panels == .folded ? 3 : plan.showsZoom ? 6 : 5), "\(length)")
        }
    }

    /// Half of an iPhone in a book, where the panels, More and the handle still have to be reachable.
    @Test func aToolbarTooShortForItsKeysHasThemInMore() {
        let least = ToolbarPlan.leastLength(for: mac)
        #expect(plan(least).keys == .folded)
        let narrow = plan(least - 1)
        #expect(narrow.keys == .absent && narrow.panels == .folded && narrow.length(of: mac) == least - ToolbarPlan.button - ToolbarPlan.divider)
    }

    @Test func aLongerToolbarNeverHasLess() {
        var last = plan(180)
        for length in stride(from: CGFloat(181), through: 1600, by: 1) {
            let next = plan(length)
            #expect(next.panels == .shown || last.panels == .folded, "\(length)")
            #expect(next.keys == last.keys || next.keys == .shown || last.keys == .absent, "\(length)")
            #expect((next.showsZoom || !last.showsZoom) && (next.showsTouchMode || !last.showsTouchMode) && (next.showsPaste || !last.showsPaste), "\(length)")
            last = next
        }
        // And it ends where the last key does.
        #expect(last.visibleKeys == 22 && last.length(of: mac) < 1600)
    }

    @Test func fewKeysNeedNoRoomForMore() {
        let few = ToolbarContents(keyCount: 2)
        let everything = ToolbarPlan(keysLength: 88)
        #expect(plan(everything.length(of: few), few) == everything)
        #expect(!plan(everything.length(of: few) - 1, few).showsZoom)
    }

    @Test func watchingOnlyThereIsNothingToSendWith() {
        #expect(watching.keptButton == .nothing && watching.keyCount == 0 && watching.pillLength == ToolbarPlan.handle + ToolbarPlan.padding)
        for length in stride(from: CGFloat(1000), through: 100, by: -10) {
            let plan = plan(length, watching)
            #expect(plan.panels == .absent && plan.keys == .absent && plan.length(of: watching) <= max(length, ToolbarPlan.leastLength(for: watching)))
        }
    }

    @Test func theLaptopRowHasNoHandleAndKeepsItsPanels() {
        var row = mac
        row.isLaptopRow = true
        #expect(ToolbarPlan().length(of: mac) - ToolbarPlan().length(of: row) == ToolbarPlan.handle + ToolbarPlan.divider)
        for length in stride(from: CGFloat(1000), through: 320, by: -1) {
            let plan = plan(length, row)
            // Its panels each keep a button: a list would lie over the fold.
            #expect(plan.length(of: row) <= length + 0.001 && plan.panels == .shown)
        }
    }

    @Test func thePillHasTheKeptButtonAndATransfer() {
        let handle = ToolbarPlan.handle + ToolbarPlan.padding
        #expect(ToolbarContents(keptButton: .nothing).pillLength == handle)
        #expect(ToolbarContents().pillLength == handle + 44 && ToolbarContents(isTransferring: true).pillLength == handle + 88)
        #expect(ToolbarContents(panelCount: 0, isTransferring: true).pillLength == handle + 44)
    }

    @Test func aKeptButtonMovesFromWhereItCanBeReached() {
        let pin = ToolbarButton.pinned(.key(.f5))
        let (wide, narrow, least) = (plan(1352), plan(378), plan(230))
        #expect(wide.origin(of: pin) == pin && narrow.origin(of: pin) == pin && least.origin(of: pin) == .keys)
        #expect(wide.origin(of: .zoom) == .zoom && narrow.origin(of: .zoom) == .more && narrow.origin(of: .touchMode) == .more)
        #expect(narrow.origin(of: .pasteMenu) == .pasteMenu && least.origin(of: .pasteMenu) == .more)
        #expect(wide.origin(of: .page(.apps)) == .page(.apps) && narrow.origin(of: .page(.apps)) == .panels)
        #expect(wide.origin(of: .connection) == .more && plan(500, watching).origin(of: .panels) == .more)
    }
}
