// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
@testable import RemoteDesktopTransport
import SwiftSSH2TestSupport
import Synchronization
import Testing

/// Answers prompts from a script and records what was asked.
private final class ScriptedPrompts: PromptHandler {
    private let state: Mutex<(answers: [PromptResponse], seen: [SessionPrompt])>

    init(_ answers: [PromptResponse]) {
        state = Mutex((answers, []))
    }

    var seen: [SessionPrompt] { state.withLock { $0.seen } }

    func resolve(_ prompt: SessionPrompt) async -> PromptResponse {
        state.withLock { state in
            state.seen.append(prompt)
            return state.answers.isEmpty ? .cancel : state.answers.removeFirst()
        }
    }
}

/// Connects with limits only for a server that never answers: on a busy Mac a real one can take its time.
private func patiently(_ login: SSHLogin, prompts: any PromptHandler, hostKeys: any HostKeyStore) async throws(SSHConnectionError) -> SSHConnection {
    try await SSHConnection.establish(login, prompts: prompts, hostKeys: hostKeys, connectTimeout: .seconds(120), handshakeTimeout: .seconds(120))
}

@Suite(.serialized, .timeLimit(.minutes(10)), .closesConnectionsWhenCancelled) struct SSHConnectionTests {
    static let server = Result { try LocalSSHServer() }
    var server: LocalSSHServer { get throws { try Self.server.get() } }

    private func login(key: String = "ed25519") throws -> SSHLogin {
        login(to: try server, key: key)
    }

    private func login(to server: LocalSSHServer, key: String = "ed25519") -> SSHLogin {
        SSHLogin(server: Endpoint(host: "127.0.0.1", port: server.port), username: server.username, privateKey: server.keys[key], keyName: key)
    }

    @Test func firstConnectionAsksAboutTheHostKeyAndLaterOnesDoNot() async throws {
        let store = InMemoryHostKeyStore()
        let prompts = ScriptedPrompts([.trustHostKey(remember: true)])
        let first = try await patiently(try login(), prompts: prompts, hostKeys: store)
        guard case .hostKey(let challenge) = try #require(prompts.seen.first), prompts.seen.count == 1 else {
            Issue.record("expected exactly one host-key prompt, saw \(prompts.seen)")
            return
        }
        #expect(challenge.status == .unknown)
        #expect(challenge.fingerprint == (try server.hostFingerprint))
        #expect(challenge.algorithm == "ssh-ed25519")
        #expect(first.hostKey.fingerprint == challenge.fingerprint)
        await first.close()

        let silent = ScriptedPrompts([])
        let second = try await patiently(try login(), prompts: silent, hostKeys: store)
        #expect(silent.seen.isEmpty)
        await second.close()
    }

    @Test func trustingOnceDoesNotRemember() async throws {
        let store = InMemoryHostKeyStore()
        let connection = try await patiently(try login(), prompts: ScriptedPrompts([.trustHostKey(remember: false)]), hostKeys: store)
        await connection.close()
        #expect(await store.knownKey(for: Endpoint(host: "127.0.0.1", port: try server.port)) == nil)
    }

    @Test func changedHostKeyIsFlaggedAndDecliningStopsTheConnection() async throws {
        let store = InMemoryHostKeyStore()
        let endpoint = Endpoint(host: "127.0.0.1", port: try server.port)
        await store.remember(KnownHostKey(algorithm: "ssh-ed25519", keyData: Data(repeating: 7, count: 51), fingerprint: "SHA256:previous"), for: endpoint)

        let declining = ScriptedPrompts([.cancel])
        await #expect(throws: SSHConnectionError.hostKeyRejected) {
            _ = try await patiently(try login(), prompts: declining, hostKeys: store)
        }
        guard case .hostKey(let challenge) = try #require(declining.seen.first) else {
            Issue.record("expected a host-key prompt")
            return
        }
        #expect(challenge.status == .changed(previousFingerprint: "SHA256:previous"))
        #expect(await store.knownKey(for: endpoint)?.fingerprint == "SHA256:previous")
        #expect(SSHConnectionError.hostKeyRejected.connectionFailure(server: endpoint) == .hostKeyRejected(host: "127.0.0.1"))
    }

    /// The server's own name leads nowhere, so whatever dials it instead of the address fails.
    @Test func aServerAtAnotherAddressIsCheckedAndRememberedUnderItsOwnName() async throws {
        let store = InMemoryHostKeyStore()
        let saved = Endpoint(host: "server.invalid", port: 22)
        var login = try login()
        login.address = login.server
        login.server = saved
        let prompts = ScriptedPrompts([.trustHostKey(remember: true)])
        let first = try await patiently(login, prompts: prompts, hostKeys: store)
        guard case .hostKey(let challenge) = try #require(prompts.seen.first) else {
            Issue.record("expected a host-key prompt")
            return
        }
        #expect(challenge.host == "server.invalid" && challenge.port == 22)
        #expect(first.server == saved)
        #expect(await store.knownKey(for: saved) == first.hostKey)
        let dedicated = try #require(try await first.openDedicated())
        #expect(dedicated.server == saved)
        await first.close()

        let silent = ScriptedPrompts([])
        try await patiently(login, prompts: silent, hostKeys: store).close()
        #expect(silent.seen.isEmpty)
    }

    @Test func aServerThatNeverSpeaksSSHTimesOut() async throws {
        // A tarpit, a proxy, or the user typing 5900 as the SSH port: TCP connects, then nothing.
        let silent = try SilentServer()
        defer { withExtendedLifetime(silent) {} }
        let login = SSHLogin(server: Endpoint(host: "127.0.0.1", port: silent.port), username: "nobody")
        // Its limit, not the fifteen seconds it would have without one.
        let outcome = await outcome(within: .seconds(12)) {
            try await SSHConnection.establish(login, prompts: ScriptedPrompts([]), hostKeys: InMemoryHostKeyStore(), handshakeTimeout: .milliseconds(200))
        }
        #expect(outcome == .failed(.unreachable(.timedOut)))
    }

    @Test func cancellingAnSSHConnectThatHangsEndsItAtOnce() async throws {
        let silent = try SilentServer()
        defer { withExtendedLifetime(silent) {} }
        let login = SSHLogin(server: Endpoint(host: "127.0.0.1", port: silent.port), username: "nobody")
        let attempt = Task {
            try await SSHConnection.establish(login, prompts: ScriptedPrompts([]), hostKeys: InMemoryHostKeyStore(), handshakeTimeout: .seconds(120))
        }
        try await Task.sleep(for: .milliseconds(300))
        attempt.cancel()
        let ended = await outcome(within: .seconds(60)) { try await attempt.value }
        #expect(ended == .failed(.cancelled))
    }

    /// Holds the first question the server asks, either until the asking is cancelled or, for one that
    /// takes no notice of that, for good.
    private final class HeldQuestion: PromptHandler {
        let heedsCancelling: Bool
        private let state = Mutex<(isAsked: Bool, held: CheckedContinuation<Void, Never>?)>((false, nil))

        init(heedsCancelling: Bool) { self.heedsCancelling = heedsCancelling }
        deinit { release() }

        var isAsked: Bool { state.withLock { $0.isAsked } }
        func release() { state.withLock { $0.held.take() }?.resume() }

        func resolve(_ prompt: SessionPrompt) async -> PromptResponse {
            guard case .keyboardInteractive = prompt else { return .trustHostKey(remember: false) }
            await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    state.withLock { $0 = (true, continuation) }
                }
            } onCancel: {
                if heedsCancelling { release() }
            }
            return .cancel
        }
    }

    /// The question is put from inside the login, which waits for the answer.
    @Test(arguments: [true, false])
    func cancellingWhileTheServersQuestionIsAskedEndsTheConnect(heedsCancelling: Bool) async throws {
        let asking = try LocalSSHServer(asksQuestions: true)
        defer { asking.stop() }
        let prompts = HeldQuestion(heedsCancelling: heedsCancelling)
        defer { prompts.release() }
        // An account nobody can log in to, so that no real one sees a failed login.
        let login = SSHLogin(server: Endpoint(host: "127.0.0.1", port: asking.port), username: "nobody")
        let attempt = Task { try await patiently(login, prompts: prompts, hostKeys: InMemoryHostKeyStore()) }
        let isAsked = try await becomesTrue { prompts.isAsked }
        try #require(isAsked, "the server asked nothing")
        attempt.cancel()
        #expect(await outcome(within: .seconds(60)) { try await attempt.value } == .failed(.cancelled))
    }

    @Test func aTunnelToADestinationThatNeverAnswersTimesOutAndTheConnectionCarriesOn() async throws {
        let echo = try EchoServer()
        let connection = try await patiently(try login(), prompts: ScriptedPrompts([.trustHostKey(remember: false)]), hostKeys: InMemoryHostKeyStore())
        let stream = try await connection.openStream(toHost: "127.0.0.1", port: echo.port)
        // 203.0.113.0/24 routes nowhere, so the SSH server's own connect hangs.
        let start = ContinuousClock.now
        await #expect(throws: TransportError.timedOut) {
            _ = try await connection.openStream(toHost: "203.0.113.1", port: 5900, timeout: .milliseconds(200))
        }
        #expect(ContinuousClock.now - start < .seconds(60))
        // The session is not left half-way through anything: what was open still works. (libssh2
        // opens one channel at a time, so a new one would wait for the server's answer.)
        try await stream.write(Data("still here".utf8))
        #expect(try await stream.read(upTo: 64) == Data("still here".utf8))
        await stream.close()
        let closing = ContinuousClock.now
        await connection.close()
        #expect(ContinuousClock.now - closing < .seconds(60))
    }

    @Test func filesGetTheirOwnConnectionWhenASessionRidesOnTheTunnel() async throws {
        let echo = try EchoServer()
        let connection = try await patiently(try login(), prompts: ScriptedPrompts([.trustHostKey(remember: false)]), hostKeys: InMemoryHostKeyStore())
        #expect(!connection.carriesStreams)
        let stream = try await connection.openStream(toHost: "127.0.0.1", port: echo.port)
        #expect(connection.carriesStreams)
        let dedicated = try #require(try await connection.openDedicated())
        #expect(dedicated.hostKey == connection.hostKey)
        #expect(try await dedicated.run("echo own").output == Data("own\n".utf8))
        let files = SFTPFileTransfer(connection: connection)
        #expect(try await files.list(directory: NSHomeDirectory()).isEmpty == false)
        try await stream.write(Data("ping".utf8))
        #expect(try await stream.read(upTo: 16) == Data("ping".utf8))
        await stream.close()
        await connection.close()
        await #expect(throws: (any Error).self) { _ = try await dedicated.run("true") }
    }

    @Test func tunnelProviderCarriesStreamsAndRefusesDatagrams() async throws {
        let echo = try EchoServer()
        let connection = try await patiently(try login(), prompts: ScriptedPrompts([.trustHostKey(remember: false)]), hostKeys: InMemoryHostKeyStore())
        let provider = SSHTunnelTransportProvider(connection: connection, peer: Endpoint(host: "mac.example", port: echo.port), hostFromServer: "127.0.0.1")
        #expect(provider.isTunnelled)
        #expect(!provider.supportsDatagrams)
        await #expect(throws: TransportError.self) { _ = try await provider.openDatagramChannel(DatagramOptions(remotePort: 5901)) }

        let stream = try await provider.openStream(port: echo.port)
        let payload = Data((0..<500_000).map { UInt8(truncatingIfNeeded: $0 &* 17) })
        async let echoed: Data = {
            var collected = Data()
            while collected.count < payload.count, let chunk = try await stream.read(upTo: 65_536) { collected.append(chunk) }
            return collected
        }()
        try await stream.write(payload)
        #expect(try await echoed == payload)
        await stream.close()

        await #expect(throws: TransportError.self) { _ = try await provider.openStream(port: freePort()) }
        let again = try await provider.openStream(port: echo.port)
        await again.close()
        await connection.close()
    }

    /// Once logged in, opening SFTP on a server that never answers carries on through cancellation,
    /// so a time limit alone would leave the run waiting for this test. The suite's trait aborts the
    /// test's sessions, the dedicated one for files included, and the exchange fails.
    @Test func aStalledFileExchangeEndsWhenTheTestsConnectionsAreClosed() async throws {
        let stalled = try LocalSSHServer(sftpNeverAnswers: true)
        defer { stalled.stop() }
        let echo = try EchoServer()
        defer { withExtendedLifetime(echo) {} }
        let connection = try await patiently(login(to: stalled), prompts: ScriptedPrompts([.trustHostKey(remember: false)]), hostKeys: InMemoryHostKeyStore())
        // With a stream open, files get a connection of their own.
        let stream = try await connection.openStream(toHost: "127.0.0.1", port: echo.port)
        let files = SFTPFileTransfer(connection: connection)
        let listingEnded = Mutex(false)
        let listing = Task { () async throws -> [RemoteFileEntry] in
            defer { listingEnded.withLock { $0 = true } }
            return try await files.list(directory: NSHomeDirectory())
        }
        let reached = try await becomesTrue { stalled.sftpStarted }
        try #require(reached, "the client never reached the stalled SFTP server")
        try #require(!listingEnded.withLock { $0 }, "the listing ended before anything closed it")
        // The tunnel's session and the dedicated one for files, not the tunnel's shared as a fallback.
        #expect(ClosesConnectionsWhenCancelled.currentTestsSessionCount == 2)

        #expect(ClosesConnectionsWhenCancelled.closeCurrentTestsConnections(), "the suite's trait is not in effect")
        var listed = await settled(listing, within: .seconds(60))
        if listed == nil {
            Issue.record("the listing still waited after the test's connections were closed")
            await connection.close()
            listed = await settled(listing, within: .seconds(60))
        }
        guard let result = listed else {
            Issue.record("closing the connection did not end the listing either")
            return
        }
        #expect(throws: (any Error).self) { _ = try result.get() }
        await stream.close()
        await connection.close()
    }

    @Test func sftpFileTransferBrowsesUploadsAndDownloads() async throws {
        let connection = try await patiently(try login(), prompts: ScriptedPrompts([.trustHostKey(remember: false)]), hostKeys: InMemoryHostKeyStore())
        let files = SFTPFileTransfer(connection: connection)
        #expect(files.canBrowse)
        let home = NSHomeDirectory()
        let uploads = try await files.defaultUploadDirectory()
        #expect(uploads == home + "/Downloads" || uploads == home)

        let folder = try server.directory.appending(path: "transfer-\(UUID().uuidString.prefix(6))")
        try FileManager.default.createDirectory(at: folder.appending(path: "remote/sub"), withIntermediateDirectories: true)
        try Data("hidden".utf8).write(to: folder.appending(path: "remote/.hidden"))
        let payload = Data((0..<1_500_000).map { UInt8(truncatingIfNeeded: $0 &* 29) })
        let local = folder.appending(path: "report.bin")
        try payload.write(to: local)

        var last: TransferProgress?
        for try await progress in files.upload(from: local, toDirectory: folder.appending(path: "remote").path) { last = progress }
        #expect(last == TransferProgress(bytesTransferred: 1_500_000, totalBytes: 1_500_000))

        let listing = try await files.list(directory: folder.appending(path: "remote").path)
        #expect(listing.map(\.name).sorted() == [".hidden", "report.bin", "sub"])
        let report = try #require(listing.first { $0.name == "report.bin" })
        #expect(report.size == 1_500_000)
        #expect(report.path == folder.appending(path: "remote/report.bin").path)
        #expect(listing.first { $0.name == "sub" }?.isDirectory == true)

        let copy = folder.appending(path: "copy.bin")
        last = nil
        for try await progress in files.download(report.path, to: copy) { last = progress }
        #expect(last?.fraction == 1)
        #expect(try Data(contentsOf: copy) == payload)

        await #expect(throws: (any Error).self) {
            for try await _ in files.download(folder.appending(path: "remote/missing").path, to: copy) {}
        }
        await connection.close()
    }
}

private enum Outcome: Equatable {
    case connected
    case failed(SSHConnectionError)
    case stillWaiting
}

/// What an SSH connect came to within `limit`, without waiting longer for one that hangs: the
/// attempt runs on as an orphan if it does.
private func outcome(within limit: Duration, _ body: @escaping @Sendable () async throws -> SSHConnection) async -> Outcome {
    await withCheckedContinuation { (continuation: CheckedContinuation<Outcome, Never>) in
        let once = Mutex<CheckedContinuation<Outcome, Never>?>(continuation)
        @Sendable func finish(_ outcome: Outcome) {
            once.withLock { pending in
                pending?.resume(returning: outcome)
                pending = nil
            }
        }
        Task {
            do {
                let connection = try await body()
                await connection.close()
                finish(.connected)
            } catch let error as SSHConnectionError {
                finish(.failed(error))
            } catch {
                finish(.failed(.failed(String(describing: error))))
            }
        }
        Task {
            try? await Task.sleep(for: limit)
            finish(.stillWaiting)
        }
    }
}
