// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

public import Foundation

extension ComputerRepository {
    /// The saved computers as the system sees them, in the library's order: each by the name the
    /// library shows, which for a computer without one is its address.
    public func directory() throws -> ComputerDirectory {
        // From the stored models, as a record would load the thumbnail from disk too.
        try ComputerDirectory(fetchAll().compactMap { computer in
            computer.configuration.map {
                ComputerSummary(
                    id: $0.id, name: $0.displayName, kind: $0.chosenKind ?? computer.kindRaw.flatMap(ComputerKind.init(rawValue:)),
                    color: $0.chosenColor?.color ?? accent($0.id), lastConnected: computer.lastConnected
                )
            }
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
