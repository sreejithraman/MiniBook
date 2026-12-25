// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookDirectory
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

extension Image {
    /// A picture of what a computer is: its Mac, the Omarchy logo, or a plain display when that is
    /// not known. All are symbols, so they take the font and baseline of the text around them.
    init(kind: ComputerKind?) {
        switch kind {
        case .omarchy: self.init(.omarchyLogo)
        default: self.init(systemName: kind.symbolName)
        }
    }
}

extension Color {
    init(_ color: DesktopColor) { self.init(red: color.red, green: color.green, blue: color.blue) }
}
