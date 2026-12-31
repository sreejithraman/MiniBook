// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

public import Foundation
import Observation
public import RemoteDesktopCore

/// Answers a back end's questions for one session.
///
/// Credentials come from what the user already typed this session, then from the saved secret; only
/// when neither exists, or the server rejected them, does a prompt reach the interface. Secrets are
/// filed by the address they were saved for (``SecretKey/remoteDesktopPassword(for:)``), so a
/// computer whose address changed is asked again. An SSH key's passphrase is answered the same way
/// once the user has asked for it to be remembered, and a reconnect's first session-select offer
/// with the choice the Mac last accepted. Everything else (host keys, the server's own questions)
/// is always put to the user.
///
/// A rung of the connection ladder that uses another protocol than the computer's own (plain VNC
/// for a Mac) is never answered from the computer's saved or cached credentials: that protocol
/// proves nothing about the server and usually encrypts nothing.
@MainActor
@Observable
public final class PromptBroker: PromptHandler, FallbackPromptHandler, SecretAccessHolder {
    /// A question waiting for the user.
    public struct Pending: Identifiable, Sendable, Hashable {
        public let id: UUID
        public var prompt: SessionPrompt
        /// Asked by a rung that uses another protocol than the computer's own: the answer serves
        /// that rung for this session and is never saved.
        public var isFromFallbackRung: Bool
    }

    private struct Credentials: Equatable {
        var username: String
        var password: String
    }

    /// A password as it is saved: another one of these is another password, or for another account.
    private struct SavedPassword: Equatable {
        var revision: SecretRevision
        /// The account the saved computer names for it, if there is such a computer.
        var username: String?
    }

    /// A saved password that was sent to a server.
    private struct SentPassword {
        /// `nil` when it couldn't be told which one was sent, which is then left saved.
        var saved: SavedPassword?
        /// Read from where it is saved, rather than typed this session and then saved.
        var wasRead: Bool
    }

    /// The prompt the interface should be showing, if any.
    public private(set) var pending: Pending? {
        didSet { if pending != nil { onPending?() } }
    }
    var isAskingForLockScreenPassword: Bool {
        guard case .credentials(let request) = pending?.prompt, case .lockScreen = request.context else { return false }
        return true
    }
    /// The session it answers for, so that a question can show which computer it is about.
    @ObservationIgnored public internal(set) weak var session: SessionModel?
    /// Called when a question starts waiting for the user.
    @ObservationIgnored var onPending: (() -> Void)?

    /// The computer being connected to. Its address decides which saved secrets apply.
    @ObservationIgnored var computer: ComputerConfiguration
    /// What questions call it.
    public var asked: AskedComputer { session?.asked ?? computer.asked(as: computer.displayName, isNameGiven: false) }
    var computerName: String { asked.text }
    /// Where an SSH tunnel through `server` leads, for a question that shows the server's address already. `nil`
    /// where that address says it all.
    public func tunnelEnd(through server: String) -> AskedComputer? {
        var end = asked
        guard server.caseInsensitiveCompare(computer.shownAddress) == .orderedSame else { return end }
        end.address = nil
        return end.name == computer.shownAddress ? nil : end
    }
    private let secrets: any SecretStore
    /// The device owner's agreement for this session's protected secrets: the saved password, the
    /// tunnel's key and its passphrase. The first of them that needs it asks; the rest do not.
    public nonisolated let secretAccess: SecretAccess
    private let keys: SSHKeyStore
    private var savedUsername: String
    private var continuation: CheckedContinuation<PromptResponse, Never>?
    /// What was last sent to the server, per secret; kept so a reconnect does not ask again.
    private var sessionCredentials: [SecretKey: Credentials] = [:]
    /// The saved passwords among those last sent.
    private var sentSaved: [SecretKey: SentPassword] = [:]
    /// Credentials the user asked to remember, stored once the connection succeeds.
    private var toRemember: [SecretKey: Credentials] = [:]
    /// Saved secrets that a server turned down, or that the user asked to replace: not offered
    /// again this session.
    private var staleSaved: Set<SecretKey> = []
    /// Those of ``staleSaved`` that were turned down, removed once something else has worked (unless
    /// that is kept instead). One saved since in another window stays. So does one that requires the
    /// owner once their agreement is over: nothing then tells it from another.
    private var toRemove: [SecretKey: SavedPassword] = [:]
    /// What the user typed for a fallback rung, kept for that rung's reconnects only.
    private var fallbackCredentials: Credentials?
    /// The user names typed this session. A server that turns a sign-in down keeps its name in the form.
    private var typedUsernames: [SecretKey: String] = [:]
    private var typedFallbackUsername: String?
    /// Key passphrases that were sent, by key name; kept so a reconnect does not ask again.
    private var sessionPassphrases: [String: String] = [:]
    /// Key passphrases read from where they were saved behind the owner check.
    private var unlockedPassphrases: Set<String> = []
    /// Key passphrases the user asked to remember, stored once the connection succeeds.
    private var passphrasesToRemember: [String: String] = [:]
    /// The session-select choice answered on the attempt under way, and the last one that led to a
    /// connection.
    private var pendingChoice: SessionChoice?
    private var acceptedChoice: SessionChoice?
    /// The lock screen's password as typed this session, once the computer had checked it. One that is
    /// saved is read again each time.
    private var lockScreenPassword: (password: String, remember: Bool)?
    /// What the last answer about it asked for.
    private var remembersLockScreenPassword = false
    /// Called with the user name to save alongside a remembered password (empty when the service
    /// asked for a password only). For a computer that is not saved yet, remembering saves it.
    public var onRememberUsername: ((String) -> Void)?
    /// How a password the user asked to remember is to be kept, asked when it is stored: the
    /// computer may have been edited since. `nil` when it is no longer to be kept.
    @ObservationIgnored var protectionForRemembering: ((SecretKey) -> SecretProtection?)?
    /// The account a saved password is for now: another window may have changed it since the session
    /// took ``computer``. `nil` when the password is no longer one of the saved computer's.
    @ObservationIgnored var usernameNow: ((SecretKey) -> String?)?
    /// Whether the computer's Password Security asks for the device owner now: another window may have
    /// changed it since the session took ``computer``.
    @ObservationIgnored var ownerIsRequiredNow: (() -> Bool)?
    /// This session has once needed the device owner.
    private var isHeldToOwner = false
    /// The computer is in the library. When it is not (connected straight from the network), the
    /// sign-in sheet offers to save it instead of only its password.
    public var isComputerSaved = true

    public init(computer: ComputerConfiguration, secrets: any SecretStore, access: SecretAccess = SecretAccess { _ in true }) {
        self.computer = computer
        self.savedUsername = computer.username
        self.secrets = secrets
        secretAccess = access
        keys = SSHKeyStore(secrets: secrets)
        secrets.migrateLegacySecrets(of: computer)
    }

    /// What the system shows when the owner is asked (with Touch ID and the passcode).
    private var unlockReason: String {
        String(localized: "Sign in to “\(computerName)”.", bundle: #bundle)
    }

    /// Whether the device owner must agree before the computer's passwords are used. A session that has
    /// once needed them goes on needing them: turning the setting off must not open up what an earlier
    /// sign-in left here.
    var requiresOwner: Bool {
        isHeldToOwner || computer.passwordProtection.requiresUserPresence || ownerIsRequiredNow?() == true
    }

    /// ``requiresOwner``, kept for the rest of the session. A password it uses may also be kept more
    /// strictly than the computer says, after a change that couldn't be finished.
    private func holdToOwner(using key: SecretKey? = nil) -> Bool {
        let used = Set(sentSaved.keys).union(key.map { [$0] } ?? [])
        if requiresOwner || used.contains(where: { secrets.requiresOwner(for: $0) }) { isHeldToOwner = true }
        return isHeldToOwner
    }

    /// Whether the password for `key` may be used, asking the device owner if they are required. Only until
    /// the caller next waits: the app may leave the screen then.
    private func unlock(_ key: SecretKey, reason: String) async -> Bool {
        guard holdToOwner(using: key) else { return true }
        return await secretAccess.authenticate(reason: reason) && secretAccess.isGranted
    }

    // MARK: PromptHandler

    public nonisolated func resolve(_ prompt: SessionPrompt) async -> PromptResponse {
        await answer(prompt, onFallbackRung: false)
    }

    nonisolated func resolveOnFallbackRung(_ prompt: SessionPrompt) async -> PromptResponse {
        await answer(prompt, onFallbackRung: true)
    }

    private func answer(_ prompt: SessionPrompt, onFallbackRung: Bool) async -> PromptResponse {
        switch prompt {
        case .credentials(let request) where onFallbackRung && !request.context.isSSH:
            if request.attempt == 1, let known = fallbackCredentials {
                return .credentials(username: known.username, password: known.password)
            }
            fallbackCredentials = nil
            return await present(prompt, fromFallbackRung: true)
        case .credentials(let request):
            let key = secretKey(for: request.context)
            if request.attempt == 1 {
                if let known = sessionCredentials[key] {
                    return .credentials(username: known.username, password: known.password)
                }
                if !staleSaved.contains(key), let saved = await savedCredentials(key: key, request: request) {
                    sessionCredentials[key] = saved
                    sentSaved[key] = SentPassword(saved: savedPassword(key, sentAs: saved), wasRead: true)
                    return .credentials(username: saved.username, password: saved.password)
                }
            } else {
                forgetSent(key, wasTurnedDown: !request.isPreviousAnswerTooLong)
            }
        case .keyPassphrase(let request):
            if request.attempt == 1 {
                if let known = sessionPassphrases[request.keyName] {
                    return .passphrase(known)
                }
                if let known = await savedPassphrase(for: request.keyName) {
                    sessionPassphrases[request.keyName] = known
                    if keys.passphraseProtection(for: request.keyName).requiresUserPresence { unlockedPassphrases.insert(request.keyName) }
                    return .passphrase(known)
                }
            } else {
                sessionPassphrases[request.keyName] = nil
                passphrasesToRemember[request.keyName] = nil
            }
        case .sessionSelect(let request):
            // A reconnect after a short drop should not wait on the chooser, in the background or
            // not: the Mac's first offer gets what it accepted last time. Once the person at the
            // Mac has turned a request down, the choice is the user's again.
            if !request.previousRequestDeclined, let choice = acceptedChoice, request.choices.contains(choice) {
                pendingChoice = choice
                return .sessionChoice(choice)
            }
        case .hostKey, .keyboardInteractive:
            break
        }
        return await present(prompt, fromFallbackRung: onFallbackRung)
    }

    /// Answers a sign-in the user has not been told of from what was typed this session or is saved, and
    /// declines what only they could answer: a server's key, or anything kept behind the device owner
    /// while they have not agreed. Nothing is remembered or forgotten for it.
    func answerUnattended(_ prompt: SessionPrompt) -> PromptResponse {
        switch prompt {
        case .credentials(let request) where request.kind == .passwordOnly && request.context.isSSH:
            guard !requiresOwner || secretAccess.isGranted else { return .cancel }
            let own = secretKey(for: request.context), login = SecretKey.remoteDesktopPassword(for: computer)
            var passwords = [unattendedPassword(own)]
            // The computer's own password is the SSH password too if it is the same account.
            if request.suggestedUsername == sessionCredentials[login]?.username ?? savedUsername { passwords.append(unattendedPassword(login)) }
            var offered: [String] = []
            for case let password? in passwords where !offered.contains(password) { offered.append(password) }
            guard offered.indices.contains(request.attempt - 1) else { return .cancel }
            return .credentials(username: request.suggestedUsername ?? "", password: offered[request.attempt - 1])
        case .keyPassphrase(let request) where request.attempt == 1:
            let known = sessionPassphrases[request.keyName] ?? savedSecret(SecretKey(appWide: .keyPassphrase, name: request.keyName))
            return known.map(PromptResponse.passphrase) ?? .cancel
        default:
            return .cancel
        }
    }

    private func unattendedPassword(_ key: SecretKey) -> String? {
        if let known = sessionCredentials[key]?.password, !known.isEmpty { return known }
        return staleSaved.contains(key) ? nil : savedSecret(key)
    }

    /// What was sent is wrong, or of no use here. Forgets it so that it is not offered again; a saved
    /// one that was turned down stays saved until something else has worked.
    private func forgetSent(_ key: SecretKey, wasTurnedDown: Bool = true) {
        if let sent = sentSaved.removeValue(forKey: key) {
            staleSaved.insert(key)
            if wasTurnedDown { toRemove[key] = sent.saved }
        }
        sessionCredentials[key] = nil
        toRemember[key] = nil
    }

    /// The service gave up on the login for good, with no further question to say so.
    func loginRefused(in context: PromptContext) {
        forgetSent(secretKey(for: context))
    }

    private func savedPassphrase(for keyName: String) async -> String? {
        let key = SecretKey(appWide: .keyPassphrase, name: keyName)
        guard let passphrase = (try? await secrets.unlockedSecret(for: key, access: secretAccess, reason: unlockReason)) ?? nil, !passphrase.isEmpty else {
            return nil
        }
        return passphrase
    }

    /// The saved password for `key`, asking the device owner if it or the computer requires them. A
    /// password they did not unlock is as good as none: the user is asked for it.
    private func savedCredentials(key: SecretKey, request: CredentialRequest) async -> Credentials? {
        guard secrets.hasSecret(for: key) else { return nil }
        let wasLocked = secrets.isLocked(key)
        guard await unlock(key, reason: unlockReason),
              let password = (try? secrets.secret(for: key, access: secretAccess)) ?? nil, !password.isEmpty else {
            return nil
        }
        // Turning Password Security off couldn't be finished for this one: now the owner has agreed.
        if wasLocked, let protection = protectionForRemembering?(key), !protection.requiresUserPresence {
            try? secrets.setSecret(password, for: key, protection: protection, access: secretAccess)
        }
        let username = key.kind == .remoteDesktopPassword ? savedUsername : (request.suggestedUsername ?? savedUsername)
        if request.kind == .usernameAndPassword, username.isEmpty { return nil }
        return Credentials(username: username, password: password)
    }

    /// The saved secret, if it can be read without asking anyone (as one already unlocked can).
    private func savedSecret(_ key: SecretKey) -> String? {
        guard let secret = (try? secrets.secret(for: key, access: secretAccess)) ?? nil, !secret.isEmpty else { return nil }
        return secret
    }

    /// The saved password, on the same terms.
    private func savedPassword(_ key: SecretKey) -> SavedPassword? {
        guard let revision = (try? secrets.revision(of: key, access: secretAccess)) ?? nil else { return nil }
        return SavedPassword(revision: revision, username: usernameNow?(key))
    }

    /// The saved password if it is what `sent` holds, also for the same account: another window may
    /// have changed either since the session took them.
    private func savedPassword(_ key: SecretKey, sentAs sent: Credentials) -> SavedPassword? {
        guard savedSecret(key)?.isSamePassword(as: sent.password) == true, let saved = savedPassword(key) else { return nil }
        // Without a user name of its own, a computer is sent the one typed.
        guard let username = saved.username, !username.isEmpty else { return saved }
        return username == sent.username ? saved : nil
    }

    private func present(_ prompt: SessionPrompt, fromFallbackRung: Bool) async -> PromptResponse {
        // A back end asks one question at a time; a second one replaces a stale first.
        finish(with: .cancel)
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(returning: .cancel)
                    return
                }
                self.continuation = continuation
                self.pending = Pending(id: id, prompt: prompt, isFromFallbackRung: fromFallbackRung)
            }
        } onCancel: {
            Task { @MainActor in
                self.cancelPending(id: id)
            }
        }
    }

    private func finish(with response: PromptResponse) {
        guard let continuation else { return }
        self.continuation = nil
        pending = nil
        continuation.resume(returning: response)
    }

    // MARK: Interface

    /// The user's answer to ``pending``. `remember` applies to credentials and passphrases.
    public func reply(_ response: PromptResponse, remember: Bool = false) {
        guard let pending else { return }
        switch (pending.prompt, response) {
        case (.credentials(let request), .credentials) where request.context.isLockScreen:
            remembersLockScreenPassword = remember
        case (.credentials, .credentials(let username, let password)) where pending.isFromFallbackRung:
            fallbackCredentials = Credentials(username: username, password: password)
            typedFallbackUsername = username
        case (.credentials(let request), .credentials(let username, let password)):
            let key = secretKey(for: request.context)
            let credentials = Credentials(username: username, password: password)
            sessionCredentials[key] = credentials
            sentSaved[key] = nil
            if request.kind == .usernameAndPassword { typedUsernames[key] = username }
            // A user name that wasn't asked for is only the one known when the question was put.
            toRemember[key] = remember ? Credentials(username: request.kind == .passwordOnly ? "" : username, password: password) : nil
        case (.keyPassphrase(let request), .passphrase(let passphrase)):
            sessionPassphrases[request.keyName] = passphrase
            passphrasesToRemember[request.keyName] = remember ? passphrase : nil
        case (.sessionSelect, .sessionChoice(let choice)):
            pendingChoice = choice
        default:
            break
        }
        finish(with: response)
    }

    /// A sheet can finish dismissing after the next question has arrived.
    public func cancelPending(id: UUID) {
        guard pending?.id == id else { return }
        cancelPending()
    }

    /// Declines the pending prompt, which ends the connection attempt.
    public func cancelPending() {
        finish(with: .cancel)
    }

    /// The name to pre-fill in a credential prompt.
    public func suggestedUsername(for request: CredentialRequest) -> String {
        let key = secretKey(for: request.context)
        let typed = pending?.isFromFallbackRung == true ? typedFallbackUsername : typedUsernames[key]
        return typed ?? request.suggestedUsername ?? sessionCredentials[key]?.username ?? savedUsername
    }

    /// What was last sent to a service this session: typed by the user or taken from the saved
    /// secret. `nil` before the service has asked. File access uses the remote-desktop password to
    /// sign in over SSH without asking again.
    public func knownCredentials(for context: PromptContext) -> (username: String, password: String)? {
        sessionCredentials[secretKey(for: context)].map { ($0.username, $0.password) }
    }

    /// Whether there is a password for the computer itself: sent this session, or saved. Asks no one.
    public var hasLoginPassword: Bool { hasPassword(for: .remoteDesktop(host: "")) }

    /// Whether a service's question can be answered without the user.
    func hasPassword(for context: PromptContext) -> Bool {
        let key = secretKey(for: context)
        if let known = sessionCredentials[key] { return !known.password.isEmpty }
        return !staleSaved.contains(key) && secrets.hasSecret(for: key)
    }

    /// The account that ``loginPassword()`` is for.
    var loginUsername: String {
        sessionCredentials[secretKey(for: .remoteDesktop(host: ""))]?.username ?? savedUsername
    }

    /// The computer's own password, for typing at the remote machine: what was sent this session,
    /// else the saved one. A computer whose password requires the device owner asks them first,
    /// also for a password that was typed at sign-in and never read from behind that check. `nil`
    /// when there is none or the owner did not agree.
    public func loginPassword() async -> String? {
        guard hasLoginPassword else { return nil }
        let reason = String(localized: "Paste the password for “\(computerName)”.", bundle: #bundle)
        let key = secretKey(for: .remoteDesktop(host: ""))
        guard await unlock(key, reason: reason) else { return nil }
        if let known = sessionCredentials[key] { return known.password }
        guard let password = (try? secrets.secret(for: key, access: secretAccess)) ?? nil, !password.isEmpty else {
            return nil
        }
        return password
    }

    // MARK: The lock screen

    /// Whether the device owner must agree before the lock screen's password is typed. Not for one still to
    /// be asked for.
    var lockScreenRequiresOwner: Bool {
        requiresOwner && (lockScreenPassword != nil || secrets.hasSecret(for: .lockScreenPassword(for: computer)))
    }

    /// The password of `user`, whose desktop is locked, for typing there: the one that worked before, or else
    /// the user is asked. `check` has the computer say whether it is right. `nil` when there is none to type.
    ///
    /// A saved password that is wrong is removed. One that the computer can't check stays, but isn't given.
    func lockScreenPassword(of user: String, check: (String) async -> LinuxPassword.Verdict?) async -> String? {
        let key = SecretKey.lockScreenPassword(for: computer)
        var request = CredentialRequest(context: .lockScreen(user: user, host: computerName), kind: .passwordOnly, suggestedUsername: user)
        if lockScreenPassword != nil || secrets.hasSecret(for: key) {
            let reason = String(localized: "Unlock “\(computerName)”.", bundle: #bundle)
            guard await unlock(key, reason: reason) else { return nil }
            let saved = savedPassword(key)
            if let known = lockScreenPassword?.password ?? savedSecret(key) {
                switch await check(known) {
                case .right: return known
                case nil: return nil
                case .wrong:
                    if lockScreenPassword != nil {
                        lockScreenPassword = nil
                    } else if saved != nil, saved == savedPassword(key) {
                        try? secrets.removeSecret(for: key)
                    }
                    request.attempt += 1
                    request.previousFailure = String(localized: "The password you used before is no longer right.", bundle: #bundle)
                }
            }
        }
        while !Task.isCancelled {
            guard case .credentials(_, let typed) = await present(.credentials(request), fromFallbackRung: false), !Task.isCancelled else { return nil }
            let remember = remembersLockScreenPassword
            switch await check(typed) {
            case .right:
                lockScreenPassword = (typed, remember)
                return typed
            case nil:
                // The person sees what comes of it, but it is not kept.
                return typed
            case .wrong:
                request.attempt += 1
                request.previousFailure = String(localized: "The password is incorrect.", bundle: #bundle)
            }
        }
        return nil
    }

    /// The desktop was unlocked with the password last given: it is saved now, if that was asked for.
    func lockScreenPasswordWorked() {
        guard let worked = lockScreenPassword, worked.remember, isComputerSaved else { return }
        lockScreenPassword?.remember = false
        let key = SecretKey.lockScreenPassword(for: computer)
        guard let protection = protectionForRemembering.map({ $0(key) }) ?? computer.passwordProtection else { return }
        if (try? secrets.setSecret(worked.password, for: key, protection: protection)) != nil { lockScreenPassword = nil }
    }

    // MARK: Session life cycle

    /// The connection was established: whatever was sent is right. But for the lock screen's password, this
    /// is the only place saved secrets change: what the user asked to keep replaces them, and a saved one
    /// that was turned down goes once something else has worked.
    public func connectionSucceeded() {
        for key in staleSaved {
            guard let working = sessionCredentials[key], toRemember[key] == nil else { continue }
            if let refused = toRemove.removeValue(forKey: key), refused == savedPassword(key),
               savedSecret(key)?.isSamePassword(as: working.password) != true {
                try? secrets.removeSecret(for: key)
            }
            staleSaved.remove(key)
        }
        var stored: [SecretKey] = []
        for (key, credentials) in toRemember {
            guard let protection = protectionForRemembering.map({ $0(key) }) ?? computer.passwordProtection else { continue }
            if (try? secrets.setSecret(credentials.password, for: key, protection: protection)) != nil { stored.append(key) }
            if key.kind == .remoteDesktopPassword {
                if !credentials.username.isEmpty { savedUsername = credentials.username }
                onRememberUsername?(credentials.username)
            }
        }
        // Once every user name is saved too: an SSH account may take the computer's.
        for key in stored {
            guard let sent = sessionCredentials[key] else { continue }
            sentSaved[key] = SentPassword(saved: savedPassword(key, sentAs: sent), wasRead: false)
            staleSaved.remove(key)
            toRemove[key] = nil
        }
        toRemember.removeAll()
        // A passphrase belongs to its key, not to this computer: every computer using the key gets it.
        for (keyName, passphrase) in passphrasesToRemember {
            try? secrets.setSecret(passphrase, for: SecretKey(appWide: .keyPassphrase, name: keyName), protection: keys.passphraseProtection(for: keyName))
        }
        passphrasesToRemember.removeAll()
        if let pendingChoice {
            acceptedChoice = pendingChoice
            self.pendingChoice = nil
        }
    }

    /// Forgets the owner's agreement and what it unlocked: saved passwords that require the owner
    /// and passphrases read from behind the owner check. The next use asks the owner again. What the
    /// user typed is kept. Called when the app leaves the screen.
    public func lockProtectedSecrets() {
        secretAccess.invalidate()
        if holdToOwner() {
            for (key, sent) in sentSaved where sent.wasRead { sessionCredentials[key] = nil }
        }
        for name in unlockedPassphrases { sessionPassphrases[name] = nil }
        unlockedPassphrases.removeAll()
    }

    /// Makes the next attempt ask for the remote-desktop password, and for an SSH password the
    /// server turned down, instead of using what was typed or saved. Nothing saved is removed for
    /// that: what failed may have been something else.
    public func forgetCredentials() {
        staleSaved.insert(secretKey(for: .remoteDesktop(host: "")))
        sessionCredentials.removeAll()
        sentSaved.removeAll()
        toRemember.removeAll()
        fallbackCredentials = nil
        sessionPassphrases.removeAll()
        passphrasesToRemember.removeAll()
    }

    /// The saved secret that answers a service's credential prompt.
    private func secretKey(for context: PromptContext) -> SecretKey {
        switch context {
        case .remoteDesktop: .remoteDesktopPassword(for: computer)
        case .sshTunnel: .sshPassword(for: computer, server: computer.tunnelServer)
        case .lockScreen: .lockScreenPassword(for: computer)
        case .fileAccess(let host): .sshPassword(for: computer, server: computer.fileAccessServer(at: host))
        }
    }
}

extension PromptContext {
    fileprivate var isLockScreen: Bool { if case .lockScreen = self { true } else { false } }
}
