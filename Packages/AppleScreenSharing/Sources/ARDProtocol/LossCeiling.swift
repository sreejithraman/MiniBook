// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

/// Holds a sender that takes no notice of loss to what the path delivers.
///
/// WayShare follows the bandwidth the viewer reports and backs off when a queue builds up, but a
/// path that drops packets rather than queue them looks fine to it: the estimate measures the
/// speed of short bursts, and the target climbs past what the path carries. This lowers the
/// bandwidth reported when a stretch loses too much, and lets it rise again once little is lost.
///
/// The loss of a weak radio does not depend on the rate, so a little is left alone, and the
/// ceiling never falls so low that the picture suffers for nothing.
public struct LossCeiling: Sendable {
    /// Seconds a stretch lasts at least, and the packets it must have expected to say anything.
    static let stretch = 0.5
    static let minimumPackets = 40
    /// The share lost that lowers the ceiling, and the share below which it rises.
    static let tooMuch = 0.05
    static let little = 0.02
    /// A lowered ceiling is this share of what arrived, but no less than this share of what it was:
    /// one burst too many on a quiet screen says little about what the path carries.
    static let arrivedShare = 0.85
    static let steepestFall = 0.5
    /// How it rises each stretch. WayShare itself raises its target by 8 % a second.
    static let rise = 1.06
    static let floor = 3_000.0
    static let top = 60_000.0

    private var start: (time: Double, expected: Int, received: Int, bytes: Int)?
    private var ceiling = LossCeiling.top

    /// The most to report, in kbit/s; `nil` while nothing needs holding back.
    public var kbps: UInt16? { ceiling < Self.top ? UInt16(ceiling) : nil }

    public init() {}

    /// Takes the stream's running totals at `time`, in seconds. `estimate` is what the path is
    /// thought to carry, in kbit/s, or 0.
    public mutating func note(expected: Int, received: Int, bytes: Int, estimate: UInt16, at time: Double) {
        guard let start, received >= start.received, expected >= start.expected, bytes >= start.bytes, time >= start.time else {
            start = (time, expected, received, bytes)
            return
        }
        let sent = expected - start.expected
        guard time - start.time >= Self.stretch else { return }
        self.start = (time, expected, received, bytes)
        guard sent >= Self.minimumPackets else { return }
        let lost = Double(max(0, sent - (received - start.received))) / Double(sent)
        if lost >= Self.tooMuch {
            let arrived = Double(bytes - start.bytes) * 8 / 1000 / (time - start.time)
            let current = estimate > 0 ? min(ceiling, Double(estimate)) : ceiling
            ceiling = max(Self.floor, min(current, max(arrived * Self.arrivedShare, current * Self.steepestFall)))
        } else if lost < Self.little {
            ceiling = min(Self.top, ceiling * Self.rise)
        }
    }
}
