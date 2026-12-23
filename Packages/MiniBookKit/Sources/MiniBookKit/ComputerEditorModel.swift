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
    /// The hardware address for waking the computer, as typed; empty for none.
    public var wakeAddressText: String
    private let originalWakeAddressText: String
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

    /// What the form would save if nothing were edited.
    private var original: ComputerConfiguration
    /// What the computer was seen to be when the form opened: remembered, or nearby for a new one.
    private let kind: ComputerKind?
    private var originalPassword: String
    private var originalTunnelPassword: String
    private let repository: ComputerRepository
    private let secrets: any SecretStore
    private let clock: any AppClock
    /// Confirms the owner before a protected password is read.
    public let owner: OwnerAuthentication
    private let network: NetworkSurroundings
    private let onSave: () -> Void
    /// A password is saved that the form doesn't show, as for the computer's files.
    private let hasOtherPassword: Bool
    /// What Tailscale calls the hosts typed so far, once they have been looked up.
    private var tailscaleNames: [String: String] = [:]

    init(
        configuration: ComputerConfiguration,
        kind: ComputerKind? = nil,
        isNew: Bool,
        repository: ComputerRepository,
        secrets: any SecretStore,
        clock: any AppClock,
        owner: OwnerAuthentication = .simulated,
        network: NetworkSurroundings = .quiet,
        onSave: @escaping () -> Void
    ) {
        self.isNew = isNew
        let configuration = Self.withoutAbsentKey(configuration, secrets: secrets)
        self.configuration = configuration
        self.original = configuration
        self.kind = kind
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
        wakeAddressText = configuration.wakeAddress?.description ?? ""
        originalWakeAddressText = configuration.wakeAddress?.description ?? ""
        secrets.migrateLegacySecrets(of: configuration)
        let (savedPassword, passwordLocked) = Self.load(.remoteDesktopPassword(for: configuration), from: secrets)
        let (savedTunnelPassword, tunnelPasswordLocked) = Self.load(.sshPassword(for: configuration, server: configuration.tunnelServer), from: secrets)
        isPasswordLocked = passwordLocked
        isTunnelPasswordLocked = tunnelPasswordLocked
        password = savedPassword
        tunnelPassword = savedTunnelPassword
        originalPassword = savedPassword
        originalTunnelPassword = savedTunnelPassword
        let shown: Set<SecretKey> = [.remoteDesktopPassword(for: configuration), .sshPassword(for: configuration, server: configuration.tunnelServer)]
        hasOtherPassword = configuration.passwordKeys.subtracting(shown).contains { secrets.hasSecret(for: $0) }
        original = resolved()
    }

    /// A key that is gone (deleted, or not restored to this device) is shown, and saved, as none.
    private static func withoutAbsentKey(_ configuration: ComputerConfiguration, secrets: any SecretStore) -> ComputerConfiguration {
        var configuration = configuration
        if let keyName = configuration.tunnel.keyName, isAbsent(SecretKey(appWide: .sshKeyInfo, name: keyName), from: secrets) {
            configuration.tunnel.keyName = nil
        }
        return configuration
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

    public var isWakeAddressValid: Bool { wakeAddressProblem == nil }

    public var canSave: Bool { isAddressValid && isAwayAddressValid && isPortValid && isTunnelPortValid && isWakeAddressValid && !isSaving }

    /// Whether a password is saved or typed, the remote-desktop one or one for SSH, which the
    /// Password Security options apply to.
    public var hasPassword: Bool {
        !password.isEmpty || isPasswordLocked || !tunnelPassword.isEmpty || isTunnelPasswordLocked || hasOtherPassword
    }

    public var hasChanges: Bool {
        // Typing in the MAC address field counts, even what isn't an address yet.
        resolved() != original || wakeAddressText != originalWakeAddressText || password != originalPassword || tunnelPassword != originalTunnelPassword
            || hasUnusableText
    }

    /// Text ``resolved()`` leaves out, which was never saved like that.
    private var hasUnusableText: Bool {
        !isPortValid || !isTunnelPortValid || !isAwayAddressValid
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

    /// Shown once something that is not a hardware address has been typed for waking the computer.
    public var wakeAddressProblem: String? {
        let text = wakeAddressText.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, HardwareAddress(text) == nil else { return nil }
        return String(localized: "Enter a MAC address, such as 3c:22:fb:5d:9a:10.", bundle: #bundle)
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

    /// What Automatic shows: what the computer was seen to be, unless the form now has another
    /// address, which may be another machine.
    public var automaticKind: ComputerKind? {
        resolved().remoteDesktopRoute == original.remoteDesktopRoute ? kind : nil
    }

    // MARK: Intents

    /// Asks the device owner once, then shows the saved passwords in their fields. Returns whether
    /// they are unlocked; if the owner declines, the fields stay empty and the passwords saved.
    @discardableResult
    public func unlockPasswords() async -> Bool {
        guard isPasswordLocked || isTunnelPasswordLocked else { return true }
        let access = owner.makeAccess()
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
        guard let name = suggestedFullName else { return }
        commitAddress()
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
        // Left as it was, it stays as stored: one this version can't read is not lost.
        if wakeAddressText != originalWakeAddressText {
            if let address = HardwareAddress(wakeAddressText) { result.wakeAddress = address } else { result.removeWakeAddress() }
        }
        result.name = result.name.trimmingCharacters(in: .whitespaces)
        result.username = result.username.trimmingCharacters(in: .whitespaces)
        result.tunnel.port = UInt16(tunnelPortText) ?? 22
        result.tunnel.host = result.tunnel.host.trimmingCharacters(in: .whitespaces)
        result.tunnel.username = result.tunnel.username.trimmingCharacters(in: .whitespaces)
        return result
    }

    /// Stores what was edited. Everything else stays as it is saved now: another window, or a session
    /// opened from there, by Siri or from a widget, may have changed it while the form was open. A
    /// computer deleted meanwhile is saved again, without the passwords that went with it. Returns
    /// the saved configuration, or `nil` when it is invalid, the owner didn't agree to the new
    /// Password Security, a password it applies to couldn't be read, or one saved for the former
    /// address couldn't be filed there (``problem`` says so). Password Security applies to all of the computer's passwords.
    @discardableResult
    public func save() async -> ComputerConfiguration? {
        guard canSave else { return nil }
        isSaving = true
        defer { isSaving = false }
        problem = nil
        let changes: Changes
        do {
            changes = try await self.changes()
        } catch is AddressCannotChange {
            problem = String(localized: "MiniBook couldn’t update the saved passwords, so the address hasn’t changed. Try again later.", bundle: #bundle)
            return nil
        } catch {
            problem = String(localized: "Password Security can’t change without unlocking the saved passwords.", bundle: #bundle)
            return nil
        }

        // Nothing waits from here on, so what is saved is still what the changes were made to.
        let (before, result) = (changes.before, changes.result)
        repository.save(result, now: clock.now)
        if isNew, result.remoteDesktopRoute == original.remoteDesktopRoute {
            repository.setKind(kind, id: result.id)
        }
        for (key, secret) in changes.secrets {
            if secret.isEmpty {
                try? secrets.removeSecret(for: key)
            } else {
                // Marks go where the passwords go, so that a device those reach knows them too.
                let protection = result.passwordProtection
                try? secrets.setSecret(secret, for: key, protection: result.markKeys.contains(key) ? protection.withoutUserPresence : protection)
            }
        }
        // Another address may be another machine: it has proved nothing yet, what it encrypts is its
        // own affair, and it isn't what was signed in to at the former one.
        for key in before.passwordKeys.union(before.markKeys).subtracting(result.passwordKeys.union(result.markKeys)) {
            try? secrets.removeSecret(for: key)
        }
        onSave()
        return result
    }

    /// What ``save()`` stores.
    private struct Changes {
        /// The computer as it is saved now, or as the form opened with it when it isn't.
        var before: ComputerConfiguration
        var result: ComputerConfiguration
        /// The passwords and marks to store, empty for one to remove.
        var secrets: [SecretKey: String]
    }

    /// A password saved for the former address couldn't be filed there.
    private struct AddressCannotChange: Error {}

    /// The changes to what is saved now, after asking the owner if a password must be read for them or
    /// Password Security no longer asks for the owner. Throws if they don't agree, or it can't be read.
    private func changes() async throws -> Changes {
        let access = owner.makeAccess()
        do {
            return try changes(access: access)
        } catch SecretStoreError.authenticationRequired {
            let reason = String(localized: "Change how the saved passwords of “\(original.displayName)” are protected.", bundle: #bundle)
            guard await access.authenticate(reason: reason) else { throw SecretStoreError.authenticationRequired }
            // Not those from before: something else may have been saved while the owner was asked.
            return try changes(access: access)
        }
    }

    private func changes(access: SecretAccess) throws -> Changes {
        let form = resolved()
        var result = form
        var before = original
        // What a computer deleted meanwhile last required went with it.
        var requiredOwner = !isNew
        if let saved = repository.record(id: original.id)?.configuration {
            before = saved
            requiredOwner = saved.passwordProtection.requiresUserPresence
            result = saved
            // A key deleted while the form was open is no edit to it: another window may have chosen one since.
            result.takeChanges(from: Self.withoutAbsentKey(original, secrets: secrets), to: Self.withoutAbsentKey(form, secrets: secrets))
        }
        result = Self.withoutAbsentKey(result, secrets: secrets)
        // Nothing can be required on a device without a passcode.
        if owner.check() == .unavailable {
            result.passwordProtection.requiresUserPresence = false
        } else if requiredOwner, !result.passwordProtection.requiresUserPresence, !access.isGranted {
            // Only the owner may turn it off, whether or not a password has to be read for it.
            throw SecretStoreError.authenticationRequired
        }
        if !isNew, result.legacyPasswordKeys != before.legacyPasswordKeys {
            // Kept as before until the change is saved, as far as this device can.
            var former = before
            if owner.check() == .unavailable { former.passwordProtection.requiresUserPresence = false }
            do { try secrets.finishMigratingLegacySecrets(of: former) } catch { throw AddressCannotChange() }
        }

        // A password is filed by address, and one typed belongs to the address the form shows. It is
        // not stored for another, set in another window, which may be another machine. Nor is one
        // that was only shown, whichever address was edited. One cleared is the one that was shown.
        var stored: [SecretKey: String] = [:]
        func edit(_ password: String, shown: String, key: (ComputerConfiguration) -> SecretKey) {
            guard password != shown else { return }
            if password.isEmpty { stored[key(original)] = "" } else if key(form) == key(result) { stored[key(form)] = password }
        }
        edit(password, shown: originalPassword) { .remoteDesktopPassword(for: $0) }
        edit(tunnelPassword, shown: originalTunnelPassword) { .sshPassword(for: $0, server: $0.tunnelServer) }

        // New Password Security applies to the others and to the marks as well: they are stored again.
        if result.passwordProtection != before.passwordProtection {
            for key in result.passwordKeys.union(result.markKeys) where stored[key] == nil {
                stored[key] = try secrets.secret(for: key, access: access)
            }
        }
        return Changes(before: before, result: result, secrets: stored)
    }
}
