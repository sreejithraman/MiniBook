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
        case .macBook: self.init(systemName: "macbook")
        case .macMini: self.init(systemName: "macmini")
        case .macStudio: self.init(systemName: "macstudio")
        case .macPro: self.init(systemName: "macpro.gen3")
        case .iMac, .mac: self.init(systemName: "desktopcomputer")
        case .omarchy: self.init(.omarchyLogo)
        case nil: self.init(systemName: "display")
        }
    }
}
