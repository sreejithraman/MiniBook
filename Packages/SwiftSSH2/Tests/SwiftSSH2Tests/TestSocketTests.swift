// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation
import SwiftSSH2
@testable import SwiftSSH2TestSupport
import Synchronization
import Testing

/// The sockets the SSH tests talk through. Each of their waits ends after 100 ms and is tried again,
/// because on macOS a blocked wait can sleep through the data or the end of the stream it waits for.
@Suite(.timeLimit(.minutes(1)), .closesConnectionsWhenCancelled) struct TestSocketTests {
    /// Like a login, this wait ignores task cancellation and ends only when aborted.
    @Test func aStalledLoginIsAbortedAndReportsATimeout() async throws {
        let gate = AsyncStream<Void>.makeStream()
        defer { gate.continuation.finish() }
        let reply = Task {
            for await _ in gate.stream {}
            throw SSHError.authenticationFailed
        }
        let attempt = Task {
            try await LocalSSHServer.authenticate(until: .now + .milliseconds(10), abort: { gate.continuation.finish() }) {
                _ = try await reply.value
            }
        }
        let result = try #require(await settled(attempt, within: .seconds(5)))
        #expect(throws: SSHError.timedOut) { try result.get() }
    }

    @Test func aRejectedLoginIsNotATimeout() async {
        await #expect(throws: SSHError.authenticationFailed) {
            try await LocalSSHServer.authenticate(until: .now + .seconds(20), abort: {}) {
                throw SSHError.authenticationFailed
            }
        }
    }

    /// `SocketTransport` and `EchoServer` bound their waits with SO_RCVTIMEO and SO_SNDTIMEO and wait
    /// again when one times out. That relies on a receive that times out on a TCP socket failing with
    /// EAGAIN, and not returning 0, which would read as the end of the stream.
    @Test func aReceiveThatTimesOutIsNotTheEndOfTheStream() throws {
        let echo = try EchoServer()
        defer { withExtendedLifetime(echo) {} }
        let descriptor = try connectedSocket(port: echo.port)
        defer { close(descriptor) }

        var byte: UInt8 = 0
        let start = ContinuousClock.now
        var timedOut: Int
        var error: Int32
        repeat {
            timedOut = recv(descriptor, &byte, 1, 0)
            error = errno
        } while timedOut < 0 && error == EINTR
        #expect(timedOut == -1)
        #expect(error == EAGAIN)
        #expect(ContinuousClock.now - start < .seconds(2))

        /// Receives one byte, through as many timeouts as the echo takes to arrive.
        func receive() -> Int {
            let deadline = ContinuousClock.now + .seconds(10)
            while true {
                let count = recv(descriptor, &byte, 1, 0)
                guard count < 0, isWorthRetrying(errno), ContinuousClock.now < deadline else { return count }
            }
        }
        // Data and the end of the stream still come through as before.
        let sent = withUnsafeBytes(of: UInt8(7)) { sendAll($0, to: descriptor) }
        #expect(sent == .sent)
        let echoed = receive()
        #expect(echoed == 1)
        #expect(byte == 7)
        #expect(shutdown(descriptor, SHUT_WR) == 0)
        let ended = receive()
        #expect(ended == 0)
    }

    /// A read waits through its timeouts and still gets the data; closing the transport ends a
    /// waiting read at once, and later writes fail.
    @Test func aTransportWaitsThroughItsTimeoutsAndStopsWhenClosed() async throws {
        let echo = try EchoServer()
        defer { withExtendedLifetime(echo) {} }
        let transport = try SocketTransport(port: echo.port)
        defer { transport.closeNow() }
        let late = Data("late".utf8)
        let reader = Task { try await receiveAll(late.count, from: transport) }
        let retried = try await becomesTrue { transport.timedOutReceives >= 2 }
        try #require(retried, "the read never timed out and tried again")
        try await transport.write(late)
        guard let read = await settled(reader, within: .seconds(10)) else {
            Issue.record("the read did not get the data within 10 s")
            return
        }
        #expect(try read.get() == late)

        let before = transport.timedOutReceives
        let waiting = Task { try await transport.read(upTo: 100) }
        let waited = try await becomesTrue { transport.timedOutReceives > before }
        try #require(waited, "the second read never timed out and tried again")
        transport.closeNow()
        guard let ended = await settled(waiting, within: .seconds(2)) else {
            Issue.record("a read was still waiting 2 s after its transport was closed")
            return
        }
        #expect(try ended.get() == nil)
        await #expect(throws: TestFailure.self) { try await transport.write(Data("too late".utf8)) }
    }

    /// A time limit cancels a hung test and then waits for it to return. So the trait closes the
    /// connections of a test that is cancelled, and whatever waits on them ends; another test's
    /// connections, in a scope of their own, carry on.
    @Test func cancellingATestClosesItsConnectionsAndNoOneElses() async throws {
        let echo = try EchoServer()
        defer { withExtendedLifetime(echo) {} }
        let test = try #require(Test.current)
        let testCase = Test.Case.current
        let trait: ClosesConnectionsWhenCancelled = .closesConnectionsWhenCancelled
        let opened = Mutex<[String: SocketTransport]>([:])
        let otherMayEnd = Mutex(false)
        defer {
            // Ends both scopes whatever happens below, without relying on the trait, so a failure
            // cannot leave anything waiting.
            otherMayEnd.withLock { $0 = true }
            for transport in opened.withLock({ Array($0.values) }) { transport.closeNow() }
        }

        let outcome = Mutex<String?>(nil)
        let cancelled = Task {
            try await trait.provideScope(for: test, testCase: testCase) {
                let transport = try SocketTransport(port: echo.port)
                opened.withLock { $0["cancelled"] = transport }
                // Nothing is sent, so nothing comes back: the read waits until the connection closes.
                let read = try await transport.read(upTo: 1)
                outcome.withLock { $0 = read == nil ? "end of stream" : "data" }
            }
        }
        let other = Task {
            try await trait.provideScope(for: test, testCase: testCase) {
                let transport = try SocketTransport(port: echo.port)
                opened.withLock { $0["other"] = transport }
                while !otherMayEnd.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(10)) }
            }
        }

        let waiting = try await becomesTrue {
            (opened.withLock { $0["cancelled"] }?.timedOutReceives ?? 0) >= 1 && opened.withLock { $0["other"] } != nil
        }
        try #require(waiting, "the read never started waiting")
        cancelled.cancel()
        guard let ended = await settled(cancelled, within: .seconds(5)) else {
            Issue.record("the read was still waiting 5 s after its test was cancelled")
            return
        }
        try ended.get()
        #expect(outcome.withLock { $0 } == "end of stream")

        let survivor = try #require(opened.withLock { $0["other"] })
        try await survivor.write(Data("ok".utf8))
        let echoed = Task { try await receiveAll(2, from: survivor) }
        guard let back = await settled(echoed, within: .seconds(10)) else {
            Issue.record("the other test's connection did not echo within 10 s")
            return
        }
        #expect(try back.get() == Data("ok".utf8))
        otherMayEnd.withLock { $0 = true }
        guard let otherEnded = await settled(other, within: .seconds(5)) else {
            Issue.record("the other test's scope did not end")
            return
        }
        try otherEnded.get()
    }

    /// The suite's own trait, found by Swift Testing, holds this test's connections: ending them
    /// ends a read on them, and a connection opened afterwards works.
    @Test func theSuitesTraitHoldsThisTestsConnections() async throws {
        let echo = try EchoServer()
        defer { withExtendedLifetime(echo) {} }
        let transport = try SocketTransport(port: echo.port)
        defer { transport.closeNow() }
        let reader = Task { try await transport.read(upTo: 1) }
        let waiting = try await becomesTrue { transport.timedOutReceives >= 1 }
        try #require(waiting, "the read never started waiting")

        #expect(ClosesConnectionsWhenCancelled.closeCurrentTestsConnections(), "the suite's trait is not in effect")
        guard let ended = await settled(reader, within: .seconds(2)) else {
            Issue.record("a read was still waiting 2 s after the test's connections were closed")
            return
        }
        #expect(try ended.get() == nil)

        let fresh = try SocketTransport(port: echo.port)
        defer { fresh.closeNow() }
        try await fresh.write(Data("ok".utf8))
        let echoed = Task { try await receiveAll(2, from: fresh) }
        guard let back = await settled(echoed, within: .seconds(10)) else {
            Issue.record("a connection opened afterwards did not echo within 10 s")
            return
        }
        #expect(try back.get() == Data("ok".utf8))
    }
}

/// Reads `count` bytes from `transport`, or fewer if it ends first.
private func receiveAll(_ count: Int, from transport: SocketTransport) async throws -> Data {
    var collected = Data()
    while collected.count < count, let chunk = try await transport.read(upTo: count - collected.count) {
        collected.append(chunk)
    }
    return collected
}
