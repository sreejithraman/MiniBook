// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

public import Foundation
import Observation

/// The add/edit form's state. Works on a copy; nothing is stored until ``save()``.
@MainActor
@Observable
public final class ComputerEditorModel: Identifiable {
    public let id = UUID()
    public let isNew: Bool
    public var configuration: ComputerConfiguration
    /// The address exactly as typed; split into host, port and user name when saved or committed.
    public var address: String
    /// Port as text so the field can be empty ("default").
    public var portText: String
    /// Another address of the same computer, as typed; empty for none.
    public var awayAddress: String
    public var tunnelPortText: String
    public var password: String
    public var tunnelPassword: String
    /// A password is saved that only the device owner can read. The field stays empty, and
    /// ``password`` with it, until ``unlockPasswords()``; left so, the saved password is kept.
    public private(set) var isPasswordLocked = false
    /// The same for the SSH tunnel's password and ``tunnelPassword``.
    public private(set) var isTunnelPasswordLocked = false
    /// Why the last ``save()`` did not save.
    public var problem: String?
    /// A ``save()`` is under way, perhaps waiting for the owner.
    public private(set) var isSaving = false

    private let original: ComputerConfiguration
    private var originalPassword: String
    private var originalTunnelPassword: String
    private let repository: ComputerRepository
    private let secrets: any SecretStore
    private let clock: any AppClock
    /// Confirms the owner before a protected password is read.
    public let owner: OwnerAuthentication
    private let network: NetworkSurroundings
    private let onSave: () -> Void
    /// The SSH password for the computer's files is saved somewhere else than the form shows.
    private let hasOtherSSHPassword: Bool
    /// What Tailscale calls the hosts typed so far, once they have been looked up.
    private var tailscaleNames: [String: String] = [:]
    /// The address ``useFullName()`` replaced, and the name it was replaced with.
    private var renamed: (from: String, to: String)?

    init(
        configuration: ComputerConfiguration,
        isNew: Bool,
        repository: ComputerRepository,
        secrets: any SecretStore,
        clock: any AppClock,
        owner: OwnerAuthentication = .simulated,
        network: NetworkSurroundings = .quiet,
        onSave: @escaping () -> Void
    ) {
        self.isNew = isNew
        var configuration = configuration
        // A key that is gone (deleted, or not restored to this device) is shown, and saved, as none.
        if let keyName = configuration.tunnel.keyName, Self.isAbsent(SecretKey(appWide: .sshKeyInfo, name: keyName), from: secrets) {
            configuration.tunnel.keyName = nil
        }
        self.configuration = configuration
        self.original = configuration
        self.repository = repository
        self.secrets = secrets
        self.clock = clock
        self.owner = owner
        self.network = network
        self.onSave = onSave
        address = configuration.host
        awayAddress = configuration.awayHost
        portText = configuration.port.map(String.init) ?? ""
        tunnelPortText = configuration.tunnel.port == 22 ? "" : String(configuration.tunnel.port)
        secrets.migrateLegacySecrets(of: configuration)
        let (savedPassword, passwordLocked) = Self.load(.remoteDesktopPassword(for: configuration), from: secrets)
        let (savedTunnelPassword, tunnelPasswordLocked) = Self.load(.sshPassword(for: configuration, server: configuration.tunnelServer), from: secrets)
        isPasswordLocked = passwordLocked
        isTunnelPasswordLocked = tunnelPasswordLocked
        password = savedPassword
        tunnelPassword = savedTunnelPassword
        originalPassword = savedPassword
        originalTunnelPassword = savedTunnelPassword
        hasOtherSSHPassword = Self.otherSSHKeys(of: configuration).contains { secrets.hasSecret(for: $0) }
    }

    /// Where the computer's SSH passwords are filed, apart from the one the form shows.
    private static func otherSSHKeys(of computer: ComputerConfiguration) -> Set<SecretKey> {
        sshKeys(of: computer).subtracting([.sshPassword(for: computer, server: computer.tunnelServer)])
    }

    private static func sshKeys(of computer: ComputerConfiguration) -> Set<SecretKey> {
        Set(computer.sshServers.map { .sshPassword(for: computer, server: $0) })
    }

    /// Whether the store says there is nothing for `key`: not merely that it could not be read.
    private static func isAbsent(_ key: SecretKey, from secrets: any SecretStore) -> Bool {
        do {
            return try secrets.secret(for: key) == nil
        } catch {
            return false
        }
    }

    /// A saved password, without asking anyone: empty and locked when only the owner can read it.
    private static func load(_ key: SecretKey, from secrets: any SecretStore) -> (password: String, isLocked: Bool) {
        do {
            return (try secrets.secret(for: key) ?? "", false)
        } catch SecretStoreError.authenticationRequired {
            return ("", true)
        } catch {
            return ("", false)
        }
    }

    // MARK: Derived state

    public var title: String { isNew ? String(localized: "New Computer", bundle: #bundle) : String(localized: "Edit Computer", bundle: #bundle) }

    /// The name shown as the placeholder when the Name field is empty.
    public var namePlaceholder: String {
        ParsedAddress(address)?.host ?? String(localized: "Optional", bundle: #bundle)
    }

    public var isAddressValid: Bool { ParsedAddress(address) != nil }

    public var isPortValid: Bool { portText.isEmpty || (UInt16(portText) ?? 0) > 0 }
    public var isTunnelPortValid: Bool { tunnelPortText.isEmpty || (UInt16(tunnelPortText) ?? 0) > 0 }

    public var isAwayAddressValid: Bool { awayAddressProblem == nil }

    public var canSave: Bool { isAddressValid && isAwayAddressValid && isPortValid && isTunnelPortValid && !isSaving }

    /// Whether a password is saved or typed, the remote-desktop one or one for SSH, which the
    /// Password Security options apply to.
    public var hasPassword: Bool {
        !password.isEmpty || isPasswordLocked || !tunnelPassword.isEmpty || isTunnelPasswordLocked || hasOtherSSHPassword
    }

    public var hasChanges: Bool {
        resolved() != original || password != originalPassword || tunnelPassword != originalTunnelPassword
    }

    /// Shown under the address field once something invalid has been typed.
    public var addressProblem: String? {
        address.trimmingCharacters(in: .whitespaces).isEmpty || isAddressValid
            ? nil
            : String(localized: "Enter a host name or IP address.", bundle: #bundle)
    }

    /// The same for the away address.
    public var awayAddressProblem: String? {
        // Not shown, nor used, with a tunnel.
        guard !isTunnelEnabled, !awayAddress.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        guard let parsed = ParsedAddress(awayAddress) else { return String(localized: "Enter a host name or IP address.", bundle: #bundle) }
        guard let port = parsed.port, port != resolved().endpoint.port else { return nil }
        return String(localized: "The away address uses the same port as the first one. Enter it without a port.", bundle: #bundle)
    }

    /// The full Tailscale name to offer in place of the address: its short name only works while
    /// Tailscale is connected, and connecting on demand needs the full one.
    public var suggestedFullName: String? {
        tailscaleName(for: address).flatMap { $0.isLocal ? nil : $0.name }
    }

    /// The Tailscale name to offer as the away address of a computer saved under its name at home.
    public var suggestedAwayName: String? {
        guard !isTunnelEnabled, awayAddress.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return tailscaleName(for: address).flatMap { $0.isLocal ? $0.name : nil }
    }

    /// ``suggestedFullName`` for the away address.
    public var suggestedFullAwayName: String? {
        isTunnelEnabled ? nil : tailscaleName(for: awayAddress)?.name
    }

    private func tailscaleName(for address: String) -> (name: String, isLocal: Bool)? {
        guard let host = ParsedAddress(address)?.host, let name = tailscaleNames[host] else { return nil }
        return (name, isLocalName(host))
    }

    private func isLocalName(_ host: String) -> Bool {
        TailscaleAddress.withoutTrailingDot(host).lowercased().hasSuffix(".local")
    }

    public var isTunnelEnabled: Bool { configuration.tunnel.isEnabled }

    /// The mode the picker shows: forced to Standard while the tunnel is on, without losing the
    /// user's own choice for when it is turned off again.
    public var effectiveMode: ComputerConfiguration.Mode { configuration.effectiveMode }

    // MARK: Intents

    /// Asks the device owner once, then shows the saved passwords in their fields. Returns whether
    /// they are unlocked; if the owner declines, the fields stay empty and the passwords saved.
    @discardableResult
    public func unlockPasswords() async -> Bool {
        await unlockPasswords(with: owner.makeAccess())
    }

    private func unlockPasswords(with access: SecretAccess) async -> Bool {
        guard isPasswordLocked || isTunnelPasswordLocked else { return true }
        let reason = String(localized: "Show the saved passwords of “\(original.displayName)”.", bundle: #bundle)
        func unlock(_ key: SecretKey) async -> String? {
            (try? await secrets.unlockedSecret(for: key, access: access, reason: reason)) ?? nil
        }
        if isPasswordLocked {
            guard let saved = await unlock(.remoteDesktopPassword(for: original)) else { return false }
            isPasswordLocked = false
            // Unlocking is not editing: the form has no more changes than before.
            if password.isEmpty { password = saved }
            originalPassword = saved
        }
        if isTunnelPasswordLocked {
            guard let saved = await unlock(.sshPassword(for: original, server: original.tunnelServer)) else { return false }
            isTunnelPasswordLocked = false
            if tunnelPassword.isEmpty { tunnelPassword = saved }
            originalTunnelPassword = saved
        }
        return true
    }

    /// Moves a pasted `user@host:port` into the separate fields.
    public func commitAddress() {
        guard let parsed = ParsedAddress(address) else { return }
        address = parsed.host
        if let port = parsed.port { portText = String(port) }
        if let username = parsed.username, configuration.username.isEmpty { configuration.username = username }
    }

    /// Asks Tailscale for the full name of the computer in the address or away address field, for
    /// the suggestions. Call again whenever the field changes, cancelling the call before. Nothing
    /// is asked while Tailscale is not connected: another resolver cannot know, and need not hear of it.
    public func lookUpTailscaleName(of address: String) async {
        // Not for every letter typed.
        do { try await clock.sleep(for: .milliseconds(500)) } catch { return }
        guard let host = ParsedAddress(address)?.host, tailscaleNames[host] == nil, canHaveTailscaleName(host),
              network.hasTailscaleAddress(), let name = await network.fullTailscaleName(host)
        else { return }
        tailscaleNames[host] = name
    }

    /// A Tailscale address, a name without a domain, or a name on this network.
    private func canHaveTailscaleName(_ host: String) -> Bool {
        TailscaleAddress.isInRange(host) || isLocalName(host) || !host.contains { $0 == "." || $0 == ":" }
    }

    public func useFullName() {
        guard let name = suggestedFullName, let host = ParsedAddress(address)?.host else { return }
        commitAddress()
        renamed = (host, name)
        address = name
    }

    public func useAwayName() {
        guard let name = suggestedAwayName ?? suggestedFullAwayName else { return }
        awayAddress = name
    }

    /// The configuration as it would be saved.
    public func resolved() -> ComputerConfiguration {
        var result = configuration
        if let parsed = ParsedAddress(address) {
            result.host = parsed.host
            result.port = parsed.port ?? UInt16(portText)
            if let username = parsed.username, result.username.isEmpty { result.username = username }
        } else {
            result.host = address.trimmingCharacters(in: .whitespaces)
            result.port = UInt16(portText)
        }
        result.awayHost = ParsedAddress(awayAddress)?.host ?? ""
        result.name = result.name.trimmingCharacters(in: .whitespaces)
        result.username = result.username.trimmingCharacters(in: .whitespaces)
        result.tunnel.port = UInt16(tunnelPortText) ?? 22
        result.tunnel.host = result.tunnel.host.trimmingCharacters(in: .whitespaces)
        result.tunnel.username = result.tunnel.username.trimmingCharacters(in: .whitespaces)
        return result
    }

    /// Stores the computer and its secrets. Returns the saved configuration, or `nil` when it is
    /// invalid, a protected password that has to be stored anew stayed locked, or it could not be
    /// (``problem`` says so). Password Security applies to all of the computer's passwords.
    @discardableResult
    public func save() async -> ComputerConfiguration? {
        guard canSave else { return nil }
        isSaving = true
        defer { isSaving = false }
        var result = resolved()
        // Nothing can be required on a device without a passcode.
        if owner.check() == .unavailable { result.passwordProtection.requiresUserPresence = false }
        let passwordKey = SecretKey.remoteDesktopPassword(for: result)
        let tunnelPasswordKey = SecretKey.sshPassword(for: result, server: result.tunnelServer)
        let protectionChanged = result.passwordProtection != original.passwordProtection
        let isRenamed = isRenamed(to: result)
        let access = owner.makeAccess()
        problem = nil
        // A password only the owner can read has to be read to be filed anew.
        if isRenamed, isPasswordLocked, password.isEmpty, await !unlockPasswords(with: access) {
            problem = Self.notMoved
            return nil
        }
        // A locked password that stays where it is must be read to be stored the new way.
        let mustUnlock = (passwordKey == .remoteDesktopPassword(for: original) && isPasswordLocked && password.isEmpty)
            || (tunnelPasswordKey == .sshPassword(for: original, server: original.tunnelServer) && isTunnelPasswordLocked && tunnelPassword.isEmpty)
        if protectionChanged, mustUnlock, await !unlockPasswords(with: access) {
            problem = Self.protectionNotChanged
            return nil
        }
        var otherSSHPasswords: [SecretKey: String] = [:]
        if protectionChanged {
            let reason = String(localized: "Change how the saved passwords of “\(original.displayName)” are protected.", bundle: #bundle)
            for key in Self.otherSSHKeys(of: result) where secrets.hasSecret(for: key) {
                guard let saved = (try? await secrets.unlockedSecret(for: key, access: access, reason: reason)) ?? nil else {
                    problem = Self.protectionNotChanged
                    return nil
                }
                otherSSHPasswords[key] = saved
            }
        }
        if isRenamed, !fileUnderNewName(result) {
            problem = Self.notMoved
            return nil
        }
        repository.save(result, now: clock.now)
        store(
            password, original: originalPassword, for: passwordKey, was: .remoteDesktopPassword(for: original),
            protection: result.passwordProtection, keepsLocked: isPasswordLocked, rewrite: protectionChanged
        )
        store(
            tunnelPassword, original: originalTunnelPassword,
            for: tunnelPasswordKey, was: .sshPassword(for: original, server: original.tunnelServer),
            protection: result.passwordProtection, keepsLocked: isTunnelPasswordLocked, rewrite: protectionChanged
        )
        if SecretKey.provenIdentity(for: result) != .provenIdentity(for: original) {
            // Another address may be another machine: it has proved nothing yet, and what it
            // encrypts is its own affair.
            try? secrets.removeSecret(for: .provenIdentity(for: original))
            try? secrets.removeSecret(for: .encryptedBefore(for: original))
        } else if protectionChanged {
            // The marks go where the password goes, so that a device it reaches knows them too.
            for mark in [SecretKey.provenIdentity(for: result), .encryptedBefore(for: result)] {
                if let value = (try? secrets.secret(for: mark)) ?? nil {
                    try? secrets.setSecret(value, for: mark, protection: result.passwordProtection.withoutUserPresence)
                }
            }
        }
        for (key, saved) in otherSSHPasswords {
            try? secrets.setSecret(saved, for: key, protection: result.passwordProtection)
        }
        // What was signed in to over SSH at a former address is not what the new one leads to.
        for key in Self.sshKeys(of: original).subtracting(Self.sshKeys(of: result)) {
            try? secrets.removeSecret(for: key)
        }
        onSave()
        return result
    }

    /// Whether `result` only names the computer differently: its Tailscale address or short name
    /// became the full name Tailscale gave for it, all else about the route being the same. Only
    /// for a computer that proved its identity.
    private func isRenamed(to result: ComputerConfiguration) -> Bool {
        guard let renamed else { return false }
        return result.host == renamed.to && original.host == renamed.from
            && result.port == original.port && !result.tunnel.isEnabled && !original.tunnel.isEnabled
            && result.backendID == BackendID.appleScreenSharing && secrets.hasSecret(for: .provenIdentity(for: original))
    }

    /// Files the password, and the marks that go with it, under the computer's new name: all of
    /// them or none. The marks go first, as the computer has to prove itself again under that name
    /// before the password is used, so that a wrong name gives nothing away.
    private func fileUnderNewName(_ result: ComputerConfiguration) -> Bool {
        let marks: [(old: SecretKey, new: SecretKey)] = [
            (.provenIdentity(for: original), .provenIdentity(for: result)),
            (.encryptedBefore(for: original), .encryptedBefore(for: result)),
        ]
        let passwordKey = SecretKey.remoteDesktopPassword(for: result)
        do {
            for mark in marks {
                guard let value = try secrets.secret(for: mark.old) else { continue }
                try secrets.setSecret(value, for: mark.new, protection: result.passwordProtection.withoutUserPresence)
            }
            if !password.isEmpty { try secrets.setSecret(password, for: passwordKey, protection: result.passwordProtection) }
            return true
        } catch {
            for key in marks.map(\.new) + [passwordKey] { try? secrets.removeSecret(for: key) }
            return false
        }
    }

    private static let protectionNotChanged = String(localized: "Password Security can’t change without unlocking the saved passwords.", bundle: #bundle)
    private static let notMoved = String(localized: "The saved password couldn’t be moved to the full Tailscale name, so nothing was saved.", bundle: #bundle)

    /// Saves a password for the address it now goes to. A password is filed by address, and one
    /// shown in the form for the old address is not sent to a new one unless the user typed it
    /// again: an edited address may be another machine. An empty field removes the password,
    /// unless it was never unlocked (`keepsLocked`). `rewrite` stores it again as `protection` says.
    private func store(
        _ secret: String, original: String, for key: SecretKey, was oldKey: SecretKey,
        protection: SecretProtection, keepsLocked: Bool, rewrite: Bool
    ) {
        if key != oldKey {
            try? secrets.removeSecret(for: oldKey)
            guard secret != original else { return }
        }
        if secret.isEmpty {
            if !keepsLocked { try? secrets.removeSecret(for: key) }
        } else if secret != original || rewrite {
            try? secrets.setSecret(secret, for: key, protection: protection)
        }
    }
}
