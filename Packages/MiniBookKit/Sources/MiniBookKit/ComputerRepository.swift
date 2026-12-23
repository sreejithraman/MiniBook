// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

public import Foundation
public import RemoteDesktopCore
public import SwiftData

/// The persisted form of a saved computer.
///
/// The settings travel as one encoded ``ComputerConfiguration`` so that adding an option never needs a
/// store migration; only what the library sorts or draws from is a column of its own.
@Model
public final class SavedComputer {
    @Attribute(.unique) public var id: UUID
    public var name: String
    public var createdAt: Date
    public var lastConnected: Date?
    public var lastModeRaw: String?
    /// The name the computer gave for itself when last connected.
    public var remoteName: String?
    /// A ``ComputerKind``.
    public var kindRaw: String?
    public var configurationData: Data
    @Attribute(.externalStorage) public var thumbnail: Data?

    public init(configuration: ComputerConfiguration, createdAt: Date) {
        id = configuration.id
        name = configuration.displayName
        self.createdAt = createdAt
        configurationData = (try? JSONEncoder().encode(configuration)) ?? Data()
    }

    var configuration: ComputerConfiguration? {
        get { try? JSONDecoder().decode(ComputerConfiguration.self, from: configurationData) }
        set {
            guard let newValue, let data = try? JSONEncoder().encode(newValue) else { return }
            configurationData = data
            name = newValue.displayName
        }
    }

    var record: ComputerRecord? {
        guard let configuration else { return nil }
        return ComputerRecord(
            configuration: configuration,
            thumbnail: thumbnail,
            lastConnected: lastConnected,
            lastMode: lastModeRaw.flatMap(SessionMode.init(rawValue:)),
            remoteName: remoteName,
            kind: kindRaw.flatMap(ComputerKind.init(rawValue:))
        )
    }
}

/// Reads and writes saved computers. The only place that touches SwiftData.
@MainActor
public final class ComputerRepository {
    public let container: ModelContainer
    private var context: ModelContext { container.mainContext }
    /// Called after a change to the list of computers is saved, but not one to a picture or MAC address alone.
    public var onChange: (() -> Void)?

    public init(container: ModelContainer) {
        self.container = container
    }

    /// A container holding saved computers, on disk or in memory. On disk it stays in the app's own
    /// container: left to choose, SwiftData moves to the App Group the widgets share.
    public static func makeContainer(inMemory: Bool) throws -> ModelContainer {
        try ModelContainer(
            for: SavedComputer.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: inMemory, groupContainer: .none)
        )
    }

    /// Whether the computers are saved. Not in a simulated environment, or when the store on disk
    /// could not be opened and a temporary one stands in for it.
    public var isPersistent: Bool { !container.configurations.contains(where: \.isStoredInMemoryOnly) }

    /// Every saved computer, oldest first, so the grid never reshuffles on its own.
    public func records() -> [ComputerRecord] {
        ((try? fetchAll()) ?? []).compactMap(\.record)
    }

    func fetchAll() throws -> [SavedComputer] {
        try context.fetch(FetchDescriptor<SavedComputer>(sortBy: [SortDescriptor(\.createdAt), SortDescriptor(\.name)]))
    }

    public func record(id: UUID) -> ComputerRecord? {
        model(id: id)?.record
    }

    /// Inserts or updates.
    public func save(_ configuration: ComputerConfiguration, now: Date) {
        if let existing = model(id: configuration.id) {
            if existing.configuration?.remoteDesktopRoute != configuration.remoteDesktopRoute {
                // Another address may be another machine, with a name of its own.
                existing.remoteName = nil
                existing.kindRaw = nil
            }
            existing.configuration = configuration
        } else {
            context.insert(SavedComputer(configuration: configuration, createdAt: now))
        }
        saveChanges()
    }

    public func delete(id: UUID) {
        guard let existing = model(id: id) else { return }
        context.delete(existing)
        saveChanges()
    }

    /// Notes a successful connection. A blank `remoteName` keeps the one from before, and so does
    /// a `nil` `kind`; learning only that it is a Mac keeps which Mac.
    public func recordConnection(id: UUID, mode: SessionMode, remoteName: String? = nil, kind: ComputerKind? = nil, at date: Date) {
        guard let existing = model(id: id) else { return }
        existing.lastConnected = date
        existing.lastModeRaw = mode.rawValue
        if let name = remoteName?.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters)), !name.isEmpty {
            existing.remoteName = name
        }
        if let kind {
            existing.kindRaw = kind.replacing(existing.kindRaw.flatMap(ComputerKind.init(rawValue:))).rawValue
        }
        saveChanges()
    }

    /// What a Mac nearby, or one signed in to over SSH, says computer `id` is, if the stored record lets it say so; returns what
    /// the computer is now known to be. Only one found where the computer is saved (`atItsAddress`)
    /// says what it is. One that goes by the same name may be another machine, so it only says
    /// which Mac a computer already known to be a Mac is. An Omarchy desktop stays one either way.
    @discardableResult
    public func learnKind(_ seen: ComputerKind, id: UUID, atItsAddress: Bool) -> ComputerKind? {
        guard let existing = model(id: id) else { return nil }
        let known = existing.kindRaw.flatMap(ComputerKind.init(rawValue:))
        guard known != .omarchy, atItsAddress || known == .mac else { return known }
        let kind = seen.replacing(known)
        setKind(kind, id: id)
        return kind
    }

    public func setKind(_ kind: ComputerKind?, id: UUID) {
        guard let existing = model(id: id), existing.kindRaw != kind?.rawValue else { return }
        existing.kindRaw = kind?.rawValue
        saveChanges()
    }

    /// Saves the hardware address a Mac gave for itself, unless the computer has had one: one the
    /// user typed or removed is theirs to change.
    @discardableResult
    func learnWakeAddress(_ address: HardwareAddress, id: UUID) -> Bool {
        guard let existing = model(id: id), var configuration = existing.configuration, configuration.mayLearnWakeAddress else { return false }
        configuration.wakeAddress = address
        existing.configuration = configuration
        try? context.save()
        return true
    }

    public func setThumbnail(_ data: Data?, id: UUID) {
        guard let existing = model(id: id) else { return }
        existing.thumbnail = data
        // Nothing outside the library shows thumbnails.
        try? context.save()
    }

    private func saveChanges() {
        guard (try? context.save()) != nil else { return }
        onChange?()
    }

    private func model(id: UUID) -> SavedComputer? {
        var descriptor = FetchDescriptor<SavedComputer>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }
}
