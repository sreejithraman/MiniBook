// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Holds a sender that takes no notice of loss to what the path delivers.
///
/// WayShare follows the bandwidth the viewer reports and backs off when a queue builds up, but a
/// path that drops packets rather than queue them looks fine to it: the estimate measures the
/// speed of short bursts, and the target climbs past what the path carries. This lowers the
/// bandwidth reported when a stretch loses too much, and lets it rise again when one does not.
///
/// The loss of a weak radio does not depend on the rate, and slowing down does nothing for it. So
/// the ceiling falls only on a stretch with enough packets to tell its loss from chance, sent faster
/// than the floor. Any other that loses too much leaves it where it is.
public struct LossCeiling: Sendable {
    /// Seconds a stretch lasts at least. It goes on until this many packets were expected, but no
    /// longer than `longestStretch`; with fewer packets it cannot lower the ceiling.
    static let stretch = 0.5
    static let longestStretch = 4.0
    static let minimumPackets = 800
    /// The share lost that lowers the ceiling.
    static let tooMuch = 0.06
    /// A lowered ceiling is this share of what arrived, but no less than this share of what it was:
    /// one burst too many on a quiet screen says little about what the path carries.
    static let arrivedShare = 0.85
    static let steepestFall = 0.5
    /// How it rises each `stretch` seconds. WayShare itself raises its target by 8 % a second.
    static let rise = 1.06
    static let floor = 3_000.0
    /// What is as good as no ceiling: the most an estimate says.
    static let unlimited = 60_000.0

    private let top: Double
    private var start: (time: Double, expected: Int, received: Int, bytes: Int)?
    private var ceiling: Double

    /// The most to report, in kbit/s; `nil` while nothing needs holding back.
    public var kbps: UInt16? { ceiling < Self.unlimited ? UInt16(ceiling) : nil }

    /// `limit` is the most to report however clean the path is, in kbit/s.
    public init(limit: UInt16? = nil) {
        top = min(Self.unlimited, limit.map(Double.init) ?? Self.unlimited)
        ceiling = top
    }

    /// Takes the stream's running totals at `time`, in seconds. `estimate` is what the path is
    /// thought to carry, in kbit/s, or 0.
    public mutating func note(expected: Int, received: Int, bytes: Int, estimate: UInt16, at time: Double) {
        guard let start else {
            start = (time, expected, received, bytes)
            return
        }
        let sent = expected - start.expected
        let seconds = time - start.time
        guard seconds >= Self.stretch, sent >= Self.minimumPackets || seconds >= Self.longestStretch else { return }
        self.start = (time, expected, received, bytes)
        let got = received - start.received
        if Double(sent - got) <= Self.tooMuch * Double(sent) {
            ceiling = min(top, ceiling * pow(Self.rise, seconds / Self.stretch))
            return
        }
        let arrived = Double(bytes - start.bytes) * 8 / 1000 / seconds
        guard sent >= Self.minimumPackets, arrived * Double(sent) >= Self.floor * Double(got) else { return }
        let current = estimate > 0 ? min(ceiling, Double(estimate)) : ceiling
        ceiling = max(min(top, Self.floor), min(current, max(arrived * Self.arrivedShare, current * Self.steepestFall)))
    }
}
