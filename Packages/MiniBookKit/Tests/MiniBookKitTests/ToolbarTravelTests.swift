// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing
@testable import MiniBookKit

/// From the bottom of an iPhone to above its keyboard, unless a test says otherwise.
@Suite struct ToolbarTravelTests {
    @Test func theMovingKeysLeaveOnlyTheActualHandleOpen() {
        let bar = CGRect(x: 392.2, y: 91, width: 52, height: 193)
        let before = CGRect(x: 12, y: 306, width: 442, height: 52), after = CGRect(x: 12, y: 248, width: 370, height: 52)
        let shape = ToolbarShape(of: bar, edge: .right)
        for (from, to) in [(before, after), (after, before)] {
            var keys = travel(from: from, to: to)
            let handle = shape.handle, beside = CGPoint(x: 380, y: 261)
            #expect(!from.contains(handle) && !to.contains(handle) && keys.refuses(handle, at: 10.1))
            #expect(!keys.intercepts(handle, at: 10.1, handle: shape))
            #expect(keys.intercepts(beside, at: 10.1, handle: shape))
            #expect(keys.intercepts(from.centre, at: 10.1, handle: shape))
            keys.note(to, to: to, isSent: false, at: 10.3)
            #expect(!keys.intercepts(to.centre, at: 11, handle: shape))
        }
    }

    @Test func theKeysArrivingFromBelowFollowTheBarsVisibleHandle() {
        let destination = ToolbarShape(of: CGRect(x: 392.2, y: 182, width: 52, height: 149), edge: .right)
        let moving = ToolbarShape(handle: CGPoint(x: 418.2, y: 401), length: 149, isUpright: true)
        let bar = travel(from: moving.frame(isUpright: true, length: moving.length), to: destination.frame(isUpright: true, length: destination.length))
        let keys = travel(from: side.offsetBy(dx: 0, dy: 1000), to: CGRect(x: 12, y: 306, width: 442, height: 52))
        for jumps in [false, true] {
            let handle = ToolbarShape.visibleHandle(moving: moving, target: destination, reduceMotion: jumps)
            func blocked(_ point: CGPoint) -> Bool {
                keys.intercepts(point, at: 10.1, handle: handle) || bar.intercepts(point, at: 10.1, handle: handle)
            }
            #expect(blocked(moving.handle) == jumps)
            #expect(blocked(destination.handle) == !jumps)
            #expect(blocked(CGPoint(x: 316, y: 320)))
            #expect(blocked(CGPoint(x: 418, y: 356)))
        }
    }

    @Test func aPickupProtectsTheVacatedKeysUntilReleaseOrCancellation() {
        let bar = travel(from: low, to: low, isSent: true), shape = ToolbarShape(of: low, edge: .bottom)
        #expect(bar.intercepts(old, at: 10.1, handle: shape, pickedUp: true))
        #expect(!bar.intercepts(desktop, at: 10.1, handle: shape, pickedUp: true))
        #expect(!bar.intercepts(old, at: 10.2, handle: shape))
    }

    @Test func theHandleJumpsWithReduceMotionAndTheKeyRowHasNone() {
        let moving = ToolbarShape(of: low, edge: .bottom), target = ToolbarShape(of: side, edge: .right)
        for jumps in [false, true] {
            let handle = ToolbarShape.visibleHandle(moving: moving, target: target, reduceMotion: jumps)
            #expect(handle?.containsHandle(moving.handle) == !jumps)
            #expect(handle?.containsHandle(target.handle) == jumps)
            #expect(ToolbarShape.visibleHandle(moving: nil, target: nil, reduceMotion: jumps) == nil)
        }
    }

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
}

private extension CGRect { var centre: CGPoint { CGPoint(x: midX, y: midY) } }
