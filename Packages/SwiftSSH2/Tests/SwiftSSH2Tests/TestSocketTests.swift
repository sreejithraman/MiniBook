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
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        try #require(descriptor >= 0)
        defer { close(descriptor) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = echo.port.bigEndian
        address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        try #require(connected == 0)
        var bound = timeval(tv_sec: 0, tv_usec: 100_000)
        try #require(setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &bound, socklen_t(MemoryLayout<timeval>.size)) == 0)

        var byte: UInt8 = 0
        let start = ContinuousClock.now
        let timedOut = recv(descriptor, &byte, 1, 0)
        let error = errno
        #expect(timedOut == -1)
        #expect(error == EAGAIN)
        #expect(ContinuousClock.now - start < .seconds(2))

        /// Receives one byte, through as many timeouts as the echo takes to arrive.
        func receive() -> Int {
            let deadline = ContinuousClock.now + .seconds(10)
            while true {
                let count = recv(descriptor, &byte, 1, 0)
                guard count < 0, errno == EAGAIN, ContinuousClock.now < deadline else { return count }
            }
        }
        // Data and the end of the stream still come through as before.
        byte = 7
        let sent = send(descriptor, &byte, 1, 0)
        #expect(sent == 1)
        byte = 0
        let echoed = receive()
        #expect(echoed == 1)
        #expect(byte == 7)
        #expect(shutdown(descriptor, SHUT_WR) == 0)
        let ended = receive()
        #expect(ended == 0)
    }

    /// A read waits through any number of its timeouts and still gets the data; closing the
    /// transport ends a waiting read at once, and later writes fail.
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
        // Several of the read's 100 ms timeouts pass with nothing to read.
        try await Task.sleep(for: .milliseconds(350))
        try await transport.write(late)
        #expect(try await reader.value == late)

        let waiting = Task { try await transport.read(upTo: 100) }
        try await Task.sleep(for: .milliseconds(150))
        let start = ContinuousClock.now
        transport.closeNow()
        #expect(try await waiting.value == nil)
        #expect(ContinuousClock.now - start < .seconds(2))
        await #expect(throws: TestFailure.self) { try await transport.write(Data("too late".utf8)) }
    }

    /// A time limit cancels a hung test and then waits for it to return, and an `SSHSession`
    /// exchange carries on through cancellation. So the trait closes a test's connections when it is
    /// cancelled, and whatever waits on them ends.
    @Test func cancellingATestClosesItsConnections() async throws {
        let echo = try EchoServer()
        defer { withExtendedLifetime(echo) {} }
        let test = try #require(Test.current)
        let testCase = Test.Case.current
        let trait: ClosesConnectionsWhenCancelled = .closesConnectionsWhenCancelled
        let opened = Mutex<SocketTransport?>(nil)
        let outcome = Mutex<String?>(nil)
        let scoped = Task {
            try await trait.provideScope(for: test, testCase: testCase) {
                let transport = try SocketTransport(port: echo.port)
                opened.withLock { $0 = transport }
                // Nothing is sent, so nothing comes back: the read waits until the connection closes.
                let read = try await transport.read(upTo: 1)
                outcome.withLock { $0 = read == nil ? "end of stream" : "data" }
            }
        }
        try await Task.sleep(for: .milliseconds(200))
        scoped.cancel()
        let deadline = ContinuousClock.now + .seconds(5)
        while outcome.withLock({ $0 }) == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(outcome.withLock { $0 } == "end of stream", "the read was still waiting 5 s after its test was cancelled")
        // Ends the read whatever happened above, so a failure here cannot hang the run.
        opened.withLock { $0 }?.closeNow()
        try await scoped.value
    }
}
