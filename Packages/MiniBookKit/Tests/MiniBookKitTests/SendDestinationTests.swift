// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopInteraction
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
    let lookup: (@Sendable () async throws -> Void)?
    let canBrowse: Bool
    private let sent = Mutex<[String]>([])
    var directories: [String] { sent.withLock { $0 } }

    init(usual: String, canBrowse: Bool = true, gate: Gate? = nil, lookup: (@Sendable () async throws -> Void)? = nil) {
        folder = Mutex(usual)
        self.gate = gate
        self.lookup = lookup
        self.canBrowse = canBrowse
    }

    func defaultUploadDirectory() async throws -> String {
        try await lookup?()
        return usual
    }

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

    var hasWaiter: Bool { !waiting.isEmpty }

    func wait() async {
        if !isOpen { await withCheckedContinuation { waiting.append($0) } }
    }

    func open() {
        isOpen = true
        for continuation in waiting { continuation.resume() }
        waiting = []
    }
}

@MainActor
@Suite struct SendDestinationTests {
    /// Files move over a channel of their own, which goes on working when the shell does not.
    private func connection(_ files: Folders, host: String = "studio.local", shell: (@Sendable () async throws -> Data)? = nil) async throws -> any SSHSessionHandle {
        var server = ScriptedSSHConnector.Server()
        server.files = files
        if let shell { server.shell = { _ in try await shell() } }
        return try await ScriptedSSHConnector(server).connect(
            SSHLogin(server: Endpoint(host: host, port: 22), username: "sam"),
            prompts: ScriptedPrompts([.trustHostKey(remember: false)]), hostKeys: InMemoryKnownHostsStore()
        )
    }

    private func model(_ files: Folders, shell: (@Sendable () async throws -> Data)? = nil) async throws -> FileAccessModel {
        let model = FileAccessModel(ssh: nil, prompts: ScriptedPrompts())
        let computer = ComputerConfiguration(name: "Studio", host: "studio.local", username: "sam")
        model.sessionConnected(computer: computer, tunnel: try await connection(files, shell: shell), builtIn: nil)
        return model
    }

    private func staged() throws -> StagedUpload {
        let file = FileManager.default.temporaryDirectory.appending(path: "send-\(UUID().uuidString).txt")
        try Data("hello".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        return try StagedUpload(copying: file)
    }

    @Test func aLinuxDesktopsConfiguredFolderIsUsed() async throws {
        let model = try await model(Folders(usual: "/home/sam/Downloads"), shell: { Data("Welcome!\nfound:/home/sam/Téléchargements".utf8) })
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
        let configured = try await model(Folders(usual: "/home/sam"), shell: { Data("missing:/data/incoming\ninstead:/home/sam".utf8) })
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

    @Test func aBrowserDropNeedsAnOpenFolder() async throws {
        let lookup = Gate(), first = Atomic(true)
        let files = Folders(usual: "/home/sam/Downloads") {
            await lookup.wait()
            if first.exchange(false, ordering: .relaxed) { throw SSHError.sftp(.permissionDenied) }
        }
        let queue = TransferQueue()
        queue.setTransfer(files)
        let browser = RemoteFileBrowserModel(transfer: files)
        func drop() throws {
            if let destination = browser.uploadDestination { queue.upload(try staged(), to: destination) }
        }

        try await waitUntil { await lookup.hasWaiter }
        try drop()
        await lookup.open()
        await browser.waitUntilLoaded()
        #expect(browser.errorMessage != nil && browser.path.isEmpty)
        try drop()
        browser.reload()
        await browser.waitUntilLoaded()
        #expect(browser.uploadDestination == .folder("/home/sam"))
        for path in ["/", "/home/sam/Documents"] {
            browser.go(to: path)
            try drop()
            await browser.waitUntilLoaded()
            #expect(browser.uploadDestination == .folder(path))
            try drop()
        }
        await queue.waitUntilIdle()
        #expect(files.directories == ["/", "/home/sam/Documents"])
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

    /// Signing in for files replaces Screen Sharing's own transfer while files wait, or while they are picked. Its
    /// "~" is the session's account: with a saved SSH user name, or when nobody knows, it is not the home folder there.
    @Test(arguments: [("sam", "", true), ("sam", "bob", false), (nil, "", false)] as [(String?, String, Bool)])
    func filesWaitingWhenTheSignInFinishesOnlyGoToTheSameFolder(account: String?, sshUser: String, isSame: Bool) async throws {
        let user = sshUser.isEmpty ? "sam" : sshUser, gate = Gate()
        let builtIn = Folders(usual: "~/Downloads", canBrowse: false, gate: gate), sftp = Folders(usual: "/Users/\(user)/Downloads")
        var server = ScriptedSSHConnector.Server()
        server.password = "right"
        server.files = sftp
        let connector = ScriptedSSHConnector(server)
        let files = FileAccessModel(
            ssh: SSHServices(connector: connector, hostKeys: InMemoryKnownHostsStore(), keys: SSHKeyStore(secrets: InMemorySecretStore())),
            prompts: ScriptedPrompts([.trustHostKey(remember: false), .credentials(username: "", password: "right")]),
            accountCredentials: { account.map { ($0, "") } }
        )
        let queue = TransferQueue()
        files.onTransferChanged = { queue.setTransfer($0) }
        var computer = ComputerConfiguration(name: "Studio", host: "studio.local", username: "sam")
        computer.tunnel.username = sshUser
        files.sessionConnected(computer: computer, tunnel: nil, builtIn: builtIn)
        await files.resolveSendDestination()
        let picked = files.usualDestination
        #expect(picked == .usual(shown: "~/Downloads"))

        for _ in 0..<2 { queue.upload(try staged(), to: picked) }
        try await waitUntil { builtIn.directories.count == 1 }
        files.signIn()
        await files.waitUntilSettled()
        #expect(files.isSignedIn && connector.logins.map(\.username) == [user])
        await gate.open()
        await queue.waitUntilIdle()
        // Picked before, sent after.
        queue.upload(try staged(), to: picked)
        await queue.waitUntilIdle()
        let there = "/Users/\(user)/Downloads"
        let later: TransferQueue.Item.State = isSame ? .finished : .failed(message: "Files now go to “\(there)” instead of “~/Downloads”. Open Files to send this again.")
        #expect(builtIn.directories == ["~/Downloads"] && sftp.directories == (isSame ? [there, there] : []))
        #expect(queue.items.map(\.state) == [.finished, later, later])

        // Sent again from where the folder is shown.
        await files.resolveSendDestination()
        queue.upload(try staged(), to: files.usualDestination)
        await queue.waitUntilIdle()
        #expect(sftp.directories.count == (isSame ? 3 : 1) && queue.items.last?.remoteDirectory == there && queue.items.last?.state == .finished)
    }

    @Test(arguments: [false, true])
    func aSeparateTunnelServerNeverReceivesFiles(hasNativeSend: Bool) async throws {
        let gateway = Folders(usual: "/gateway/Downloads") { Issue.record("Asked the gateway for a folder") }
        let desktop = Folders(usual: "/Users/sam/Downloads")
        let native = Folders(usual: "~/Downloads", canBrowse: false)
        var server = ScriptedSSHConnector.Server()
        server.files = desktop
        let connector = ScriptedSSHConnector(server)
        let files = FileAccessModel(
            ssh: SSHServices(connector: connector, hostKeys: InMemoryKnownHostsStore(), keys: SSHKeyStore(secrets: InMemorySecretStore())),
            prompts: ScriptedPrompts([.trustHostKey(remember: false)])
        )
        var computer = ComputerConfiguration(name: "Studio", host: "studio.local", username: "sam")
        computer.tunnel.isEnabled = true
        computer.tunnel.host = "gateway.local"
        let queue = TransferQueue()
        files.onTransferChanged = { queue.setTransfer($0) }
        let tunnel = try await connection(gateway, host: computer.tunnel.host)
        files.sessionConnected(computer: computer, tunnel: tunnel, builtIn: hasNativeSend ? native : nil)
        #expect(!files.canBrowse && files.canSignIn && files.shell == nil)
        #expect(files.state == (hasNativeSend ? .ready : .signedOut))
        await files.resolveSendDestination()
        if hasNativeSend {
            #expect(files.sendDestination == .folder("~/Downloads"))
            queue.upload(try staged(), to: files.usualDestination)
            queue.upload(try staged(), to: .usual(shown: nil))
            await queue.waitUntilIdle()
            #expect(native.directories == ["~/Downloads", "~/Downloads"])
        } else {
            #expect(!queue.isAvailable && files.transfer == nil)
        }

        files.signIn()
        await files.waitUntilSettled()
        #expect(connector.logins.map(\.server) == [Endpoint(host: "studio.local", port: 22)])
        #expect(files.isSignedIn && files.canBrowse)
        queue.upload(try staged(), to: .folder("/Users/sam/Documents"))
        await queue.waitUntilIdle()
        #expect(desktop.directories == ["/Users/sam/Documents"])
        #expect(gateway.directories.isEmpty)
        files.sessionEnded()
    }

    /// The session comes back through a tunnel while files are picked. Its server can be another computer.
    @Test(arguments: [("", "", true), ("bob", "", false), ("", "gateway.local", false)])
    func filesPickedBeforeATunnelIsUsedOnlyGoToTheSameFolder(sshUser: String, gateway: String, isSame: Bool) async throws {
        let sftp = Folders(usual: "/Users/\(sshUser.isEmpty ? "sam" : sshUser)/Downloads")
        let files = FileAccessModel(ssh: nil, prompts: ScriptedPrompts(), accountCredentials: { ("sam", "") })
        var computer = ComputerConfiguration(name: "Studio", host: "studio.local", username: "sam")
        (computer.tunnel.username, computer.tunnel.host) = (sshUser, gateway)
        files.sessionConnected(computer: computer, tunnel: nil, builtIn: Folders(usual: "~/Downloads", canBrowse: false))
        await files.resolveSendDestination()
        let picked = files.usualDestination
        files.sessionInterrupted()
        files.sessionConnected(computer: computer, tunnel: try await connection(sftp), builtIn: nil)
        let queue = TransferQueue()
        queue.setTransfer(files.transfer)
        queue.upload(try staged(), to: picked)
        await queue.waitUntilIdle()
        #expect(picked == .usual(shown: "~/Downloads") && sftp.directories == (isSame ? [sftp.usual] : []))
        #expect((queue.items.first?.state == .finished) == isSame)
    }

    /// Dropped where nothing on the desktop can be aimed at, before signing in or out for files: while the file is
    /// still copied aside, or while it waits for another. Bob's folder can also be missing.
    @Test(arguments: [("demo", "demo", true), ("demo", "bob", true), (nil, "demo", true), ("demo", "bob", false)] as [(String?, String, Bool)], [(false, false), (false, true), (true, false), (true, true)])
    func aDropBeforeTheAccountChangesOnlyGoesToTheSameFolder(who: (account: String?, sshUser: String, hasFolder: Bool), when: (signsOut: Bool, waitsForAnother: Bool)) async throws {
        let isSame = who.account == who.sshUser, copying = Gate(), sending = Gate()
        let builtIn = Folders(usual: "~/Downloads", canBrowse: false, gate: sending)
        let sftp = Folders(usual: "/Users/\(who.sshUser)" + (who.hasFolder ? "/Downloads" : ""), gate: sending)
        let (first, second) = when.signsOut ? (sftp, builtIn) : (builtIn, sftp)
        var server = ScriptedSSHConnector.Server()
        server.files = sftp
        let connector = ScriptedSSHConnector(server), hostKeys = InMemoryKnownHostsStore()
        await hostKeys.remember(server.hostKey, for: Endpoint(host: "test.local", port: 22))
        var scenario = fastScenario()
        scenario.fileDrags = nil
        if who.account == nil { scenario.account = nil }
        var fixture = try Fixture([scenario])
        fixture.computer.tunnel.username = who.sshUser
        fixture.ssh = SSHServices(connector: connector, hostKeys: hostKeys, keys: SSHKeyStore(secrets: fixture.secrets))
        let session = try await fixture.connectedModel(), queue = session.transfers
        session.files.setBuiltIn(builtIn)
        if when.signsOut {
            session.files.signIn()
            await session.files.waitUntilSettled()
        }

        if when.waitsForAnother {
            await copying.open()
            queue.upload(try staged(), to: .folder("/first"))
            try await waitUntil { first.directories == ["/first"] }
        }
        let count = queue.items.count, copy = try staged()
        #expect(session.fileDrags.drop(names: ["a.txt"], at: ViewPoint(x: 200, y: 150)) {
            await copying.wait()
            return [copy]
        })
        // Files offers Sign Out only while nothing is queued, but a new address for the computer closes it as well.
        if when.waitsForAnother { try await waitUntil { queue.items.count == count + 1 } }
        #expect(queue.hasActiveTransfers == when.waitsForAnother)
        if when.signsOut {
            session.files.signOut()
        } else {
            session.files.signIn()
            await session.files.waitUntilSettled()
        }
        #expect(session.files.isSignedIn != when.signsOut && connector.logins.map(\.username) == [who.sshUser])
        await copying.open()
        await sending.open()
        try await waitUntil { queue.items.count == count + 1 }
        await queue.waitUntilIdle()

        #expect(first.directories == (when.waitsForAnother ? ["/first"] : []) && second.directories == (isSame ? [second.usual] : []))
        let old = who.hasFolder || !when.signsOut ? first.usual : "Downloads"
        let stopped = who.hasFolder || when.signsOut
            ? "Files now go to “\(second.usual)” instead of “\(old)”. Open Files to send this again."
            : "“Downloads” isn’t available. Open Files to choose another folder."
        #expect(queue.items.last?.state == (isSame ? .finished : .failed(message: stopped)))
        #expect(!FileManager.default.fileExists(atPath: copy.file.path))
        session.disconnect()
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
        #expect(RemoteFolder.isSame(one, other, sameHome: true) == isSame && RemoteFolder.isSame(other, one, sameHome: true) == isSame)
        let needsHome = one.hasPrefix("~") != other.hasPrefix("~")
        #expect(RemoteFolder.isSame(one, other, sameHome: false) == (isSame && !needsHome))
    }

    // MARK: The shell hangs

    @Test func onlyAFolderTheUserWasToldNeedsTheShell() async throws {
        let files = Folders(usual: "/home/sam"), asked = Mutex(0)
        let shell = try await connection(files) {
            asked.withLock { $0 += 1 }
            return try await neverAnswer()
        }
        let queue = TransferQueue()
        queue.setTransfer(SSHFileTransfer(base: files, shell: shell, patience: .seconds(600)))
        queue.upload(try staged())
        queue.upload(try staged(), to: .folder("/data/chosen"))
        await queue.waitUntilIdle()
        #expect(files.directories == ["/home/sam", "/data/chosen"] && asked.withLock { $0 } == 0)
    }

    @Test func aSendGoesToTheFolderShownWhenTheShellHangs() async throws {
        let files = Folders(usual: "/home/sam/Downloads")
        let queue = TransferQueue()
        queue.setTransfer(SSHFileTransfer(base: files, shell: try await connection(files) { try await neverAnswer() }, patience: .milliseconds(50)))
        queue.upload(try staged(), to: .usual(shown: "/home/sam/Téléchargements"))
        await queue.waitUntilIdle()
        #expect(files.directories == ["/home/sam/Téléchargements"])
    }

    /// Dropped on a desktop that has no drags of its own: nobody was told a folder.
    @Test func aDropGoesToTheUsualFolderOrStopsWhenTheShellHangs() async throws {
        var scenario = fastScenario()
        scenario.fileDrags = nil
        let session = try await Fixture([scenario]).connectedModel()
        let files = Folders(usual: "/home/sam/Downloads")
        session.transfers.setTransfer(SSHFileTransfer(base: files, shell: try await connection(files) { try await neverAnswer() }, patience: .milliseconds(50)))
        for usual in ["/home/sam/Downloads", "/home/sam"] {
            files.usual = usual
            let (copy, count) = (try staged(), session.transfers.items.count)
            #expect(session.fileDrags.drop(names: ["a.txt"], at: ViewPoint(x: 200, y: 150)) { [copy] })
            try await waitUntil { session.transfers.items.count > count }
            await session.transfers.waitUntilIdle()
        }
        #expect(files.directories == ["/home/sam/Downloads"])
        #expect(session.transfers.items.map(\.state) == [.finished, .failed(message: "“Downloads” isn’t available. Open Files to choose another folder.")])
        session.disconnect()
    }

    /// A command that does not even end when cancelled holds up only itself, whether it took too long or its
    /// send was cancelled.
    @Test(arguments: [false, true]) func nothingIsAskedWhileAnEarlierQuestionIsStuck(cancelled: Bool) async throws {
        let files = Folders(usual: "/home/sam/Downloads"), gate = Gate(), asked = Mutex(0)
        let shell = try await connection(files) {
            asked.withLock { $0 += 1 }
            await gate.wait()
            return Data("found:/data/incoming".utf8)
        }
        let transfer = SSHFileTransfer(base: files, shell: shell, patience: cancelled ? .seconds(600) : .milliseconds(50))
        let queue = TransferQueue()
        queue.setTransfer(transfer)
        let first = queue.upload(try staged(), to: .usual(shown: "/data/incoming"))
        try await waitUntil { asked.withLock { $0 } == 1 }
        if cancelled { queue.cancel(first) }
        for _ in 0..<2 { queue.upload(try staged(), to: .usual(shown: "/data/incoming")) }
        await queue.waitUntilIdle()
        #expect(queue.items.map(\.state) == [cancelled ? .cancelled : .finished, .finished, .finished])
        #expect(files.directories == Array(repeating: "/data/incoming", count: cancelled ? 2 : 3))
        #expect(asked.withLock { $0 } == 1)
        await gate.open()
        try await settle()
        #expect(try await transfer.sendFolder(shown: nil) == "/data/incoming")
        #expect(asked.withLock { $0 } == 2)
    }

    @Test(arguments: [false, true], [false, true])
    func stoppingDuringFolderLookupNeverStartsTheUpload(interrupted: Bool, useDefault: Bool) async throws {
        let lookup = Gate()
        let files = Folders(usual: "/home/sam/Downloads") { await lookup.wait() }
        let transfer = SSHFileTransfer(base: files, shell: try await connection(files))
        let queue = TransferQueue()
        queue.setTransfer(transfer)
        let copy = try staged()
        let first = queue.upload(copy, to: useDefault ? .transferDefault : .usual(shown: files.usual))
        try await waitUntil { await lookup.hasWaiter }
        if interrupted { queue.setTransfer(nil) } else { queue.cancel(first) }
        await lookup.open()
        await queue.waitUntilIdle()
        #expect(files.directories.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: copy.file.path))
        let stopped: TransferQueue.Item.State = interrupted ? .failed(message: TransferQueue.interruptedMessage) : .cancelled
        #expect(queue.items.first?.state == stopped)

        if interrupted { queue.setTransfer(transfer) }
        queue.upload(try staged(), to: .usual(shown: files.usual))
        await queue.waitUntilIdle()
        #expect(files.directories == ["/home/sam/Downloads"] && queue.items.last?.state == .finished)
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
        let answer = Mutex("found:/home/sam/Downloads")
        let model = try await model(files) { Data(answer.withLock { $0 }.utf8) }
        await model.resolveSendDestination()
        #expect(model.sendDestination == .folder("/home/sam/Downloads"))

        // Locked: it is not offered in place of itself, though it is there.
        answer.withLock { $0 = "missing:/home/sam/Downloads\ninstead:/home/sam" }
        await model.resolveSendDestination()
        #expect(model.sendDestination == .unavailable(wanted: "/home/sam/Downloads", alternative: "/home/sam"))
        answer.withLock { $0 = "missing:/home/sam/Downloads\ninstead:" }
        await model.resolveSendDestination()
        #expect(model.sendDestination == .unavailable(wanted: "/home/sam/Downloads", alternative: nil))

        // Another was configured.
        answer.withLock { $0 = "found:/data/incoming" }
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
        let gate = Gate(), asked = Mutex(0)
        let model = try await model(Folders(usual: "/home/sam/Downloads")) {
            let number = asked.withLock { $0 += 1; return $0 }
            if number == 1 { await gate.wait() }
            return Data("found:/answer-\(number)".utf8)
        }
        let first = Task { await model.resolveSendDestination() }
        try await waitUntil { asked.withLock { $0 } == 1 }
        await model.resolveSendDestination()
        #expect(model.sendDestination == .folder("/answer-2"))
        await gate.open()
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
