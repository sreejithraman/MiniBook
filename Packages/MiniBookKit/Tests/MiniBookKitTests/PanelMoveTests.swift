// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing
@testable import MiniBookKit

@Suite struct PanelMoveTests {
    private static let low = CGRect(x: 0, y: 500, width: 1200, height: 320), high = CGRect(x: 0, y: 400, width: 1200, height: 420)
    private let bottom = low, side = CGRect(x: 800, y: 0, width: 400, height: 820), other = high
    private let onIt = CGPoint(x: 300, y: 700), above = CGPoint(x: 300, y: 200)

    @Test func oneByItselfEndsWithItsPanel() throws {
        let opening = try #require(PanelMove(from: nil, to: bottom, at: 1)), closing = try #require(PanelMove(from: bottom, to: nil, at: 1))
        let swap = try #require(PanelMove(from: bottom, to: side, at: 1))
        #expect(opening.places == [bottom] && closing.places == [bottom] && swap.places == [bottom, side])
        #expect(opening.ends(byArrivalOf: 1) && swap.ends(byArrivalOf: 1) && !closing.ends(byArrivalOf: 1))
        #expect(!opening.ends(byArrivalOf: 0.9), "another's")
        #expect(closing.endsByRemoval && !opening.endsByRemoval && !swap.endsByRemoval)
        #expect(opening.limit == .milliseconds(500) && closing.limit == .milliseconds(500))
        #expect(PanelMove(from: nil, to: nil, at: 1) == nil)
    }

    /// The second sets out while the first is still under way.
    @Test func ofTwoCloseTogetherEveryPlaceIsKept() throws {
        let closed = try #require(PanelMove(from: bottom, to: nil, at: 1)), swapped = try #require(PanelMove(from: bottom, to: side, at: 1))
        for (first, new) in [(closed, side), (closed, bottom), (swapped, other), (swapped, nil)] {
            let old = first == closed ? nil : side
            let second = try #require(PanelMove(from: old, to: new, after: first, at: 1.1))
            #expect(second.places.isSuperset(of: first.places) && (new.map { second.places.contains($0) } ?? true))
            // Neither the first panel's going nor the second's arrival says that both have ended.
            #expect(second.start == 1.1 && !second.endsByRemoval && !second.ends(byArrivalOf: 1) && !second.ends(byArrivalOf: 1.1))
            let third = try #require(PanelMove(from: new, to: nil, after: second, at: 1.2))
            #expect(third.places.isSuperset(of: second.places) && !third.endsByRemoval)
        }
    }

    @Test func oneThatHasEndedLeavesNothingToTheNext() throws {
        var first = try #require(PanelMove(from: side, to: bottom, at: 1))
        first.end(at: 1.3)
        let second = try #require(PanelMove(from: bottom, to: nil, after: first, at: 1.4))
        #expect(second.places == [bottom] && second.endsByRemoval)
        #expect(!first.ends(byArrivalOf: 1) && !first.endsByRemoval)
    }

    /// By the time that the touch began.
    @Test func touchesFollowThePanelTransition() throws {
        for (old, new) in [(nil, bottom), (bottom, nil), (side, bottom)] as [(CGRect?, CGRect?)] {
            var move = try #require(PanelMove(from: old, to: new, at: 1))
            for time in [0.9, 1, 1.4, 9] { #expect(move.refuses(onIt, at: time) && !move.refuses(above, at: time)) }
            move.end(at: 1.4)
            #expect(move.refuses(onIt, at: 1.39) && !move.refuses(onIt, at: 1.4) && !move.refuses(onIt, at: 1.5))
            // The first word of it counts.
            move.end(at: 2)
            #expect(move.readyAt == 1.4)
        }
    }

    /// Which has its own place, and is the last to come.
    @Test func oneThatGivesWayToTheKeyboardEndsWithIt() throws {
        let closing = try #require(PanelMove(from: bottom, to: nil, at: 1))
        for last in [nil, closing] {
            var move = try #require(PanelMove(from: side, to: nil, opensKeyboard: true, after: last, at: 1.1))
            #expect(move.places.contains(side) && move.endsByKeyboard && !move.endsByRemoval && !move.ends(byArrivalOf: 1.1) && move.limit == .seconds(1))
            move.end(at: 1.6)
            #expect(!move.endsByKeyboard)
        }
        #expect(PanelMove(from: nil, to: nil, opensKeyboard: true, at: 1) == nil && !closing.endsByKeyboard)
    }
}
