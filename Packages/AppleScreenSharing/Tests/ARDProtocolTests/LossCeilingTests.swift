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

    @Test func oneBurstOnAQuietScreenHalvesItAtMost() throws {
        var path = Path()
        path.run(seconds: 0.6, kbps: 2_000, loss: 0.3, estimate: 16_000)
        #expect(path.ceiling.kbps == 8_000)
    }

    @Test func lossThatDoesNotDependOnTheRateStopsAtTheFloor() {
        var path = Path()
        path.run(seconds: 30, kbps: 2_000, loss: 0.2, estimate: 60_001)
        #expect(path.ceiling.kbps == 3_000)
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
