// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import ARDProtocol
import ARDTestSupport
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

    /// Packets lost one by one, by chance. On a quiet screen a stretch holds few, and now and then
    /// loses many of them.
    @Test(arguments: [0.02, 0.03, 0.04], [1_000, 2_000, 4_000, 15_000])
    func chanceDoesNotHoldAStreamBack(loss: Double, kbps: Int) {
        var lowest = Int(UInt16.max)
        for seed in 0..<20 {
            var dice = SeededGenerator(seed: UInt64(seed))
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

    @Test func aLimitHoldsFromTheStartAndAfterLoss() throws {
        var path = Path()
        path.ceiling = LossCeiling(limit: 10_000)
        #expect(path.ceiling.kbps == 10_000)
        path.run(seconds: 4, kbps: 9_000, loss: 0.3, estimate: 60_001)
        #expect(try #require(path.ceiling.kbps) < 9_000)
        path.run(seconds: 60, kbps: 9_000, loss: 0, estimate: 60_001)
        #expect(path.ceiling.kbps == 10_000)
    }

    @Test func aLimitBelowTheFloorIsKeptToo() {
        var path = Path()
        path.ceiling = LossCeiling(limit: 2_000)
        path.run(seconds: 4, kbps: 9_000, loss: 0.3, estimate: 60_001)
        #expect(path.ceiling.kbps == 2_000)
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
        // WayShare keeps to 90 % of it, which is no reason to let it go faster.
        path.run(seconds: 30, kbps: 2_700, loss: 0.2, estimate: 60_001)
        #expect(path.ceiling.kbps == 3_000)
        path.run(seconds: 30, kbps: 2_700, loss: 0.03, estimate: 60_001)
        #expect(path.ceiling.kbps == nil)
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
