// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0
// Modified 2026-12-12 for MiniBook.

import Foundation
public import RemoteDesktopCore

// Words for the contract's types. They live here rather than in a view so that every front end says
// the same thing.

extension SessionMode {
    public var title: String {
        switch self {
        case .highPerformance: String(localized: "High Performance", bundle: #bundle)
        case .standard: String(localized: "Standard", bundle: #bundle)
        }
    }

    /// A compact form for badges.
    public var badgeTitle: String {
        switch self {
        case .highPerformance: String(localized: "High Performance", bundle: #bundle)
        case .standard: String(localized: "Standard", bundle: #bundle)
        }
    }
}

extension ComputerConfiguration.Mode {
    public var title: String {
        switch self {
        case .automatic: String(localized: "Automatic", bundle: #bundle)
        case .highPerformance: String(localized: "High Performance", bundle: #bundle)
        case .standard: String(localized: "Standard", bundle: #bundle)
        }
    }
}

extension ConnectionPhase {
    /// Ordinal used for progress display.
    public var order: Int {
        switch self {
        case .openingTunnel: 0
        // Not steps of every attempt, so the bar waits for them where it is.
        case .waking, .closingLastSession, .reachingHost: 1
        case .negotiating: 2
        case .authenticating: 3
        case .waitingForRemoteUser: 4
        case .preparingDisplays: 5
        case .startingMedia: 6
        }
    }

    public var title: String {
        switch self {
        case .openingTunnel: String(localized: "Opening SSH tunnel…", bundle: #bundle)
        case .waking: String(localized: "Waking…", bundle: #bundle)
        case .closingLastSession: String(localized: "Closing the last session…", bundle: #bundle)
        case .reachingHost: String(localized: "Contacting computer…", bundle: #bundle)
        case .negotiating: String(localized: "Setting up connection…", bundle: #bundle)
        case .authenticating: String(localized: "Signing in…", bundle: #bundle)
        case .waitingForRemoteUser: String(localized: "Waiting for permission…", bundle: #bundle)
        case .preparingDisplays: String(localized: "Preparing displays…", bundle: #bundle)
        case .startingMedia: String(localized: "Starting video…", bundle: #bundle)
        }
    }

    /// What has to happen for the step to end, where that is up to somebody.
    public var explanation: String? {
        switch self {
        case .waitingForRemoteUser: String(localized: "Someone at the computer needs to approve.", bundle: #bundle)
        default: nil
        }
    }
}

extension UnavailableReason {
    /// A sentence fragment that completes "Not available: …" or stands alone under a disabled control.
    public var explanation: String {
        switch self {
        case .notSupportedByBackend: String(localized: "Not supported for this kind of connection.", bundle: #bundle)
        case .notSupportedByServer: String(localized: "The remote computer doesn’t offer this.", bundle: #bundle)
        case .tunnelled: String(localized: "Not available through an SSH tunnel.", bundle: #bundle)
        case .requiresMode(let mode): String(localized: "Only available in \(mode.title) mode.", bundle: #bundle)
        case .requiresStreamEncryption: String(localized: "This mode requires stream encryption.", bundle: #bundle)
        case .notPermitted: String(localized: "Your account on the remote computer isn’t allowed to do this.", bundle: #bundle)
        case .notSupportedByDevice: String(localized: "This device doesn’t support it.", bundle: #bundle)
        case .unreliableNetwork: String(localized: "The network is losing too much data for it.", bundle: #bundle)
        case .mediaBlocked: String(localized: "The video never arrived. A firewall, router or VPN between the two computers may be blocking it.", bundle: #bundle)
        case .lowBandwidth: String(localized: "The connection is metered or too slow for it.", bundle: #bundle)
        case .notConfigured(let detail): detail
        case .remoteScreenLocked: String(localized: "The remote computer’s screen is locked.", bundle: #bundle)
        }
    }
}

private extension HostInterruption {
    var title: String {
        switch self {
        case .locked: String(localized: "Computer Locked", bundle: #bundle)
        case .replaced: String(localized: "Another Viewer Connected", bundle: #bundle)
        case .directionSwitched: String(localized: "Control Switched", bundle: #bundle)
        }
    }

    var message: String {
        switch self {
        case .locked: String(localized: "Unlock the remote computer, then try again.", bundle: #bundle)
        case .replaced: String(localized: "Another viewer took over this desktop. Reconnect to take it back.", bundle: #bundle)
        case .directionSwitched: String(localized: "The remote computer is controlling the other desktop. Switch back before reconnecting.", bundle: #bundle)
        }
    }
}

extension ConnectionFailure {
    public var title: String {
        switch self {
        case .unreachable, .closed: String(localized: "Couldn’t Connect", bundle: #bundle)
        case .refused: String(localized: "Connection Refused", bundle: #bundle)
        case .closedUnanswered: String(localized: "Display May Be Off", bundle: #bundle)
        case .timedOut: String(localized: "Connection Timed Out", bundle: #bundle)
        case .authenticationFailed: String(localized: "Sign-In Failed", bundle: #bundle)
        case .permissionDenied: String(localized: "Not Allowed", bundle: #bundle)
        case .hostKeyRejected: String(localized: "Host Key Not Trusted", bundle: #bundle)
        case .localNetworkDenied: String(localized: "Local Network Access Is Off", bundle: #bundle)
        case .tunnelFailed, .tunnelServerUnreachable: String(localized: "SSH Tunnel Failed", bundle: #bundle)
        case .unsupportedServer, .otherProtocol: String(localized: "Unsupported Computer", bundle: #bundle)
        case .modeUnavailable(let mode, _): String(localized: "\(mode.title) Isn’t Available", bundle: #bundle)
        case .busy: String(localized: "Computer Is Busy", bundle: #bundle)
        case .hostInterruption(let reason): reason.title
        case .protocolViolation: String(localized: "Unexpected Response", bundle: #bundle)
        case .serverNotAuthenticated: String(localized: "Computer’s Identity Not Verified", bundle: #bundle)
        case .identityUnverifiable: String(localized: "Computer’s Identity Can’t Be Checked", bundle: #bundle)
        case .notEncrypted: String(localized: "Connection Wouldn’t Be Encrypted", bundle: #bundle)
        case .cancelled: String(localized: "Cancelled", bundle: #bundle)
        }
    }

    public var message: String {
        switch self {
        case .unreachable(let host, let detail) where host.isEmpty:
            String(localized: "The computer didn’t respond. Check that it’s awake, on the network, and has Screen Sharing turned on.\(Self.suffix(detail))", bundle: #bundle)
        case .unreachable(let host, let detail):
            String(localized: "“\(host.shownAsAddress)” didn’t respond. Check that it’s awake, on the network, and has Screen Sharing turned on.\(Self.suffix(detail))", bundle: #bundle)
        case .closed(let host):
            ConnectionFailure.unreachable(host: host, detail: String(localized: "The Mac closed the connection.", bundle: #bundle)).message
        case .refused(let host) where host.isEmpty:
            String(localized: "The computer refused the connection. Check that Screen Sharing is turned on.", bundle: #bundle)
        case .refused(let host):
            String(localized: "“\(host.shownAsAddress)” refused the connection. Check that Screen Sharing is turned on.", bundle: #bundle)
        case .closedUnanswered(let host) where host.isEmpty:
            String(localized: "The computer closed the connection without showing its screen. Its display may be off. Press a key on the computer, then try again.", bundle: #bundle)
        case .closedUnanswered(let host):
            String(localized: "“\(host.shownAsAddress)” closed the connection without showing its screen. Its display may be off. Press a key on the computer, then try again.", bundle: #bundle)
        case .timedOut(let phase):
            phase.timedOutMessage
        case .authenticationFailed(let detail):
            detail ?? String(localized: "The user name or password is incorrect.", bundle: #bundle)
        case .permissionDenied(let detail):
            detail ?? String(localized: "This account isn’t allowed to share the computer’s screen.", bundle: #bundle)
        case .hostKeyRejected(let host):
            String(localized: "The connection was stopped because the identity of “\(host.shownAsAddress)” wasn’t trusted.", bundle: #bundle)
        case .localNetworkDenied:
            Self.localNetworkMessage
        case .tunnelFailed(let detail) where detail.isEmpty, .tunnelServerUnreachable(let detail) where detail.isEmpty:
            String(localized: "The SSH tunnel couldn’t be set up.", bundle: #bundle)
        case .tunnelFailed(let detail), .tunnelServerUnreachable(let detail):
            String(localized: "The SSH tunnel couldn’t be set up. \(detail)", bundle: #bundle)
        case .unsupportedServer(let detail), .otherProtocol(let detail):
            detail
        case .modeUnavailable(_, let reason):
            reason.explanation
        case .busy(let detail):
            detail
        case .hostInterruption(let reason): reason.message
        case .protocolViolation(let detail):
            Self.unexpectedMessage(detail)
        case .serverNotAuthenticated(let detail), .identityUnverifiable(let detail):
            detail
        case .notEncrypted(let detail):
            String(localized: "This connection wouldn’t be encrypted, so MiniBook stopped before anything was sent.\(Self.suffix(detail))", bundle: #bundle)
        case .cancelled:
            ""
        }
    }

    /// The failure as told with another name than the address that was tried, or with none where the
    /// screen already names the computer. An SSH server's identity stays with its own address.
    public func naming(_ name: String?) -> ConnectionFailure {
        let name = name ?? ""
        return switch self {
        case .unreachable(_, let detail): .unreachable(host: name, detail: detail)
        case .refused: .refused(host: name)
        case .closed: .closed(host: name)
        case .closedUnanswered: .closedUnanswered(host: name)
        default: self
        }
    }

    /// ``message(connectingTo:tailscale:)`` with the computer called `name`, or not named at all.
    public func message(connectingTo computer: ComputerConfiguration, tailscale: TailscaleStatus = .unknown, naming name: String?) -> String {
        let plain = message(connectingTo: computer, tailscale: tailscale)
        if tailRemoteDidNotRespond(on: computer) { return plain }
        // The hint depends on the address, so it is worked out before that goes.
        return naming(name).message + plain.dropFirst(message.count)
    }

    /// ``message`` for an attempt to reach `computer`. Nothing answering at what may be a Tailscale
    /// address often means that Tailscale is off on one side, so that is worth checking too;
    /// `tailscale` says which side when this device can tell.
    public func message(connectingTo computer: ComputerConfiguration, tailscale: TailscaleStatus = .unknown) -> String {
        if tailRemoteDidNotRespond(on: computer) {
            return String(localized: "TailRemote didn’t respond. Check that TailRemote is running on your Mac and that both devices are connected to Tailscale.", bundle: #bundle)
        }
        guard mayInvolveTailscale(connectingTo: computer) else { return message }
        let hint = switch tailscale {
        case .unknown:
            String(localized: "If you connect through Tailscale, check that it’s connected on both devices.", bundle: #bundle)
        case .off:
            String(localized: "Tailscale looks off on this device. Turn it on, and MiniBook tries again when you return.", bundle: #bundle)
        case .connected where computer.tunnel.isEnabled:
            String(localized: "Tailscale looks connected on this device. Check that it’s connected on the SSH server too.", bundle: #bundle)
        case .connected:
            String(localized: "Tailscale looks connected on this device. Check that it’s connected on the computer too.", bundle: #bundle)
        }
        return "\(message)\n\n\(hint)"
    }

    public func recoveryActions(for computer: ComputerConfiguration) -> [RecoveryAction] {
        tailRemoteDidNotRespond(on: computer) ? [.retry, .editConnection] : recoveryActions
    }

    private func tailRemoteDidNotRespond(on computer: ComputerConfiguration) -> Bool {
        guard computer.backendID == BackendID.tailRemote, computer.tailRemoteEndpoint != nil else { return false }
        switch self {
        case .unreachable, .closed, .refused, .timedOut(phase: .reachingHost): return true
        default: return false
        }
    }

    /// Whether Tailscale being off could explain the failure: nothing answered at an address that
    /// may be Tailscale's. A refusal at one means that Tailscale is on.
    public func mayInvolveTailscale(connectingTo computer: ComputerConfiguration) -> Bool {
        guard isFailureToReachHost else { return false }
        // Through a tunnel this device only reaches the SSH server, which reaches the computer.
        guard computer.tunnel.isEnabled else {
            if case .refused(let host) = self, TailscaleAddress.matches(host) { return false }
            return TailscaleAddress.matches(computer.host) || TailscaleAddress.matches(computer.awayHost)
        }
        guard case .tunnelServerUnreachable = self else { return false }
        return TailscaleAddress.matches(computer.tunnelServer.host)
    }

    /// Nothing at the address served this device: another network, where another machine may have
    /// the address, or the permission to use this one, may change that.
    var isFailureToReachHost: Bool {
        switch self {
        case .unreachable, .closed, .refused, .timedOut(phase: .reachingHost), .localNetworkDenied, .tunnelServerUnreachable: true
        default: false
        }
    }

    public var symbolName: String {
        switch self {
        case .unreachable, .closed, .refused, .timedOut: "wifi.exclamationmark"
        case .closedUnanswered: "display.trianglebadge.exclamationmark"
        case .authenticationFailed, .permissionDenied: "person.badge.key"
        case .hostKeyRejected: "exclamationmark.shield"
        case .localNetworkDenied: "network.slash"
        case .tunnelFailed, .tunnelServerUnreachable: "lock.trianglebadge.exclamationmark"
        case .unsupportedServer, .otherProtocol, .protocolViolation: "questionmark.app.dashed"
        case .serverNotAuthenticated, .identityUnverifiable: "exclamationmark.shield"
        case .notEncrypted: "lock.trianglebadge.exclamationmark"
        case .modeUnavailable: "bolt.slash"
        case .hostInterruption(.locked): "lock"
        case .hostInterruption, .busy: "person.2.slash"
        case .cancelled: "xmark"
        }
    }

    /// Said wherever the system's local network permission is what stopped a connection.
    public static let localNetworkMessage = String(localized: "MiniBook needs local network access. You can turn it on in Settings.", bundle: #bundle)

    /// Said when a computer broke the protocol, with what it did when that is known.
    fileprivate static func unexpectedMessage(_ detail: String) -> String {
        detail.isEmpty
            ? String(localized: "The computer sent something MiniBook didn’t expect.", bundle: #bundle)
            : String(localized: "The computer sent something MiniBook didn’t expect. \(detail)", bundle: #bundle)
    }

    private static func suffix(_ detail: String) -> String {
        detail.isEmpty ? "" : " (\(detail))"
    }
}

extension ConnectionPhase {
    /// A whole sentence for each phase: a sentence put together from parts cannot be translated.
    fileprivate var timedOutMessage: String {
        switch self {
        case .openingTunnel: String(localized: "The computer stopped responding while opening the SSH tunnel.", bundle: #bundle)
        case .waking, .closingLastSession, .reachingHost: String(localized: "The computer stopped responding while being contacted.", bundle: #bundle)
        case .negotiating: String(localized: "The computer stopped responding while setting up the connection.", bundle: #bundle)
        case .authenticating: String(localized: "The computer stopped responding while signing in.", bundle: #bundle)
        case .waitingForRemoteUser: String(localized: "The computer stopped responding while waiting for permission.", bundle: #bundle)
        case .preparingDisplays: String(localized: "The computer stopped responding while preparing its displays.", bundle: #bundle)
        case .startingMedia: String(localized: "The computer stopped responding while starting video.", bundle: #bundle)
        }
    }
}

extension RecoveryAction {
    /// `kind` is that of the computer it is about, if known.
    public func title(on kind: ComputerKind?) -> String {
        switch self {
        case .retry: String(localized: "Try Again", bundle: #bundle)
        case .editCredentials: String(localized: "Enter Password Again", bundle: #bundle)
        case .editConnection: String(localized: "Edit Computer", bundle: #bundle)
        case .openSystemSettings: String(localized: "Open Settings", bundle: #bundle)
        case .connectWithStandardMode: String(localized: "Connect in Standard Mode", bundle: #bundle)
        case .connectWithoutTunnel: String(localized: "Connect Without SSH Tunnel", bundle: #bundle)
        case .connectWithoutVerifying: String(localized: "Connect Anyway", bundle: #bundle)
        case .showHelp(let topic): topic.title(on: kind)
        }
    }

    public var symbolName: String {
        switch self {
        case .retry: "arrow.clockwise"
        case .editCredentials: "key"
        case .editConnection: "pencil"
        case .openSystemSettings: "gear"
        case .connectWithStandardMode: "display"
        case .connectWithoutTunnel: "lock.open"
        case .connectWithoutVerifying: "exclamationmark.shield"
        case .showHelp: "questionmark.circle"
        }
    }
}

extension HelpTopic {
    /// `kind` is that of the computer the help is about, if known.
    public func title(on kind: ComputerKind?) -> String {
        switch self {
        case .enableScreenSharing where kind == .omarchy: String(localized: "How to Set Up Omarchy", bundle: #bundle)
        case .enableScreenSharing: String(localized: "How to Turn On Screen Sharing", bundle: #bundle)
        case .enableRemoteLogin where kind == .omarchy: String(localized: "How to Turn On SSH", bundle: #bundle)
        case .enableRemoteLogin: String(localized: "How to Turn On Remote Login", bundle: #bundle)
        case .localNetworkPermission: String(localized: "About Local Network Access", bundle: #bundle)
        case .highPerformanceRequirements: String(localized: "About High Performance Mode", bundle: #bundle)
        case .draggingFiles: String(localized: "About Dragging Files", bundle: #bundle)
        }
    }

    /// Short steps, one per element.
    public func steps(on kind: ComputerKind?, usingTailRemote: Bool = false) -> [String] {
        switch self {
        case .enableScreenSharing where kind == .omarchy && usingTailRemote:
            [
                String(localized: "Connect both devices to the same Tailscale network. Check that HTTPS Certificates are enabled in the Tailscale admin console.", bundle: #bundle),
                String(localized: "On Omarchy, install TailRemote’s Arch Linux package. Open a terminal with Super-Return and run “systemctl --user enable --now tailremote-host.service”.", bundle: #bundle),
                String(localized: "In Computers, tap + and enter the computer’s Tailscale name or IP address. Leave Use TailRemote on and tap Add. For a saved Omarchy computer using a Tailscale address, MiniBook checks while connecting and can offer TailRemote the next time you open it.", bundle: #bundle),
                String(localized: "If MiniBook can’t find TailRemote, run “tailremote status” and paste the full address starting with https:// and ending in .ts.net:7443 into a new computer’s Address field.", bundle: #bundle),
            ]
        case .enableScreenSharing where usingTailRemote:
            [
                String(localized: "Connect both devices to the same Tailscale network. Check that HTTPS Certificates are enabled in the Tailscale admin console.", bundle: #bundle),
                String(localized: "On your Mac, move TailRemote to Applications and open it. In System Settings, go to Privacy & Security and allow Screen Recording and Accessibility for TailRemote.", bundle: #bundle),
                String(localized: "In Computers, tap + and enter your Mac’s Tailscale name or IP address. Screen Sharing is selected by default. Under Connection Method, choose TailRemote and tap Add. You can change the method in Edit Computer.", bundle: #bundle),
                String(localized: "If MiniBook can’t find TailRemote, copy the HTTPS address ending in .ts.net:7443 from TailRemote on your Mac and paste it into a new computer’s Address field.", bundle: #bundle),
                String(localized: "If “TailRemote Display” remains after MiniBook closes, wait until everyone disconnects. In Terminal on your Mac, run “/Applications/TailRemote.app/Contents/MacOS/TailRemote display remove”.", bundle: #bundle),
            ]
        case .enableScreenSharing where kind == .omarchy:
            [
                String(localized: "On the computer, open a terminal with Super-Return and run “omarchy pkg add wayshare”. If it isn’t found, update Omarchy first.", bundle: #bundle),
                String(localized: "Run “wayshare setup”. Choose a password, the network and, if it asks, the monitor to share. Let it add the firewall rules it suggests.", bundle: #bundle),
                String(localized: "In Computers in MiniBook, tap + and enter the address and user name that it shows, with the password you chose.", bundle: #bundle),
                String(localized: "To see your windows too, connect, open Workspaces and tap Show Windows. If SSH is off, MiniBook offers to turn it on.", bundle: #bundle),
            ]
        case .enableScreenSharing:
            [
                String(localized: "On the Mac, open System Settings and choose General, then Sharing.", bundle: #bundle),
                String(localized: "Turn on Screen Sharing.", bundle: #bundle),
                String(localized: "Select the info button next to it to choose who may connect.", bundle: #bundle),
                String(localized: "Use the Mac’s name or address shown there when you add it in MiniBook.", bundle: #bundle),
            ]
        case .enableRemoteLogin where kind == .omarchy:
            [
                String(localized: "On the computer, press Super-Space to open the Omarchy menu.", bundle: #bundle),
                String(localized: "Choose Setup, then Security, then SSHD.", bundle: #bundle),
                String(localized: "If it asks for a key, paste a public key from SSH Keys in MiniBook. Most versions of Omarchy then accept only keys, not passwords.", bundle: #bundle),
            ]
        case .enableRemoteLogin:
            [
                String(localized: "On the Mac, open System Settings and choose General, then Sharing.", bundle: #bundle),
                String(localized: "Turn on Remote Login.", bundle: #bundle),
                String(localized: "Make sure your account is allowed to sign in.", bundle: #bundle),
            ]
        case .localNetworkPermission:
            [
                String(localized: "Open the Settings app on this device.", bundle: #bundle),
                String(localized: "Choose Privacy & Security, then Local Network.", bundle: #bundle),
                String(localized: "Turn on MiniBook.", bundle: #bundle),
            ]
        case .highPerformanceRequirements:
            [
                String(localized: "Both devices need to reach each other directly, on the same network or over a VPN.", bundle: #bundle),
                String(localized: "The Mac needs Apple Silicon and a recent version of macOS.", bundle: #bundle),
                String(localized: "It can’t run through an SSH tunnel.", bundle: #bundle),
                String(localized: "Only one viewer can use it at a time.", bundle: #bundle),
            ]
        case .draggingFiles:
            [
                String(localized: "To send files, drag them from another app and drop them into a folder, a Finder window or the desktop in the remote session.", bundle: #bundle),
                String(localized: "To receive files, start dragging them on the Mac and drop them onto the box that appears on the top of the screen.", bundle: #bundle),
                String(localized: "Received files are saved to MiniBook’s folder in the Files app.", bundle: #bundle),
            ]
        }
    }
}

extension DisconnectReason {
    public var title: String {
        switch self {
        case .userInitiated: String(localized: "Disconnected", bundle: #bundle)
        case .remoteClosed: String(localized: "Session Ended", bundle: #bundle)
        case .connectionLost: String(localized: "Connection Lost", bundle: #bundle)
        case .mediaStalled: String(localized: "Video Stopped", bundle: #bundle)
        case .hostInterruption(let reason): reason.title
        case .protocolViolation: String(localized: "Unexpected Response", bundle: #bundle)
        }
    }

    public var message: String {
        switch self {
        case .userInitiated: ""
        case .remoteClosed(let detail?) where !detail.isEmpty: detail
        case .remoteClosed: String(localized: "Someone at the computer ended screen sharing, or it logged out or shut down.", bundle: #bundle)
        case .connectionLost(let detail): detail.isEmpty ? String(localized: "The network connection to the computer was interrupted.", bundle: #bundle) : detail
        case .mediaStalled: String(localized: "Video from the computer stopped arriving and couldn’t be restarted.", bundle: #bundle)
        case .hostInterruption(let reason): reason.message
        case .protocolViolation(let detail): ConnectionFailure.unexpectedMessage(detail)
        }
    }

    /// ``message``, naming the computer where nothing else on the screen does.
    public func message(naming name: String?) -> String {
        guard let name else { return message }
        return switch self {
        case .remoteClosed(let detail?) where !detail.isEmpty: String(localized: "Screen sharing with “\(name)” ended. \(detail)", bundle: #bundle)
        case .remoteClosed: String(localized: "“\(name)” stopped sharing its screen, logged out or shut down.", bundle: #bundle)
        case .connectionLost(let detail) where detail.isEmpty: String(localized: "The network connection to “\(name)” was interrupted.", bundle: #bundle)
        case .mediaStalled: String(localized: "Video from “\(name)” stopped arriving and couldn’t be restarted.", bundle: #bundle)
        case .userInitiated: String(localized: "Disconnected from “\(name)”.", bundle: #bundle)
        case .connectionLost, .hostInterruption, .protocolViolation: String(localized: "The connection to “\(name)” ended. \(message)", bundle: #bundle)
        }
    }
}

extension RemoteAction {
    public var title: String {
        switch self {
        case .missionControl: String(localized: "Mission Control", bundle: #bundle)
        case .appExpose: String(localized: "App Exposé", bundle: #bundle)
        // Right for Launchpad too: a Mac doesn't say which of the two it has.
        case .launchpad: String(localized: "Applications", bundle: #bundle)
        case .showDesktop: String(localized: "Show Desktop", bundle: #bundle)
        case .lockScreen: String(localized: "Lock Screen", bundle: #bundle)
        }
    }

    public var symbolName: String {
        switch self {
        case .missionControl: "rectangle.3.group"
        case .appExpose: "rectangle.on.rectangle"
        case .launchpad: "square.grid.3x3"
        case .showDesktop: "menubar.dock.rectangle"
        case .lockScreen: "lock"
        }
    }
}

extension SessionChoice {
    public var title: String {
        switch self {
        case .askToShareConsole: String(localized: "Ask to Share the Display", bundle: #bundle)
        case .logInAsSelf: String(localized: "Log In as Yourself", bundle: #bundle)
        }
    }

    public func explanation(consoleUser: String) -> String {
        switch self {
        case .askToShareConsole: String(localized: "\(consoleUser) sees a request and can let you view and control what’s on screen.", bundle: #bundle)
        case .logInAsSelf: String(localized: "Use the computer in your own session.", bundle: #bundle)
        }
    }
}
