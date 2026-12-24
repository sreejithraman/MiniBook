// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import SwiftData
import Testing
@testable import MiniBookKit

/// The saved computers, opened by a query from Siri before the app, or by the app.
@MainActor
@Suite struct ComputerStoreTests {
    private struct Locked: Error {}

    @Test func theAppUsesTheStoreAQueryOpened() throws {
        var opened = 0
        let store = ComputerStore {
            opened += 1
            return try ComputerRepository.makeContainer(inMemory: true)
        }
        #expect(opened == 0, "nothing is read until someone asks")
        let asked = try store.repository()
        #expect(try asked.directory().computers.isEmpty)
        let environment = AppEnvironment.live(pasteboard: InMemoryPasteboard(), store: store)
        #expect(environment.repository === asked, "a second store would miss what the first one saves")
        #expect(opened == 1)
    }

    /// As before the device is first unlocked after a restart.
    @Test func aStoreThatCannotBeOpenedIsTriedAgain() throws {
        var isLocked = true
        let store = ComputerStore {
            if isLocked { throw Locked() }
            return try ComputerRepository.makeContainer(inMemory: true)
        }
        #expect(throws: Locked.self) { try store.repository() }
        isLocked = false
        let repository = try store.repository()
        #expect(AppEnvironment.live(pasteboard: InMemoryPasteboard(), store: store).repository === repository)
    }

    @Test func theAppOpensWithoutItsStore() {
        let environment = AppEnvironment.live(pasteboard: InMemoryPasteboard(), store: ComputerStore { throw Locked() })
        #expect(!environment.repository.isPersistent && environment.repository.records().isEmpty)
    }
}
