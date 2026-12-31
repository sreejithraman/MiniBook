// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

public import Foundation

extension ComputerRepository {
    /// The saved computers as the system sees them, in the library's order: each by the name the
    /// library shows (``ComputerName``).
    public func directory() throws -> ComputerDirectory {
        // From the stored models, as a record would load the thumbnail from disk too.
        let saved = try fetchAll().compactMap { computer in computer.configuration.map { (computer: computer, configuration: $0) } }
        let names = ComputerName.shown(for: saved.map { ($0.configuration, $0.computer.learnedName) })
        return ComputerDirectory(zip(saved, names).map { saved, name in
            let (computer, configuration) = saved
            return ComputerSummary(
                id: configuration.id, name: name,
                kind: configuration.chosenKind ?? computer.kindRaw.flatMap(ComputerKind.init(rawValue:)),
                color: configuration.chosenColor?.color ?? accent(configuration.id), lastConnected: computer.lastConnected
            )
        })
    }
}

/// Keeps a copy of the library's ``ComputerDirectory`` where another process can read it (the
/// widget extension, through an App Group), and says when it changed.
@MainActor
public final class ComputerDirectoryPublisher {
    private let repository: ComputerRepository
    private let fileURL: URL?
    private let onChange: @MainActor (ComputerDirectory) -> Void
    private var published: ComputerDirectory?

    /// `fileURL` `nil` keeps the copy in memory only, as where no App Group is available.
    /// `onChange` is called after each change is written, not for a save that changed nothing the
    /// directory holds (a new thumbnail, say).
    public init(repository: ComputerRepository, fileURL: URL?, onChange: @escaping @MainActor (ComputerDirectory) -> Void) {
        self.repository = repository
        self.fileURL = fileURL
        self.onChange = onChange
        if let fileURL { published = ComputerDirectory.read(from: fileURL) }
    }

    /// Publishes the library as it is now, if that differs from the last copy. A library that could
    /// not be read keeps the last copy.
    public func update() {
        guard let current = try? repository.directory(), current != published else { return }
        if let fileURL {
            do {
                try current.write(to: fileURL)
            } catch {
                // Not published: the next change tries again.
                return
            }
        }
        published = current
        onChange(current)
    }
}
