// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Darwin
public import Foundation
public import SwiftSSH2
import Synchronization
import Testing

public struct TestFailure: Error, CustomStringConvertible {
    public var description: String
    public init(_ description: String) { self.description = description }
}

@discardableResult
public func runTool(_ path: String, _ arguments: [String]) throws -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = arguments
    let output = Pipe()
    process.standardOutput = output
    process.standardError = output
    try process.run()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    let text = String(decoding: data, as: UTF8.self)
    guard process.terminationStatus == 0 else { throw TestFailure("\(path) \(arguments.joined(separator: " ")) failed: \(text)") }
    return text
}

/// A port nothing is listening on, for a moment at least.
public func freePort() -> UInt16 {
    let descriptor = socket(AF_INET, SOCK_STREAM, 0)
    defer { close(descriptor) }
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
    _ = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
    _ = withUnsafeMutablePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(descriptor, $0, &length) } }
    return UInt16(bigEndian: address.sin_port)
}

/// How long, in milliseconds, any one wait on a test socket lasts before it looks again.
///
/// On GitHub's macOS 27 runners a thread blocked on a socket sometimes sleeps through what should
/// wake it: the data or the end of the stream is there, the descriptor polls readable, and the wait
/// goes on (see `minibook_vnc_connect` in CLibVNCClient). So every wait here ends after this long and
/// is tried again, and a missed wakeup costs at most this much. A receive or send that times out
/// fails with EAGAIN, never returns 0, so it is not taken for the end of the stream.
let waitSliceMilliseconds: Int32 = 100

/// Gives every blocking receive and send on `descriptor` a timeout of ``waitSliceMilliseconds``.
func boundWaits(on descriptor: Int32) throws {
    var slice = timeval(tv_sec: 0, tv_usec: waitSliceMilliseconds * 1000)
    for option in [SO_RCVTIMEO, SO_SNDTIMEO] {
        guard setsockopt(descriptor, SOL_SOCKET, option, &slice, socklen_t(MemoryLayout<timeval>.size)) == 0 else {
            throw TestFailure("setsockopt: \(String(cString: strerror(errno)))")
        }
    }
}

/// Whether a failed receive or send should simply be tried again: it timed out (see
/// ``waitSliceMilliseconds``) or a signal interrupted it.
public func isWorthRetrying(_ code: Int32) -> Bool {
    code == EAGAIN || code == EINTR
}

/// A TCP socket connected to `host:port`, on which every receive and send times out after
/// ``waitSliceMilliseconds``. The connect itself runs without blocking and is waited for in slices,
/// as a blocked `connect` or `poll` could sleep through its wakeup too; it gives up after `timeout`.
public func connectedSocket(host: String = "127.0.0.1", port: UInt16, timeout: Duration = .seconds(10)) throws -> Int32 {
    let descriptor = socket(AF_INET, SOCK_STREAM, 0)
    guard descriptor >= 0 else { throw TestFailure("socket: \(String(cString: strerror(errno)))") }
    do {
        var one: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        try boundWaits(on: descriptor)
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr = in_addr(s_addr: inet_addr(host))
        try connect(descriptor, to: address, within: timeout)
    } catch {
        close(descriptor)
        throw TestFailure("connect to port \(port) failed: \(error)")
    }
    return descriptor
}

private func connect(_ descriptor: Int32, to address: sockaddr_in, within timeout: Duration) throws {
    let flags = fcntl(descriptor, F_GETFL)
    guard flags >= 0, fcntl(descriptor, F_SETFL, flags | O_NONBLOCK) == 0 else {
        throw TestFailure("fcntl: \(String(cString: strerror(errno)))")
    }
    var address = address
    let started = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
    }
    if started != 0 {
        let code = errno
        guard code == EINPROGRESS || code == EINTR else { throw TestFailure(String(cString: strerror(code))) }
        let deadline = ContinuousClock.now + timeout
        while true {
            var entry = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
            if poll(&entry, 1, waitSliceMilliseconds) > 0 { break }
            guard ContinuousClock.now < deadline else { throw TestFailure("timed out after \(timeout)") }
        }
        var failure: Int32 = 0
        var length = socklen_t(MemoryLayout<Int32>.size)
        guard getsockopt(descriptor, SOL_SOCKET, SO_ERROR, &failure, &length) == 0 else {
            throw TestFailure("getsockopt: \(String(cString: strerror(errno)))")
        }
        guard failure == 0 else { throw TestFailure(String(cString: strerror(failure))) }
    }
    guard fcntl(descriptor, F_SETFL, flags) == 0 else { throw TestFailure("fcntl: \(String(cString: strerror(errno)))") }
}

/// What came of ``sendAll(_:to:unless:)``.
public enum SendOutcome: Equatable, Sendable {
    case sent
    /// `isClosed` said to stop before everything was sent.
    case closed
    /// `send` failed with this error.
    case failed(Int32)
}

/// Sends all of `bytes` on a socket whose sends time out (see ``waitSliceMilliseconds``), through
/// partial sends, timeouts and interruptions. `isClosed` is asked before each attempt, so a send to
/// a connection that has been closed stops instead of reaching a descriptor that may have been reused.
public func sendAll(_ bytes: UnsafeRawBufferPointer, to descriptor: Int32, unless isClosed: () -> Bool = { false }) -> SendOutcome {
    var offset = 0
    while offset < bytes.count {
        if isClosed() { return .closed }
        let sent = send(descriptor, bytes.baseAddress! + offset, bytes.count - offset, 0)
        if sent > 0 {
            offset += sent
            continue
        }
        let code = errno
        if sent < 0, isWorthRetrying(code) { continue }
        return .failed(code)
    }
    return .sent
}

/// Whether `condition` holds within `limit`, looked at every 10 ms.
public func becomesTrue(within limit: Duration = .seconds(10), _ condition: () -> Bool) async throws -> Bool {
    let deadline = ContinuousClock.now + limit
    while !condition() {
        guard ContinuousClock.now < deadline else { return false }
        try await Task.sleep(for: .milliseconds(10))
    }
    return true
}

/// What `task` came to, if it finishes within `limit`; `nil`, without waiting any longer, if it does
/// not, and the task runs on. A test of something that could hang awaits its work through this, so
/// that it fails rather than hangs when what it tests is broken.
public func settled<Value: Sendable>(_ task: Task<Value, any Error>, within limit: Duration) async -> Result<Value, any Error>? {
    await withCheckedContinuation { (continuation: CheckedContinuation<Result<Value, any Error>?, Never>) in
        let once = Mutex<CheckedContinuation<Result<Value, any Error>?, Never>?>(continuation)
        @Sendable func finish(_ result: Result<Value, any Error>?) {
            once.withLock { pending in
                pending?.resume(returning: result)
                pending = nil
            }
        }
        Task { finish(await task.result) }
        Task {
            try? await Task.sleep(for: limit)
            finish(nil)
        }
    }
}

/// A TCP connection as an `SSHTransport`, on blocking sockets driven from a dispatch queue. Every
/// wait is bounded by ``waitSliceMilliseconds`` and then retried.
public final class SocketTransport: SSHTransport, @unchecked Sendable {
    private let descriptor: Int32
    private let readQueue = DispatchQueue(label: "test.socket.read")
    private let writeQueue = DispatchQueue(label: "test.socket.write")
    private let lock = NSLock()
    private var isClosed = false
    private var receiveTimeouts = 0

    /// Connects, giving up after `timeout`.
    public init(host: String = "127.0.0.1", port: UInt16, timeout: Duration = .seconds(10)) throws {
        descriptor = try connectedSocket(host: host, port: port, timeout: timeout)
        OpenedConnections.current?.add(self)
    }

    private var closed: Bool { lock.withLock { isClosed } }

    /// How many of this transport's receives have timed out and been tried again: for a test that
    /// needs to know a read really waited.
    public var timedOutReceives: Int { lock.withLock { receiveTimeouts } }

    public func read(upTo maxLength: Int) async throws -> Data? {
        try await withCheckedThrowingContinuation { continuation in
            readQueue.async { [self] in
                var buffer = [UInt8](repeating: 0, count: maxLength)
                // Once closed, the descriptor is not read again: its number may soon be another socket's.
                while !closed {
                    let count = recv(descriptor, &buffer, maxLength, 0)
                    if count > 0 {
                        continuation.resume(returning: Data(buffer[0..<count]))
                        return
                    }
                    if count == 0 { break }
                    let code = errno
                    if code == EAGAIN { lock.withLock { receiveTimeouts += 1 } }
                    if isWorthRetrying(code) { continue }
                    continuation.resume(throwing: TestFailure("recv: \(String(cString: strerror(code)))"))
                    return
                }
                continuation.resume(returning: nil)
            }
        }
    }

    public func write(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            writeQueue.async { [self] in
                switch data.withUnsafeBytes({ sendAll($0, to: descriptor, unless: { self.closed }) }) {
                case .sent:
                    continuation.resume()
                case .closed:
                    continuation.resume(throwing: TestFailure("send: the connection is closed"))
                case .failed(let code):
                    continuation.resume(throwing: TestFailure("send: \(String(cString: strerror(code)))"))
                }
            }
        }
    }

    public func close() async {
        closeNow()
    }

    /// Drops the connection abruptly, as a lost network would.
    ///
    /// The shutdown ends both sides' waits at once. The descriptor itself is closed only after any
    /// read or write still running has seen that it is closed, so none of them can reach a new
    /// socket that reuses its number.
    public func closeNow() {
        let shouldClose: Bool = lock.withLock {
            defer { isClosed = true }
            return !isClosed
        }
        guard shouldClose else { return }
        shutdown(descriptor, SHUT_RDWR)
        readQueue.async { [writeQueue, descriptor] in
            writeQueue.async { _ = Darwin.close(descriptor) }
        }
    }
}

/// A private OpenSSH server on a loopback port, running as the current user with its own host key
/// and authorized keys. Only public-key logins work without root, which is what it is used for; it can
/// also ask a question, but not take an answer.
public final class LocalSSHServer: @unchecked Sendable {
    public let directory: URL
    public let port: UInt16
    public let username = NSUserName()
    private let process = Process()
    /// Held open for as long as this process lives; the server's keeper exits when it closes.
    private let lifeline = Pipe()

    /// Private keys by name: "ed25519", "ecdsa", "rsa", "ed25519-passphrase" (passphrase "open sesame"),
    /// and "stranger", which is not authorized.
    public private(set) var keys: [String: Data] = [:]
    public private(set) var hostFingerprint = ""

    /// Set `sftpNeverAnswers` for a server whose SFTP subsystem starts, takes what it is sent and
    /// never replies, as a stalled file server would; ``sftpStarted`` then says when a client has
    /// reached it. With `asksQuestions` it takes no key, and asks for a password as a question of its own.
    public init(sftpNeverAnswers: Bool = false, asksQuestions: Bool = false) throws {
        directory = FileManager.default.temporaryDirectory.appending(path: "swiftssh2-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        port = freePort()

        func path(_ name: String) -> String { directory.appending(path: name).path }
        try runTool("/usr/bin/ssh-keygen", ["-q", "-t", "ed25519", "-N", "", "-f", path("host")])
        // "256 SHA256:… comment (ED25519)"
        hostFingerprint = try runTool("/usr/bin/ssh-keygen", ["-lf", path("host.pub")]).split(separator: " ")[1].description

        var authorized = ""
        for (name, arguments, passphrase) in [
            ("ed25519", ["-t", "ed25519"], ""),
            ("ecdsa", ["-t", "ecdsa", "-b", "256"], ""),
            ("rsa", ["-t", "rsa", "-b", "3072"], ""),
            ("ed25519-passphrase", ["-t", "ed25519"], "open sesame"),
            ("stranger", ["-t", "ed25519"], ""),
        ] {
            try runTool("/usr/bin/ssh-keygen", ["-q"] + arguments + ["-N", passphrase, "-f", path(name)])
            keys[name] = try Data(contentsOf: URL(fileURLWithPath: path(name)))
            if name != "stranger" {
                authorized += try String(contentsOfFile: path(name + ".pub"), encoding: .utf8)
            }
        }
        try authorized.write(toFile: path("authorized_keys"), atomically: true, encoding: .utf8)

        // sshd runs a subsystem with the user's shell; the stalled one marks that it started, then
        // reads until the channel closes.
        let sftp = sftpNeverAnswers
            ? "/usr/bin/touch '\(path("sftp-started"))'; exec /bin/cat > /dev/null"
            : "/usr/libexec/sftp-server -u 022"
        let configuration = """
        Port \(port)
        ListenAddress 127.0.0.1
        HostKey \(path("host"))
        PidFile \(path("sshd.pid"))
        AuthorizedKeysFile \(path("authorized_keys"))
        StrictModes no
        UsePAM \(asksQuestions ? "yes" : "no")
        PasswordAuthentication no
        KbdInteractiveAuthentication \(asksQuestions ? "yes" : "no")
        PubkeyAuthentication \(asksQuestions ? "no" : "yes")
        AllowTcpForwarding yes
        # File-mode assertions need a known mask even when the test runner uses 077.
        Subsystem sftp \(sftp)
        LogLevel DEBUG1
        # Tests fail logins on purpose, all from 127.0.0.1. OpenSSH 9.8 and later then refuse the
        # address for a while once its failures add up to 15 s of penalty (four failed logins),
        # closing new connections before the banner, and past ten connections not yet logged in
        # drop some at random; tests on a slow machine get there.
        PerSourcePenalties no
        MaxStartups 100
        """
        try configuration.write(toFile: path("sshd_config"), atomically: true, encoding: .utf8)

        // Tests keep one server for the whole run in a static, which is never deinitialised, so the
        // server must not depend on being stopped: a small shell runs it and waits on a pipe that
        // closes when this process ends, however it ends, then stops the server and clears up.
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [
            "-c",
            #"/usr/sbin/sshd -D -e -f "$1/sshd_config" & server=$!; cat > /dev/null; kill "$server" 2>/dev/null; wait "$server" 2>/dev/null; rm -rf "$1""#,
            "sshd-keeper", directory.path,
        ]
        process.standardInput = lifeline
        process.standardOutput = FileHandle.nullDevice
        process.standardError = try FileHandle(forWritingTo: {
            FileManager.default.createFile(atPath: path("sshd.log"), contents: nil)
            return URL(fileURLWithPath: path("sshd.log"))
        }())
        try process.run()

        for _ in 0..<100 {
            if let probe = try? SocketTransport(port: port) {
                probe.closeNow()
                return
            }
            usleep(50_000)
        }
        let log = (try? String(contentsOfFile: path("sshd.log"), encoding: .utf8)) ?? ""
        throw TestFailure("sshd did not start: \(log)")
    }

    deinit {
        stop()
        try? FileManager.default.removeItem(at: directory)
    }

    /// Whether a client has reached the SFTP subsystem of a server made with `sftpNeverAnswers`.
    public var sftpStarted: Bool {
        FileManager.default.fileExists(atPath: directory.appending(path: "sftp-started").path)
    }

    public func stop() {
        try? lifeline.fileHandleForWriting.close()
        // Not `waitUntilExit()`: on a busy Mac it can sleep through the exit, for good.
        let deadline = ContinuousClock.now + .seconds(10)
        while !hasExited, ContinuousClock.now < deadline { usleep(5_000) }
    }

    /// Asked of the system, as `isRunning` waits for the same news as `waitUntilExit()`.
    private var hasExited: Bool {
        let keeper = process.processIdentifier
        guard keeper > 0 else { return true }
        var info = siginfo_t()
        // An error is that the exit has been collected.
        return waitid(P_PID, id_t(keeper), &info, WEXITED | WNOHANG | WNOWAIT) != 0 || info.si_pid == keeper
    }

    /// A connected session, not logged in.
    public func connect() async throws -> SSHSession {
        try await connect(logIn: false)
    }

    /// A connected session, logged in with the ed25519 key.
    public func login() async throws -> SSHSession {
        try await connect(logIn: true)
    }

    /// On GitHub's runners the first connection can wait two minutes for a banner. A login
    /// has also taken that long to fail. Give setup one deadline per connection, leaving time
    /// for a fresh connection without repeating a rejected login or any of the test's work.
    private func connect(logIn: Bool) async throws -> SSHSession {
        var attempt = 1
        while true {
            try Task.checkCancellation()
            let deadline = ContinuousClock.now + .seconds(20)
            var stage = "handshake"
            do {
                let transport = try SocketTransport(port: port)
                let session = try await SSHSession.connect(over: transport, timeout: deadline - .now)
                if logIn {
                    stage = "login"
                    try await Self.authenticate(until: deadline, abort: { session.abort() }) { [self] in
                        try await session.authenticate(username: username, with: .privateKey(keys["ed25519"]!, passphrase: nil))
                    }
                }
                return session
            } catch let error as SSHError where attempt < 3 {
                try Task.checkCancellation()
                switch error {
                case .timedOut, .handshakeFailed:
                    let log = (try? String(contentsOf: directory.appending(path: "sshd.log"), encoding: .utf8)) ?? ""
                    let tail = log.split(separator: "\n").suffix(40).joined(separator: " | ")
                    Issue.record("\(stage) \(attempt) with the local sshd failed (\(error)); sshd's log ends: \(tail)", severity: .warning)
                    attempt += 1
                default:
                    throw error
                }
            }
        }
    }

    /// A login carries on through cancellation. Abort the session before waiting for the group
    /// to exit, and preserve the timeout even if aborting makes the login report a rejection.
    static func authenticate(
        until deadline: ContinuousClock.Instant, abort: @Sendable () -> Void,
        login: @escaping @Sendable () async throws -> Void
    ) async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask(operation: login)
            group.addTask {
                try await Task.sleep(until: deadline)
                throw SSHError.timedOut
            }
            defer { group.cancelAll() }
            do {
                _ = try await group.next()
            } catch {
                abort()
                throw error
            }
        }
    }

    private let authorizing = NSLock()

    /// Lets one more key log in, given as a line of `authorized_keys` ("type base64 comment").
    public func authorize(_ line: String) throws {
        try authorizing.withLock {
            let handle = try FileHandle(forWritingTo: directory.appending(path: "authorized_keys"))
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data((line + "\n").utf8))
        }
    }
}

/// Takes TCP connections on a loopback port and never says a word. The system completes them by
/// itself, so there is nothing to start and wait for: an `NWListener` on a busy Mac can stay in
/// `.setup` for good.
public final class SilentServer: Sendable {
    public let port: UInt16
    private let listener: Int32

    public init() throws {
        (listener, port) = try loopbackListener()
    }

    deinit {
        close(listener)
    }
}

/// A listening socket on a free loopback port.
private func loopbackListener() throws -> (descriptor: Int32, port: UInt16) {
    let listener = socket(AF_INET, SOCK_STREAM, 0)
    guard listener >= 0 else { throw TestFailure("could not make a socket") }
    var one: Int32 = 1
    setsockopt(listener, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
    let isListening = withUnsafeMutablePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            bind(listener, $0, length) == 0 && listen(listener, 8) == 0 && getsockname(listener, $0, &length) == 0
        }
    }
    guard isListening else {
        close(listener)
        throw TestFailure("could not listen")
    }
    return (listener, UInt16(bigEndian: address.sin_port))
}

/// A loopback TCP server that echoes what it receives. Every wait is bounded by
/// ``waitSliceMilliseconds`` and then retried, so a missed wakeup cannot leave the listener or a
/// connection waiting for ever.
public final class EchoServer: @unchecked Sendable {
    public let port: UInt16
    private let stopped = StopFlag()

    public init() throws {
        let (listener, port) = try loopbackListener()
        self.port = port
        // Non-blocking, so that `accept` never waits: the loop below waits in `poll`, a slice at a time.
        let flags = fcntl(listener, F_GETFL)
        guard flags >= 0, fcntl(listener, F_SETFL, flags | O_NONBLOCK) == 0 else {
            close(listener)
            throw TestFailure("echo server could not listen")
        }
        let queue = DispatchQueue(label: "test.echo", attributes: .concurrent)
        queue.async { [stopped] in
            defer { close(listener) }
            while !stopped.isSet {
                var entry = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
                _ = poll(&entry, 1, waitSliceMilliseconds)
                // Tried after every poll, ready or not, in case the poll slept through a connection.
                let client = accept(listener, nil, nil)
                guard client >= 0 else {
                    let code = errno
                    if isWorthRetrying(code) || code == ECONNABORTED { continue }
                    return
                }
                queue.async { EchoServer.echo(client) }
            }
        }
    }

    deinit {
        stopped.set()
    }

    /// Sends back whatever `client` sends, until it hangs up.
    private static func echo(_ client: Int32) {
        defer { close(client) }
        var one: Int32 = 1
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        // The connection inherits the listener's O_NONBLOCK; it waits with timeouts instead.
        let flags = fcntl(client, F_GETFL)
        guard flags >= 0, fcntl(client, F_SETFL, flags & ~O_NONBLOCK) == 0, (try? boundWaits(on: client)) != nil else { return }
        var buffer = [UInt8](repeating: 0, count: 65_536)
        while true {
            let count = recv(client, &buffer, buffer.count, 0)
            if count == 0 { return }
            if count < 0 {
                if isWorthRetrying(errno) { continue }
                return
            }
            let echoed = buffer.withUnsafeBytes { sendAll(UnsafeRawBufferPointer(rebasing: $0[0..<count]), to: client) }
            guard echoed == .sent else { return }
        }
    }
}

/// Set once, read from any thread.
private final class StopFlag: Sendable {
    private let state = Mutex(false)

    var isSet: Bool { state.withLock { $0 } }

    func set() {
        state.withLock { $0 = true }
    }
}
