// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

/// The zoom slider that opens under a finger held on the zoom control, along the toolbar.
///
/// It opens with its thumb where the finger is, whatever the zoom, so nothing jumps. Each side of
/// the finger then has its own share of the range: from there to one end of the toolbar is all the
/// way out, and to the other all the way in. A finger too near an end to slide that way has the thumb
/// further along, and moves it from there.
///
/// Positions are along the toolbar, in points. `fitEnd` is past `limitEnd` on an upright toolbar,
/// where up zooms in.
public struct ZoomSlider: Sendable, Hashable {
    private let start: Double
    private let startFraction: Double
    private let fitEnd: Double
    private let limitEnd: Double
    private let pressedAt: Double
    private let fingerRange: ClosedRange<Double>?

    /// The least travel in a direction with any zoom left in it.
    private static let leastRoom: Double = 72

    public init(pressedAt position: Double, fraction: Double, fitEnd: Double, limitEnd: Double,
                fingerRange: ClosedRange<Double>? = nil) {
        startFraction = min(max(fraction, 0), 1)
        let (low, high) = (min(fitEnd, limitEnd), max(fitEnd, limitEnd))
        let least = min(Self.leastRoom, (high - low) / 2)
        let (fitRoom, limitRoom) = (startFraction > 0 ? least : 0, startFraction < 1 ? least : 0)
        let (lowRoom, highRoom) = fitEnd <= limitEnd ? (fitRoom, limitRoom) : (limitRoom, fitRoom)
        start = min(max(position, low + lowRoom), high - highRoom)
        pressedAt = position
        self.fingerRange = fingerRange
        // With nothing further out or in, the track ends at the finger.
        self.fitEnd = startFraction == 0 ? start : fitEnd
        self.limitEnd = startFraction == 1 ? start : limitEnd
    }

    /// Where `fraction` of the range is on the track.
    public func position(of fraction: Double) -> Double {
        let fraction = min(max(fraction, 0), 1)
        if fraction <= startFraction {
            return startFraction > 0 ? fitEnd + (start - fitEnd) * fraction / startFraction : start
        }
        return start + (limitEnd - start) * (fraction - startFraction) / (1 - startFraction)
    }

    /// The zoom for a finger at `position`.
    public func fraction(at position: Double) -> Double {
        // Both measured towards the limit, whichever way that is.
        let direction: Double = fitEnd <= limitEnd ? 1 : -1
        let travel = (position - pressedAt) * direction
        var room = abs((travel < 0 ? fitEnd : limitEnd) - start)
        // At the end of an edge the thumb can move inwards, but the finger cannot start any further in.
        if let fingerRange {
            let edge = position < pressedAt ? fingerRange.lowerBound : fingerRange.upperBound
            room = min(room, abs(edge - pressedAt))
        }
        guard room > 0 else { return startFraction }
        let share = min(abs(travel) / room, 1)
        return travel < 0 ? startFraction * (1 - share) : startFraction + (1 - startFraction) * share
    }
}
