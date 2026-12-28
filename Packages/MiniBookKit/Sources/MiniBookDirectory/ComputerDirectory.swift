// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

public import Foundation

/// A saved computer as Siri, Shortcuts, widgets and controls know it: enough to name it, draw it and
/// connect to it, and no account or password. Its name is the one the library shows, which is the
/// address for a computer that has no name of its own.
public struct ComputerSummary: Sendable, Hashable, Codable, Identifiable {
    public var id: UUID
    public var name: String
    public var lastConnected: Date?
    /// A ``ComputerKind``, kept raw so that a kind added later still decodes in an older reader.
    private var kindRaw: String?
    /// "#7aa2f7", or none for the one its kind has.
    private var colorHex: String?

    public init(id: UUID, name: String, kind: ComputerKind? = nil, color: DesktopColor? = nil, lastConnected: Date? = nil) {
        self.id = id
        self.name = name
        self.kindRaw = kind?.rawValue
        self.colorHex = color?.hex
        self.lastConnected = lastConnected
    }

    public var kind: ComputerKind? { kindRaw.flatMap(ComputerKind.init(rawValue:)) }

    /// The one it was given or told of, or else its kind's. Neutral while that is not known either.
    public var color: DesktopColor { colorHex.flatMap { DesktopColor(hex: $0) } ?? .automatic(for: kind) ?? .neutral }
}

/// The saved computers, in the library's order, and the ways the system looks one up.
public struct ComputerDirectory: Sendable, Hashable, Codable {
    public var computers: [ComputerSummary]

    public init(_ computers: [ComputerSummary] = []) {
        self.computers = computers
    }

    /// The computers with these identifiers, in the order asked for. One that is no longer saved is
    /// left out rather than standing in for another.
    public func computers(for ids: [UUID]) -> [ComputerSummary] {
        let byID = Dictionary(computers.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return ids.compactMap { byID[$0] }
    }

    /// The computers whose name contains `text`, ignoring case and accents; those whose name starts
    /// with it first. Blank text matches none.
    public func computers(matching text: String) -> [ComputerSummary] {
        let needle = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return [] }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        let found = computers.filter { $0.name.range(of: needle, options: options) != nil }
        let leading = found.filter { $0.name.range(of: needle, options: options.union(.anchored)) != nil }
        return leading + found.filter { leading.contains($0) == false }
    }

    /// The computers to offer first: the most recently connected, then the rest in the library's order.
    public var mostRecentFirst: [ComputerSummary] {
        // Swift's sort is stable, so ties keep the library's order.
        computers.sorted { ($0.lastConnected ?? .distantPast) > ($1.lastConnected ?? .distantPast) }
    }
}

extension ComputerDirectory {
    /// Reads a directory written by ``write(to:)``. A missing or unreadable file is an empty
    /// directory: whatever reads it shows that no computers are saved yet.
    public static func read(from url: URL) -> ComputerDirectory {
        guard let data = try? Data(contentsOf: url),
              let directory = try? JSONDecoder().decode(ComputerDirectory.self, from: data) else { return ComputerDirectory() }
        return directory
    }

    /// Replaces the file at `url` in one step, so a reader never sees half of it.
    public func write(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
