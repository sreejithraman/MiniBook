// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Observation
public import RemoteDesktopCore
import RemoteDesktopSimulated
import RemoteDesktopTransport
import SwiftSSH2
import Synchronization

/// Puts what went wrong with a remote file into words.
enum FileTransferFailure {
    static func message(for error: any Error) -> String {
        if isMissingFile(error) { return String(localized: "The item no longer exists on the remote computer.", bundle: #bundle) }
        return switch error {
        case SSHError.sftp(.permissionDenied):
            String(localized: "You don’t have permission to do this on the remote computer.", bundle: #bundle)
        case SSHError.transportClosed, SSHError.disconnected, TransportError.closed:
            String(localized: "The connection to the remote computer was lost.", bundle: #bundle)
        case let error as CocoaError:
            error.localizedDescription
        case let error as any LocalizedError where error.errorDescription != nil:
            error.errorDescription ?? ""
        default:
            String(describing: error)
        }
    }

    static func isMissingFile(_ error: any Error) -> Bool {
        if case SSHError.sftp(.noSuchFile) = error { return true }
        if case SimulationError.noSuchFile = error { return true }
        return false
    }
}

// MARK: - Send destination

/// Where Send Files puts files when the user has not opened a folder to send to.
public enum SendDestination: Sendable, Hashable {
    /// Still being looked up.
    case resolving
    /// Files go to the folder at this path.
    case folder(String)
    /// The usual folder is missing or cannot be written to. `alternative` is another folder that could be
    /// used, which is the user's to choose: nothing is sent there without asking.
    case unavailable(wanted: String, alternative: String?)
}

/// Where files that are queued for sending go.
public enum UploadDestination: Sendable, Hashable {
    /// Wherever the transfer that sends them puts files by itself. Nobody was told a folder, and nothing else on
    /// the computer is asked.
    case transferDefault
    /// The usual folder of the transfer that sends them, which can be another one than when they were queued.
    /// `shown` is the folder the user was told: when it turns out to be another, nothing is sent.
    case usual(shown: String?)
    /// The folder at this path, which the user opened or chose.
    case folder(String)

    /// The folder, as far as it is known.
    var path: String? {
        switch self {
        case .transferDefault: nil
        case .usual(let shown): shown
        case .folder(let path): path
        }
    }
}

/// The usual folder is not the one the user was told. Sending stops instead of using it.
struct SendFolderChanged: LocalizedError, Equatable {
    var shown: String
    var actual: String

    var errorDescription: String? {
        let names = (RemoteFolder.name(of: shown), RemoteFolder.name(of: actual))
        let (old, new) = names.0 == names.1 ? (shown, actual) : names
        return String(localized: "Files now go to “\(new)” instead of “\(old)”. Open Files to send this again.", bundle: #bundle)
    }
}

/// The usual folder for sent files is not there. Sending stops instead of using another folder.
struct SendFolderUnavailable: LocalizedError, Equatable {
    var wanted: String
    var alternative: String?

    var errorDescription: String? {
        String(localized: "“\(RemoteFolder.name(of: wanted))” isn’t available. Open Files to choose another folder.", bundle: #bundle)
    }
}

extension FileTransfer {
    /// The usual folder for sent files, for showing it and for sending there. SFTP's own answer can be another
    /// folder without saying so.
    func usualFolder(shown: String?) async throws -> String {
        if let files = self as? SSHFileTransfer { return try await files.sendFolder(shown: shown) }
        return try await defaultUploadDirectory()
    }
}

public enum RemoteFolder {
    /// What a folder is called: the last part of its path, or "/" for the root.
    public static func name(of path: String) -> String {
        path.split(separator: "/").last.map(String.init) ?? "/"
    }

    /// Whether two paths name one folder. Screen Sharing's own transfer writes the home folder as "~", which
    /// only the computer knows the path of, and which is another one for another account: `sameHome` when both
    /// are known to be the same account's.
    static func isSame(_ one: String, _ other: String, sameHome: Bool) -> Bool {
        let one = one.split(separator: "/"), other = other.split(separator: "/")
        if one == other { return true }
        guard sameHome, (one.first == "~") != (other.first == "~") else { return false }
        let (short, full) = one.first == "~" ? (one.dropFirst(), other[...]) : (other.dropFirst(), one[...])
        return !short.isEmpty && full.count > short.count && full.suffix(short.count) == short
    }
}

/// SFTP over a connection, with the folder that the desktop there keeps its downloads in. A Linux desktop
/// can have another one than "Downloads", named in its own language or chosen by its user.
final class SSHFileTransfer: FileTransfer {
    let base: any FileTransfer
    /// Without a shell, ask SFTP alone for the folder.
    let shell: (any SSHSessionHandle)?
    /// Signed in to the computer as the account the session uses, as far as is known.
    let isSessionAccount: Bool
    /// This long without an answer from the shell, it is given up: files can still move while it hangs.
    private let patience: Duration
    private let questions = Questions()

    init(base: any FileTransfer, shell: (any SSHSessionHandle)?, isSessionAccount: Bool = false, patience: Duration = .seconds(5)) {
        self.base = base
        self.shell = shell
        self.isSessionAccount = isSessionAccount
        self.patience = patience
    }

    /// The commands under way, and whether each was given up. While one that was has not ended, another would
    /// only wait behind it. One lock for both: a command can end just as it is given up.
    private final class Questions: Sendable {
        let givenUp = Mutex<[UUID: Bool]>([:])
    }

    private enum Answer {
        case text(String)
        /// There is no shell, or it failed.
        case none
        case late
    }

    var canBrowse: Bool { base.canBrowse }
    func defaultUploadDirectory() async throws -> String { try await base.defaultUploadDirectory() }
    func list(directory: String) async throws -> [RemoteFileEntry] { try await base.list(directory: directory) }
    func upload(from localFile: URL, toDirectory remoteDirectory: String) -> AsyncThrowingStream<TransferProgress, any Error> {
        base.upload(from: localFile, toDirectory: remoteDirectory)
    }
    func download(_ remotePath: String, to localFile: URL) -> AsyncThrowingStream<TransferProgress, any Error> {
        base.download(remotePath, to: localFile)
    }

    /// Prints "found:" or "missing:" and the folder, and after a missing one "instead:" and a folder that can
    /// be written to, if there is one. `xdg-user-dir` answers with the home folder when none is configured, and
    /// a Mac has no such command.
    static let command = #"sh -c 'h=$(cd && pwd); d=$(xdg-user-dir DOWNLOAD 2>/dev/null); if [ -z "$d" ] || [ "${d%/}" = "$h" ]; then d="$h/Downloads"; fi; if [ -d "$d" ] && [ -w "$d" ]; then printf "found:%s" "$d"; else a=; for f in "$h/Downloads" "$h"; do if [ "$f" != "${d%/}" ] && [ -d "$f" ] && [ -w "$f" ]; then a=$f; break; fi; done; printf "missing:%s\ninstead:%s" "$d" "$a"; fi'"#

    private func ask() async throws -> Answer {
        guard let shell else { return .none }
        guard !questions.givenUp.withLock({ $0.values.contains(true) }) else { return .late }
        let (answers, answer) = AsyncStream<Answer>.makeStream()
        let question = UUID()
        questions.givenUp.withLock { $0[question] = false }
        let asking = Task { [questions] in
            let output = try? await shell.run(Self.command)
            questions.givenUp.withLock { $0[question] = nil }
            answer.yield(output.map { .text(String(decoding: $0, as: UTF8.self)) } ?? .none)
        }
        let waiting = Task { [patience] in
            try await Task.sleep(for: patience)
            answer.yield(.late)
        }
        defer {
            questions.givenUp.withLock { $0[question]? = true }
            asking.cancel()
            waiting.cancel()
        }
        for await answer in answers { return answer }
        // Cancelled: nobody waits for the folder any more.
        throw CancellationError()
    }

    /// Throws ``SendFolderUnavailable`` when the usual folder cannot be used. `shown` is the folder last known:
    /// it is kept when the computer does not say in time, and sending to it then tells whether it is still there.
    func sendFolder(shown: String?) async throws -> String {
        switch try await ask() {
        case .text(let text):
            if let folder = Self.path(in: text, after: "found:") { return folder }
            if let missing = text.range(of: "missing:", options: .backwards) {
                let answer = String(text[missing.lowerBound...])
                let parts = answer.range(of: "\ninstead:", options: .backwards)
                if let folder = Self.path(in: String(answer[..<(parts?.lowerBound ?? answer.endIndex)]), after: "missing:") {
                    throw SendFolderUnavailable(wanted: folder, alternative: Self.path(in: answer, after: "\ninstead:"))
                }
            }
        case .late:
            if let shown, shown.hasPrefix("/") { return shown }
        case .none:
            break
        }
        // No answer from a shell: SFTP itself looks for "Downloads", and gives the home folder without one.
        let folder = try await base.defaultUploadDirectory()
        guard RemoteFolder.name(of: folder) == "Downloads" else {
            throw SendFolderUnavailable(wanted: folder == "/" ? "/Downloads" : folder + "/Downloads", alternative: folder)
        }
        return folder
    }

    /// A login shell can print a greeting of its own first.
    private static func path(in text: String, after marker: String) -> String? {
        guard let found = text.range(of: marker, options: .backwards) else { return nil }
        let path = text[found.upperBound...]
        return path.hasPrefix("/") ? String(path) : nil
    }
}

// MARK: - File access

/// Where a session's file transfer comes from, and the way to get one when it has none.
///
/// Files can come from the back end or an SSH tunnel ending at the computer itself. When the
/// tunnel runs through another server, sign in to the computer directly to browse its files.
///
/// A back end's own transfer may send and fetch without being able to list folders (Screen
/// Sharing's). Then SFTP, where there is any, is preferred for everything, and signing in over SSH
/// stays on offer as the way to browse.
@MainActor
@Observable
public final class FileAccessModel {
    public enum State: Sendable, Hashable {
        /// Files cannot be moved, and why, in words for the user.
        case unavailable(String)
        /// No file transfer yet; "Sign In over SSH" can be offered.
        case signedOut
        /// Signing in. Questions arrive through the session's prompt handler meanwhile.
        case connecting
        case ready
        /// Signing in failed, and why. Signing in can be tried again.
        case failed(String)
    }

    public private(set) var state: State = .unavailable(FileAccessModel.notConnected)
    /// The file transfer to use; non-nil exactly when ``state`` is `.ready`.
    public private(set) var transfer: (any FileTransfer)?
    /// Where Send Files puts files outside the browser. Browsing never changes it.
    public private(set) var sendDestination: SendDestination = .resolving
    /// Changes with ``transfer``. A view that shows ``sendDestination`` looks it up again for a new one.
    public private(set) var transferRevision = 0
    /// Whether ``transfer`` can list folders. Without that, files can be sent (to the transfer's
    /// default folder) but not browsed.
    public var canBrowse: Bool { transfer?.canBrowse ?? false }
    /// Signing in over SSH is under way. While a transfer that cannot browse is ready, ``state``
    /// stays `.ready` and this says so instead.
    public private(set) var isSigningIn = false
    /// Why the last sign-in failed, while a transfer that cannot browse is ready.
    public private(set) var signInFailure: String?
    /// The last sign-in ended because the user did not answer it or did not trust the server, or the
    /// server did not accept the login. Trying again would only ask again.
    @ObservationIgnored private(set) var wasTurnedDown = false
    /// The last sign-in failed because the server did not accept the login.
    @ObservationIgnored private(set) var wasRefused = false
    /// The last sign-in failed because nothing there answers for SSH.
    public var isUnanswered: Bool { signInFailure != nil && wasUnanswered }
    @ObservationIgnored private var wasUnanswered = false
    /// Called whenever ``transfer`` changes, with the new value. The session hands it to its
    /// ``TransferQueue``.
    @ObservationIgnored public var onTransferChanged: (((any FileTransfer)?) -> Void)?
    /// An SSH connection to the computer itself that commands can be run on: the tunnel's, when it
    /// ends there, or the one ``signIn()`` opened.
    public private(set) var shell: (any SSHSessionHandle)?
    /// Called whenever ``shell`` changes, with the new value.
    @ObservationIgnored public var onShellChanged: (((any SSHSessionHandle)?) -> Void)?

    private static let notConnected = String(localized: "Not connected.", bundle: #bundle)

    @ObservationIgnored private let ssh: SSHServices?
    @ObservationIgnored private let prompts: any PromptHandler
    @ObservationIgnored private let access: SecretAccess
    @ObservationIgnored private let accountCredentials: () -> (username: String, password: String)?
    @ObservationIgnored private let hasOwnPassword: (PromptContext) -> Bool
    @ObservationIgnored private let onSignedIn: () -> Void
    @ObservationIgnored private let onRefused: (PromptContext) -> Void

    @ObservationIgnored private var computer: ComputerConfiguration?
    @ObservationIgnored private var kind: ComputerKind?
    /// Where the session found the computer on this network.
    @ObservationIgnored private var nearbyHost: String?
    /// The session is connected. A connection of this model's own can outlive it (see
    /// ``sessionInterrupted()``).
    @ObservationIgnored private var isSessionConnected = false
    @ObservationIgnored private var builtIn: (any FileTransfer)?
    @ObservationIgnored private var tunnelFiles: (any FileTransfer)?
    /// The tunnel's connection, when its SSH server is the computer itself.
    @ObservationIgnored private var tunnelShell: (any SSHSessionHandle)?
    /// The connection this model opened by signing in. Never the tunnel's.
    @ObservationIgnored private var own: (handle: any SSHSessionHandle, files: any FileTransfer, address: Endpoint)?
    @ObservationIgnored private var signInTask: Task<Void, Never>?
    @ObservationIgnored private var failure: String?
    @ObservationIgnored private var lookups = 0
    /// The newest lookup of ``sendDestination`` that was answered.
    @ObservationIgnored private var answeredLookup = 0
    /// Bumped whenever a sign-in in flight stops mattering.
    @ObservationIgnored private var generation = 0

    /// - Parameters:
    ///   - ssh: What signing in connects with; `nil` where there is no SSH.
    ///   - prompts: Asked about host keys, passwords and passphrases while signing in.
    ///   - accountCredentials: The account and password already used for remote desktop this
    ///     session, if known. Tried first, so that signing in to the same account asks nothing.
    ///   - hasOwnPassword: Whether `prompts` has a password for this very sign-in. It is used instead: a
    ///     wrong one would count as a failed sign-in on the computer.
    ///   - access: Unlocks an SSH key that requires the device owner.
    ///   - onSignedIn: Called when signing in succeeded: what was typed on the way was right.
    ///   - onRefused: Called when the server did not accept the login: what was typed was wrong.
    public init(
        ssh: SSHServices?,
        prompts: any PromptHandler,
        access: SecretAccess = .denied,
        accountCredentials: @escaping () -> (username: String, password: String)? = { nil },
        hasOwnPassword: @escaping (PromptContext) -> Bool = { _ in false },
        onSignedIn: @escaping () -> Void = {},
        onRefused: @escaping (PromptContext) -> Void = { _ in }
    ) {
        self.ssh = ssh
        self.prompts = prompts
        self.access = access
        self.accountCredentials = accountCredentials
        self.hasOwnPassword = hasOwnPassword
        self.onSignedIn = onSignedIn
        self.onRefused = onRefused
    }

    /// File access for a session whose questions `broker` answers: the remote-desktop password the
    /// broker knows is tried first, and what the user asks to remember is kept on success.
    public convenience init(ssh: SSHServices?, broker: PromptBroker) {
        self.init(
            ssh: ssh,
            prompts: broker,
            access: broker.secretAccess,
            accountCredentials: { [weak broker] in broker?.knownCredentials(for: .remoteDesktop(host: "")) },
            hasOwnPassword: { [weak broker] in broker?.hasPassword(for: $0) ?? false },
            onSignedIn: { [weak broker] in broker?.connectionSucceeded() },
            onRefused: { [weak broker] in broker?.loginRefused(in: $0) }
        )
    }

    // MARK: Session life cycle

    /// The session is connected. `tunnel` is the SSH connection it runs through, if any
    /// (``ConnectionLadder/Outcome/ssh``); `builtIn` is the back end's own file transfer, if it has one.
    /// A tunnel supplies files only when its server is the computer itself.
    ///
    /// `nearbyHost` is where the session found the computer on this network, if not at its own
    /// address. Signing in dials it there, as the computer it was saved as. `kind` is what it is, if known.
    public func sessionConnected(computer: ComputerConfiguration, kind: ComputerKind? = nil, nearbyHost: String? = nil, tunnel: (any SSHSessionHandle)?, builtIn: (any FileTransfer)?) {
        abandonSignIn()
        let previous = self.computer
        self.computer = computer
        self.kind = kind
        self.nearbyHost = nearbyHost
        // A connection opened by signing in belongs to the computer, not to one session of it: a
        // reconnect keeps it, with whatever it is transferring. One that led to another address
        // was lost with the network the session left.
        if previous?.id != computer.id || own?.address != target?.address { closeOwn() }
        isSessionConnected = true
        self.builtIn = builtIn
        tunnelShell = computer.tunnelServerIsComputer ? tunnel : nil
        tunnelFiles = tunnelShell.map {
            SSHFileTransfer(base: $0.makeFileTransfer(), shell: $0, isSessionAccount: isSessionAccount(computer.tunnelUsername))
        }
        failure = nil
        refresh(transferChanged: true)
    }

    /// The back end's own file transfer appeared or went away while connected.
    public func setBuiltIn(_ transfer: (any FileTransfer)?) {
        guard isSessionConnected else { return }
        builtIn = transfer
        // The shell is not the back end's, and whatever it is being used for goes on.
        refresh(transferChanged: true, shellChanged: false)
    }

    /// The session dropped and may come back: reconnecting, or ended with Retry on offer. File
    /// transfer that came with it (the back end's, the tunnel's) goes; a connection this model
    /// opened by signing in does not depend on the session, so it stays, transfers and all.
    public func sessionInterrupted() {
        abandonSignIn()
        isSessionConnected = false
        builtIn = nil
        tunnelFiles = nil
        tunnelShell = nil
        failure = nil
        refresh(transferChanged: true)
    }

    /// The session is over for good. Closes a connection this model opened; the tunnel's
    /// connection is the session's to close.
    public func sessionEnded() {
        sessionInterrupted()
        computer = nil
        if own != nil {
            closeOwn()
            refresh(transferChanged: true)
        }
    }

    // MARK: Sending

    /// How to queue files for the folder that ``sendDestination`` tells the user.
    public var usualDestination: UploadDestination {
        if case .folder(let path) = sendDestination { .usual(shown: path) } else { .usual(shown: nil) }
    }

    /// Finds out where Send Files puts files. The folder can have been made, removed or locked since the last
    /// time, so it is looked for again; ``sendDestination`` keeps the last answer until then.
    public func resolveSendDestination() async {
        guard let transfer else { return }
        let revision = transferRevision
        lookups += 1
        let lookup = lookups
        let found: SendDestination
        do {
            found = .folder(try await transfer.usualFolder(shown: usualDestination.path))
        } catch let error as SendFolderUnavailable {
            found = .unavailable(wanted: error.wanted, alternative: error.alternative)
        } catch {
            found = .unavailable(wanted: "Downloads", alternative: nil)
        }
        // An answer to a later question can have come first.
        guard revision == transferRevision, lookup > answeredLookup, !Task.isCancelled else { return }
        answeredLookup = lookup
        if sendDestination != found { sendDestination = found }
    }

    // MARK: Signing in

    /// Whether ``signIn()`` would do anything: connected, SSH exists, and there is no file transfer
    /// or only one that cannot browse.
    public var canSignIn: Bool {
        switch state {
        case .signedOut, .failed: true
        case .ready: ssh != nil && !canBrowse && own == nil && tunnelFiles == nil && signInTask == nil
        case .unavailable, .connecting: false
        }
    }

    /// Whether files come from a connection ``signIn()`` opened, which ``signOut()`` would close.
    public var isSignedIn: Bool { own != nil }

    /// Opens an SSH connection to the computer itself, with the session's account, for files.
    public func signIn() {
        guard canSignIn, let ssh, var target, let address = target.address else { return }
        let known = accountCredentials()
        if target.username.trimmingCharacters(in: .whitespaces).isEmpty, let known, !known.username.isEmpty {
            target.username = known.username
        }
        let purpose = PromptContext.fileAccess(host: target.server.host)
        // The remote-desktop password is the SSH password only if it is the same account.
        let preset = hasOwnPassword(purpose) ? nil : known.flatMap { $0.username == target.username && !$0.password.isEmpty ? $0.password : nil }
        failure = nil
        wasTurnedDown = false
        wasRefused = false
        wasUnanswered = false
        generation += 1
        let token = generation
        let prompts = CurrentSignInPrompts(prompts: prompts) { [weak self] in self?.generation == token }
        let access = access
        let isSessionAccount = isSessionAccount(target.username)
        signInTask = Task { [weak self] in
            let result: Result<any SSHSessionHandle, SSHConnectionError>
            do throws(SSHConnectionError) {
                result = .success(try await ssh.open(target, prompts: prompts, access: access, presetPassword: preset, purpose: purpose))
            } catch {
                result = .failure(error)
            }
            guard let self, self.generation == token else {
                // Signed out or disconnected meanwhile: nobody wants this connection any more.
                if case .success(let handle) = result { await handle.close() }
                return
            }
            self.signInTask = nil
            switch result {
            case .success(let handle):
                self.own = (handle, SSHFileTransfer(base: handle.makeFileTransfer(), shell: handle, isSessionAccount: isSessionAccount), address)
                self.onSignedIn()
            case .failure(.cancelled):
                self.wasTurnedDown = true
            case .failure(let error):
                self.wasRefused = error == .authenticationFailed
                if self.wasRefused { self.onRefused(purpose) }
                self.wasTurnedDown = error == .hostKeyRejected || self.wasRefused
                if case .unreachable(let cause) = error, cause != .localNetworkDenied { self.wasUnanswered = true }
                self.failure = error.fileAccessMessage(server: target.server, on: self.kind)
            }
            self.refresh(transferChanged: self.own != nil)
        }
        refresh(transferChanged: false)
    }

    /// Whether signing in uses the key chosen for the computer. One for a tunnel through another
    /// server does not apply.
    var usesChosenKey: Bool { ssh != nil && computer?.tunnelServerIsComputer == true }

    /// Signs in with this key from now on.
    func chooseKey(named name: String) {
        computer?.tunnel.keyName = name
    }

    /// Stops signing in, or closes the connection ``signIn()`` opened. Does nothing to file transfer
    /// that comes from the tunnel or the back end.
    public func signOut() {
        guard signInTask != nil || own != nil || failure != nil else { return }
        abandonSignIn()
        let hadOwn = own != nil
        closeOwn()
        failure = nil
        refresh(transferChanged: hadOwn)
    }

    /// Suspends until a sign-in in flight has finished.
    public func waitUntilSettled() async {
        while let signInTask {
            await signInTask.value
        }
    }

    /// Whether an SSH login with this name is the account that the session signed in with. Not when either is unknown.
    private func isSessionAccount(_ username: String) -> Bool {
        let name = username.trimmingCharacters(in: .whitespaces)
        return !name.isEmpty && accountCredentials()?.username.trimmingCharacters(in: .whitespaces) == name
    }

    /// The computer's SSH server, where this session can reach it.
    private var target: SSHTarget? {
        guard var target = computer?.fileAccessTarget else { return nil }
        target.address = Endpoint(host: nearbyHost ?? target.server.host, port: target.server.port)
        return target
    }

    private func abandonSignIn() {
        generation += 1
        signInTask?.cancel()
        signInTask = nil
    }

    private func closeOwn() {
        guard let handle = own?.handle else { return }
        own = nil
        Task { await handle.close() }
    }

    /// Derives ``state`` and ``transfer`` from what there is.
    private func refresh(transferChanged: Bool, shellChanged: Bool = true) {
        let candidates = [builtIn, tunnelFiles, own?.files].compactMap { $0 }
        let files = candidates.first { $0.canBrowse } ?? candidates.first
        isSigningIn = signInTask != nil
        signInFailure = failure
        if files != nil {
            state = .ready
        } else if !isSessionConnected {
            state = .unavailable(Self.notConnected)
        } else if signInTask != nil {
            state = .connecting
        } else if let failure {
            state = .failed(failure)
        } else if ssh == nil {
            state = .unavailable(String(localized: "File transfer isn’t available with this computer.", bundle: #bundle))
        } else {
            state = .signedOut
        }
        if transferChanged {
            transfer = files
            transferRevision += 1
            sendDestination = .resolving
            onTransferChanged?(files)
        }
        if transferChanged, shellChanged {
            // While the session is down there is no desktop to run anything for.
            shell = isSessionConnected ? tunnelShell ?? own?.handle : nil
            onShellChanged?(shell)
        }
    }
}

/// Passes on the questions of a sign-in that still matters. One given up can have a question on
/// its way: the server's are put from a callback that being cancelled does not reach.
private struct CurrentSignInPrompts: PromptHandler {
    let prompts: any PromptHandler
    let isCurrent: @MainActor @Sendable () -> Bool

    func resolve(_ prompt: SessionPrompt) async -> PromptResponse {
        guard await isCurrent() else { return .cancel }
        return await prompts.resolve(prompt)
    }
}

// MARK: - Browsing

/// One remote folder's contents, with the means to move around.
@MainActor
@Observable
public final class RemoteFileBrowserModel {
    /// One step of the path from the root to the folder shown.
    public struct Crumb: Sendable, Hashable, Identifiable {
        public var name: String
        public var path: String
        public var id: String { path }
    }

    /// The folder shown, as an absolute path. Empty until the starting folder is known.
    public private(set) var path = ""
    /// The folder's contents: folders first, then by name as the Finder orders them. Nothing is hidden.
    public private(set) var entries: [RemoteFileEntry] = []
    public private(set) var isLoading = false
    /// Why the folder could not be read, if it could not.
    public private(set) var errorMessage: String?

    @ObservationIgnored private let transfer: any FileTransfer
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var generation = 0

    /// Starts loading at once. Without `startDirectory`, browsing starts in the home folder: the
    /// folder that holds the back end's upload folder ("Downloads"), or that folder itself.
    public init(transfer: any FileTransfer, startDirectory: String? = nil) {
        self.transfer = transfer
        load(startDirectory.map(Self.normalized), keepingEntries: false)
    }

    /// Both Send and Drop need a folder the browser has successfully opened.
    public var uploadDestination: UploadDestination? {
        guard !isLoading, errorMessage == nil, !path.isEmpty else { return nil }
        return .folder(path)
    }

    public var canGoUp: Bool { !path.isEmpty && path != "/" }

    /// The path from the root to the folder shown, for a path bar. The root is called "/".
    public var breadcrumbs: [Crumb] {
        guard !path.isEmpty else { return [] }
        var crumbs = [Crumb(name: "/", path: "/")]
        var current = ""
        for component in path.split(separator: "/") {
            current += "/" + component
            crumbs.append(Crumb(name: String(component), path: current))
        }
        return crumbs
    }

    /// Shows a folder's contents. Does nothing for a file.
    public func open(_ entry: RemoteFileEntry) {
        guard entry.isDirectory else { return }
        go(to: entry.path)
    }

    /// Shows the folder at `path`: a breadcrumb, or somewhere typed.
    public func go(to path: String) {
        load(Self.normalized(path), keepingEntries: false)
    }

    public func goUp() {
        guard canGoUp else { return }
        go(to: Self.parent(of: path))
    }

    /// Reads the folder shown again.
    public func reload() {
        load(path.isEmpty ? nil : path, keepingEntries: true)
    }

    /// Suspends until nothing is loading. For tests.
    public func waitUntilLoaded() async {
        while let loadTask {
            await loadTask.value
            if self.loadTask == loadTask { break }
        }
    }

    private func load(_ target: String?, keepingEntries: Bool) {
        generation += 1
        let token = generation
        loadTask?.cancel()
        isLoading = true
        errorMessage = nil
        if let target, target != path || !keepingEntries {
            path = target
            entries = []
        }
        let transfer = transfer
        loadTask = Task { [weak self] in
            var directory = target
            let outcome: Result<[RemoteFileEntry], any Error>
            do {
                if directory == nil {
                    directory = Self.home(forUploadDirectory: try await transfer.defaultUploadDirectory())
                }
                outcome = .success(Self.sorted(try await transfer.list(directory: directory ?? "/")))
            } catch {
                outcome = .failure(error)
            }
            guard let self, self.generation == token else { return }
            self.loadTask = nil
            self.isLoading = false
            self.path = directory ?? ""
            switch outcome {
            case .success(let entries):
                self.entries = entries
            case .failure(let error):
                self.entries = []
                self.errorMessage = FileTransferFailure.isMissingFile(error)
                    ? String(localized: "This folder no longer exists.", bundle: #bundle)
                    : FileTransferFailure.message(for: error)
            }
        }
    }

    // MARK: Pure helpers

    /// Folders first, then by name with numbers in numeric order and case ignored.
    nonisolated static func sorted(_ entries: [RemoteFileEntry]) -> [RemoteFileEntry] {
        entries.sorted {
            if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.name < $1.name : order == .orderedAscending
        }
    }

    /// An absolute path without doubled or trailing slashes.
    nonisolated static func normalized(_ path: String) -> String {
        "/" + path.split(separator: "/").joined(separator: "/")
    }

    nonisolated static func parent(of path: String) -> String {
        "/" + path.split(separator: "/").dropLast().joined(separator: "/")
    }

    /// Where browsing starts, given where uploads go: above "Downloads", or in the folder itself.
    nonisolated static func home(forUploadDirectory directory: String) -> String {
        let path = normalized(directory)
        return path.split(separator: "/").last == "Downloads" ? parent(of: path) : path
    }
}
