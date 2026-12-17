// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Synchronization
public import Testing

/// Closes every ``SocketTransport`` a test opened when the test is cancelled, as Swift Testing
/// cancels a test that runs past its time limit.
///
/// A time limit alone does not end a hung test: Swift Testing cancels the test and then waits for it
/// to return. `SSHSession`'s handshake, logins and commands carry on through cancellation by design,
/// so a test stuck in one would still hold up the whole run. Closing the connection underneath fails
/// every call waiting on it, and the test then fails instead of hanging.
public struct ClosesConnectionsWhenCancelled: TestTrait, SuiteTrait, TestScoping {
    public var isRecursive: Bool { true }

    public func provideScope(for test: Test, testCase: Test.Case?, performing function: @Sendable () async throws -> Void) async throws {
        let opened = OpenedConnections()
        try await withTaskCancellationHandler {
            try await OpenedConnections.$current.withValue(opened) {
                try await function()
            }
        } onCancel: {
            opened.closeAll()
        }
    }
}

extension Trait where Self == ClosesConnectionsWhenCancelled {
    /// Closes the connections a test opened when the test is cancelled; see
    /// ``ClosesConnectionsWhenCancelled``.
    public static var closesConnectionsWhenCancelled: Self { Self() }
}

/// The connections opened within one test's scope.
final class OpenedConnections: Sendable {
    @TaskLocal static var current: OpenedConnections?

    private let state = Mutex(State())

    private struct State {
        var transports: [SocketTransport] = []
        var isClosed = false
    }

    /// Keeps `transport` to close later, or closes it now if the test has already been cancelled.
    func add(_ transport: SocketTransport) {
        let tooLate: Bool = state.withLock { state in
            if !state.isClosed { state.transports.append(transport) }
            return state.isClosed
        }
        if tooLate { transport.closeNow() }
    }

    func closeAll() {
        let transports: [SocketTransport] = state.withLock { state in
            state.isClosed = true
            defer { state.transports = [] }
            return state.transports
        }
        for transport in transports { transport.closeNow() }
    }
}
