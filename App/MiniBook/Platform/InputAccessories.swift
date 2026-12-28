// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import GameController
import MiniBookKit

extension InputAccessories {
    /// What is attached now. `-MiniBookAccessories keyboard,pointer` stands in for it. Otherwise UI tests have
    /// nothing attached: a simulator reports the keyboard and mouse of the Mac it runs on.
    @MainActor static var current: InputAccessories {
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-MiniBookAccessories"), arguments.indices.contains(index + 1) {
            let names = arguments[index + 1].split(separator: ",")
            return (names.contains("keyboard") ? [.keyboard] : InputAccessories()).union(names.contains("pointer") ? .pointer : [])
        }
        guard !arguments.contains("-MiniBookUITestMode") else { return [] }
        return (GCKeyboard.coalesced == nil ? InputAccessories() : .keyboard).union(GCMouse.current == nil ? [] : .pointer)
    }
}
