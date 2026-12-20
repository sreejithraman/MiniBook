// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import SwiftUI

extension ComputerKind {
    /// The product's own name, which is not translated.
    var name: String {
        switch self {
        case .macBook: "MacBook"
        case .iMac: "iMac"
        case .macMini: "Mac mini"
        case .macStudio: "Mac Studio"
        case .macPro: "Mac Pro"
        case .mac: "Mac"
        case .omarchy: "Omarchy"
        }
    }
}

/// A picture of what a computer is: its Mac, the Omarchy logo, or a plain display when that is
/// not known. All are symbols, so they take the font and baseline of the text around them.
struct ComputerKindImage: View {
    let kind: ComputerKind?

    var body: some View { image }

    /// For a place a view cannot go, such as inside a `Text`.
    var image: Image {
        kind == .omarchy ? Image(.omarchyLogo) : Image(systemName: symbolName)
    }

    private var symbolName: String {
        switch kind {
        case .macBook: "macbook"
        case .macMini: "macmini"
        case .macStudio: "macstudio"
        case .macPro: "macpro.gen3"
        case .iMac, .mac: "desktopcomputer"
        case .omarchy, nil: "display"
        }
    }
}
