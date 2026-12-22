// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppIntents
import MiniBookKit
import WidgetKit

/// The actions Siri, Spotlight and Shortcuts offer without a shortcut being made first.
struct MiniBookShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppIntents.AppShortcut] {
        AppIntents.AppShortcut(
            intent: ConnectComputerIntent(),
            phrases: [
                "Connect to \(\.$target) in \(.applicationName)",
                "Connect to \(\.$target) with \(.applicationName)",
                "Open \(\.$target) in \(.applicationName)",
            ],
            shortTitle: "Connect",
            systemImageName: "play.display"
        )
        AppIntents.AppShortcut(
            intent: DisconnectIntent(),
            phrases: [
                "Disconnect \(.applicationName)",
                "Disconnect in \(.applicationName)",
            ],
            shortTitle: "Disconnect",
            systemImageName: "xmark.circle"
        )
    }
}

extension ComputerIntentServices {
    /// The app's own: its library and sessions, once the app has made them.
    @MainActor
    static func app(_ bootstrap: Bootstrap) -> ComputerIntentServices {
        ComputerIntentServices(
            directory: { @MainActor in
                await bootstrap.start()
                return (try? bootstrap.environment?.repository.directory()) ?? ComputerDirectory()
            },
            connect: { @MainActor id in
                await bootstrap.start()
                guard let environment = bootstrap.environment,
                      let record = environment.repository.record(id: id) else { throw ComputerIntentError.computerNotFound }
                environment.sessions.open(record.configuration)
                environment.library.activeComputerIDs = environment.sessions.activeComputerIDs
            },
            disconnect: { @MainActor id in
                await bootstrap.start()
                guard let environment = bootstrap.environment else { return [] }
                guard let id else { return environment.sessions.disconnect() }
                guard let record = environment.repository.record(id: id) else { return [] }
                return environment.sessions.disconnect(from: record.configuration)
            }
        )
    }
}

extension ComputerDirectoryPublisher {
    /// Keeps the widgets, controls and Siri's phrases up to date with the saved computers.
    @MainActor
    static func app(repository: ComputerRepository) -> ComputerDirectoryPublisher {
        let publisher = ComputerDirectoryPublisher(repository: repository, fileURL: SharedContainer.directoryURL) { _ in
            WidgetCenter.shared.reloadAllTimelines()
            ControlCenter.shared.reloadAllControls()
            MiniBookShortcuts.updateAppShortcutParameters()
        }
        repository.onChange = { [weak publisher] in publisher?.update() }
        publisher.update()
        // Whatever the last launch shared: installing an update makes Siri and Shortcuts forget the names.
        MiniBookShortcuts.updateAppShortcutParameters()
        return publisher
    }
}
