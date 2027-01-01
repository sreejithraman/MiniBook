// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

public import Foundation
import Observation
import TailRemoteBackend

/// The add/edit form's state. Works on a copy; nothing is stored until ``save()``.
@MainActor
@Observable
public final class ComputerEditorModel: Identifiable {
    public let id = UUID()
    public let isNew: Bool
    public var configuration: ComputerConfiguration
    /// The address exactly as typed; split into host, port and user name when saved or committed.
    public var address: String {
        didSet { if address != oldValue { committedScreenSharingURL = false } }
    }
    /// Port as text so the field can be empty ("default").
    public var portText: String
    /// Another address of the same computer, as typed; empty for none.
    public var awayAddress: String
    public var tunnelPortText: String
    /// The hardware address for waking the computer, as typed; empty for none.
    public var wakeAddressText: String
    private var originalWakeAddressText: String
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
    /// The away address belongs directly below the address rather than among the optional connection
    /// settings: the computer has one. Once there it stays while the form is open, also when cleared, so
    /// that the field never moves from under whoever is typing in it.
    public private(set) var showsAwayAddressBelowAddress: Bool

    /// What the form would save if nothing were edited.
    private var original: ComputerConfiguration
    /// What the computer was seen to be when the form opened: remembered, or nearby for a new one.
    private let kind: ComputerKind?
    private var originalPassword: String
    private var originalTunnelPassword: String
    /// Where those are filed: the fields stay about them when the address changes.
    private var passwordKey: SecretKey
    private var tunnelPasswordKey: SecretKey
    /// The last save left passwords kept more strictly than the computer says.
    private var isUnfinished = false
    private let repository: ComputerRepository
    /// What the computer at `learnedRoute` calls itself.
    private let learnedName: String?
    /// The address the form opened with: ``original`` takes another one once that is saved.
    private var learnedRoute = ""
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
    public struct Lookup: Hashable {
        let address: String
        let awayAddress: String
        let control: Bool
        let candidate: String?
    }

    public var lookup: Lookup {
        Lookup(address: address, awayAddress: awayAddress, control: !configuration.observeOnly, candidate: detectionCandidate)
    }

    @ObservationIgnored private var detection: (pair: ComputerConfiguration.Addresses, control: Bool, task: Task<NetworkSurroundings.TailRemoteLookup?, Never>)?
    private var found: (pair: ComputerConfiguration.Addresses, result: NetworkSurroundings.TailRemoteLookup, control: Bool)?
    private var detected: NetworkSurroundings.TailRemoteLookup? {
        guard let found, found.pair == pair, found.result.kind == .omarchy || found.control == !configuration.observeOnly,
              !committedScreenSharingURL, !address.contains("/") else { return nil }
        return found.result
    }
    private var detectedHost: String? { detected?.name }
    private var declinedHost: String?
    private var committedScreenSharingURL = false

    init(
        configuration: ComputerConfiguration,
        kind: ComputerKind? = nil,
        learnedName: String? = nil,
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
        self.learnedName = ComputerName.cleaned(learnedName)
        self.repository = repository
        self.secrets = secrets
        self.clock = clock
        self.owner = owner
        self.network = network
        self.onSave = onSave
        address = configuration.backendID == BackendID.tailRemote ? "https://\(configuration.endpoint)" : configuration.host
        awayAddress = configuration.awayHost
        showsAwayAddressBelowAddress = !configuration.awayHost.isEmpty
        portText = configuration.port.map(String.init) ?? ""
        tunnelPortText = configuration.tunnel.port == 22 ? "" : String(configuration.tunnel.port)
        wakeAddressText = configuration.wakeAddress?.description ?? ""
        originalWakeAddressText = configuration.wakeAddress?.description ?? ""
        secrets.migrateLegacySecrets(of: configuration)
        let asksOwner = configuration.passwordProtection.requiresUserPresence
        let passwordKey = SecretKey.remoteDesktopPassword(for: configuration)
        let tunnelPasswordKey = SecretKey.sshPassword(for: configuration, server: configuration.tunnelServer)
        (self.passwordKey, self.tunnelPasswordKey) = (passwordKey, tunnelPasswordKey)
        let (savedPassword, passwordLocked) = Self.load(passwordKey, from: secrets, asksOwner: asksOwner)
        let (savedTunnelPassword, tunnelPasswordLocked) = Self.load(tunnelPasswordKey, from: secrets, asksOwner: asksOwner)
        isPasswordLocked = passwordLocked
        isTunnelPasswordLocked = tunnelPasswordLocked
        password = savedPassword
        tunnelPassword = savedTunnelPassword
        originalPassword = savedPassword
        originalTunnelPassword = savedTunnelPassword
        hasOtherPassword = configuration.passwordKeys.subtracting([passwordKey, tunnelPasswordKey]).contains { secrets.hasSecret(for: $0) }
        original = resolved()
        learnedRoute = original.remoteDesktopRoute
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

    /// A saved password, without asking anyone: empty and locked when only the owner can read it, or the
    /// computer asks for them (`asksOwner`).
    private static func load(_ key: SecretKey, from secrets: any SecretStore, asksOwner: Bool) -> (password: String, isLocked: Bool) {
        do {
            let password = try secrets.secret(for: key) ?? ""
            return asksOwner && !password.isEmpty ? ("", true) : (password, false)
        } catch SecretStoreError.authenticationRequired {
            return ("", true)
        } catch {
            return ("", false)
        }
    }

    // MARK: Derived state

    public var title: String { isNew ? String(localized: "New Computer", bundle: #bundle) : String(localized: "Edit Computer", bundle: #bundle) }

    /// What the saved computer is called now, whatever is typed: for confirming its deletion. Looks through
    /// all of them, so ask once for each question.
    public var savedName: String { repository.shownName(id: original.id) ?? original.displayName }

    private var savedComputer: AskedComputer {
        let computer = repository.record(id: original.id)?.configuration ?? original
        return computer.asked(as: savedName, isNameGiven: repository.isNameGiven(by: computer))
    }

    /// The name shown as the placeholder when the Name field is empty.
    public var namePlaceholder: String {
        let form = resolved()
        if let learnedName, form.remoteDesktopRoute == learnedRoute, !form.redirectsTailRemote(from: original) { return learnedName }
        return tailRemoteHost ?? ParsedAddress(address)?.host.shownAsAddress ?? String(localized: "Optional", bundle: #bundle)
    }

    public var fitsTailRemoteDisplay: Bool {
        get {
            configuration.tailRemoteFitsDisplay ?? ((!isNew || showsConnectionMethod)
                && configuration.allowsFittedDisplay && configuration.display == .fitToDevice)
        }
        set { configuration.tailRemoteFitsDisplay = newValue }
    }

    public var usesDataSaver: Bool {
        get { configuration.tailRemoteDataSaver ?? (configuration.quality == .dataSaver) }
        set { configuration.tailRemoteDataSaver = newValue }
    }

    private var simpleAddress: Bool {
        !hasPassword && configuration.username.isEmpty && enteredPort == nil && portText.isEmpty && configuration.tunnel == .init()
            && tunnelPortText.isEmpty && awayAddress.isEmpty && configuration.mode == .automatic && wakeAddressText.isEmpty
    }

    private var pair: ComputerConfiguration.Addresses {
        .init(host: ParsedAddress(address)?.host ?? address.trimmingCharacters(in: .whitespaces),
              away: awayAddressError == nil ? ParsedAddress(awayAddress)?.host ?? "" : configuration.awayHost)
    }

    private var current: ComputerConfiguration { configuration.at(pair) }

    private var detectionCandidate: String? {
        guard !editingTailRemote, !committedScreenSharingURL, !address.contains("/"), ParsedAddress(address) != nil,
              !awayAddress.contains("/"), ParsedAddress(awayAddress)?.port == nil, isPortValid,
              kind != .omarchy || isNew else { return nil }
        var form = current
        form.port = enteredPort
        return form.tailRemoteCandidate
    }

    private var editingTailRemote: Bool { !isNew && original.backendID == BackendID.tailRemote }

    public var tailRemoteDestination: String? {
        if detected?.kind?.isMac == true { return detectedHost }
        return keepsFallback ? original.tailRemoteAddress : current.directTailRemoteHost
    }

    public var showsConnectionMethod: Bool { tailRemoteDestination != nil }

    public var changedTailRemoteAddress: Bool {
        (configuration.tailRemoteEndpoint != nil || keepsSavedPreference) && pair != configuration.addresses
            && !showsConnectionMethod && !isTailRemote && isAddressValid
    }

    public var canChooseTailRemote: Bool {
        showsConnectionMethod || editingTailRemote
            || (isNew && detected?.kind == .omarchy && simpleAddress && !address.contains("@") && detectionCandidate != nil)
    }

    public var showsSavedTailRemoteChoice: Bool {
        !isNew && kind?.isMac != true && !showsConnectionMethod && configuration.prefersTailRemote != nil && configuration.tailRemoteCandidate != nil
            && resolved().remoteDesktopRoute == original.remoteDesktopRoute && awayAddress == original.awayHost
    }

    public var useDetectedTailRemote: Bool {
        get {
            if editingTailRemote { return configuration.backendID == BackendID.tailRemote }
            if showsConnectionMethod { return current.prefersTailRemote == true }
            return canChooseTailRemote && declinedHost != detectedHost
        }
        set {
            if let destination = tailRemoteDestination {
                if newValue, screenSharingProblem != nil { return }
                configuration = current
                configuration.prefersTailRemote = newValue
                if newValue, !keepsFallback {
                    configuration.tailRemoteEndpoint = .init(addresses: pair, host: destination)
                }
            } else if editingTailRemote {
                guard useDetectedTailRemote != newValue else { return }
                if newValue {
                    configuration.backendID = BackendID.tailRemote
                    if TailscaleAddress.isFullName(address) { address = "https://\(address):7443" }
                    portText = "7443"
                } else {
                    configuration.backendID = BackendID.appleScreenSharing
                    address = TailRemoteBackend.host(from: address) ?? address
                    portText = ""
                }
            } else {
                declinedHost = newValue ? nil : detectedHost
            }
        }
    }

    private var keepsSavedPreference: Bool {
        !isNew && kind?.isMac == true && original.prefersTailRemote == true && original.tailRemoteCandidate(for: kind) != nil
    }

    private var keepsFallback: Bool { keepsSavedPreference && original.addresses == pair }

    public var showsTailRemoteSound: Bool {
        !usesScreenSharingFallback || configuration.allowsAudio
    }

    public var screenSharingProblem: String? {
        if !isPortValid { return String(localized: "Check the Screen Sharing port before switching to TailRemote.", bundle: #bundle) }
        if !isTunnelPortValid { return String(localized: "Check the SSH tunnel port before switching to TailRemote.", bundle: #bundle) }
        if !isWakeAddressValid { return String(localized: "Check the MAC address for Wake on LAN before switching to TailRemote.", bundle: #bundle) }
        if !isTunnelEnabled, awayAddressError != nil { return String(localized: "Check the away address before switching to TailRemote.", bundle: #bundle) }
        return nil
    }

    public var showsTailRemoteAddressWarning: Bool {
        isNew && TailRemoteBackend.host(from: address) != nil && (!simpleAddress || configuration.display != .fitToDevice
            || configuration.quality != .adaptive || configuration.hasSecondaryDisplay || !configuration.prefersRetina)
    }

    private var tailRemoteHost: String? {
        if configuration.backendID == BackendID.tailRemote { return TailRemoteBackend.host(from: address) }
        guard isNew else { return nil }
        return TailRemoteBackend.host(from: address) ?? (!showsConnectionMethod && useDetectedTailRemote ? detectedHost : nil)
    }

    public var isTailRemote: Bool {
        configuration.backendID == BackendID.tailRemote || tailRemoteHost != nil || (showsConnectionMethod && useDetectedTailRemote)
    }

    public var usesScreenSharingFallback: Bool {
        keepsFallback && isTailRemote
    }

    public var isAddressValid: Bool {
        if configuration.backendID == BackendID.tailRemote { return tailRemoteHost != nil }
        return tailRemoteHost != nil || ParsedAddress(address) != nil
    }

    public var isPortValid: Bool { portText.isEmpty || (UInt16(portText) ?? 0) > 0 }
    public var isTunnelPortValid: Bool { tunnelPortText.isEmpty || (UInt16(tunnelPortText) ?? 0) > 0 }

    public var isAwayAddressValid: Bool { awayAddressProblem == nil }

    public var isWakeAddressValid: Bool { wakeAddressProblem == nil }

    private var hasEnteredPassword: Bool { !password.isEmpty && !password.isSamePassword(as: originalPassword) }
    private var hasEnteredTunnelPassword: Bool { !tunnelPassword.isEmpty && !tunnelPassword.isSamePassword(as: originalTunnelPassword) }
    public var hasEnteredPasswords: Bool { hasEnteredPassword || hasEnteredTunnelPassword }

    public var canSave: Bool {
        if isTailRemote && !showsConnectionMethod { return isAddressValid && !hasEnteredPasswords && !isSaving }
        return isAddressValid && isAwayAddressValid && isPortValid && isTunnelPortValid && isWakeAddressValid && !isSaving
    }

    /// Shown under the port field once something that is not a port has been typed.
    public var portProblem: String? { isPortValid ? nil : Self.portMessage }

    /// The same for the SSH port.
    public var tunnelPortProblem: String? { isTunnelPortValid ? nil : Self.portMessage }

    private static var portMessage: String { String(localized: "Enter a port from 1 to 65535.", bundle: #bundle) }

    /// A hardware address is entered that the computer can be woken with.
    public var isWakeConfigured: Bool { HardwareAddress(wakeAddressText) != nil }

    /// Whether a password is saved or typed, the remote-desktop one or one for SSH, which the
    /// Password Security options apply to.
    public var hasPassword: Bool {
        !password.isEmpty || isPasswordLocked || !tunnelPassword.isEmpty || isTunnelPasswordLocked || hasOtherPassword
    }

    public var hasChanges: Bool {
        // Typing in the MAC address field counts, even what isn't an address yet.
        resolved(includingDefault: false) != original || wakeAddressText != originalWakeAddressText || !password.isSamePassword(as: originalPassword)
            || !tunnelPassword.isSamePassword(as: originalTunnelPassword) || hasUnusableText
    }

    /// Text ``resolved()`` leaves out, which was never saved like that.
    private var hasUnusableText: Bool {
        !isPortValid || !isTunnelPortValid || awayAddressError != nil && awayAddress != configuration.awayHost
    }

    /// Shown under the address field once something invalid has been typed.
    public var addressProblem: String? {
        if isTailRemote && !showsConnectionMethod && hasEnteredPasswords {
            return String(localized: "Before using TailRemote, clear the passwords you entered.", bundle: #bundle)
        }
        if !isNew, !editingTailRemote, TailRemoteBackend.host(from: address) != nil, kind?.isMac == true {
            return String(localized: "Enter the Mac’s Tailscale name, then choose TailRemote under Connection Method.", bundle: #bundle)
        }
        if (isTailRemote || isNew && address.hasPrefix("https://")) && !isAddressValid {
            return String(localized: "Use a TailRemote address like https://desktop.example.ts.net:7443.", bundle: #bundle)
        }
        return address.trimmingCharacters(in: .whitespaces).isEmpty || isAddressValid
            ? nil
            : String(localized: "Enter a host name or IP address.", bundle: #bundle)
    }

    /// The same for the away address, which is hidden for tunnels and TailRemote.
    public var awayAddressProblem: String? { isTailRemote || isTunnelEnabled ? nil : awayAddressError }

    /// What is wrong with the away address, shown or not.
    private var awayAddressError: String? {
        guard !awayAddress.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        guard let parsed = ParsedAddress(awayAddress) else { return String(localized: "Enter a host name or IP address.", bundle: #bundle) }
        guard let port = parsed.port, port != (enteredPort ?? 5900) else { return nil }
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
        if let found = detected?.kind, found.isMac || useDetectedTailRemote { return found.replacing(kind) }
        if showsConnectionMethod, ParsedAddress(address)?.host == original.host { return kind }
        return resolved().remoteDesktopRoute == learnedRoute ? kind : nil
    }

    /// The colour Automatic gives the computer in the Computers widget, under the same condition.
    public var automaticColor: DesktopColor {
        let isHere = resolved().remoteDesktopRoute == original.remoteDesktopRoute
        return (isHere ? repository.accent(configuration.id) : nil) ?? .automatic(for: configuration.chosenKind ?? automaticKind) ?? .neutral
    }

    // MARK: Intents

    public func clearEnteredPasswords() {
        if hasEnteredPassword { password = originalPassword }
        if hasEnteredTunnelPassword { tunnelPassword = originalTunnelPassword }
    }

    /// Asks the device owner once, then shows the saved passwords in their fields. Returns whether
    /// they are unlocked; if the owner declines, the fields stay empty and the passwords saved.
    @discardableResult
    public func unlockPasswords() async -> Bool {
        guard isPasswordLocked || isTunnelPasswordLocked else { return true }
        let access = owner.makeAccess()
        let reason = String(localized: "Show the saved passwords of “\(savedComputer.text)”.", bundle: #bundle)
        guard await access.authenticate(reason: reason) else { return false }
        func unlock(_ key: SecretKey) -> String? { (try? secrets.secret(for: key, access: access)) ?? nil }
        if isPasswordLocked {
            guard let saved = unlock(passwordKey) else { return false }
            isPasswordLocked = false
            // Unlocking is not editing: the form has no more changes than before.
            if password.isEmpty { password = saved }
            originalPassword = saved
        }
        if isTunnelPasswordLocked {
            guard let saved = unlock(tunnelPasswordKey) else { return false }
            isTunnelPasswordLocked = false
            if tunnelPassword.isEmpty { tunnelPassword = saved }
            originalTunnelPassword = saved
        }
        return true
    }

    /// Moves a pasted `user@host:port` into the separate fields.
    public func commitAddress() {
        guard let parsed = ParsedAddress(address) else { return }
        let explicit = address.contains("://")
        address = parsed.host
        if explicit { committedScreenSharingURL = true }
        if let port = parsed.port { portText = String(port) }
        if let username = parsed.username, configuration.username.isEmpty { configuration.username = username }
    }

    /// The same lookup can also identify a running TailRemote host.
    public func lookUpComputer() async {
        guard detectionCandidate != nil else {
            return await lookUpTailscaleName(of: address)
        }
        do { try await clock.sleep(for: .milliseconds(500)) } catch { return }
        guard !Task.isCancelled else { return }
        await detectTailRemote()
    }

    private func detectTailRemote() async {
        guard detected?.kind != .omarchy, let host = detectionCandidate, network.hasTailscaleAddress() else { return }
        let control = !configuration.observeOnly
        let checked = pair
        if detection?.pair != checked || detection?.control != control {
            detection?.task.cancel()
            detection = (checked, control, Task { [network] in await network.checkTailRemote(host, control: control) })
        }
        guard let check = detection?.task, let result = await check.value, !check.isCancelled,
              !Task.isCancelled, pair == checked, detectionCandidate == host, control == !configuration.observeOnly else { return }
        if !TailscaleAddress.isFullName(host) { tailscaleNames[host] = result.name }
        guard let kindFound = result.kind, kind == nil || kindFound.isMac == kind?.isMac,
              kindFound.isMac || (isNew && simpleAddress && !address.contains("@")) else {
            found = nil
            return
        }
        found = (checked, result, control)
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
        showsAwayAddressBelowAddress = true
    }

    /// Call when the field among the connection settings has been left: an away address entered there
    /// moves below the address.
    public func settleAwayAddress() {
        if !awayAddress.trimmingCharacters(in: .whitespaces).isEmpty { showsAwayAddressBelowAddress = true }
    }

    /// The port typed with the address, or else in its own field.
    private var enteredPort: UInt16? { ParsedAddress(address)?.port ?? UInt16(portText) }

    /// The configuration as it would be saved.
    public func resolved() -> ComputerConfiguration { resolved(includingDefault: true) }

    private func resolved(includingDefault: Bool) -> ComputerConfiguration {
        var result = current
        if let host = tailRemoteHost {
            if isNew {
                result.username = ""
                result.tunnel = .init()
                result.prefersTailRemote = nil
            }
            result.tailRemoteEndpoint = nil
            result = result.usingTailRemote(on: host)
            result.name = result.name.trimmingCharacters(in: .whitespaces)
            result.display = fitsTailRemoteDisplay ? .fitToDevice : .remoteDisplays
            result.quality = usesDataSaver ? .dataSaver : .adaptive
            return result
        }
        if let username = ParsedAddress(address)?.username, result.username.isEmpty { result.username = username }
        if includingDefault, showsConnectionMethod, result.prefersTailRemote == nil { result.prefersTailRemote = false }
        result.port = enteredPort
        if editingTailRemote {
            result.prefersTailRemote = false
            if result.quality == .dataSaver { result.quality = .adaptive }
        }
        if isNew, detected?.kind == .omarchy, detectedHost == declinedHost { result.prefersTailRemote = false }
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
    /// the saved configuration, or `nil` when it is invalid, or not everything was saved: ``problem``
    /// then says what, and saving again finishes it. Password Security applies to all of the
    /// computer's passwords.
    @discardableResult
    public func save() async -> ComputerConfiguration? {
        guard canSave else { return nil }
        isSaving = true
        defer { isSaving = false }
        let submitted = lookup
        let form = resolved()
        if isNew, detected == nil { await detectTailRemote() }
        guard lookup == submitted, !Task.isCancelled else { return nil }
        problem = nil
        let changes: Changes
        do {
            // Only Omarchy can choose TailRemote automatically during Add.
            changes = try await self.changes(form: isNew && detected?.kind == .omarchy ? resolved() : form)
            // Nothing waits from here on, so what is saved is still what the changes were made to.
            try commit(changes)
        } catch SecretStoreError.authenticationRequired {
            problem = String(localized: "Password Security can’t change without unlocking the saved passwords.", bundle: #bundle)
            return nil
        } catch {
            problem = String(localized: "MiniBook couldn’t save your changes. Try again later.", bundle: #bundle)
            return nil
        }
        let (before, result) = (changes.before, changes.result)
        let identified = showsConnectionMethod && result.addresses == pair
        let moved = result.remoteDesktopRoute != original.remoteDesktopRoute || result.redirectsTailRemote(from: before)
        if let automaticKind, isNew || (identified && (kind == nil || moved)) {
            repository.setKind(automaticKind, id: result.id)
        }
        if isNew, result.remoteDesktopRoute == learnedRoute, let learnedName {
            repository.learnName(learnedName, id: result.id)
        }
        let isLoosened = loosen(changes)
        var failed = update(changes)
        // Another address may be another machine: it has proved nothing yet, what it encrypts is its
        // own affair, and it isn't what was signed in to at the former one.
        for key in before.passwordKeys.union(before.markKeys).subtracting(result.passwordKeys.union(result.markKeys)) {
            // One cleared may only go now.
            if (try? secrets.removeSecret(for: key)) != nil { failed.remove(key) }
        }
        onSave()

        isUnfinished = !(isLoosened && failed.isEmpty)
        guard isUnfinished else { return result }
        // From here on the form only has the changes that are left.
        configuration = resolved()
        (original, originalWakeAddressText) = (configuration, wakeAddressText)
        func finish(_ password: String, _ shown: inout String, _ filed: inout SecretKey, new: SecretKey) {
            let key = password.isEmpty ? filed : new
            guard changes.edited[key] != nil, !failed.contains(key) else { return }
            (shown, filed) = (password, key)
        }
        finish(password, &originalPassword, &passwordKey, new: .remoteDesktopPassword(for: original))
        finish(tunnelPassword, &originalTunnelPassword, &tunnelPasswordKey, new: .sshPassword(for: original, server: original.tunnelServer))
        problem = failed.isEmpty && changes.formerProtection.requiresUserPresence && !result.passwordProtection.requiresUserPresence
            ? String(
                localized: "Your changes were saved, but “\(owner.check().requirementTitle)” still applies to some passwords. MiniBook will try again when you next connect.",
                bundle: #bundle
            )
            : String(localized: "Your other changes were saved, but MiniBook couldn’t update every saved password. Try again later.", bundle: #bundle)
        return nil
    }

    /// What ``save()`` stores.
    private struct Changes {
        /// The computer as it is saved now, or as the form opened with it when it isn't.
        var before: ComputerConfiguration
        /// Where it is saved, `nil` when it isn't.
        var computer: SavedComputer?
        var result: ComputerConfiguration
        /// The passwords typed, and those cleared, which are empty.
        var edited: [SecretKey: String]
        /// The passwords and marks that are stored and could be read.
        var stored: [SecretKey: String]
        /// Of those edited, the ones that couldn't be read.
        var unread: Set<SecretKey>
        /// Those the saved computer didn't have. One may be there from before, kept in any way.
        var added: Set<SecretKey>
        /// How those stored are kept, as far as this device can.
        var formerProtection: SecretProtection
        var access: SecretAccess

        /// As strict as both the former Password Security and the new one.
        var tightened: SecretProtection { formerProtection.tightened(with: result.passwordProtection) }
    }

    private func write(_ secret: String, for key: SecretKey, protection: SecretProtection, access: SecretAccess?) throws {
        // Marks go where the passwords go, so that a device those reach knows them too.
        let isMark = [.provenIdentity, .encryptedBefore].contains(key.kind)
        try secrets.setSecret(secret, for: key, protection: isMark ? protection.withoutUserPresence : protection, access: access)
    }

    // The app can end at any point. So the passwords are kept more strictly before the computer is saved, and
    // less strictly only after, and none is replaced or removed until then: wherever it stops, none is lost
    // or kept less strictly than the saved computer says.

    /// Saves the computer once its passwords are kept as strictly as it says, or leaves everything as it was.
    /// One that can't be put back as it was stays stricter.
    private func commit(_ changes: Changes) throws {
        var done: [SecretKey: String] = [:]
        do {
            for (key, secret) in changes.stored.sorted(by: { $0.key.account < $1.key.account }) {
                let isAdded = changes.added.contains(key)
                guard isAdded || changes.tightened != changes.formerProtection else { continue }
                try write(secret, for: key, protection: changes.tightened, access: changes.access)
                if !isAdded { done[key] = secret }
            }
            try repository.saveOrUndo(changes.result, in: changes.computer, now: clock.now)
        } catch {
            for (key, secret) in done { try? write(secret, for: key, protection: changes.formerProtection, access: changes.access) }
            throw error
        }
    }

    /// Keeps the passwords as the saved computer says where that is less strict. Whether all are.
    private func loosen(_ changes: Changes) -> Bool {
        guard changes.tightened != changes.result.passwordProtection || isUnfinished else { return true }
        var isDone = true
        for key in changes.result.passwordKeys.union(changes.result.markKeys) where changes.edited[key] == nil {
            guard let secret = changes.stored[key] else { continue }
            do { try write(secret, for: key, protection: changes.result.passwordProtection, access: changes.access) } catch { isDone = false }
        }
        return isDone
    }

    /// Stores the passwords typed, then removes those cleared. Returns those it couldn't.
    private func update(_ changes: Changes) -> Set<SecretKey> {
        var failed: Set<SecretKey> = []
        for (key, secret) in changes.edited.sorted(by: { !$0.value.isEmpty && $1.value.isEmpty }) {
            do {
                if secret.isEmpty {
                    try secrets.removeSecret(for: key)
                } else {
                    // One typed over a password that couldn't be read replaces it without the owner.
                    let access = changes.unread.contains(key) ? nil : changes.access
                    try write(secret, for: key, protection: changes.result.passwordProtection, access: access)
                }
            } catch {
                failed.insert(key)
            }
        }
        return failed
    }

    /// The changes to what is saved now, after asking the owner if a password must be read for them or
    /// Password Security no longer asks for the owner. Throws if they don't agree, or it can't be read.
    private func changes(form: ComputerConfiguration) async throws -> Changes {
        let access = owner.makeAccess()
        do {
            return try changes(access: access, form: form)
        } catch SecretStoreError.authenticationRequired {
            let reason = String(localized: "Change how the saved passwords of “\(savedComputer.text)” are protected.", bundle: #bundle)
            guard await access.authenticate(reason: reason) else { throw SecretStoreError.authenticationRequired }
            // Not those from before: something else may have been saved while the owner was asked.
            return try changes(access: access, form: form)
        }
    }

    private func changes(access: SecretAccess, form: ComputerConfiguration) throws -> Changes {
        var result = form
        var before = original
        // What a computer deleted meanwhile last required went with it.
        var requiredOwner = !isNew
        let computer = try repository.saved(id: original.id)
        if let saved = computer?.configuration {
            before = saved
            requiredOwner = saved.passwordProtection.requiresUserPresence
            result = saved
            // A key deleted while the form was open is no edit to it: another window may have chosen one since.
            result.takeChanges(from: Self.withoutAbsentKey(original, secrets: secrets), to: Self.withoutAbsentKey(form, secrets: secrets), kind: kind)
        }
        result = Self.withoutAbsentKey(result, secrets: secrets)
        // Nothing can be required on a device without a passcode.
        if owner.check() == .unavailable {
            result.passwordProtection.requiresUserPresence = false
        } else if requiredOwner, !result.passwordProtection.requiresUserPresence, !access.isGranted {
            // Only the owner may turn it off, whether or not a password has to be read for it.
            throw SecretStoreError.authenticationRequired
        }
        // Kept as before until the change is saved, as far as this device can.
        var former = before
        if owner.check() == .unavailable { former.passwordProtection.requiresUserPresence = false }
        let appliesToAll = result.passwordProtection != before.passwordProtection || isUnfinished
        if !isNew, appliesToAll || result.legacyPasswordKeys != before.legacyPasswordKeys { try secrets.finishMigratingLegacySecrets(of: former) }

        // A password is filed by address, and one typed belongs to the address the form shows. It is
        // not stored for another, set in another window, which may be another machine. Nor is one
        // that was only shown, whichever address was edited. One cleared is the one that was shown.
        var edited: [SecretKey: String] = [:]
        func edit(_ password: String, shown: String, filed: SecretKey, key: (ComputerConfiguration) -> SecretKey) {
            guard !password.isSamePassword(as: shown) else { return }
            if password.isEmpty { edited[filed] = "" } else if key(form) == key(result) { edited[key(form)] = password }
        }
        edit(password, shown: originalPassword, filed: passwordKey) { .remoteDesktopPassword(for: $0) }
        edit(tunnelPassword, shown: originalTunnelPassword, filed: tunnelPasswordKey) { .sshPassword(for: $0, server: $0.tunnelServer) }

        if let host = result.directTailRemoteHost {
            let server = result.usingTailRemote(on: host).fileAccessTarget.server
            let key = SecretKey.sshPassword(for: result, server: server)
            if edited[key] == nil, let former = before.username(for: key), former != result.username(for: key) {
                edited[key] = ""
            }
        }

        // New Password Security applies to the others and to the marks as well, also to those of a former
        // address until they are removed, and to those there are at a new one or for a computer deleted meanwhile.
        let current = result.passwordKeys.union(result.markKeys)
        let formerKeys = before.passwordKeys.union(before.markKeys)
        let added = computer == nil ? current : current.subtracting(formerKeys)
        var stored: [SecretKey: String] = [:]
        var unread: Set<SecretKey> = []
        for key in (appliesToAll ? current.union(formerKeys) : added).union(edited.keys) {
            do {
                stored[key] = try secrets.secret(for: key, access: access)
            } catch where edited[key] != nil && !appliesToAll && !added.contains(key) {
                // Replaced, so it needn't be read.
                unread.insert(key)
            } catch SecretStoreError.authenticationRequired where (edited[key] != nil || !current.contains(key) || added.contains(key)) && owner.availableCheck == nil {
                // Nor when there is nobody to ask for it, as for one that will be removed.
                unread.insert(key)
            }
        }
        let changes = Changes(
            before: before, computer: computer?.computer, result: result, edited: edited, stored: stored, unread: unread,
            added: added, formerProtection: former.passwordProtection, access: access
        )
        // Those stored are locked first, so only the owner can let them be changed again after that.
        let changesAgain = result.passwordKeys.contains { key in
            (appliesToAll || added.contains(key)) && stored[key] != nil && edited[key] != "" && (edited[key] != nil || changes.tightened != result.passwordProtection)
        }
        if changesAgain, result.passwordProtection.requiresUserPresence, !access.isGranted {
            throw SecretStoreError.authenticationRequired
        }
        return changes
    }
}
