// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopTransport
import SwiftSSH2
import Synchronization
import Testing
@testable import MiniBookKit

/// Takes uploads and remembers where they were to go. Like SFTP it knows no "~"; like Screen Sharing's own
/// transfer, one that cannot browse does.
private final class Folders: FileTransfer {
    private let folder: Mutex<String>
    var usual: String {
        get { folder.withLock { $0 } }
        set { folder.withLock { $0 = newValue } }
    }
    /// Uploads wait for this.
    let gate: Gate?
    let canBrowse: Bool
    private let sent = Mutex<[String]>([])
    var directories: [String] { sent.withLock { $0 } }

    init(usual: String, canBrowse: Bool = true, gate: Gate? = nil) {
        folder = Mutex(usual)
        self.gate = gate
        self.canBrowse = canBrowse
    }

    func defaultUploadDirectory() async throws -> String { usual }
    func list(directory: String) async throws -> [RemoteFileEntry] { [] }
    func upload(from localFile: URL, toDirectory remoteDirectory: String) -> AsyncThrowingStream<TransferProgress, any Error> {
        sent.withLock { $0.append(remoteDirectory) }
        guard !canBrowse || !remoteDirectory.hasPrefix("~") else { return AsyncThrowingStream { $0.finish(throwing: SSHError.sftp(.noSuchFile)) } }
        guard let gate else { return AsyncThrowingStream { $0.finish() } }
        return AsyncThrowingStream { continuation in
            Task {
                await gate.wait()
                continuation.finish()
            }
        }
    }
    func download(_ remotePath: String, to localFile: URL) -> AsyncThrowingStream<TransferProgress, any Error> {
        AsyncThrowingStream { $0.finish() }
    }
}

/// Holds up whoever waits until it is opened.
private actor Gate {
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if !isOpen { await withCheckedContinuation { waiting.append($0) } }
    }

    func open() {
        isOpen = true
        for continuation in waiting { continuation.resume() }
        waiting = []
    }
}

private final class Counter: Sendable {
    private let value = Mutex(0)
    var count: Int { value.withLock { $0 } }
    func add() { value.withLock { $0 += 1 } }
}

/// What the shell says, for now.
private final class Answer: Sendable {
    private let value: Mutex<String>
    init(_ text: String) { value = Mutex(text) }
    var text: String {
        get { value.withLock { $0 } }
        set { value.withLock { $0 = newValue } }
    }
}

/// Its folder is another one at every question, and the first answer comes last.
private final class SlowFirstAnswer: FileTransfer {
    let gate = Gate()
    private let asked = Mutex(0)
    var questions: Int { asked.withLock { $0 } }
    var canBrowse: Bool { true }

    func defaultUploadDirectory() async throws -> String {
        let number = asked.withLock { $0 += 1; return $0 }
        if number == 1 { await gate.wait() }
        return "/answer-\(number)"
    }
    func list(directory: String) async throws -> [RemoteFileEntry] { [] }
    func upload(from localFile: URL, toDirectory remoteDirectory: String) -> AsyncThrowingStream<TransferProgress, any Error> {
        AsyncThrowingStream { $0.finish() }
    }
    func download(_ remotePath: String, to localFile: URL) -> AsyncThrowingStream<TransferProgress, any Error> {
        AsyncThrowingStream { $0.finish() }
    }
}

@MainActor
@Suite struct SendDestinationTests {
    private func model(_ files: Folders, answering answer: String? = nil) async throws -> FileAccessModel {
        guard let answer else { return try await model(files, shell: nil) }
        return try await model(files, shell: { answer })
    }

    private func model(_ files: Folders, shell: (@Sendable () -> String)?) async throws -> FileAccessModel {
        var server = ScriptedSSHConnector.Server()
        server.password = "right"
        server.files = files
        if let shell { server.shell = { _ in Data(shell().utf8) } }
        let connector = ScriptedSSHConnector(server)
        let tunnel = try await connector.connect(
            SSHLogin(server: Endpoint(host: "studio.local", port: 22), username: "sam"),
            prompts: ScriptedPrompts([.trustHostKey(remember: false), .credentials(username: "", password: "right")]), hostKeys: InMemoryKnownHostsStore()
        )
        let computer = ComputerConfiguration(name: "Studio", host: "studio.local", username: "sam")
        let model = FileAccessModel(ssh: nil, prompts: ScriptedPrompts())
        model.sessionConnected(computer: computer, tunnel: tunnel, builtIn: nil)
        return model
    }

    private func staged() throws -> StagedUpload {
        let file = FileManager.default.temporaryDirectory.appending(path: "send-\(UUID().uuidString).txt")
        try Data("hello".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        return try StagedUpload(copying: file)
    }

    @Test func aLinuxDesktopsConfiguredFolderIsUsed() async throws {
        let model = try await model(Folders(usual: "/home/sam/Downloads"), answering: "Welcome!\nfound:/home/sam/Téléchargements")
        #expect(model.sendDestination == .resolving)
        await model.resolveSendDestination()
        #expect(model.sendDestination == .folder("/home/sam/Téléchargements"))
    }

    @Test func withoutAShellsAnswerTheUsualDownloadsFolderIsUsed() async throws {
        let model = try await model(Folders(usual: "/Users/sam/Downloads"))
        await model.resolveSendDestination()
        #expect(model.sendDestination == .folder("/Users/sam/Downloads"))
    }

    @Test func aMissingFolderIsSaidAndAnotherIsOnlyOffered() async throws {
        let configured = try await model(Folders(usual: "/home/sam"), answering: "missing:/data/incoming\ninstead:/home/sam")
        await configured.resolveSendDestination()
        #expect(configured.sendDestination == .unavailable(wanted: "/data/incoming", alternative: "/home/sam"))

        let plain = try await model(Folders(usual: "/home/sam"))
        await plain.resolveSendDestination()
        #expect(plain.sendDestination == .unavailable(wanted: "/home/sam/Downloads", alternative: "/home/sam"))
    }

    /// Dropped where nothing says which folder: never quietly into another one.
    @Test func aSendWithoutAFolderStopsWhenTheUsualOneIsMissing() async throws {
        let files = Folders(usual: "/home/sam")
        let model = try await model(files)
        let queue = TransferQueue()
        queue.setTransfer(model.transfer)
        queue.upload(try staged(), to: .usual(shown: nil))
        await queue.waitUntilIdle()
        #expect(files.directories.isEmpty)
        #expect(queue.items.map(\.state) == [.failed(message: "“Downloads” isn’t available. Open Files to choose another folder.")])
    }

    /// Sending to the folder in view is for that send alone.
    @Test func sendingToAnOpenFolderLeavesTheUsualDestinationAlone() async throws {
        let files = Folders(usual: "/home/sam/Downloads")
        let model = try await model(files)
        await model.resolveSendDestination()
        let queue = TransferQueue()
        queue.setTransfer(model.transfer)
        queue.upload(try staged(), toDirectory: "/home/sam/Documents/Archive")
        queue.upload(try staged())
        #expect(queue.items.map(\.remoteDirectory) == ["/home/sam/Documents/Archive", nil])
        await queue.waitUntilIdle()
        #expect(files.directories == ["/home/sam/Documents/Archive", "/home/sam/Downloads"])
        #expect(queue.items.map(\.remoteDirectory) == files.directories)
        #expect(model.sendDestination == .folder("/home/sam/Downloads"))
    }

    @Test func screenSharingsOwnTransferNamesDownloads() async {
        let model = FileAccessModel(ssh: nil, prompts: ScriptedPrompts())
        model.sessionConnected(computer: ComputerConfiguration(name: "Studio", host: "studio.local"), tunnel: nil, builtIn: Folders(usual: "~/Downloads", canBrowse: false))
        await model.resolveSendDestination()
        #expect(model.sendDestination == .folder("~/Downloads"))
        #expect(RemoteFolder.name(of: "~/Downloads") == "Downloads" && RemoteFolder.name(of: "/") == "/")

        // Another connection can have another folder.
        let revision = model.transferRevision
        model.setBuiltIn(Folders(usual: "/other/Downloads"))
        #expect(model.sendDestination == .resolving && model.transferRevision == revision + 1)
        await model.resolveSendDestination()
        #expect(model.sendDestination == .folder("/other/Downloads"))
    }

    @Test func aFailureStaysMarkedUntilTheTransfersAreLookedAt() async throws {
        let queue = TransferQueue()
        queue.activityLinger = .milliseconds(1)
        queue.upload(try staged())
        #expect(queue.hasUnreviewedFailure, "nothing to send with")
        try await waitUntil { queue.activity == nil }
        #expect(queue.hasUnreviewedFailure)
        queue.setTransfer(Folders(usual: "/Downloads"))
        queue.upload(try staged())
        await queue.waitUntilIdle()
        #expect(queue.hasUnreviewedFailure, "a later success does not hide it")
        queue.reviewFailure(of: queue.items[0].id)
        #expect(!queue.hasUnreviewedFailure && queue.items.count == 2)
    }

    /// A folded list shows one transfer. What went wrong with the others stays marked, also when the list is cleared.
    @Test func onlyTheFailuresOnScreenAreLookedAt() throws {
        let queue = TransferQueue()
        let (seen, hidden) = (queue.upload(try staged()), queue.upload(try staged()))
        queue.reviewFailure(of: seen)
        #expect(queue.hasUnreviewedFailure)
        queue.clearCompleted(keepingUnreviewed: true)
        #expect(queue.items.map(\.id) == [hidden] && queue.hasUnreviewedFailure)
        queue.reviewFailure(of: hidden)
        #expect(!queue.hasUnreviewedFailure)
        queue.clearCompleted(keepingUnreviewed: true)
        #expect(queue.items.isEmpty)
    }

    // MARK: The transfer changes

    /// Signing in for files replaces Screen Sharing's own transfer while files wait, or while they are picked.
    @Test func filesWaitingWhenTheSignInFinishesGoToTheSameFolder() async throws {
        let gate = Gate()
        let builtIn = Folders(usual: "~/Downloads", canBrowse: false, gate: gate), sftp = Folders(usual: "/Users/sam/Downloads")
        let shown = FileAccessModel(ssh: nil, prompts: ScriptedPrompts())
        shown.sessionConnected(computer: ComputerConfiguration(name: "Studio", host: "studio.local"), tunnel: nil, builtIn: builtIn)
        await shown.resolveSendDestination()
        #expect(shown.usualDestination == .usual(shown: "~/Downloads"))

        let queue = TransferQueue()
        queue.setTransfer(builtIn)
        for _ in 0..<2 { queue.upload(try staged(), to: shown.usualDestination) }
        try await waitUntil { builtIn.directories.count == 1 }
        queue.setTransfer(sftp)
        await gate.open()
        await queue.waitUntilIdle()
        // Picked before, sent after.
        queue.upload(try staged(), to: shown.usualDestination)
        await queue.waitUntilIdle()
        #expect(builtIn.directories == ["~/Downloads"] && sftp.directories == ["/Users/sam/Downloads", "/Users/sam/Downloads"])
        #expect(queue.items.map(\.state) == [.finished, .finished, .finished])
        #expect(queue.items.map(\.remoteDirectory) == ["~/Downloads", "/Users/sam/Downloads", "/Users/sam/Downloads"])
    }

    @Test func aFolderOtherThanTheOneShownIsNotUsedQuietly() async throws {
        let files = Folders(usual: "/home/sam/Incoming")
        let queue = TransferQueue()
        queue.setTransfer(files)
        queue.upload(try staged(), to: .usual(shown: "/home/sam/Downloads"))
        queue.upload(try staged(), to: .usual(shown: "/home/sam/other/Incoming"))
        queue.upload(try staged(), to: .folder("/home/sam/Downloads"))
        await queue.waitUntilIdle()
        #expect(files.directories == ["/home/sam/Downloads"], "only the one that was opened")
        #expect(queue.items.map(\.state) == [
            .failed(message: "Files now go to “Incoming” instead of “Downloads”. Open Files to send this again."),
            .failed(message: "Files now go to “/home/sam/Incoming” instead of “/home/sam/other/Incoming”. Open Files to send this again."),
            .finished,
        ])
    }

    @Test(arguments: [
        ("~/Downloads", "/Users/sam/Downloads", true), ("/Users/sam/Downloads/", "/Users/sam/Downloads", true), ("~/Downloads", "~/Downloads", true),
        ("~/Downloads", "/Users/sam/Desktop", false), ("~/Downloads", "/Downloads", false), ("/Users/a/Downloads", "/Users/b/Downloads", false), ("~", "/Users/sam", false),
    ])
    func theHomeFolderHasTwoNames(one: String, other: String, isSame: Bool) {
        #expect(RemoteFolder.isSame(one, other) == isSame && RemoteFolder.isSame(other, one) == isSame)
    }

    // MARK: The shell hangs

    /// Files move over a channel of their own, which goes on working. `asked` counts the commands.
    private func hanging(_ files: Folders, patience: Duration, asked: Counter = Counter()) async throws -> SSHFileTransfer {
        var server = ScriptedSSHConnector.Server()
        server.password = "right"
        server.shell = { _ in
            asked.add()
            try await Task.sleep(for: .seconds(600))
            return Data()
        }
        let shell = try await ScriptedSSHConnector(server).connect(
            SSHLogin(server: Endpoint(host: "studio.local", port: 22), username: "sam"),
            prompts: ScriptedPrompts([.trustHostKey(remember: false), .credentials(username: "", password: "right")]), hostKeys: InMemoryKnownHostsStore()
        )
        return SSHFileTransfer(base: files, shell: shell, patience: patience)
    }

    @Test func onlyAFolderTheUserWasToldNeedsTheShell() async throws {
        let files = Folders(usual: "/home/sam"), asked = Counter()
        let queue = TransferQueue()
        queue.setTransfer(try await hanging(files, patience: .seconds(600), asked: asked))
        queue.upload(try staged())
        queue.upload(try staged(), to: .folder("/data/chosen"))
        await queue.waitUntilIdle()
        #expect(files.directories == ["/home/sam", "/data/chosen"] && asked.count == 0)
    }

    @Test func aSendGoesToTheFolderShownWhenTheShellHangs() async throws {
        let files = Folders(usual: "/home/sam/Downloads")
        let queue = TransferQueue()
        queue.setTransfer(try await hanging(files, patience: .milliseconds(50)))
        queue.upload(try staged(), to: .usual(shown: "/home/sam/Téléchargements"))
        queue.upload(try staged(), to: .usual(shown: nil))
        await queue.waitUntilIdle()
        #expect(files.directories == ["/home/sam/Téléchargements", "/home/sam/Downloads"])

        // Without a folder that anybody was told, and without the usual one, it still stops.
        files.usual = "/home/sam"
        queue.upload(try staged(), to: .usual(shown: nil))
        await queue.waitUntilIdle()
        #expect(files.directories.count == 2)
        #expect(queue.items.last?.state == .failed(message: "“Downloads” isn’t available. Open Files to choose another folder."))
    }

    @Test func cancellingDoesNotWaitForAShellThatHangs() async throws {
        let files = Folders(usual: "/home/sam/Downloads"), asked = Counter()
        let queue = TransferQueue()
        queue.setTransfer(try await hanging(files, patience: .seconds(600), asked: asked))
        let id = queue.upload(try staged(), to: .usual(shown: "/home/sam/Downloads"))
        try await waitUntil { asked.count == 1 }
        queue.cancel(id)
        await queue.waitUntilIdle()
        #expect(queue.items.map(\.state) == [.cancelled] && files.directories.isEmpty)
    }

    /// A command that does not even end when cancelled holds up only itself.
    @Test func nothingIsAskedWhileAnEarlierQuestionIsStuck() async throws {
        let gate = Gate(), asked = Counter()
        var server = ScriptedSSHConnector.Server()
        server.password = "right"
        server.shell = { _ in
            asked.add()
            await gate.wait()
            return Data("found:/data/incoming".utf8)
        }
        let shell = try await ScriptedSSHConnector(server).connect(
            SSHLogin(server: Endpoint(host: "studio.local", port: 22), username: "sam"),
            prompts: ScriptedPrompts([.trustHostKey(remember: false), .credentials(username: "", password: "right")]), hostKeys: InMemoryKnownHostsStore()
        )
        let transfer = SSHFileTransfer(base: Folders(usual: "/home/sam/Downloads"), shell: shell, patience: .milliseconds(50))
        for _ in 0..<3 { #expect(try await transfer.sendFolder(shown: "/data/incoming") == "/data/incoming") }
        #expect(asked.count == 1)
        await gate.open()
        try await settle()
        #expect(try await transfer.sendFolder(shown: nil) == "/data/incoming")
        #expect(asked.count == 2)
    }

    @Test func cancellingATransferUnderWayLeavesTheNextOnesAlone() async throws {
        let files = Folders(usual: "/home/sam/Downloads", gate: Gate())
        let queue = TransferQueue()
        queue.setTransfer(files)
        let first = queue.upload(try staged()), second = queue.upload(try staged())
        try await waitUntil { files.directories.count == 1 }
        queue.cancel(first)
        try await waitUntil { files.directories.count == 2 }
        #expect(queue.items.first?.state == .cancelled && queue.items.last?.state == .running)
        await files.gate?.open()
        await queue.waitUntilIdle()
        #expect(queue.items.first { $0.id == second }?.state == .finished && !queue.hasUnreviewedFailure)
    }

    // MARK: The folder changes

    @Test func aFolderThatWentAwayOrWasLockedIsNoticedTheNextTime() async throws {
        let files = Folders(usual: "/home/sam/Downloads")
        let shell = Answer("found:/home/sam/Downloads")
        let model = try await model(files, shell: { shell.text })
        await model.resolveSendDestination()
        #expect(model.sendDestination == .folder("/home/sam/Downloads"))

        // Locked: it is not offered in place of itself, though it is there.
        shell.text = "missing:/home/sam/Downloads\ninstead:/home/sam"
        await model.resolveSendDestination()
        #expect(model.sendDestination == .unavailable(wanted: "/home/sam/Downloads", alternative: "/home/sam"))
        shell.text = "missing:/home/sam/Downloads\ninstead:"
        await model.resolveSendDestination()
        #expect(model.sendDestination == .unavailable(wanted: "/home/sam/Downloads", alternative: nil))

        // Another was configured.
        shell.text = "found:/data/incoming"
        await model.resolveSendDestination()
        #expect(model.sendDestination == .folder("/data/incoming"))
    }

    @Test func aRemovedFolderIsNoticedWithoutAShell() async throws {
        let files = Folders(usual: "/Users/sam/Downloads")
        let model = try await model(files)
        await model.resolveSendDestination()
        files.usual = "/Users/sam"
        #expect(model.sendDestination == .folder("/Users/sam/Downloads"), "until it is looked for again")
        await model.resolveSendDestination()
        #expect(model.sendDestination == .unavailable(wanted: "/Users/sam/Downloads", alternative: "/Users/sam"))
    }

    @Test func aLateAnswerDoesNotReplaceANewerOne() async throws {
        let files = SlowFirstAnswer()
        let model = FileAccessModel(ssh: nil, prompts: ScriptedPrompts())
        model.sessionConnected(computer: ComputerConfiguration(name: "Studio", host: "studio.local"), tunnel: nil, builtIn: files)
        let first = Task { await model.resolveSendDestination() }
        try await waitUntil { files.questions == 1 }
        await model.resolveSendDestination()
        #expect(model.sendDestination == .folder("/answer-2"))
        await files.gate.open()
        await first.value
        #expect(model.sendDestination == .folder("/answer-2"))
    }

    @Test func turningTheSignInDownKeepsWhatThereWas() async throws {
        let connector = ScriptedSSHConnector(ScriptedSSHConnector.Server())
        let services = SSHServices(connector: connector, hostKeys: InMemoryKnownHostsStore(), keys: SSHKeyStore(secrets: InMemorySecretStore()))
        let model = FileAccessModel(ssh: services, prompts: ScriptedPrompts([.cancel]))
        model.sessionConnected(computer: ComputerConfiguration(name: "Studio", host: "studio.local", username: "sam"), tunnel: nil, builtIn: Folders(usual: "~/Downloads", canBrowse: false))
        await model.resolveSendDestination()
        model.signIn()
        await model.waitUntilSettled()
        #expect(model.state == .ready && !model.isSignedIn && model.canSignIn)
        #expect(model.sendDestination == .folder("~/Downloads"))
    }
}
