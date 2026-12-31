// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0
// Modified 2026-12-13 for MiniBook.

public import Foundation
import Observation
import RemoteDesktopCore

/// The home screen's state: saved computers and what discovery has found.
@MainActor
@Observable
public final class LibraryModel {
    public enum DiscoveryState: Sendable, Hashable {
        /// Not looking (yet).
        case idle
        case searching
        /// The app is not allowed to use the local network.
        case denied
    }

    /// A saved computer as the grid shows it.
    public struct Item: Identifiable, Sendable, Hashable {
        public var record: ComputerRecord
        /// What to call it; see ``ComputerRepository/shownName(of:learned:)``.
        public var name: String
        /// Seen on the network by the current discovery pass.
        public var isOnline: Bool
        /// A session with this computer is open.
        public var isActive: Bool
        /// What the person chose, or else what the computer told of. `nil` leaves its kind's.
        public var color: DesktopColor?

        public var id: UUID { record.id }
        public var configuration: ComputerConfiguration { record.configuration }
        /// ``name`` ends in the address, as another computer goes by the same name.
        public var hasAddressInName: Bool { name != configuration.name(learned: record.learnedName) }
    }

    public private(set) var records: [ComputerRecord] = []
    public private(set) var discoveryState: DiscoveryState = .idle
    /// What the computers told of in their sessions.
    private var accents: [UUID: DesktopColor] = [:]
    private var found: [DiscoveredComputer] = []

    private let repository: ComputerRepository
    private let secrets: any SecretStore
    private let discovery: any DiscoveryProvider
    private let clock: any AppClock
    private let owner: OwnerAuthentication
    private let network: NetworkSurroundings
    private var discoveryTask: Task<Void, Never>?
    /// Identifiers of computers with an open session; supplied by the session store.
    public var activeComputerIDs: Set<UUID> = []
    /// Called after an editor saved a computer, for a session with it that another window shows.
    var onEdited: (() -> Void)?

    public init(
        repository: ComputerRepository, secrets: any SecretStore, discovery: any DiscoveryProvider, clock: any AppClock,
        owner: OwnerAuthentication = .simulated, network: NetworkSurroundings = .quiet
    ) {
        self.repository = repository
        self.secrets = secrets
        self.discovery = discovery
        self.clock = clock
        self.owner = owner
        self.network = network
        reload()
    }

    // MARK: Saved computers

    public var items: [Item] {
        let nearby = Set(found.flatMap(\.matchKeys))
        let names = ComputerName.shown(for: records.map { ($0.configuration, $0.learnedName) })
        return zip(records, names).map { record, name in
            Item(
                record: record, name: name, isOnline: !nearby.isDisjoint(with: record.matchKeys), isActive: activeComputerIDs.contains(record.id),
                color: record.configuration.chosenColor?.color ?? accents[record.id]
            )
        }
    }

    public var isEmpty: Bool { records.isEmpty }

    public var now: Date { clock.now }

    public func reload() {
        records = repository.records()
        accents = records.reduce(into: [:]) { $0[$1.id] = repository.accent($1.id) }
        learnFromNearby()
    }

    public func delete(_ id: UUID) {
        if let configuration = repository.record(id: id)?.configuration {
            secrets.removeAllSecrets(for: configuration)
        }
        repository.delete(id: id)
        reload()
    }

    /// A copy with a new identity, placed after the original.
    public func duplicate(_ id: UUID) {
        guard let record = repository.record(id: id) else { return }
        var copy = record.configuration
        copy.id = UUID()
        copy.name = String(localized: "\(repository.shownName(of: record.configuration)) Copy", bundle: #bundle)
        repository.save(copy, now: clock.now)
        repository.setKind(record.kind, id: copy.id)
        reload()
    }

    /// Sends computer `id` a Wake-on-LAN packet over the networks this device is on. It wakes the
    /// computer if it is on one of them, has waking for network access turned on, and has the
    /// hardware address saved. Returns whether a wake was sent; nothing comes back to say the
    /// computer heard it.
    @discardableResult
    public func wake(_ id: UUID) async throws(WakeError) -> Bool {
        guard let computer = repository.record(id: id)?.configuration, let address = computer.wakeAddress else { return false }
        try await network.wake(address, [computer.host, computer.awayHost].filter { !$0.isEmpty })
        return true
    }

    public func editor(for id: UUID) -> ComputerEditorModel? {
        guard let record = repository.record(id: id) else { return nil }
        return makeEditor(record.configuration, kind: record.kind, learnedName: record.learnedName, isNew: false)
    }

    public func editorForNewComputer() -> ComputerEditorModel {
        makeEditor(ComputerConfiguration(), isNew: true)
    }

    /// An editor pre-filled from a machine found on the network.
    public func editor(for discovered: DiscoveredComputer) -> ComputerEditorModel {
        makeEditor(Self.configuration(for: discovered), kind: discovered.kind, learnedName: discovered.advertisedName, isNew: true)
    }

    /// Saves a discovered machine as it is and returns its configuration, for "connect now".
    @discardableResult
    public func save(_ discovered: DiscoveredComputer) -> ComputerConfiguration {
        let configuration = Self.configuration(for: discovered)
        repository.save(configuration, now: clock.now)
        repository.setKind(discovered.kind, id: configuration.id)
        if let name = discovered.advertisedName { repository.learnName(name, id: configuration.id) }
        reload()
        return configuration
    }

    /// A configuration for connecting to a found machine without saving it first. The sign-in sheet
    /// offers to save it; until then it stays out of the library. The name it advertises isn't part of it.
    public func unsavedConfiguration(for discovered: DiscoveredComputer) -> ComputerConfiguration {
        Self.configuration(for: discovered)
    }

    private static func configuration(for discovered: DiscoveredComputer) -> ComputerConfiguration {
        ComputerConfiguration(
            host: discovered.host,
            port: discovered.port == 5900 ? nil : discovered.port,
            backendID: discovered.backendID
        )
    }

    private func makeEditor(_ configuration: ComputerConfiguration, kind: ComputerKind? = nil, learnedName: String? = nil, isNew: Bool) -> ComputerEditorModel {
        ComputerEditorModel(
            configuration: configuration, kind: kind, learnedName: learnedName, isNew: isNew, repository: repository, secrets: secrets, clock: clock, owner: owner, network: network
        ) { [weak self] in
            self?.reload()
            self?.onEdited?()
        }
    }

    // MARK: Discovery

    /// Machines on the network that are not saved yet, under this address or another one.
    public var discovered: [DiscoveredComputer] {
        let saved = Set(records.flatMap(\.matchKeys))
        return found.filter { saved.isDisjoint(with: $0.matchKeys) }
    }

    /// Where a saved computer seems to be on this network, when exactly one machine there goes by
    /// its name. It may still be another machine: whoever connects has to check.
    func nearbyEndpoint(of computer: ComputerConfiguration) -> Endpoint? {
        guard let keys = repository.record(id: computer.id)?.matchKeys,
              let match = Self.only(found.filter { !keys.isDisjoint(with: $0.matchKeys) }) else { return nil }
        return Endpoint(host: match.host, port: match.port)
    }

    /// Starts looking for machines, if not looking already. The first call makes the system ask for
    /// Local Network access.
    public func startDiscovery() {
        guard discoveryTask == nil else { return }
        discoveryState = .searching
        discoveryTask = Task { [weak self, discovery, clock] in
            for await event in discovery.browse() {
                guard let self, !Task.isCancelled else { return }
                switch event {
                case .results(let computers):
                    self.found = computers
                    self.learnFromNearby()
                case .permissionDenied:
                    self.found = []
                    self.discoveryState = .denied
                    self.discoveryTask = nil
                    return
                }
            }
            // Browsing stopped by itself (the network went away, or the system dropped it while the
            // app was in the background). Look again in a moment; until then this task still counts
            // as the search, so nothing starts a second one.
            try? await clock.sleep(for: .seconds(2))
            guard let self, !Task.isCancelled else { return }
            self.discoveryTask = nil
            self.startDiscovery()
        }
    }

    /// A return from Settings may mean local network access is now allowed. A running search is
    /// left alone. A denial never retries on its own.
    public func resumeDiscovery() {
        startDiscovery()
    }

    /// Looks again from scratch (pull to refresh). Returns once the first answers have had a moment
    /// to arrive, so the refresh indicator means something.
    public func refreshDiscovery() async {
        stopDiscovery()
        startDiscovery()
        try? await clock.sleep(for: .seconds(1.5))
    }

    /// What the Macs nearby say about saved computers. The machine at a computer's address speaks
    /// for it over one that only goes by its name; the repository decides what either may change. Only the
    /// one at its address says what it is called.
    private func learnFromNearby() {
        for index in records.indices {
            let keys = records[index].matchKeys
            let matches = found.filter { !$0.matchKeys.isDisjoint(with: keys) }
            let atItsAddress = matches.filter { match in
                match.matchKeys.contains { key in
                    if case .address = key { keys.contains(key) } else { false }
                }
            }
            let (match, isAtItsAddress) = atItsAddress.isEmpty ? (Self.only(matches), false) : (Self.only(atItsAddress), true)
            if isAtItsAddress, let name = match?.advertisedName {
                repository.learnName(name, id: records[index].id)
                records[index].advertisedName = name
            }
            guard let seen = match?.kind else { continue }
            let kind = repository.learnKind(seen, id: records[index].id, atItsAddress: isAtItsAddress)
            if kind != records[index].kind { records[index].kind = kind }
        }
    }

    /// The one machine of `matches`; none when several could be the computer.
    private static func only(_ matches: [DiscoveredComputer]) -> DiscoveredComputer? {
        matches.count == 1 ? matches.first : nil
    }

    public func stopDiscovery() {
        discoveryTask?.cancel()
        discoveryTask = nil
        found = []
        discoveryState = .idle
    }
}

/// What ties a saved computer to a machine found on the network. A Mac saved under its Tailscale or
/// VPN name ("studio-mac", "studio-mac.tailnet.ts.net") is advertised here as "Studio-Mac.local",
/// so besides the address, names count, compared without case, accents, spaces or punctuation.
/// A Mac that gave its own name when last connected (the one it also advertises) is known by that
/// alone; otherwise by what it was saved as and the first label of its host name. The port must
/// match too: two VNC services on one machine are two computers. Never used to look up secrets,
/// and an address found by name alone has to prove that it is the computer (``ConnectionRoute``).
enum DiscoveryMatchKey: Hashable {
    case address(host: String, port: UInt16)
    case machine(name: String, port: UInt16)

    /// `ownName` is the name the machine gave for itself; when it has one, `names` and the host
    /// name's label are not used, since another machine may share them.
    static func keys(host: String, port: UInt16, ownName: String? = nil, names: [String]) -> Set<DiscoveryMatchKey> {
        var host = host.lowercased()
        if host.hasSuffix(".") { host.removeLast() }
        var keys: Set<DiscoveryMatchKey> = [.address(host: host, port: port)]
        if let own = ownName.flatMap(machineName) {
            keys.insert(.machine(name: own, port: port))
            return keys
        }
        if let label = machineLabel(ofHost: host) { keys.insert(.machine(name: label, port: port)) }
        for name in names.compactMap(machineName) { keys.insert(.machine(name: name, port: port)) }
        return keys
    }

    /// "studiomac" for "Studio-Mac.local" or "studio-mac.tail1234.ts.net"; nothing
    /// for an IP address, whose first part names no machine.
    private static func machineLabel(ofHost host: String) -> String? {
        let isIPAddress = host.contains(":") || host.allSatisfy { $0.isNumber || $0 == "." }
        guard !isIPAddress, let label = host.split(separator: ".").first else { return nil }
        return machineName(String(label))
    }

    /// "jamiesmacbookpro" for "Jamie’s MacBook Pro" and "jamies-macbook-pro" alike; "renesmac" for
    /// "René’s Mac" in either Unicode form, as for the "Renes-Mac" macOS makes its host name from.
    private static func machineName(_ name: String) -> String? {
        let plain = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        let folded = String(String.UnicodeScalarView(plain.unicodeScalars.filter(CharacterSet.alphanumerics.contains)))
        return folded.isEmpty ? nil : folded
    }
}

extension DiscoveredComputer {
    var matchKeys: Set<DiscoveryMatchKey> { DiscoveryMatchKey.keys(host: host, port: port, names: [name]) }
}

extension ComputerRecord {
    var matchKeys: Set<DiscoveryMatchKey> {
        let endpoint = configuration.endpoint
        // A VNC server's desktop name ("jamie's X desktop (studio:1)") is not what it advertises.
        let ownName = configuration.isKnownVNCServer ? nil : remoteName
        let keys = DiscoveryMatchKey.keys(host: endpoint.host, port: endpoint.port, ownName: ownName, names: [configuration.name])
        guard !configuration.awayHost.isEmpty else { return keys }
        return keys.union(DiscoveryMatchKey.keys(host: configuration.awayHost, port: endpoint.port, ownName: ownName, names: []))
    }
}
