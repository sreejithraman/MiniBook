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

    @Test(arguments: [(331, 1), (332, 2), (505, 2), (506, 2), (599, 2), (600, 2), (691, 2), (692, 3), (899, 3), (900, 3), (1087, 3), (1088, 4)] as [(CGFloat, Int)])
    func savedColumnsChangeAtTheirBoundaries(width: CGFloat, count: Int) {
        #expect(LibraryColumns.saved(in: width, isAccessibilitySize: false).count == count)
    }

    @Test(arguments: [false, true])
    func widerNeverTakesAColumnAway(isAccessibilitySize: Bool) {
        let widths = stride(from: CGFloat(0), through: 1600, by: 0.5)
        for columns in [LibraryColumns.saved, LibraryColumns.nearby] {
            let counts = widths.map { columns($0, isAccessibilitySize).count }
            #expect(zip(counts, counts.dropFirst()).allSatisfy { $0 <= $1 })
        }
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
