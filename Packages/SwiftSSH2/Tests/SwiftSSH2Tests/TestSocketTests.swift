// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation
import SwiftSSH2TestSupport
import Synchronization
import Testing

/// The sockets the SSH tests talk through. Each of their waits ends after 100 ms and is tried again,
/// because on macOS a blocked wait can sleep through the data or the end of the stream it waits for.
@Suite(.timeLimit(.minutes(1)), .closesConnectionsWhenCancelled) struct TestSocketTests {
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
        let reader = Task {
            var collected = Data()
            while collected.count < late.count, let chunk = try await transport.read(upTo: late.count - collected.count) {
                collected.append(chunk)
            }
            return collected
        }
        let retried = try await becomesTrue { transport.timedOutReceives >= 2 }
        try #require(retried, "the read never timed out and tried again")
        try await transport.write(late)
        #expect(try await reader.value == late)

        let before = transport.timedOutReceives
        let waiting = Task { try await transport.read(upTo: 100) }
        let waited = try await becomesTrue { transport.timedOutReceives > before }
        try #require(waited, "the second read never timed out and tried again")
        let start = ContinuousClock.now
        transport.closeNow()
        #expect(try await waiting.value == nil)
        #expect(ContinuousClock.now - start < .seconds(2))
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
        let outcome = Mutex<String?>(nil)
        let otherMayEnd = Mutex(false)
        defer {
            // Ends both scopes whatever happens below, so a failure cannot hang the run.
            otherMayEnd.withLock { $0 = true }
            for transport in opened.withLock({ Array($0.values) }) { transport.closeNow() }
        }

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
        let ended = try await becomesTrue(within: .seconds(5)) { outcome.withLock { $0 } != nil }
        #expect(ended, "the read was still waiting 5 s after its test was cancelled")
        #expect(outcome.withLock { $0 } == "end of stream")
        try await cancelled.value

        let survivor = try #require(opened.withLock { $0["other"] })
        try await survivor.write(Data("ok".utf8))
        var echoed = Data()
        while echoed.count < 2, let chunk = try await survivor.read(upTo: 2 - echoed.count) { echoed.append(chunk) }
        #expect(echoed == Data("ok".utf8))
        otherMayEnd.withLock { $0 = true }
        try await other.value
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

        let start = ContinuousClock.now
        let closed = ClosesConnectionsWhenCancelled.closeCurrentTestsConnections()
        #expect(closed, "the suite's trait is not in effect")
        if !closed { transport.closeNow() }
        #expect(try await reader.value == nil)
        #expect(ContinuousClock.now - start < .seconds(2))

        let fresh = try SocketTransport(port: echo.port)
        defer { fresh.closeNow() }
        try await fresh.write(Data("ok".utf8))
        var echoed = Data()
        while echoed.count < 2, let chunk = try await fresh.read(upTo: 2 - echoed.count) { echoed.append(chunk) }
        #expect(echoed == Data("ok".utf8))
    }
}
