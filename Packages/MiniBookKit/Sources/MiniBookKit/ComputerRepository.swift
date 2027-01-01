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
    /// What it is called, for sorting.
    public var name: String
    public var createdAt: Date
    public var lastConnected: Date?
    public var lastModeRaw: String?
    /// The name the computer gave for itself when last connected.
    public var remoteName: String?
    /// The name last advertised nearby at its address.
    public var advertisedName: String?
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
            name = newValue.name(learned: learnedName)
        }
    }

    var learnedName: String? { ComputerName.learned(remoteName, advertisedName) }

    func learn(_ name: String, as source: ReferenceWritableKeyPath<SavedComputer, String?>) {
        self[keyPath: source] = name
        if let configuration { self.name = configuration.name(learned: learnedName) }
    }

    var record: ComputerRecord? {
        guard let configuration else { return nil }
        return ComputerRecord(
            configuration: configuration,
            thumbnail: thumbnail,
            lastConnected: lastConnected,
            lastMode: lastModeRaw.flatMap(SessionMode.init(rawValue:)),
            remoteName: remoteName,
            advertisedName: advertisedName,
            kind: kindRaw.flatMap(ComputerKind.init(rawValue:))
        )
    }
}

/// Reads and writes saved computers. The only place that touches SwiftData.
@MainActor
public final class ComputerRepository {
    public let container: ModelContainer
    private var context: ModelContext { container.mainContext }
    private var observers: [() -> Void] = []
    /// Called when a computer is deleted, or saved with another address, where another machine may be: what
    /// was kept of the one before goes.
    var onForgotten: ((UUID) -> Void)?

    /// Only a positive check can prompt on a later opening. Never persist a resolved network name.
    struct TailRemoteOffer: Codable {
        let isMac: Bool
        let control: Bool
    }
    private static let offersKey = "TailRemoteOffers"
    private let offerDefaults: UserDefaults?
    var tailRemoteOffers: [UUID: TailRemoteOffer] = [:] {
        didSet {
            offerDefaults?.set(try? JSONEncoder().encode(tailRemoteOffers), forKey: Self.offersKey)
        }
    }

    /// The colour a computer told of, which sessions keep apart from the saved computers. Say
    /// ``accentDidChange()`` when one changes.
    var accent: (UUID) -> DesktopColor? = { _ in nil }
    /// Writes changes to disk, which tests make fail, as they do reading them.
    var commit: (ModelContext) throws -> Void = { try $0.save() }
    var fetch: (ModelContext, FetchDescriptor<SavedComputer>) throws -> [SavedComputer] = { try $0.fetch($1) }

    public init(container: ModelContainer, offerDefaults: UserDefaults? = nil) {
        self.container = container
        self.offerDefaults = offerDefaults
        if let data = offerDefaults?.data(forKey: Self.offersKey) {
            tailRemoteOffers = (try? JSONDecoder().decode([UUID: TailRemoteOffer].self, from: data)) ?? [:]
        }
    }

    /// A container holding saved computers, on disk or in memory. On disk it stays in the app's own
    /// container: left to choose, SwiftData moves to the App Group the widgets share.
    public static func makeContainer(inMemory: Bool) throws -> ModelContainer {
        try ModelContainer(
            for: SavedComputer.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: inMemory, groupContainer: .none)
        )
    }

    /// Calls `observer` after each change to the list of computers is saved, but not one to a picture or
    /// MAC address alone, for as long as this repository lasts.
    public func onChange(_ observer: @escaping () -> Void) {
        observers.append(observer)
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
        let existing = model(id: configuration.id)
        let changedCandidate = existing?.configuration?.tailRemoteCandidate != configuration.tailRemoteCandidate
        let isMoved = existing.map { Self.isMoved($0, by: configuration) } ?? false
        _ = set(configuration, in: existing, now: now)
        saveChanges()
        if isMoved || changedCandidate { tailRemoteOffers[configuration.id] = nil }
        if isMoved { onForgotten?(configuration.id) }
    }

    /// The saved computer, for ``saveOrUndo(_:in:now:)``; `nil` when there is none. Throws when it can't be read.
    func saved(id: UUID) throws -> (computer: SavedComputer, configuration: ComputerConfiguration)? {
        guard let computer = try fetch(context, Self.descriptor(id: id)).first else { return nil }
        return (computer, try JSONDecoder().decode(ComputerConfiguration.self, from: computer.configurationData))
    }

    /// Updates `existing`, or inserts a computer without one. When it fails, everything stays as it was.
    func saveOrUndo(_ configuration: ComputerConfiguration, in existing: SavedComputer?, now: Date) throws {
        let before = existing.map { ($0.configurationData, $0.name, $0.remoteName, $0.advertisedName, $0.kindRaw) }
        let changedCandidate = existing?.configuration?.tailRemoteCandidate != configuration.tailRemoteCandidate
        let isMoved = existing.map { Self.isMoved($0, by: configuration) } ?? false
        let computer = set(configuration, in: existing, now: now)
        do {
            try commit(context)
        } catch {
            if let before {
                (computer.configurationData, computer.name, computer.remoteName, computer.advertisedName, computer.kindRaw) = before
            } else {
                context.delete(computer)
            }
            throw error
        }
        didChange()
        if isMoved || changedCandidate { tailRemoteOffers[configuration.id] = nil }
        if isMoved { onForgotten?(configuration.id) }
    }

    private static func isMoved(_ computer: SavedComputer, by configuration: ComputerConfiguration) -> Bool {
        guard let previous = computer.configuration else { return true }
        return previous.remoteDesktopRoute != configuration.remoteDesktopRoute || configuration.redirectsTailRemote(from: previous)
    }

    private func set(_ configuration: ComputerConfiguration, in existing: SavedComputer?, now: Date) -> SavedComputer {
        if let existing {
            if Self.isMoved(existing, by: configuration) {
                // Another address may be another machine, with a name of its own.
                existing.remoteName = nil
                existing.advertisedName = nil
                existing.kindRaw = nil
            }
            existing.configuration = configuration
            return existing
        }
        let computer = SavedComputer(configuration: configuration, createdAt: now)
        context.insert(computer)
        return computer
    }

    public func delete(id: UUID) {
        guard let existing = model(id: id) else { return }
        context.delete(existing)
        saveChanges()
        tailRemoteOffers[id] = nil
        onForgotten?(id)
    }

    /// Notes a successful connection. A blank `remoteName` keeps the one from before, and so does
    /// a `nil` `kind`; learning only that it is a Mac keeps which Mac.
    public func recordConnection(id: UUID, mode: SessionMode, remoteName: String? = nil, kind: ComputerKind? = nil, at date: Date) {
        guard let existing = model(id: id) else { return }
        existing.lastConnected = date
        existing.lastModeRaw = mode.rawValue
        if let name = ComputerName.cleaned(remoteName) { existing.learn(name, as: \.remoteName) }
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

    /// Takes the name advertised at computer `id`'s own address, shown until the computer gives one itself.
    func learnName(_ advertised: String, id: UUID) {
        guard let name = ComputerName.cleaned(advertised), let existing = model(id: id), name != existing.advertisedName else { return }
        existing.learn(name, as: \.advertisedName)
        saveChanges()
    }

    /// The name learned for a computer saved at the address it has in `computer`.
    func learnedName(of computer: ComputerConfiguration) -> String? {
        guard let saved = model(id: computer.id), saved.configuration?.endpoint == computer.endpoint else { return nil }
        return saved.learnedName
    }

    /// Whether a computer saved at the address it has in `computer` gave its name there itself, when connected.
    func isNameGiven(by computer: ComputerConfiguration) -> Bool {
        guard let saved = model(id: computer.id), saved.configuration?.endpoint == computer.endpoint else { return false }
        return ComputerName.cleaned(saved.remoteName) != nil
    }

    /// What to call a computer in the interface: the name in `computer` if there is one, or else its own,
    /// told apart from the other saved computers. `learned` is that name where the caller knows it.
    func shownName(of computer: ComputerConfiguration, learned: String? = nil) -> String {
        let learned = learned ?? learnedName(of: computer)
        guard !computer.hasTypedName, let saved = try? fetchAll() else { return computer.name(learned: learned) }
        var all = saved.compactMap { other in other.configuration.map { (configuration: $0, learned: other.learnedName) } }
        // In its place, which its number goes by.
        let index = all.firstIndex { $0.configuration.id == computer.id } ?? all.endIndex
        all.replaceSubrange(index..<min(index + 1, all.endIndex), with: [(computer, learned)])
        return ComputerName.shown(for: all)[index]
    }

    /// What computer `id` is called now, `nil` when it isn't saved.
    func shownName(id: UUID) -> String? { model(id: id)?.configuration.map { shownName(of: $0) } }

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
        guard (try? commit(context)) != nil else { return }
        didChange()
    }

    /// Tells the observers: what widgets show of a computer includes its colour.
    func accentDidChange() { didChange() }

    private func didChange() {
        for observer in observers { observer() }
    }

    private func model(id: UUID) -> SavedComputer? {
        try? fetch(context, Self.descriptor(id: id)).first
    }

    private static func descriptor(id: UUID) -> FetchDescriptor<SavedComputer> {
        var descriptor = FetchDescriptor<SavedComputer>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return descriptor
    }
}

/// The saved computers on disk, opened when first needed and then shared: a second repository would
/// miss what the first one saves. Siri can need them in the background without the rest of the app.
@MainActor
public final class ComputerStore {
    private let open: () throws -> ModelContainer
    private var opened: ComputerRepository?

    public init(open: @escaping () throws -> ModelContainer = { try ComputerRepository.makeContainer(inMemory: false) }) {
        self.open = open
    }

    /// One that could not be opened is tried again the next time.
    public func repository() throws -> ComputerRepository {
        if let opened { return opened }
        let repository = ComputerRepository(container: try open(), offerDefaults: .standard)
        opened = repository
        return repository
    }
}
