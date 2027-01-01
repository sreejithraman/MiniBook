// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0
// Modified 2026-12-13 for MiniBook.

public import Foundation
public import RemoteDesktopCore

/// Everything the user chose for one computer, apart from secrets. A plain value: the editor works on
/// a copy, the connection ladder reads it, and SwiftData stores it.
public struct ComputerConfiguration: Sendable, Hashable, Codable, Identifiable {
    public enum Mode: String, Sendable, Hashable, Codable, CaseIterable {
        case automatic
        case highPerformance
        case standard
    }

    public enum Quality: String, Sendable, Hashable, Codable, CaseIterable {
        case adaptive
        case dataSaver
        case full

        public init(from decoder: any Decoder) throws {
            let value = try decoder.singleValueContainer().decode(String.self)
            self = Self(rawValue: value) ?? .adaptive
        }
    }

    public enum Display: String, Sendable, Hashable, Codable, CaseIterable {
        /// Show the remote machine's own displays.
        case remoteDisplays
        /// Ask for a virtual display shaped like this device (High Performance only; other modes
        /// show the computer's own displays). The default for a new computer.
        case fitToDevice
    }

    public struct Tunnel: Sendable, Hashable, Codable {
        public var isEnabled = false
        /// Empty means "the computer's own address".
        public var host = ""
        public var port: UInt16 = 22
        public var username = ""
        /// The SSH key to log in with, by its name in the ``SSHKeyStore``. `nil` means password only.
        public var keyName: String?

        public init() {}
    }

    public var id: UUID
    /// The name the person typed. Empty means "use the computer's own, or its address" (``ComputerName``).
    public var name: String
    public var host: String
    /// `nil` means the back end's default port.
    public var port: UInt16?
    public var backendID: String
    /// For a saved Screen Sharing or WayShare computer, nil until the user has chosen between it and TailRemote.
    public var prefersTailRemote: Bool?
    struct Addresses: Sendable, Hashable, Codable {
        let host, away: String
    }
    var addresses: Addresses { Addresses(host: host, away: awayHost) }

    struct TailRemoteEndpoint: Sendable, Hashable, Codable {
        let addresses: Addresses
        let host: String
    }
    var tailRemoteEndpoint: TailRemoteEndpoint?
    private var choice: (Bool?, TailRemoteEndpoint?) {
        get { (prefersTailRemote, tailRemoteEndpoint) }
        set { (prefersTailRemote, tailRemoteEndpoint) = newValue }
    }

    var directTailRemoteHost: String? {
        guard backendID == BackendID.appleScreenSharing, tailRemoteEndpoint?.addresses == addresses else { return nil }
        return tailRemoteEndpoint?.host
    }

    func redirectsTailRemote(from previous: Self) -> Bool {
        guard addresses != previous.addresses, let directTailRemoteHost else { return false }
        return directTailRemoteHost != (previous.directTailRemoteHost ?? previous.tailRemoteAddress)
    }

    /// Project the choice onto the form's addresses without changing it while someone types.
    func at(_ pair: Addresses) -> Self {
        guard pair != addresses else { return self }
        var copy = self
        (copy.host, copy.awayHost) = (pair.host, pair.away)
        copy.choice = (nil, nil)
        return copy
    }

    var tailRemoteFitsDisplay: Bool?
    var tailRemoteDataSaver: Bool?
    public var username: String
    public var mode: Mode
    public var quality: Quality
    public var display: Display
    public var tunnel: Tunnel
    public var audioEnabled: Bool
    public var clipboardEnabled: Bool
    public var observeOnly: Bool
    /// The built-in demo computer, which talks to the simulated back end and is never saved.
    public var isDemo: Bool

    // Settings added after the first release are stored optionally, so that computers saved
    // before them still decode; each has its default behind it.
    private var retina: Bool?
    private var secondDisplay: Bool?
    private var passwordStorage: SecretProtection?
    private var awayAddress: String?
    /// Saved as text, so that a value this version can't read never costs the whole computer.
    private var wakeOnLAN: String?
    /// Saved as text for the same reason: a kind added later must still load here.
    private var icon: String?
    private var color: String?
    private var ownerCheckOffered: Bool?

    /// Requiring the device owner for the computer's passwords was offered once, whatever came of it.
    var wasOfferedOwnerCheck: Bool {
        get { ownerCheckOffered ?? false }
        set { ownerCheckOffered = newValue ? true : nil }
    }

    /// How the computer's saved passwords are kept (the remote-desktop one and its SSH ones), and
    /// the marks kept beside them. Never in iCloud Keychain, since the computer is not either.
    public var passwordProtection: SecretProtection {
        get { passwordStorage ?? .standard }
        set {
            var protection = newValue
            protection.synchronizes = false
            // The default is stored as none, so that choosing it again is no change.
            passwordStorage = protection == .standard ? nil : protection
        }
    }

    /// Another address of the same computer, tried when ``host`` does not answer: its Tailscale or
    /// VPN name, say, for a computer saved under the one it has at home. Empty means none. It uses
    /// ``port`` and the account and password of ``host``, so it must always prove the computer's
    /// identity (``ConnectionRoute``). Not used through an SSH tunnel.
    public var awayHost: String {
        get { awayAddress ?? "" }
        set { awayAddress = newValue.isEmpty ? nil : newValue }
    }

    /// The hardware address of the computer's Wi-Fi or Ethernet interface, for waking it on this
    /// network (``WakeOnLAN``). `nil` means it can't be woken. Typed in, or read from a Mac over
    /// SSH.
    public var wakeAddress: HardwareAddress? {
        get { wakeOnLAN.flatMap(HardwareAddress.init) }
        set { wakeOnLAN = newValue?.description }
    }

    /// What the user says the computer is, for its picture and name only. `nil` is Automatic: what
    /// MiniBook learned (``ComputerRecord/kind``), which alone decides how a session works.
    public var chosenKind: ComputerKind? {
        get { icon.flatMap(ComputerKind.init(rawValue:)) }
        set { icon = newValue?.rawValue }
    }

    /// The colour the user gave the computer in the Computers widget. `nil` is Automatic: its theme's or
    /// accent colour as far as MiniBook knows it, or its kind's.
    public var chosenColor: ComputerColor? {
        get { color.flatMap(ComputerColor.init(rawValue:)) }
        set { color = newValue?.rawValue }
    }

    /// Whether a hardware address may be filled in for the computer: it never had one. One the
    /// user removed stays removed, and one this version can't read stays as it is.
    var mayLearnWakeAddress: Bool { wakeOnLAN == nil }

    /// Takes the hardware address away so that it stays away: none is filled in over SSH later.
    mutating func removeWakeAddress() { wakeOnLAN = "" }

    /// Takes what differs between `opened` and `edited`, and leaves the rest as it is here. A host
    /// and its port are one setting: from two forms they would make an address nobody entered. Settings
    /// are compared as they are stored, so that a hardware address removed, or one this version
    /// can't read, is told from none.
    mutating func takeChanges(from opened: ComputerConfiguration, to edited: ComputerConfiguration, kind: ComputerKind? = nil) {
        func take<Value: Equatable>(_ setting: WritableKeyPath<ComputerConfiguration, Value>) {
            if edited[keyPath: setting] != opened[keyPath: setting] { self[keyPath: setting] = edited[keyPath: setting] }
        }
        let latest = self
        take(\.name)
        if (edited.host, edited.port) != (opened.host, opened.port) { (host, port) = (edited.host, edited.port) }
        take(\.backendID)
        take(\.username)
        take(\.mode)
        take(\.quality)
        take(\.display)
        take(\.tunnel.isEnabled)
        if (edited.tunnel.host, edited.tunnel.port) != (opened.tunnel.host, opened.tunnel.port) {
            (tunnel.host, tunnel.port) = (edited.tunnel.host, edited.tunnel.port)
        }
        take(\.tunnel.username)
        take(\.tunnel.keyName)
        take(\.audioEnabled)
        take(\.clipboardEnabled)
        take(\.observeOnly)
        take(\.retina)
        take(\.secondDisplay)
        take(\.passwordProtection.requiresUserPresence)
        take(\.passwordProtection.includedInBackups)
        take(\.awayAddress)
        if kind == .omarchy {
            if edited.remoteDesktopRoute != opened.remoteDesktopRoute || edited.awayHost != opened.awayHost {
                prefersTailRemote = opened.backendID == BackendID.tailRemote && edited.backendID == BackendID.appleScreenSharing
                    ? false : nil
            } else if remoteDesktopRoute == opened.remoteDesktopRoute && awayHost == opened.awayHost {
                take(\.prefersTailRemote)
            }
        } else {
            let saved = latest.at(addresses)
            // Leaving the default selected answers only a question that's still open.
            let defaultOnly = opened.at(addresses).prefersTailRemote == nil && edited.prefersTailRemote == false && edited.tailRemoteEndpoint == nil
            let accept = defaultOnly ? saved.prefersTailRemote == nil : edited.choice != opened.choice
            choice = addresses == edited.addresses && accept ? edited.choice : saved.choice
        }
        take(\.tailRemoteFitsDisplay)
        take(\.tailRemoteDataSaver)
        take(\.wakeOnLAN)
        take(\.icon)
        take(\.color)
        take(\.ownerCheckOffered)
    }

    /// Fit This Device: ask for a Retina (2x) display wherever the Mac makes one for the pane's
    /// shape, the picture then scaled to fit; off, a 1x display of the device's own pixels.
    public var prefersRetina: Bool {
        get { retina ?? true }
        set { retina = newValue }
    }

    /// Fit This Device: a second virtual display from the start of the session, shown on an
    /// external display when one is connected, and otherwise one display switch away. A Mac keeps
    /// the number of displays a High Performance session started with.
    public var hasSecondaryDisplay: Bool {
        get { secondDisplay ?? false }
        set { secondDisplay = newValue }
    }

    public init(
        id: UUID = UUID(),
        name: String = "",
        host: String = "",
        port: UInt16? = nil,
        backendID: String = BackendID.appleScreenSharing,
        username: String = "",
        mode: Mode = .automatic,
        quality: Quality = .adaptive,
        display: Display = .fitToDevice,
        tunnel: Tunnel = Tunnel(),
        audioEnabled: Bool = true,
        clipboardEnabled: Bool = true,
        observeOnly: Bool = false,
        isDemo: Bool = false
    ) {
        self.id = id
        self.name = name
        self.host = host
        self.port = port
        self.backendID = backendID
        self.username = username
        self.mode = mode
        self.quality = quality
        self.display = display
        self.tunnel = tunnel
        self.audioEnabled = audioEnabled
        self.clipboardEnabled = clipboardEnabled
        self.observeOnly = observeOnly
        self.isDemo = isDemo
    }

    /// The name typed for it, or its address. Where the computer may be saved, the interface shows
    /// ``ComputerRepository/shownName(of:learned:)`` instead, which knows the computer's own name too.
    public var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? host.shownAsAddress : trimmed
    }

    /// A computer whose protocol is found out on connecting, Screen Sharing or VNC, rather than
    /// fixed (the demo). ``backendID`` then says what it was last found to speak.
    public var speaksDetectedProtocol: Bool {
        backendID == BackendID.appleScreenSharing || backendID == BackendID.vnc
    }

    /// Last found to be a VNC server that is not a Mac: Screen Sharing's modes mean nothing to it.
    public var isKnownVNCServer: Bool { backendID == BackendID.vnc }

    /// Settings for opening the desktop. A saved preference with fallback still needs
    /// the availability check in SessionModel before it can use TailRemote.
    public var connection: Self {
        guard prefersTailRemote == true, let directTailRemoteHost else { return self }
        var result = usingTailRemote(on: directTailRemoteHost)
        result.name = displayName
        result.wakeAddress = nil
        return result
    }

    var tailRemoteCandidate: String? { tailRemoteCandidate(for: nil) }

    func tailRemoteCandidate(for kind: ComputerKind?) -> String? {
        guard backendID == BackendID.appleScreenSharing, !isDemo, tailRemoteEndpoint == nil,
              (kind?.isMac == true && prefersTailRemote == true) || (!tunnel.isEnabled && (port == nil || port == 5900)) else { return nil }
        return tailRemoteAddress
    }

    var tailRemoteAddress: String? {
        if TailscaleAddress.matches(host) { return host }
        if TailscaleAddress.matches(awayHost) { return awayHost }
        return NetworkSurroundings.canCheckTailRemote(host) ? host : nil
    }

    /// The desktop connects directly. Files and window lists still need the computer's SSH login.
    func usingTailRemote(on name: String) -> Self {
        var result = self
        result.backendID = BackendID.tailRemote
        result.host = name
        result.port = 7443
        if !allowsFittedDisplay { result.display = .remoteDisplays }
        if !allowsAudio && directTailRemoteHost == nil { result.audioEnabled = false }
        if tunnelServerIsComputer || result.tunnelServerIsComputer {
            result.tunnel.host = ""
            result.tunnel.isEnabled = false
        } else {
            result.tunnel = .init()
        }
        result.awayHost = ""
        result.mode = .automatic
        result.hasSecondaryDisplay = false
        if result.quality == .full { result.quality = .adaptive }
        if let tailRemoteFitsDisplay { result.display = tailRemoteFitsDisplay ? .fitToDevice : .remoteDisplays }
        if let tailRemoteDataSaver { result.quality = tailRemoteDataSaver ? .dataSaver : .adaptive }
        return result
    }

    /// High Performance needs a direct path for its UDP media, which an SSH tunnel cannot carry,
    /// and a Mac.
    public var allowsHighPerformance: Bool { !tunnel.isEnabled && !isKnownVNCServer }
    /// Audio only exists in High Performance.
    public var allowsAudio: Bool { allowsHighPerformance && mode != .standard }
    /// A display made to fit this device only exists in High Performance.
    public var allowsFittedDisplay: Bool { allowsHighPerformance && mode != .standard }

    /// The mode actually requested, after the tunnel restriction.
    public var effectiveMode: Mode {
        allowsHighPerformance ? mode : .standard
    }

    public var endpoint: Endpoint {
        Endpoint(host: host, port: port ?? 5900)
    }

    /// The SSH server the tunnel goes through: its own address, or the computer itself.
    public var tunnelServer: Endpoint {
        let host = tunnel.host.trimmingCharacters(in: .whitespaces)
        return Endpoint(host: host.isEmpty ? self.host : host, port: tunnel.port)
    }

    /// Whether the tunnel's SSH server is the computer itself rather than a machine in front of it.
    public var tunnelServerIsComputer: Bool {
        tunnelServer.host.caseInsensitiveCompare(host) == .orderedSame
    }

    /// The account for the tunnel's SSH server: its own, or the computer's.
    public var tunnelUsername: String {
        let name = tunnel.username.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? username : name
    }

    /// Entered as the address of a computer, "demo" opens the built-in demo computer.
    public var isDemoAddress: Bool {
        !isDemo && host.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare("demo") == .orderedSame
    }

    /// The built-in demo computer.
    public static let demo = ComputerConfiguration(
        id: UUID(uuidString: "00000000-0000-4000-8000-00000000D3E0")!,
        name: String(localized: "Demo Mac", bundle: #bundle),
        host: "demo.local",
        backendID: BackendID.simulated,
        username: "demo",
        display: .remoteDisplays,
        audioEnabled: false,
        clipboardEnabled: false,
        isDemo: true
    )
}

/// A saved computer together with what the library shows about its history.
public struct ComputerRecord: Sendable, Hashable, Identifiable {
    public var configuration: ComputerConfiguration
    /// Encoded image (JPEG or PNG) of the last frame seen, if any.
    public var thumbnail: Data?
    public var lastConnected: Date?
    /// The mode the last session negotiated.
    public var lastMode: SessionMode?
    /// The name the computer gave for itself when last connected. A Mac reports its computer name, the
    /// one it also advertises to computers nearby.
    public var remoteName: String?
    /// The name last advertised nearby at its address. Only for showing: another machine may have it too.
    public var advertisedName: String?
    /// What to call it if no name was typed.
    var learnedName: String? { ComputerName.learned(remoteName, advertisedName) }
    /// What the computer was last seen to be, by a session or nearby.
    public var kind: ComputerKind?
    /// What to show it as: what the user chose, or else what it was seen to be.
    public var shownKind: ComputerKind? { configuration.chosenKind ?? kind }

    public init(
        configuration: ComputerConfiguration, thumbnail: Data? = nil, lastConnected: Date? = nil, lastMode: SessionMode? = nil,
        remoteName: String? = nil, advertisedName: String? = nil, kind: ComputerKind? = nil
    ) {
        self.configuration = configuration
        self.thumbnail = thumbnail
        self.lastConnected = lastConnected
        self.lastMode = lastMode
        self.remoteName = remoteName
        self.advertisedName = advertisedName
        self.kind = kind
    }

    public var id: UUID { configuration.id }
}

/// Splits what people type or paste into an address field: `user@host:port`, `vnc://host:port`,
/// `[v6::addr]:port`, or just a host.
public struct ParsedAddress: Sendable, Hashable {
    public var host: String
    public var port: UInt16?
    public var username: String?
    public var backendID: String?

    public init?(_ text: String) {
        var rest = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rest.isEmpty else { return nil }
        if let range = rest.range(of: "://") {
            switch rest[..<range.lowerBound].lowercased() {
            case "vnc", "rfb": backendID = nil
            default: return nil
            }
            rest = String(rest[range.upperBound...])
        }
        if let slash = rest.firstIndex(of: "/") { rest = String(rest[..<slash]) }
        if let at = rest.lastIndex(of: "@") {
            let user = String(rest[..<at])
            username = user.isEmpty ? nil : user
            rest = String(rest[rest.index(after: at)...])
        }
        if rest.hasPrefix("["), let close = rest.firstIndex(of: "]") {
            host = String(rest[rest.index(after: rest.startIndex)..<close])
            let tail = rest[rest.index(after: close)...]
            if tail.hasPrefix(":") {
                guard let value = UInt16(tail.dropFirst()), value > 0 else { return nil }
                port = value
            } else if !tail.isEmpty {
                return nil
            }
        } else if rest.filter({ $0 == ":" }).count == 1, let colon = rest.firstIndex(of: ":") {
            host = String(rest[..<colon])
            guard let value = UInt16(rest[rest.index(after: colon)...]), value > 0 else { return nil }
            port = value
        } else {
            // No colon, or several: a bare IPv6 literal.
            host = rest
        }
        guard !host.isEmpty, !host.contains(where: { $0.isWhitespace || $0 == "[" || $0 == "]" }) else { return nil }
    }
}
