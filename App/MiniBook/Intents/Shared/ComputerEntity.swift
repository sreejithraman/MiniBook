// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: GPL-3.0-or-later
//
// Built into the app and the widget extension.

import AppIntents
import Foundation
import MiniBookDirectory

/// A saved computer, as Siri, Shortcuts, Spotlight, widgets and controls name it.
struct ComputerEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(
        name: LocalizedStringResource("Computer", comment: "What a saved computer is called in Shortcuts and Siri."),
        numericFormat: LocalizedStringResource("\(placeholder: .int) computers", comment: "A number of saved computers, in Shortcuts.")
    )
    static let defaultQuery = ComputerQuery()

    let id: UUID
    let name: String
    let kind: ComputerKind?

    init(_ summary: ComputerSummary) {
        id = summary.id
        name = summary.name
        kind = summary.kind
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", image: kind.displayImage)
    }
}

extension Optional<ComputerKind> {
    /// The picture the library shows for a computer of this kind.
    var displayImage: DisplayRepresentation.Image {
        switch self {
        case .omarchy: DisplayRepresentation.Image(named: "omarchy.logo", isTemplate: true)
        default: DisplayRepresentation.Image(systemName: symbolName)
        }
    }

    /// The system symbol for a Mac of this kind, or a display; Omarchy's own symbol is in the asset catalog.
    var symbolName: String {
        switch self {
        case .macBook: "macbook"
        case .macMini: "macmini"
        case .macStudio: "macstudio"
        case .macPro: "macpro.gen3"
        case .iMac: "desktopcomputer"
        // A desktop and a laptop: some Mac. A desktop alone looks like the plain display.
        case .mac: "desktopcomputer.and.macbook"
        case .omarchy, nil: "display"
        }
    }
}

/// Finds saved computers by identifier, by name, and the recently used ones to offer first.
struct ComputerQuery: EntityStringQuery {
    @Dependency private var registered: ComputerIntentServices
    private let given: ComputerIntentServices?
    private var computers: ComputerIntentServices { given ?? registered }

    init() { given = nil }

    /// For tests: a dependency can be read only while the system performs an intent or a query.
    init(computers: ComputerIntentServices) { given = computers }

    func entities(for identifiers: [ComputerEntity.ID]) async throws -> [ComputerEntity] {
        await computers.directory().computers(for: identifiers).map(ComputerEntity.init)
    }

    func entities(matching string: String) async throws -> [ComputerEntity] {
        await computers.directory().computers(matching: string).map(ComputerEntity.init)
    }

    /// All of them: Siri knows only the names suggested here.
    func suggestedEntities() async throws -> [ComputerEntity] {
        await computers.directory().mostRecentFirst.map(ComputerEntity.init)
    }
}

/// What the intents need from the process they run in: the saved computers, and in the app, its
/// sessions.
final class ComputerIntentServices: Sendable {
    let directory: @Sendable () async -> ComputerDirectory
    /// Opens a session with a saved computer and shows it.
    let connect: @Sendable (_ id: UUID) async throws -> Void
    /// Ends the session with a computer, or whichever is open for `nil`; returns the name of the
    /// computer it disconnected from, if any.
    let disconnect: @Sendable (_ id: UUID?) async -> String?

    init(
        directory: @escaping @Sendable () async -> ComputerDirectory,
        connect: @escaping @Sendable (UUID) async throws -> Void,
        disconnect: @escaping @Sendable (UUID?) async -> String?
    ) {
        self.directory = directory
        self.connect = connect
        self.disconnect = disconnect
    }
}

enum ComputerIntentError: Error, CustomLocalizedStringResourceConvertible {
    /// Deleted after iOS found it for the intent, or the library could not be opened. For one deleted
    /// since a shortcut was set up, iOS asks for another instead.
    case computerNotFound
    /// Asked of a process that has no sessions: the widget extension.
    case needsApp

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .computerNotFound: LocalizedStringResource("That computer is no longer in MiniBook.", comment: "Siri or Shortcuts asked to connect to a computer that was deleted.")
        case .needsApp: LocalizedStringResource("Open MiniBook to do this.", comment: "An action that only the app itself can carry out.")
        }
    }
}

/// The container the app and its widget extension share.
enum SharedContainer {
    static let appGroup = "group.world.sree.minibook"

    /// The computers the app last shared; none where there is no App Group.
    static var directory: ComputerDirectory { directoryURL.map(ComputerDirectory.read(from:)) ?? ComputerDirectory() }

    /// Where the app keeps the ``ComputerDirectory`` the widgets and controls read. `nil` in a build
    /// without the App Group entitlement.
    static var directoryURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appending(path: "Library/Application Support/Computers.json")
    }
}
