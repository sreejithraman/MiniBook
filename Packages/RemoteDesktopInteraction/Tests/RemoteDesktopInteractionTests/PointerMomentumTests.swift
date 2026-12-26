// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

import RemoteDesktopCore
import RemoteDesktopInteraction
import Testing

private func rig(momentum: Double = 1, at start: PixelPoint = PixelPoint(x: 100, y: 300)) -> Rig<TrackpadInterpreter> {
    var configuration = GestureConfiguration()
    configuration.pointerAcceleration = false
    configuration.pointerMomentum = momentum
    var rig = Rig(TrackpadInterpreter(configuration: configuration))
    rig.context.pointer = start
    return rig
}

extension Rig {
    /// Five moves of `step` points, 10 ms apart, ending at 0.05 s, then a lift.
    fileprivate mutating func flick(step: Double, liftAt lift: Double = 0.055) {
        down(100, 100, at: 0)
        for n in 1...5 { move(100 + step * Double(n), 100, at: 0.01 * Double(n)) }
        up(100 + step * 5, 100, at: lift)
    }
}

@Suite struct PointerMomentumTests {
    @Test func aFlickGlidesOnSlowsDownAndStops() {
        var rig = rig()
        rig.flick(step: 6)                       // 600 pt/s
        let lifted = rig.context.pointer
        #expect(!rig.interpreter.isIdle)
        let moves = rig.runTimers(until: 5).pointers
        let steps = zip([lifted.x] + moves.map(\.position.x), moves.map(\.position.x)).map { $1 - $0 }
        #expect(steps.allSatisfy { $0 > 0 })
        #expect(zip(steps, steps.dropFirst()).allSatisfy { $0 >= $1 - 1e-9 }, "it only ever slows down")
        #expect(moves.allSatisfy { $0.buttons.isEmpty && $0.position.y == lifted.y })
        // Speed over decay rate: about 109 points, 218 pixels at this scale.
        #expect((190...225).contains(rig.context.pointer.x - lifted.x))
        #expect(rig.interpreter.isIdle && rig.interpreter.nextDeadline == nil)
    }

    @Test func twiceTheMomentumGoesTwiceAsFar() {
        func distance(_ momentum: Double) -> Double {
            var rig = rig(momentum: momentum)
            rig.flick(step: 4)
            let lifted = rig.context.pointer.x
            rig.runTimers(until: 9)
            #expect(rig.interpreter.isIdle)
            return rig.context.pointer.x - lifted
        }
        let ratio = distance(2) / distance(1)
        #expect((1.9...2.1).contains(ratio))
    }

    @Test func slowPausedOrUnwantedStrokesDoNotGlide() {
        var slow = rig()
        slow.flick(step: 2)                      // 200 pt/s
        #expect(slow.interpreter.isIdle)
        var paused = rig()
        paused.flick(step: 6, liftAt: 0.15)
        #expect(paused.interpreter.isIdle)
        var off = rig(momentum: 0)
        off.flick(step: 6)
        #expect(off.interpreter.isIdle)
    }

    @Test func aTouchCatchesThePointerWithoutClickingAndTheNextTapClicks() {
        var rig = rig()
        rig.flick(step: 6)
        rig.runTimers(until: 0.1)
        let caught = rig.context.pointer
        rig.down(50, 50, at: 0.1)
        #expect(rig.up(50, 50, at: 0.15).isEmpty)
        #expect(rig.runTimers(until: 2).isEmpty && rig.context.pointer == caught)
        rig.down(50, 50, at: 0.3)
        #expect(rig.up(50, 50, at: 0.35).pointers.contains { $0.buttons == .primary && $0.position == caught })
    }

    @Test func aTouchCatchesEvenASlowPointer() {
        var rig = rig()
        rig.flick(step: 6)
        var time = 0.1
        while case _ = rig.runTimers(until: time), !rig.interpreter.isIdle, time < 5 {
            var tapped = rig
            tapped.down(50, 50, at: time)
            #expect(tapped.up(50, 50, at: time + 0.05).pointers.isEmpty && tapped.context.pointer == rig.context.pointer)
            time += 0.02
        }
        #expect(time > 0.4 && rig.interpreter.isIdle)
    }

    /// Long enough for a long press, which would right-click, or drag what is under the pointer.
    @Test func aFingerThatRestsOnceItHasCaughtThePointerPressesNothing() {
        var rig = rig()
        rig.flick(step: 6)
        rig.runTimers(until: 0.1)
        let caught = rig.context.pointer
        rig.down(50, 50, at: 0.1)
        #expect(rig.runTimers(until: 2).isEmpty && rig.interpreter.nextDeadline == nil)
        var lifted = rig
        #expect(lifted.up(50, 50, at: 2).isEmpty && lifted.interpreter.isIdle)
        for n in 1...5 { rig.move(50 + 4 * Double(n), 50, at: 2 + 0.1 * Double(n)) }
        rig.up(70, 50, at: 2.6)
        #expect(rig.context.pointer.x > caught.x && rig.log.pointers.allSatisfy { $0.buttons.isEmpty })
        // The next one can.
        rig.down(50, 50, at: 3)
        #expect(rig.runTimers(until: 4).contains(.feedback(.longPress)))
    }

    @Test func aNudgeAfterAPauseLeavesThePointerWhereItIs() {
        var rig = rig()
        rig.down(100, 100, at: 0)
        for n in 1...5 { rig.move(100 + 10 * Double(n), 100, at: 0.01 * Double(n)) }
        rig.move(151, 100, at: 0.25)
        rig.up(151, 100, at: 0.255)
        #expect(rig.interpreter.isIdle)
    }

    /// Points for each of the 10 ms of the stroke, then how long the last point takes.
    @Test(arguments: [(8.0, 0.04), (16, 0.04), (26, 0.055), (60, 0.055)])
    func slowlyOntoAButtonAtTheEndOfAFastStrokeIsNoFlick(step: Double, last: Double) {
        var rig = rig()
        rig.interpreter.configuration.pointerAcceleration = true
        rig.down(100, 100, at: 0)
        for n in 1...5 { rig.move(100 + step * Double(n), 100, at: 0.01 * Double(n)) }
        var flick = rig
        flick.up(100 + step * 5, 100, at: 0.055)
        #expect(!flick.interpreter.isIdle)
        rig.move(101 + step * 5, 100, at: 0.05 + last)
        rig.up(101 + step * 5, 100, at: 0.055 + last)
        #expect(rig.interpreter.isIdle)
    }

    /// The other trackpad had the flick, and this one a tap or a resting finger just before.
    @Test func catchingWhatAnotherTrackpadSentGlidingPressesNothing() {
        var tapped = rig()
        tapped.down(50, 50, at: 0)
        tapped.up(50, 50, at: 0.05)
        tapped.log = []
        tapped.interpreter.catchNextTouch()
        tapped.down(50, 50, at: 0.2)
        tapped.move(60, 50, at: 0.25)
        tapped.up(60, 50, at: 0.3)
        #expect(tapped.log.pointers.count == 1 && tapped.log.pointers.allSatisfy { $0.buttons.isEmpty })

        // The second time it has rested long enough for a long press.
        for (time, first) in [(0.1, 1), (0.6, 1), (0.6, 2)] {
            var resting = rig()
            resting.down(1, 50, 50, at: 0)
            resting.runTimers(until: time)
            resting.interpreter.catchNextTouch()
            resting.down(2, 90, 50, at: time)
            resting.up(first, first == 1 ? 50 : 90, 50, at: time + 0.05)
            resting.up(3 - first, first == 1 ? 90 : 50, 50, at: time + 0.06)
            resting.runTimers(until: 2)
            #expect(resting.log.pointers.isEmpty && resting.interpreter.isIdle)
        }
    }

    @Test func twoFingersCatchThePointerWithoutARightClick() {
        var rig = rig()
        rig.flick(step: 6)
        rig.runTimers(until: 0.1)
        let caught = rig.context.pointer
        rig.down(1, 50, 50, at: 0.1)
        rig.down(2, 90, 50, at: 0.11)
        rig.up(1, 50, 50, at: 0.15)
        #expect(rig.up(2, 90, 50, at: 0.16).pointers.isEmpty)
        #expect(rig.runTimers(until: 2).pointers.isEmpty && rig.context.pointer == caught)
    }

    @Test func oneFlickAfterAnotherGoesOn() {
        var rig = rig(momentum: 2, at: PixelPoint(x: 20, y: 300))
        rig.flick(step: 4)
        rig.runTimers(until: 0.1)
        let caught = rig.context.pointer.x
        rig.down(100, 100, at: 0.1)
        for n in 1...5 { rig.move(100 + 4 * Double(n), 100, at: 0.1 + 0.01 * Double(n)) }
        rig.up(120, 100, at: 0.155)
        let lifted = rig.context.pointer.x
        #expect(lifted > caught)
        rig.runTimers(until: 5)
        #expect(rig.context.pointer.x > lifted + 100)
    }

    @Test func aSecondFingerKeepsTheFirstFromGliding() {
        var rig = rig()
        rig.down(100, 100, at: 0)
        for n in 1...5 { rig.move(100 + 6 * Double(n), 100, at: 0.01 * Double(n)) }
        rig.down(1, 200, 100, at: 0.052)
        rig.up(130, 100, at: 0.055)
        rig.up(1, 200, 100, at: 0.06)
        let lifted = rig.context.pointer
        rig.runTimers(until: 5)
        #expect(rig.context.pointer == lifted && rig.interpreter.isIdle)
        #expect(rig.log.pointers.allSatisfy { $0.buttons.isEmpty }, "nor is it a right-click")
    }

    @Test func aTapOnceThePointerHasStoppedClicks() {
        var rig = rig()
        rig.flick(step: 6)
        rig.runTimers(until: 2)
        rig.down(50, 50, at: 2)
        #expect(rig.up(50, 50, at: 2.05).pointers.contains { $0.buttons == .primary })
    }

    @Test func aDragNeverGlides() {
        var rig = rig()
        rig.down(100, 100, at: 0)
        rig.up(100, 100, at: 0.05)
        rig.down(100, 100, at: 0.1)
        for n in 1...5 { rig.move(100 + 8 * Double(n), 100, at: 0.1 + 0.01 * Double(n)) }
        #expect(rig.context.buttons == .primary)
        rig.up(140, 100, at: 0.155)
        #expect(rig.context.buttons.isEmpty && rig.interpreter.isIdle)
    }

    @Test func itStopsAtTheEdgeWithoutGoingOnToAnotherDisplay() {
        var rig = rig(at: PixelPoint(x: 700, y: 300))
        rig.flick(step: 6)
        let effects = rig.runTimers(until: 5)
        #expect(rig.context.pointer.x == 799)
        #expect(!effects.contains { if case .pointerPushedPastEdge = $0 { true } else { false } })
        #expect(rig.interpreter.isIdle)
    }

    @Test func anythingElseThatTakesThePointerEndsIt() {
        var moved = rig()
        moved.flick(step: 6)
        moved.context.pointer = PixelPoint(x: 20, y: 20)
        #expect(moved.runTimers(until: 5).isEmpty && moved.context.pointer == PixelPoint(x: 20, y: 20))
        var lost = rig()
        lost.flick(step: 6)
        lost.context.target = nil
        #expect(lost.runTimers(until: 5).isEmpty && lost.interpreter.isIdle)
        var cancelled = rig()
        cancelled.flick(step: 6)
        #expect(cancelled.cancel().isEmpty && cancelled.interpreter.isIdle)
    }
}
