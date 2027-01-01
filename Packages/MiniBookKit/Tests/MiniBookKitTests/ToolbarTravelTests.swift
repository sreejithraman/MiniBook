// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing
@testable import MiniBookKit

/// From the bottom of an iPhone to above its keyboard, unless a test says otherwise.
@Suite struct ToolbarTravelTests {
    private let low = CGRect(x: 16, y: 796, width: 370, height: 52), high = CGRect(x: 16, y: 513, width: 370, height: 52)
    private let side = CGRect(x: 392, y: 91, width: 52, height: 193)
    private let key = CGPoint(x: 150, y: 539), old = CGPoint(x: 150, y: 822), between = CGPoint(x: 150, y: 700), desktop = CGPoint(x: 150, y: 200)

    /// A toolbar at rest in `place` that sets out for `target` at 10.
    private func travel(from place: CGRect, to target: CGRect, isSent: Bool = false) -> ToolbarTravel {
        var travel = ToolbarTravel()
        travel.note(place, to: place, isSent: false, at: 1)
        travel.note(place, to: target, isSent: isSent, at: 10)
        travel.isDrawn(at: 10)
        return travel
    }

    @Test func atRestEveryTouchIsTaken() {
        var travel = ToolbarTravel()
        #expect(!travel.refuses(low.centre, at: 0))
        travel.note(low, to: low, isSent: false, at: 1)
        #expect(!travel.refuses(low.centre, at: 1) && !travel.refuses(desktop, at: 1))
    }

    @Test func itLastsAllTheWayAndShortlyAfter() {
        var travel = travel(from: low, to: high)
        #expect(travel.refuses(old, at: 10) && travel.refuses(key, at: 10.1) && travel.refuses(between, at: 10.1))
        travel.note(low.offsetBy(dx: 0, dy: -200), to: high, isSent: false, at: 10.2)
        #expect(travel.refuses(key, at: 10.2) && travel.refuses(old, at: 10.2))
        #expect(!travel.refuses(desktop, at: 10.2), "the way doesn't lead there")
        travel.note(high, to: high, isSent: false, at: 10.28)
        #expect(travel.refuses(key, at: 10.47) && !travel.refuses(key, at: 10.49))
        #expect(!travel.refuses(between, at: 10.3))
    }

    @Test func aTouchFromJustBeforeCountsToo() { #expect(travel(from: low, to: high).refuses(key, at: 9.95)) }

    /// The screen can be late.
    @Test func theWaitBeginsOnceThereIsSomethingToSee() {
        var travel = ToolbarTravel()
        travel.note(low, to: low, isSent: false, at: 1)
        travel.note(high, to: high, isSent: false, at: 10)
        #expect(travel.isUnseen && travel.refuses(key, at: 10.6))
        travel.isDrawn(at: 10.7)
        #expect(!travel.isUnseen && travel.refuses(key, at: 11.09) && !travel.refuses(key, at: 11.11))
    }

    @Test func itNeverLastsUnseenEither() {
        var travel = ToolbarTravel()
        travel.note(low, to: low, isSent: false, at: 1)
        travel.note(high, to: high, isSent: false, at: 10)
        #expect(travel.refuses(key, at: 12.19) && !travel.refuses(key, at: 12.21))
    }

    /// What is on its way for no time at all.
    @Test func withoutAnAnimationItWaitsToo() {
        var travel = ToolbarTravel()
        travel.note(low, to: low, isSent: false, at: 1)
        travel.note(high, to: high, isSent: false, at: 10)
        travel.isDrawn(at: 10)
        #expect(travel.refuses(key, at: 10.39) && !travel.refuses(key, at: 10.41))
        #expect(!travel.refuses(old, at: 10.1))
    }

    @Test(arguments: [(10.9, 11.1), (11.9, 12.1)]) func aLateAnimationIsWaitedFor(arrival: TimeInterval, end: TimeInterval) {
        var travel = travel(from: low, to: high)
        travel.note(high, to: high, isSent: false, at: arrival)
        #expect(travel.refuses(key, at: end - 0.01) && !travel.refuses(key, at: end + 0.01))
    }

    /// The last of its way is slow.
    @Test func nearlyThereIsNotThere() {
        var travel = travel(from: low, to: high)
        travel.note(high.offsetBy(dx: 0, dy: 0.2), to: high, isSent: false, at: 10.25)
        #expect(travel.refuses(key, at: 10.6))
    }

    @Test func itNeverLastsWithoutAnArrival() {
        var travel = travel(from: low, to: high)
        travel.note(high.offsetBy(dx: 0, dy: 3), to: high, isSent: false, at: 10.3)
        #expect(travel.refuses(key, at: 11.99) && travel.refuses(key, at: 12.19) && !travel.refuses(key, at: 12.21))
    }

    /// The keyboard goes again, or turns out to be higher, before the toolbar is there.
    @Test func aMoveInPlaceOfAnotherCountsFromItsOwnStart() {
        var travel = travel(from: low, to: high)
        let halfway = low.offsetBy(dx: 0, dy: -150)
        travel.note(halfway, to: high, isSent: false, at: 10.1)
        travel.note(halfway, to: low, isSent: false, at: 10.15)
        travel.isDrawn(at: 10.16)
        #expect(travel.refuses(key, at: 10.2) && travel.refuses(old, at: 10.2))
        travel.note(low, to: low, isSent: false, at: 10.43)
        #expect(travel.refuses(old, at: 10.62) && !travel.refuses(old, at: 10.64) && !travel.refuses(key, at: 10.44))
    }

    /// A high keyboard sends it from the side to the bottom, and it goes back.
    @Test func toAnotherEdgeAndBack() {
        for (from, to) in [(side, high), (high, side)] {
            var travel = travel(from: from, to: to)
            #expect(travel.refuses(from.centre, at: 10.1) && travel.refuses(to.centre, at: 10.1))
            travel.note(to, to: to, isSent: false, at: 10.28)
            #expect(travel.refuses(to.centre, at: 10.47) && !travel.refuses(to.centre, at: 10.49) && !travel.refuses(from.centre, at: 10.3))
        }
    }

    /// Moved by hand, or made smaller, it is where the person wanted it.
    @Test func whereThePersonSendsItItWorksAtOnce() {
        var travel = travel(from: low, to: high, isSent: true)
        #expect(!travel.refuses(key, at: 10.1) && !travel.refuses(old, at: 10.1))
        travel.note(high, to: high, isSent: false, at: 10.3)
        #expect(!travel.refuses(key, at: 10.3))
    }

    @Test func theHandlesPlaceJumpsWithReduceMotion() {
        let onTheWay = low.offsetBy(dx: 0, dy: -100)
        #expect(ToolbarTravel.handle(46, at: onTheWay, to: high, jumps: false) == CGRect(x: 340, y: 696, width: 46, height: 52))
        #expect(ToolbarTravel.handle(46, at: onTheWay, to: high, jumps: true) == CGRect(x: 340, y: 513, width: 46, height: 52))
        #expect(ToolbarTravel.handle(46, at: high, to: high, jumps: false, isLeftToRight: false).minX == 16)
        #expect(ToolbarTravel.handle(46, at: side, to: side, jumps: false) == CGRect(x: 392, y: 238, width: 52, height: 46))
        #expect(ToolbarTravel.handle(0, at: low, to: high, jumps: true).isNull)
    }
}

private extension CGRect { var centre: CGPoint { CGPoint(x: midX, y: midY) } }
