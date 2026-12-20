// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import ARDProtocol
import Testing

@Suite struct LossCeilingTests {
    /// Plays seconds of a stream, reporting every 50 ms as the receiver does.
    private struct Path {
        var ceiling = LossCeiling()
        var time = 0.0
        var expected = 0.0
        var received = 0.0

        mutating func run(seconds: Double, kbps: Double, loss: Double, estimate: UInt16) {
            for _ in 0..<Int((seconds / 0.05).rounded()) {
                time += 0.05
                let packets = kbps * 1000 * 0.05 / 8 / 1200
                expected += packets
                received += packets * (1 - loss)
                ceiling.note(expected: Int(expected), received: Int(received), bytes: Int(received * 1200), estimate: estimate, at: time)
            }
        }
    }

    private struct Dice: RandomNumberGenerator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state &+= 0x9e37_79b9_7f4a_7c15
            var mixed = (state ^ state >> 30) &* 0xbf58_476d_1ce4_e5b9
            mixed = (mixed ^ mixed >> 27) &* 0x94d0_49bb_1331_11eb
            return mixed ^ mixed >> 31
        }
    }

    /// Packets lost one by one, by chance. On a quiet screen a stretch holds few, and now and then
    /// loses many of them.
    @Test(arguments: [0.02, 0.03, 0.04], [1_000, 2_000, 4_000, 15_000])
    func chanceDoesNotHoldAStreamBack(loss: Double, kbps: Int) {
        var lowest = Int(UInt16.max)
        for seed in 0..<20 {
            var dice = Dice(state: UInt64(seed))
            var ceiling = LossCeiling()
            var (expected, received) = (0, 0)
            for tick in 1...1200 {
                let packets = kbps * 50 / 8 / 1200 + (Int.random(in: 0..<1200 * 8, using: &dice) < kbps * 50 % (1200 * 8) ? 1 : 0)
                expected += packets
                received += (0..<packets).count { _ in Double.random(in: 0..<1, using: &dice) >= loss }
                ceiling.note(
                    expected: expected, received: received, bytes: received * 1200, estimate: 60_001, at: Double(tick) * 0.05
                )
                if let held = ceiling.kbps { lowest = min(lowest, Int(held)) }
            }
        }
        // A stretch may still be unlucky, but WayShare starts at 20 Mbit/s.
        #expect(lowest >= 20_000)
    }

    @Test(arguments: [0, 0.002, 0.01, 0.02, 0.03])
    func lossThatIsJustAWeakRadioIsLeftAlone(loss: Double) {
        var path = Path()
        path.run(seconds: 20, kbps: 20_000, loss: loss, estimate: 60_001)
        #expect(path.ceiling.kbps == nil)
    }

    @Test func tooMuchLossLowersTheCeilingToWhatArrives() throws {
        var path = Path()
        path.run(seconds: 2.1, kbps: 25_000, loss: 0.2, estimate: 60_001)
        let ceiling = try #require(path.ceiling.kbps)
        #expect((16_000...18_000).contains(ceiling), "85 % of the 20 Mbit/s that arrived: \(ceiling)")
    }

    @Test func oneStretchHalvesItAtMost() {
        var path = Path()
        path.run(seconds: 2.2, kbps: 4_000, loss: 0.3, estimate: 16_000)
        #expect(path.ceiling.kbps == 8_000)
    }

    @Test func lossThatDoesNotDependOnTheRateStopsAtTheFloor() {
        var path = Path()
        path.run(seconds: 30, kbps: 3_200, loss: 0.2, estimate: 60_001)
        #expect(path.ceiling.kbps == 3_000)
        // Slower than that, the rate is not to blame, and the ceiling makes its way back up.
        path.run(seconds: 30, kbps: 2_000, loss: 0.2, estimate: 60_001)
        #expect(path.ceiling.kbps == nil)
    }

    /// The totals start over with a new stream.
    @Test func totalsThatGoBackwardsStartANewStretch() {
        var path = Path()
        path.run(seconds: 2.1, kbps: 25_000, loss: 0.2, estimate: 60_001)
        let before = path.ceiling.kbps
        let (expected, received, time) = (Int(path.expected), Int(path.received), path.time)
        for (bytes, later) in [(0, time + 1), (received * 1200, time - 1), (0, time + 1)] {
            path.ceiling.note(expected: expected + 1000, received: received + 500, bytes: bytes, estimate: 60_001, at: later)
            #expect(path.ceiling.kbps == before)
        }
    }

    @Test func itRisesAgainOnceThePathIsClean() throws {
        var path = Path()
        path.run(seconds: 2.1, kbps: 25_000, loss: 0.2, estimate: 60_001)
        let low = try #require(path.ceiling.kbps)
        path.run(seconds: 2, kbps: 10_000, loss: 0, estimate: 60_001)
        let risen = try #require(path.ceiling.kbps)
        #expect(risen > low)
        path.run(seconds: 20, kbps: 10_000, loss: 0, estimate: 60_001)
        #expect(path.ceiling.kbps == nil)
    }
}
