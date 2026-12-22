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

    @Test func asksBeforeUnsavedWorkIsLost() throws {
        let sessions = store(try Fixture())
        let studio = ComputerConfiguration(name: "Studio Mac", host: "studio.local")
        let other = ComputerConfiguration(name: "Workstation", host: "workstation.local")
        let (window, editor, draft) = (UUID(), UUID(), UUID())
        sessions.setUnsavedWork(true, by: editor, in: window)
        sessions.request(studio)
        #expect(sessions.sessions.isEmpty && sessions.requested == studio, "an editor has changes")
        #expect(!sessions.canOpenRequest(in: window))
        let session = sessions.open(studio)
        defer { sessions.disconnect() }
        #expect(sessions.requested == nil, "the answer was to connect")
        sessions.setUnsavedWork(false, by: editor, in: window)

        sessions.setUnsavedWork(true, by: draft, in: session.id)
        sessions.request(studio)
        #expect(sessions.presented === session && sessions.requested == nil, "it is on screen already, and keeps its text")
        sessions.request(other)
        #expect(sessions.sessions.map(\.id) == [session.id] && sessions.requested == other, "text is not sent yet")
        #expect(!sessions.canOpenRequest(in: window), "the text would go with the session, whichever window asks")
        sessions.setUnsavedWork(false, by: draft, in: session.id)
        #expect(sessions.canOpenRequest(in: window), "the text is gone, so there is nothing to ask")
        sessions.requested = nil
        sessions.request(other)
        #expect(sessions.presented?.computer == other)
    }

    /// iPad: each window of the library has its own editor.
    @Test func aWindowWithNothingToLoseOpensTheSession() throws {
        let sessions = store(try Fixture())
        let (first, second) = (UUID(), UUID())
        let (editor, form, empty) = (UUID(), UUID(), UUID())
        sessions.setUnsavedWork(true, by: editor, in: first)
        sessions.setUnsavedWork(true, by: form, in: first)
        sessions.setUnsavedWork(false, by: empty, in: second)
        sessions.request(ComputerConfiguration(name: "Studio Mac", host: "studio.local"))
        #expect(!sessions.canOpenRequest(in: first) && sessions.canOpenRequest(in: second))
        #expect(sessions.asksAboutRequest(form, in: first) && !sessions.asksAboutRequest(editor, in: first), "only the view on top asks")
        sessions.setUnsavedWork(false, by: form, in: first)
        #expect(sessions.asksAboutRequest(editor, in: first))
        #expect(sessions.holdsUnsavedWork(in: first), "the editor under the form still has changes")

        let session = sessions.open(ComputerConfiguration(name: "Studio Mac", host: "studio.local"))
        defer { sessions.disconnect() }
        let draft = UUID()
        sessions.setUnsavedWork(true, by: draft, in: session.id)
        sessions.request(ComputerConfiguration(name: "Workstation", host: "workstation.local"))
        #expect(sessions.asksAboutRequest(draft, in: session.id) && !sessions.asksAboutRequest(editor, in: first), "its answer would end the session")
        sessions.setUnsavedWork(false, by: draft, in: session.id)
        #expect(sessions.asksAboutRequest(editor, in: first))
    }

    /// The session stays on screen after the computer ends it, saying so.
    @Test func connectingAgainReconnectsASessionThatEnded() async throws {
        let fixture = try Fixture()
        let sessions = store(fixture)
        let session = sessions.open(fixture.computer)
        defer { session.disconnect() }
        try await waitUntil { session.phase == .connected }
        sessions.request(fixture.computer)
        #expect(session.phase == .connected && fixture.backend.attempts == 1, "a live one is only brought back")

        fixture.backend.sessions[0].simulateDisconnect(.remoteClosed(detail: nil))
        try await waitUntil { session.phase == .ended(.remoteClosed(detail: nil)) }
        sessions.request(fixture.computer)
        #expect(sessions.presented === session)
        try await waitUntil { session.phase == .connected }
        #expect(fixture.backend.attempts == 2)
    }

    @Test func disconnectsFromOneComputerOrAll() throws {
        let sessions = store(try Fixture())
        let studio = ComputerConfiguration(name: "Studio Mac", host: "studio.local")
        sessions.open(studio)
        #expect(sessions.disconnect(from: ComputerConfiguration(name: "Other", host: "other.local")) == nil)
        #expect(sessions.sessions.count == 1)
        #expect(sessions.disconnect(from: studio) == "Studio Mac")
        #expect(sessions.sessions.isEmpty && sessions.presented == nil)
        sessions.open(studio)
        #expect(sessions.disconnect() == "Studio Mac")
        #expect(sessions.disconnect() == nil)
    }

    /// A computer saved with the address “demo” opens the built-in demo, which has its own identifier.
    @Test func disconnectsFromASavedDemoAddress() throws {
        let sessions = store(try Fixture())
        let saved = ComputerConfiguration(name: "Practice", host: "demo")
        sessions.open(saved)
        #expect(sessions.disconnect(from: saved) != nil)
        #expect(sessions.sessions.isEmpty)
    }
}
