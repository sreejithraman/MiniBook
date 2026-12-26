// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Testing
@testable import MiniBookKit

@Suite struct ZoomSliderTests {
    /// Along the toolbar, and up an upright one, where the limit is at the top.
    @Test(arguments: [(24.0, 362.0), (362.0, 24.0)])
    func itOpensUnderTheFingerAndReachesBothEnds(fitEnd: Double, limitEnd: Double) {
        let slider = ZoomSlider(pressedAt: 110, fraction: 0.4, fitEnd: fitEnd, limitEnd: limitEnd)
        #expect(slider.fraction(at: 110) == 0.4 && abs(slider.position(of: 0.4) - 110) < 0.0001)
        #expect(slider.fraction(at: fitEnd) == 0 && slider.position(of: 0) == fitEnd)
        #expect(slider.fraction(at: limitEnd) == 1 && abs(slider.position(of: 1) - limitEnd) < 0.0001)
        // Past the end is the end.
        #expect(slider.fraction(at: limitEnd + (limitEnd - fitEnd)) == 1)
        for fraction in stride(from: 0.0, through: 1, by: 0.1) {
            #expect(abs(slider.fraction(at: slider.position(of: fraction)) - fraction) < 0.0001)
        }
    }

    @Test(arguments: [(24.0, 362.0), (362.0, 24.0)])
    func theLastStepToTheLimitIsStillReachable(fitEnd: Double, limitEnd: Double) {
        let slider = ZoomSlider(pressedAt: 110, fraction: 0.99, fitEnd: fitEnd, limitEnd: limitEnd)
        #expect(slider.fraction(at: 110) == 0.99)
        #expect(slider.fraction(at: limitEnd) == 1)
    }

    @Test(arguments: [22.0, 230.0, 274.0])
    func keptZoomCanReachBothEndsWithoutLeavingTheScreen(_ position: Double) {
        for (fit, limit) in [(24.0, 272.0), (272.0, 24.0)] {
            let slider = ZoomSlider(pressedAt: position, fraction: 0.5, fitEnd: fit, limitEnd: limit, fingerRange: 0...296)
            #expect(slider.fraction(at: position) == 0.5)
            #expect(slider.fraction(at: fit < limit ? 0 : 296) == 0)
            #expect(slider.fraction(at: fit < limit ? 296 : 0) == 1)
        }
    }

    @Test func withNothingFurtherOutTheTrackStartsAtTheFinger() {
        let fitted = ZoomSlider(pressedAt: 110, fraction: 0, fitEnd: 24, limitEnd: 362)
        #expect(fitted.position(of: 0) == 110 && fitted.fraction(at: 30) == 0)
        #expect(abs(fitted.fraction(at: 236) - 0.5) < 0.0001)
        let limit = ZoomSlider(pressedAt: 110, fraction: 1, fitEnd: 24, limitEnd: 362)
        #expect(limit.position(of: 1) == 110 && limit.fraction(at: 300) == 1 && limit.fraction(at: 24) == 0)
    }

    /// The first control on an upright bar, sliding up from the whole desktop, and on one across the
    /// screen, sliding back from a zoom.
    @Test func aFingerAtTheEndOfTheToolbarStillHasRoomToSlideThatWay() {
        let up = ZoomSlider(pressedAt: 26, fraction: 0, fitEnd: 354, limitEnd: 24)
        #expect(up.fraction(at: 26) == 0 && up.position(of: 0) == 96)
        #expect(abs(up.fraction(at: -10) - 0.5) < 0.0001 && up.fraction(at: -46) == 1)
        let back = ZoomSlider(pressedAt: 20, fraction: 0.5, fitEnd: 24, limitEnd: 354)
        #expect(back.fraction(at: 20) == 0.5 && abs(back.fraction(at: -16) - 0.25) < 0.0001 && back.fraction(at: -52) == 0)
        #expect(back.fraction(at: 278) == 1)
        // With no zoom that way there is no need for room.
        #expect(ZoomSlider(pressedAt: 26, fraction: 0, fitEnd: 24, limitEnd: 354).position(of: 0) == 26)
    }
}
