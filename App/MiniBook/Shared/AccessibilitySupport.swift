// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later
// Modified 2026-12-13 for MiniBook.

import SwiftUI
import UIKit

/// Shows its content as is when it fits, in a scroll view otherwise: at the largest text sizes a
/// message and its buttons can be taller than the screen.
struct ScrollIfNeeded<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }
        }
    }
}

extension Color {
    init(light: Color, dark: Color) {
        self.init(uiColor: UIColor { UIColor($0.userInterfaceStyle == .dark ? dark : light).resolvedColor(with: $0) })
    }

    /// Another colour while Increase Contrast is on.
    func highContrast(_ other: Color) -> Color {
        Color(uiColor: UIColor { UIColor($0.accessibilityContrast == .high ? other : self).resolvedColor(with: $0) })
    }

    /// The neutral behind a primary action's own white label. One with ``ActionStyle`` has the
    /// stronger ``actionFill``.
    static let prominentFill = Color(light: Color(white: 0.11), dark: Color(white: 0.36))

    /// A primary action, near black or near white, and the label on it.
    static let actionFill = Color(light: Color(white: 0.09), dark: Color(white: 0.96)).highContrast(.primary)
    static let actionLabel = Color(light: .white, dark: Color(white: 0.07))

    /// Secondary labels can fall below 3:1 on a light grouped background. Keep small instructions
    /// and addresses readable while preserving the hierarchy, including with Increase Contrast.
    static let supportingText = Color(uiColor: UIColor { traits in
        UIColor.label.resolvedColor(with: traits)
            .withAlphaComponent(traits.accessibilityContrast == .high ? 0.88 : 0.68)
    })

    /// Red for text. The system red reaches only about 3.2:1 as small text on a form's background;
    /// this is 4.8:1 or better on every background it is used on.
    static let errorText = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 1, green: 0.412, blue: 0.380, alpha: 1)
            : UIColor(red: 0.843, green: 0, blue: 0.082, alpha: 1)
    })
}
