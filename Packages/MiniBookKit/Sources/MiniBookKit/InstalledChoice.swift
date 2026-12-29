// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

import Observation

/// A choice the system keeps and changes slowly, one change at a time, such as the app's icon.
@MainActor
@Observable
public final class InstalledChoice<Choice: Sendable & Equatable> {
    /// The choice to show: the one made last, or the installed one once a change has failed.
    public private(set) var current: Choice
    /// Why the last change failed, until it has been read.
    public var problem: String?
    @ObservationIgnored private var isChanging = false
    @ObservationIgnored private let installed: @MainActor () -> Choice
    @ObservationIgnored private let install: @MainActor (Choice) async throws -> Void

    /// `installed` says what the system has now, and `install` asks it for another.
    public init(installed: @escaping @MainActor () -> Choice, install: @escaping @MainActor (Choice) async throws -> Void) {
        self.installed = installed
        self.install = install
        current = installed()
    }

    /// Shows the choice at once. A choice made while the system is still busy follows, and the last one stays.
    public func choose(_ new: Choice) {
        current = new
        guard !isChanging else { return }
        isChanging = true
        Task { await settle() }
    }

    private func settle() async {
        defer { isChanging = false }
        var last = installed()
        while current != last {
            let next = current
            do {
                try await install(next)
                last = next
            } catch where current == next {
                current = installed()
                problem = error.localizedDescription
                return
            } catch {
                // A later choice replaced the one that failed.
                last = installed()
            }
        }
    }
}
