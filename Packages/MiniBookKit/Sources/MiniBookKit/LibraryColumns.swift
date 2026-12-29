// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

public import CoreGraphics

/// How many computers go beside each other in the library, and how wide each may get.
public struct LibraryColumns: Sendable, Hashable {
    /// Between two columns, in points.
    public static let spacing: CGFloat = 16

    public let count: Int
    public let maximumWidth: CGFloat

    /// Cards of saved computers: two columns on a phone, three on an upright iPad and up to four on a wide one.
    /// At accessibility text sizes a name needs more of the width.
    public static func saved(in width: CGFloat, isAccessibilitySize: Bool) -> LibraryColumns {
        if isAccessibilitySize { return fitting(width, minimum: 320, maximum: 480, limit: 4) }
        // A narrow window stays at two, so that the wider cards from 600 points on never take a column away.
        if width < 600 { return fitting(width, minimum: 158, maximum: 360, limit: 2) }
        return fitting(width, minimum: width < 900 ? 220 : 260, maximum: 360, limit: 4)
    }

    /// Rows of computers nearby. They lead with an address, which is longer than a name.
    public static func nearby(in width: CGFloat, isAccessibilitySize: Bool) -> LibraryColumns {
        fitting(width, minimum: 320, maximum: 560, limit: isAccessibilitySize ? 1 : 3)
    }

    private static func fitting(_ width: CGFloat, minimum: CGFloat, maximum: CGFloat, limit: Int) -> LibraryColumns {
        let fit = Int((max(width, 0) + spacing) / (minimum + spacing))
        return LibraryColumns(count: min(max(fit, 1), limit), maximumWidth: maximum)
    }
}
