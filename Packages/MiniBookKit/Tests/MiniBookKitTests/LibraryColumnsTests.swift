// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import CoreGraphics
import Testing
@testable import MiniBookKit

@Suite struct LibraryColumnsTests {
    /// The width inside the margins: a small and a large phone, a narrow iPad window, an iPad upright and on its side,
    /// and the largest iPad both ways.
    @Test(arguments: [(343, 2), (408, 2), (475, 2), (802, 3), (1162, 4), (1000, 3), (1344, 4), (240, 1), (0, 1)] as [(CGFloat, Int)])
    func savedComputersFillTheWindow(width: CGFloat, count: Int) {
        let columns = LibraryColumns.saved(in: width, isAccessibilitySize: false)
        #expect(columns.count == count)
        #expect(columns.maximumWidth == 360, "one computer alone stays a card")
    }

    @Test(arguments: [(288, 1), (358, 1), (655, 1), (656, 2), (802, 2), (992, 3), (1344, 3)] as [(CGFloat, Int)])
    func nearbyComputersHaveRoomForAnAddress(width: CGFloat, count: Int) {
        #expect(LibraryColumns.nearby(in: width, isAccessibilitySize: false).count == count)
        #expect(LibraryColumns.nearby(in: width, isAccessibilitySize: true).count == 1)
    }

    @Test func largeTextTakesFewerColumns() {
        #expect(LibraryColumns.saved(in: 358, isAccessibilitySize: true).count == 1)
        #expect(LibraryColumns.saved(in: 802, isAccessibilitySize: true).count == 2)
    }
}
