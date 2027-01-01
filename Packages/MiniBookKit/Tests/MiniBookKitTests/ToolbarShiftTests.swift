// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing
@testable import MiniBookKit

/// At the side of an open iPhone Duo, as iOS's keyboard comes up.
@Suite struct ToolbarShiftTests {
    private let bar = CGRect(x: 883, y: 132, width: 52, height: 503), handle = CGRect(x: 883, y: 589, width: 52, height: 46)
    private let short = CGRect(x: 883, y: 132, width: 52, height: 281)
    /// Where More was, the handle on its way and at rest, and its old place.
    private let more = CGPoint(x: 909, y: 567), atRest = CGPoint(x: 909, y: 390), old = CGPoint(x: 909, y: 612)

    @Test func aTapWhereAnotherButtonWasIsRefusedUntilShortlyAfterTheMove() {
        var shift = ToolbarShift(from: bar, handle: handle, to: short, wait: 0.6, at: 10)
        #expect(shift.refuses(more, at: 10) && shift.refuses(atRest, at: 11.9), "the animation can begin late")
        shift.rest(at: short, at: 11.2)
        #expect(shift.refuses(more, at: 11.75) && shift.refuses(atRest, at: 11.75))
        #expect(!shift.refuses(more, at: 11.85) && !shift.refuses(atRest, at: 11.85))
    }

    @Test func elsewhereTheHandleWorksAtOnce() {
        let shift = ToolbarShift(from: bar, handle: handle, to: short, wait: 0.6, at: 10)
        #expect(!shift.refuses(old, at: 10.1), "it was the handle's then too")
        #expect(!shift.refuses(CGPoint(x: 909, y: 60), at: 10.1), "nothing of the toolbar was there")
    }

    @Test func itNeverLastsWithoutAnEnd() {
        let shift = ToolbarShift(from: bar, handle: handle, to: short, wait: 0.6, at: 10)
        #expect(shift.refuses(more, at: 12.55) && !shift.refuses(more, at: 12.65))
    }

    /// The keyboard turns out to be higher than expected, a lot or a little.
    @Test(arguments: [440.0, 291]) func aSecondMoveCountsFromItsOwnEndAndKeepsTheFirstPlaces(height: Double) {
        let middle = CGRect(x: 883, y: 132, width: 52, height: height), its = CGRect(x: 883, y: middle.maxY - 46, width: 52, height: 46)
        var first = ToolbarShift(from: bar, handle: handle, to: middle, wait: 0.6, at: 10)
        first.rest(at: middle, at: 10.3)
        var second = ToolbarShift(from: middle, handle: its, to: short, after: first, wait: 0.6, at: 10.8)
        second.rest(at: middle, at: 10.9)
        #expect(second.refuses(more, at: 11.6) && second.refuses(atRest, at: 11.6), "only the first has ended")
        second.rest(at: short, at: 11.1)
        #expect(second.refuses(more, at: 11.65) && second.refuses(atRest, at: 11.65) && !second.refuses(old, at: 11.65))
        #expect(!second.refuses(more, at: 11.75) && !second.refuses(atRest, at: 11.75))
    }

    @Test func aMoveLongAfterTheLastStandsByItself() {
        var first = ToolbarShift(from: bar, handle: handle, to: short, wait: 0.6, at: 10)
        first.rest(at: short, at: 10.3)
        let its = CGRect(x: 883, y: 367, width: 52, height: 46), lower = CGRect(x: 883, y: 132, width: 52, height: 271)
        let second = ToolbarShift(from: short, handle: its, to: lower, after: first, wait: 0.6, at: 11)
        #expect(!second.refuses(atRest, at: 11.1) && !second.refuses(more, at: 11.1))
    }
}
