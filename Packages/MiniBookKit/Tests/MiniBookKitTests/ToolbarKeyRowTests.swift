// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Observation
import RemoteDesktopInteraction
import Testing
@testable import MiniBookKit

/// Where the toolbar's keys are cut.
@Suite struct ToolbarKeyRowTests {
    private static let count = 22
    /// From the least room the toolbar scrolls its keys in to just less than all of them take.
    private static let lengths = Array(stride(from: CGFloat(132), to: 22 * 44, by: 3.7))

    @Test(arguments: lengths) func theLastKeyInViewIsCutInHalf(length: CGFloat) {
        let row = ToolbarKeyRow(length: length, count: Self.count)
        #expect(row.scrolls && row.whole >= 2 && row.whole < Self.count && row.shown == row.whole + 1)
        #expect(abs(length - (CGFloat(row.whole) + 0.5) * row.step) < 0.01)
        #expect(abs(row.end - (CGFloat(Self.count) * row.step - length)) < 0.01)
        #expect(abs(row.nudge - row.step / 2) < 0.01, "the key that was cut is whole")
    }

    /// Wherever a swipe ends, the last key is cut in half, and at the end the first one is.
    @Test(arguments: lengths) func everyRestCutsOneKeyInHalf(length: CGFloat) {
        let row = ToolbarKeyRow(length: length, count: Self.count)
        for offset in stride(from: CGFloat(-30), through: row.end + 30, by: 7) {
            let rest = row.rest(near: offset)
            #expect((0...row.end).contains(rest) && abs(row.rest(near: rest) - rest) < 0.01)
            #expect(abs(rest - min(max(offset, 0), row.end)) <= row.step / 2 + 0.01, "no further than the next key")
            let cut = (rest == row.end ? rest : rest + length) / row.step
            #expect(abs(cut - cut.rounded(.down) - 0.5) < 0.01, "\(rest) of \(row.end)")
        }
        #expect(row.rest(near: row.end) == row.end)
    }

    @Test func aKeyIsNeverSmallerThanAFinger() {
        for length in stride(from: CGFloat(20), through: 1100, by: 1) {
            for count in [1, 3, 11, 22] { #expect(ToolbarKeyRow(length: length, count: count).step >= ToolbarPlan.button, "\(length) \(count)") }
        }
    }

    @Test func keysThatAllFitAreNeitherCutNorNudged() {
        for count in [0, 2, 11, 22] {
            let row = ToolbarKeyRow(length: CGFloat(count) * ToolbarPlan.button, count: count)
            #expect(!row.scrolls && row.step == ToolbarPlan.button && row.shown == count)
            #expect(row.end == 0 && row.rest(near: 50) == 0 && row.nudge == 0)
        }
    }

    /// As the toolbar has them on each device.
    @Test func theToolbarsOwnLengthsAreCut() {
        let mac = ToolbarContents(keyCount: Self.count)
        for length in stride(from: CGFloat(1500), through: 200, by: -1) {
            let plan = ToolbarPlan.fitting(length, contents: mac)
            guard plan.keys == .shown else { continue }
            let row = ToolbarKeyRow(length: plan.keysLength, count: Self.count)
            #expect(!row.scrolls || row.whole >= 2, "\(length)")
        }
    }
}

/// When the toolbar's keys are nudged.
@MainActor @Suite struct ToolbarNudgeTests {
    private let calm = ToolbarNudge.Moment()
    private let quiet = ToolbarNudge.quiet

    /// One wait: asked at its start, just too early, and once it has been quiet for long enough.
    private func isNudged(_ model: SessionModel, in moment: ToolbarNudge.Moment, given: Int = 0, from start: TimeInterval = 100) -> Bool {
        var wait = ToolbarNudge()
        let early = [0, quiet - 0.1].map { model.isToolbarNudgeDue(after: &wait, in: moment, at: start + $0, given: given) }
        #expect(early == [false, false])
        return model.isToolbarNudgeDue(after: &wait, in: moment, at: start + quiet, given: given)
    }

    /// A session with the desktop on screen.
    private func shown() async throws -> SessionModel {
        let model = try await Fixture().connectedModel()
        try await waitUntil { model.hasFirstFrame }
        return model
    }

    /// One that ended before the keys could be seen to move does not count.
    @Test func onceInASessionAndInNoMoreThanTheFirstFew() async throws {
        for given in 0..<ToolbarNudge.times {
            let model = try await shown()
            #expect(isNudged(model, in: calm, given: given) && isNudged(model, in: calm, given: given))
            model.noteToolbarNudge()
            #expect(!model.awaitsToolbarNudge(given: given) && !isNudged(model, in: calm, given: given, from: 1000))
        }
        let model = try await shown()
        #expect(!model.awaitsToolbarNudge(given: ToolbarNudge.times) && !isNudged(model, in: calm, given: ToolbarNudge.times))
    }

    /// The desktop can take a while to show. The wait starts with it, and the session still has its nudge.
    @Test func waitingForTheFirstPictureUsesNoneUp() async throws {
        let model = try Fixture().makeModel()
        #expect(!model.hasFirstFrame && !isNudged(model, in: calm) && model.awaitsToolbarNudge(given: 0))
        var wait = ToolbarNudge()
        let isEarly = model.isToolbarNudgeDue(after: &wait, in: calm, at: 0, given: 0)
        model.start()
        defer { model.disconnect() }
        try await waitUntil { model.hasFirstFrame }
        let isAtOnce = model.isToolbarNudgeDue(after: &wait, in: calm, at: 10, given: 0)
        let isLater = model.isToolbarNudgeDue(after: &wait, in: calm, at: 10.01 + quiet, given: 0)
        #expect(!isEarly && !isAtOnce && isLater)
    }

    @Test func notWhileSomethingIsGoingOn() async throws {
        let model = try await shown()
        #expect(!isNudged(model, in: ToolbarNudge.Moment(isBusy: true)))
        #expect(isNudged(model, in: calm), "that used none up")
    }

    /// Nothing looks different after the app was away, and the time away is not a quiet moment.
    @Test func eachWaitHasItsOwnClock() async throws {
        let model = try await shown()
        var before = ToolbarNudge()
        let isBefore = model.isToolbarNudgeDue(after: &before, in: calm, at: 0, given: 0)
        #expect(!isBefore && isNudged(model, in: calm, from: 60))
    }

    /// Any of these, and the wait starts over.
    @Test(arguments: [ToolbarNudge.Moment(touches: 1), .init(inputs: 1), .init(panel: .trackpad), .init(isBusy: true)])
    func aTouchAKeyOrAPanelStartsTheWaitOver(change: ToolbarNudge.Moment) async throws {
        let model = try await shown()
        var wait = ToolbarNudge(), after = change
        after.isBusy = false
        let taken = [(calm, 0), (change, quiet), (after, 2 * quiet - 0.1), (after, 3 * quiet)]
            .map { model.isToolbarNudgeDue(after: &wait, in: $0, at: $1, given: 0) }
        #expect(taken == [false, false, false, true])
    }

    /// What the wait reads of the session changes with every key. A view that reads it must not be drawn again each time.
    @Test func typingRedrawsNothingThatWaitsForANudge() async throws {
        let model = try await shown()
        defer { model.disconnect() }
        let changes = Changes(), before = model.inputRevision
        withObservationTracking {
            _ = (model.inputRevision, model.awaitsToolbarNudge(given: 0))
        } onChange: { changes.note() }
        model.insertText("a")
        #expect(model.inputRevision > before && isNudged(model, in: calm) && changes.count == 0)
    }

    private final class Changes: @unchecked Sendable {
        private let lock = NSLock()
        private var noted = 0
        var count: Int { lock.withLock { noted } }
        func note() { lock.withLock { noted += 1 } }
    }

    @Test func theKeysGoOutRestAndComeBackOnce() throws {
        let end = ToolbarNudge.out + ToolbarNudge.rest + ToolbarNudge.back
        let way = stride(from: 0, to: end, by: 1.0 / 60).compactMap { ToolbarNudge.offset(of: 25, after: $0) }
        let far = try #require(way.firstIndex(of: 25))
        #expect(way.first == 0 && way.allSatisfy { (0...25).contains($0) })
        #expect(Array(way[...far]) == way[...far].sorted() && Array(way[far...].reversed()) == way[far...].sorted())
        #expect(try #require(ToolbarNudge.offset(of: 25, after: end - 0.001)) < 0.01 && ToolbarNudge.offset(of: 25, after: end) == nil)
    }
}
