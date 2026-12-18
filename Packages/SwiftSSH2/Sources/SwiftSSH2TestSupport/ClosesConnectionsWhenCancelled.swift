// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import SwiftSSH2
import Synchronization
public import Testing

/// Ends every `SSHSession` and ``SocketTransport`` a test opened when the test is cancelled, as Swift
/// Testing cancels a test that runs past its time limit, and again when the test ends.
///
/// A time limit alone does not end a hung test: Swift Testing cancels the test and then waits for it
/// to return. Some single exchanges with a connected `SSHSession` carry on through cancellation by
/// design (a login, opening a channel or SFTP, one SFTP request), so a test stuck in one would still
/// hold up the whole run. Aborting the session fails every call waiting on it, and the test then
/// fails instead of hanging.
///
/// The trait finds a session however it is connected (through `SSHConnection`, a dedicated
/// file-transfer connection or a tunnel), but only from the test's own task or a task that inherits
/// its task-local values: not from a detached task.
public struct ClosesConnectionsWhenCancelled: TestTrait, SuiteTrait, TestScoping {
    public var isRecursive: Bool { true }

    public func provideScope(for test: Test, testCase: Test.Case?, performing function: @Sendable () async throws -> Void) async throws {
        let opened = OpenedConnections()
        // A test that returns without disconnecting would otherwise leave a read retrying for ever.
        defer { opened.closeAll(andLater: true) }
        try await withTaskCancellationHandler {
            try await OpenedConnections.$current.withValue(opened) {
                try await SSHSession.$connecting.withValue({ opened.add($0) }) {
                    try await function()
                }
            }
        } onCancel: {
            opened.closeAll(andLater: true)
        }
    }

    /// How many SSH sessions the trait holds for the current test that still exist, or `nil` if the
    /// trait is not in effect for this test.
    public static var currentTestsSessionCount: Int? {
        OpenedConnections.current?.sessionCount
    }

    /// Ends the current test's sessions and connections now, as its cancellation would; ones it
    /// opens later are left alone. Returns false if the trait is not in effect for this test.
    @discardableResult
    public static func closeCurrentTestsConnections() -> Bool {
        guard let opened = OpenedConnections.current else { return false }
        opened.closeAll(andLater: false)
        return true
    }
}

extension Trait where Self == ClosesConnectionsWhenCancelled {
    /// Ends the sessions and connections a test opened when the test is cancelled; see
    /// ``ClosesConnectionsWhenCancelled``.
    public static var closesConnectionsWhenCancelled: Self { Self() }
}

/// The sessions and connections opened within one test's scope.
final class OpenedConnections: Sendable {
    @TaskLocal static var current: OpenedConnections? = nil

    private let state = Mutex(State())

    private struct State {
        var transports: [SocketTransport] = []
        /// Held weakly, so that the trait does not change when a session is torn down.
        var sessions: [WeakSession] = []
        var isClosed = false
    }

    private struct WeakSession {
        weak var session: SSHSession?
    }

    /// Keeps `transport` to close later, or closes it now if the test has already been cancelled.
    func add(_ transport: SocketTransport) {
        let tooLate: Bool = state.withLock { state in
            if !state.isClosed { state.transports.append(transport) }
            return state.isClosed
        }
        if tooLate { transport.closeNow() }
    }

    /// Keeps `session` to abort later, or aborts it now if the test has already been cancelled.
    func add(_ session: SSHSession) {
        let tooLate: Bool = state.withLock { state in
            if !state.isClosed { state.sessions.append(WeakSession(session: session)) }
            return state.isClosed
        }
        if tooLate { session.abort() }
    }

    var sessionCount: Int {
        state.withLock { state in state.sessions.filter { $0.session != nil }.count }
    }

    /// Aborts the sessions and closes the connections opened so far, and with `andLater`, every one
    /// opened from now on as soon as it is.
    func closeAll(andLater: Bool) {
        let (transports, sessions): ([SocketTransport], [SSHSession]) = state.withLock { state in
            if andLater { state.isClosed = true }
            defer {
                state.transports = []
                state.sessions = []
            }
            return (state.transports, state.sessions.compactMap(\.session))
        }
        for session in sessions { session.abort() }
        for transport in transports { transport.closeNow() }
    }
}
