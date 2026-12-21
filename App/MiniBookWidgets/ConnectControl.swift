// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppIntents
import MiniBookDirectory
import SwiftUI
import WidgetKit

/// A Control Center, Lock Screen or Action button control that connects to the computer chosen for it.
struct ConnectControl: ControlWidget {
    static let kind = "world.sree.minibook.connect-computer"

    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: Self.kind, provider: ConnectControlProvider()) { computer in
            ControlWidgetButton(action: ControlConnectIntent(computer: computer)) {
                if let computer {
                    Label {
                        Text(computer.name)
                    } icon: {
                        Image(kind: computer.kind)
                    }
                } else {
                    Label {
                        Text("Connect", comment: "A Connect control that has no computer chosen yet.")
                    } icon: {
                        Image(systemName: "play.display")
                    }
                }
            }
        }
        .displayName(LocalizedStringResource("Connect to Computer", comment: "The name of the Connect control, in the controls gallery."))
        .description(LocalizedStringResource("Opens MiniBook and connects to the computer you choose.", comment: "What the Connect control does, in the controls gallery."))
        .promptsForUserConfiguration()
    }
}

/// Which computer a Connect control connects to.
struct SelectComputerIntent: ControlConfigurationIntent {
    static let title = LocalizedStringResource("Choose Computer", comment: "Setting up a Connect control.")
    static let isDiscoverable = false

    @Parameter(title: LocalizedStringResource("Computer", comment: "The computer a Shortcuts action acts on."))
    var computer: ComputerEntity?
}

struct ConnectControlProvider: AppIntentControlValueProvider {
    func previewValue(configuration: SelectComputerIntent) -> ComputerEntity? {
        configuration.computer
    }

    /// The computer as it is saved now, so a rename shows; none if it was deleted.
    func currentValue(configuration: SelectComputerIntent) async throws -> ComputerEntity? {
        guard let chosen = configuration.computer else { return nil }
        let directory = SharedContainer.directoryURL.map(ComputerDirectory.read(from:)) ?? ComputerDirectory()
        return directory.computers(for: [chosen.id]).first.map(ComputerEntity.init)
    }
}
