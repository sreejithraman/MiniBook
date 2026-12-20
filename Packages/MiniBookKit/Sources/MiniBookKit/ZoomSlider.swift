// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

/// The zoom slider that opens under a finger held on the zoom control, along the toolbar.
///
/// It opens with its thumb where the finger is, whatever the zoom, so nothing jumps. Each side of
/// the finger then has its own share of the range: from there to one end of the toolbar is all the
/// way out, and to the other all the way in.
///
/// Positions are along the toolbar, in points. `fitEnd` is past `limitEnd` on an upright toolbar,
/// where up zooms in.
public struct ZoomSlider: Sendable, Hashable {
    private let start: Double
    private let startFraction: Double
    private let fitEnd: Double
    private let limitEnd: Double

    public init(pressedAt position: Double, fraction: Double, fitEnd: Double, limitEnd: Double) {
        start = min(max(position, min(fitEnd, limitEnd)), max(fitEnd, limitEnd))
        startFraction = min(max(fraction, 0), 1)
        // With nothing further out or in, the track ends at the finger.
        self.fitEnd = startFraction < 0.02 ? start : fitEnd
        self.limitEnd = startFraction > 0.98 ? start : limitEnd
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
        let travel = (position - start) * direction
        let room = abs((travel < 0 ? fitEnd : limitEnd) - start)
        guard room > 0 else { return startFraction }
        let share = min(abs(travel) / room, 1)
        return travel < 0 ? startFraction * (1 - share) : startFraction + (1 - startFraction) * share
    }
}
