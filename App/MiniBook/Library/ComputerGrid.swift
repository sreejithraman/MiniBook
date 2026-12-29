// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import SwiftUI

/// Saved or nearby computers in rows from the leading edge, as many beside each other as the window has room for.
struct ComputerGrid<Content: View>: View {
    let columns: LibraryColumns
    let spacing: CGFloat
    @ViewBuilder var content: Content

    var body: some View {
        LazyVGrid(
            columns: Array(
                repeating: GridItem(.flexible(maximum: columns.maximumWidth), spacing: LibraryColumns.spacing, alignment: .top), count: columns.count
            ),
            alignment: .leading, spacing: spacing
        ) {
            content
        }
    }
}
