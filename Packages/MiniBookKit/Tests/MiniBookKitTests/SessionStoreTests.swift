// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing
@testable import MiniBookKit

/// Opening and ending sessions from outside the library, as Siri, a widget or a control does.
@MainActor
@Suite struct SessionStoreTests {
    private func store(_ fixture: Fixture) -> SessionStore {
        SessionStore {
            SessionModel.Dependencies(
                ladder: fixture.ladder, secrets: fixture.secrets, pasteboard: fixture.pasteboard,
                clock: fixture.clock, repository: fixture.repository, defaults: fixture.defaults
            )
        }
    }

    @Test func connectingElsewhereEndsTheSessionThatWasOpen() throws {
        let sessions = store(try Fixture())
        let first = ComputerConfiguration(name: "Studio Mac", host: "studio.local")
        let second = ComputerConfiguration(name: "Workstation", host: "workstation.local")
        let earlier = sessions.open(first)
        #expect(sessions.open(first) === earlier, "the open session is brought back")
        let later = sessions.open(second)
        defer { later.disconnect() }
        #expect(earlier.phase == .closed, "a session nobody can see would go on sharing the clipboard")
        #expect(sessions.sessions.map(\.id) == [later.id])
        #expect(sessions.presented === later)
    }

    @Test func disconnectsFromOneComputerOrAll() throws {
        let sessions = store(try Fixture())
        let studio = ComputerConfiguration(name: "Studio Mac", host: "studio.local")
        sessions.open(studio)
        #expect(sessions.disconnect(from: ComputerConfiguration(name: "Other", host: "other.local")).isEmpty)
        #expect(sessions.sessions.count == 1)
        #expect(sessions.disconnect(from: studio) == ["Studio Mac"])
        #expect(sessions.sessions.isEmpty && sessions.presented == nil)
        sessions.open(studio)
        #expect(sessions.disconnect() == ["Studio Mac"])
        #expect(sessions.disconnect().isEmpty)
    }

    /// A computer saved with the address “demo” opens the built-in demo, which has its own identifier.
    @Test func disconnectsFromASavedDemoAddress() throws {
        let sessions = store(try Fixture())
        let saved = ComputerConfiguration(name: "Practice", host: "demo")
        sessions.open(saved)
        #expect(sessions.disconnect(from: saved).count == 1)
        #expect(sessions.sessions.isEmpty)
    }
}
