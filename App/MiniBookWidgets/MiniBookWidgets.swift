// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppIntents
import MiniBookDirectory
import SwiftUI
import WidgetKit

@main
struct MiniBookWidgets: WidgetBundle {
    init() {
        AppDependencyManager.shared.add(dependency: ComputerIntentServices.widgets)
    }

    var body: some Widget {
        RecentComputersWidget()
        ConnectControl()
    }
}

extension ComputerIntentServices {
    /// The extension's: the saved computers the app last shared. Connecting is the app's to do; the
    /// system runs the intents that connect in the app, since they open it.
    static let widgets = ComputerIntentServices(
        directory: { SharedContainer.directoryURL.map(ComputerDirectory.read(from:)) ?? ComputerDirectory() },
        connect: { _ in throw ComputerIntentError.needsApp },
        disconnect: { _ in [] }
    )
}
