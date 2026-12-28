// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopTransport
import Synchronization
import Testing
@testable import MiniBookKit

/// Takes uploads and remembers where they were to go.
private final class Folders: FileTransfer {
    let usual: String
    let canBrowse: Bool
    private let sent = Mutex<[String]>([])
    var directories: [String] { sent.withLock { $0 } }

    init(usual: String, canBrowse: Bool = true) {
        self.usual = usual
        self.canBrowse = canBrowse
    }

    func defaultUploadDirectory() async throws -> String { usual }
    func list(directory: String) async throws -> [RemoteFileEntry] { [] }
    func upload(from localFile: URL, toDirectory remoteDirectory: String) -> AsyncThrowingStream<TransferProgress, any Error> {
        sent.withLock { $0.append(remoteDirectory) }
        return AsyncThrowingStream { $0.finish() }
    }
    func download(_ remotePath: String, to localFile: URL) -> AsyncThrowingStream<TransferProgress, any Error> {
        AsyncThrowingStream { $0.finish() }
    }
}

@MainActor
@Suite struct SendDestinationTests {
    private func model(_ files: Folders, answering answer: String? = nil) async throws -> FileAccessModel {
        var server = ScriptedSSHConnector.Server()
        server.password = "right"
        server.files = files
        if let answer { server.shell = { _ in Data(answer.utf8) } }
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
        let configured = try await model(Folders(usual: "/home/sam"), answering: "missing:/data/incoming")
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
        queue.upload(try staged())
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
        queue.reviewFailures()
        #expect(!queue.hasUnreviewedFailure && queue.items.count == 2)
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
