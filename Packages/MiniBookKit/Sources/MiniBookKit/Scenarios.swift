// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0
// Modified 2026-12-12 for MiniBook.

import Foundation
public import RemoteDesktopCore
public import RemoteDesktopSimulated
import Synchronization

/// A simulated back end whose behaviour changes from one connection to the next, and which can claim
/// modes its scenario then refuses — which is how the fallback ladder and reconnection are exercised.
public final class ScriptedBackend: RemoteDesktopBackend {
    /// The scenario for the first connection, the second, and so on. The last one repeats.
    public let scenarios: [SimulationScenario]
    public let claimedModes: [SessionMode]
    /// Locks the simulated Mac a moment into every connection.
    let lockScreen: ScriptedLockScreen?
    /// Follows the keys that go between its Spaces.
    let mac: ScriptedMac?
    private let attempts = Mutex(0)

    public convenience init(scenarios: [SimulationScenario], claimedModes: [SessionMode]? = nil) {
        self.init(scenarios: scenarios, claimedModes: claimedModes, lockScreen: nil, mac: nil)
    }

    init(scenarios: [SimulationScenario], claimedModes: [SessionMode]?, lockScreen: ScriptedLockScreen?, mac: ScriptedMac?) {
        precondition(!scenarios.isEmpty)
        self.scenarios = scenarios
        self.claimedModes = claimedModes ?? scenarios[0].offeredModes
        self.lockScreen = lockScreen
        self.mac = mac
    }

    public var descriptor: BackendDescriptor {
        BackendDescriptor(
            id: SimulatedBackend.backendID,
            displayName: "Demo",
            defaultPort: 5900,
            bonjourServiceType: nil,
            supportedModes: claimedModes
        )
    }

    public func connect(_ request: ConnectionRequest) async throws(ConnectionFailure) -> any RemoteSession {
        let index = attempts.withLock { count in
            defer { count += 1 }
            return min(count, scenarios.count - 1)
        }
        let session = try await SimulatedBackend(scenario: scenarios[index]).connectSimulated(request)
        lockScreen?.play(on: session)
        mac?.play(on: session)
        return session
    }
}

/// Everything a named test scenario changes: how the simulated machine behaves and what the seeded
/// library looks like.
public struct ScenarioSetup: Sendable {
    public enum Seed: Sendable, Hashable {
        /// No saved computers: the empty library.
        case empty
        /// A handful of computers with thumbnails.
        case populated
        /// Three Macs, all used lately: the library as the App Store's pictures show it.
        case showcase
    }

    /// Scenario per connection attempt; the last repeats.
    public var scenarios: [SimulationScenario]
    public var claimedModes: [SessionMode]?
    public var seed: Seed = .populated
    /// Whether seeded computers have their password saved, so connecting needs no prompt.
    public var savesPasswords = true
    /// Saves a wrong password instead, which makes the credential prompt show its retry error.
    public var savesWrongPassword = false
    /// Changes applied to the first seeded computer (the one tests connect to).
    public var primaryComputer: @Sendable (inout ComputerConfiguration) -> Void = { _ in }
    public var discoveryDenied = false
    /// Tailscale on the simulated device.
    public var tailscale = TailscaleStatus.unknown
    var tailRemoteMac = false
    /// Nothing answers a look for the primary computer on the network, before a wake or after. It can be
    /// connected to all the same.
    public var isAsleep = false
    /// What looking for computers on the network finds.
    public var discovered = SimulatedDiscoveryProvider.sampleComputers
    /// Gives the environment a pretend SSH server, so "Sign In over SSH" is offered for files.
    public var providesSSH = false
    /// The pretend SSH server turns down everybody without a key.
    public var sshNeedsKey = false
    /// How many connections the pretend SSH server refuses before it is on.
    public var sshRefusals = 0
    /// What the pretend SSH server's shell reaches: the windows of a Hyprland desktop.
    var hyprland: ScriptedHyprland?
    /// What the pretend SSH server's shell reaches: the apps of a Mac.
    var mac: ScriptedMac?
    /// The simulated Mac locks a moment after connecting.
    var lockScreen: ScriptedLockScreen?

    public init(_ scenario: SimulationScenario) {
        scenarios = [scenario]
    }

    /// A new back end that plays this setup from its first connection.
    public func makeBackend() -> ScriptedBackend {
        ScriptedBackend(scenarios: scenarios, claimedModes: claimedModes, lockScreen: lockScreen, mac: mac)
    }
}

/// The scenarios selectable with `-MiniBookScenario <name>`.
public enum ScenarioCatalog {
    public static let defaultName = "hp"

    public static let names = [
        "hp", "controls", "standard", "ssh", "vnc", "two-displays", "tone", "empty", "tailremote", "tailremote-mac", "slow", "credentials", "bad-password",
        "host-key", "host-key-changed", "session-select", "keyboard-interactive", "key-passphrase", "unreachable", "refused", "display-off", "waking",
        "unreachable-tailscale", "hp-unavailable",
        "fallback", "unreliable-network", "fit-to-device", "busy", "tunnel-failed", "local-network-denied", "drop",
        "drop-files", "drop-displays", "slow-files", "reconnect-fails",
        "remote-closed", "files-send-only", "file-drag", "remote-drag", "omarchy", "omarchy-crowded", "omarchy-hidden", "omarchy-layouts", "omarchy-overlap", "omarchy-new", "omarchy-no-ssh", "omarchy-asleep", "omarchy-theme",
        "omarchy-ten", "omarchy-locked", "showcase", "saved-nearby",
        "mac-apps", "mac-apps-fit", "mac-spaces-one", "mac-spaces-eight", "mac-spaces-displays", "mac-spaces-backup", "mac-spaces-off", "mac-accent",
        "locked", "locked-asleep", "locked-apps", "password-field", "password-field-notice", "password-field-only", "password-field-closes", "password-field-drops",
    ]

    /// A screen-sized desktop that fills quickly and animates gently.
    private static var base: SimulationScenario {
        var scenario = SimulationScenario.highPerformance
        scenario.remoteName = "Studio Mac"
        scenario.playsTone = false
        scenario.frameRate = 10
        scenario.initialRemoteClipboard = "Copied on the Mac"
        return scenario
    }

    private static let hostKey = HostKeyChallenge(
        host: "studio-mac.local",
        port: 22,
        algorithm: "ssh-ed25519",
        fingerprint: "SHA256:uNiVztksCsDhcc0u9e8BujQXVUpKZIDTMczCvj3tD2s",
        status: .unknown
    )

    public static func setup(named name: String) -> ScenarioSetup? {
        var scenario = base
        switch name {
        case "hp":
            return ScenarioSetup(scenario)
        case "controls":
            // Keep the same 1280 × 800 desktop in points. Drawing the animated Retina desktop
            // at 10 fps can starve the simulator's accessibility queries on a hosted Mac.
            scenario.displays[0].pixelSize = PixelSize(width: 1280, height: 800)
            scenario.displays[0].scale = 1
            scenario.frameRate = 2
            return ScenarioSetup(scenario)
        case "standard":
            scenario.offeredModes = [.standard]
            return ScenarioSetup(scenario)
        case "ssh":
            var setup = ScenarioSetup(scenario)
            setup.primaryComputer = { $0.tunnel.isEnabled = true }
            return setup
        case "vnc":
            var vnc = SimulationScenario.genericVNC
            vnc.frameRate = 10
            return ScenarioSetup(vnc)
        case "two-displays":
            scenario.displays = SimulationScenario.twoDisplays.displays
            return ScenarioSetup(scenario)
        case "tone":
            scenario.playsTone = true
            return ScenarioSetup(scenario)
        case "tailremote", "tailremote-mac":
            let mac = name == "tailremote-mac"
            scenario.desktopEnvironment = mac ? nil : .hyprland
            scenario.account = nil
            scenario.remoteName = mac ? "Studio Mac" : "Omarchy"
            var setup = ScenarioSetup(scenario)
            setup.tailscale = .connected
            setup.tailRemoteMac = mac
            setup.primaryComputer = {
                $0.name = mac ? "Studio Mac" : "Omarchy"
                $0.host = mac ? "studio-mac.tail1234.ts.net" : "omarchy.tail1234.ts.net"
            }
            return setup
        case "empty":
            var setup = ScenarioSetup(scenario)
            setup.seed = .empty
            setup.discovered = []
            return setup
        case "showcase":
            var setup = ScenarioSetup(scenario)
            setup.seed = .showcase
            // One of the saved Macs, which marks it as on the network, and two that are not saved.
            setup.discovered = Array(SimulatedDiscoveryProvider.sampleComputers.prefix(3))
            return setup
        case "saved-nearby":
            // Only a saved Mac is on the network, so there is nothing to list as nearby.
            var setup = ScenarioSetup(scenario)
            setup.seed = .showcase
            setup.discovered = Array(SimulatedDiscoveryProvider.sampleComputers.prefix(1))
            return setup
        case "first-launch":
            var setup = ScenarioSetup(scenario)
            setup.seed = .empty
            return setup
        case "slow":
            scenario.phaseDelay = .seconds(600)
            return ScenarioSetup(scenario)
        case "credentials":
            var setup = ScenarioSetup(scenario)
            setup.savesPasswords = false
            return setup
        case "bad-password":
            var setup = ScenarioSetup(scenario)
            setup.savesWrongPassword = true
            return setup
        case "host-key", "host-key-changed":
            var challenge = hostKey
            if name == "host-key-changed" {
                challenge.status = .changed(previousFingerprint: "SHA256:Zk3mY9pQ0aV7dL1xT5uHc2rNw8eBf4GjS6oKiPqRs0A")
            }
            scenario.tunnelPrompts = [.hostKey(challenge)]
            var setup = ScenarioSetup(scenario)
            setup.primaryComputer = { $0.tunnel.isEnabled = true }
            return setup
        case "keyboard-interactive":
            scenario.tunnelPrompts = [
                .keyboardInteractive(
                    KeyboardInteractiveRequest(
                        context: .sshTunnel(host: "studio-mac.local"),
                        title: "Two-Factor Authentication",
                        instruction: "Enter the code from your authenticator app.",
                        questions: [.init(text: "Verification code", echoesInput: true)]
                    )
                ),
            ]
            var setup = ScenarioSetup(scenario)
            setup.primaryComputer = { $0.tunnel.isEnabled = true }
            return setup
        case "key-passphrase":
            scenario.tunnelPrompts = [.keyPassphrase(KeyPassphraseRequest(keyName: "Studio Key", attempt: 1))]
            var setup = ScenarioSetup(scenario)
            setup.primaryComputer = { $0.tunnel.isEnabled = true }
            return setup
        case "session-select":
            scenario.consoleUser = "Alex"
            return ScenarioSetup(scenario)
        case "session-select-declined":
            scenario.consoleUser = "Alex"
            scenario.consoleDeclines = 1
            return ScenarioSetup(scenario)
        case "session-select-waiting":
            scenario.consoleUser = "Alex"
            scenario.consoleAnswerDelay = .seconds(600)
            return ScenarioSetup(scenario)
        case "unreachable":
            scenario.failure = (.reachingHost, .unreachable(host: "studio-mac.local", detail: ""))
            return ScenarioSetup(scenario)
        case "refused":
            scenario.failure = (.reachingHost, .refused(host: "studio-mac.local"))
            return ScenarioSetup(scenario)
        case "display-off":
            scenario.failure = (.negotiating, .closedUnanswered(host: "omarchy.local"))
            scenario.desktopEnvironment = .hyprland
            var setup = ScenarioSetup(scenario)
            setup.primaryComputer = { ($0.name, $0.host) = ("Omarchy", "omarchy.local") }
            return setup
        case "waking":
            var setup = ScenarioSetup(scenario)
            setup.primaryComputer = { $0.wakeAddress = HardwareAddress("3c:22:fb:5d:9a:10") }
            setup.isAsleep = true
            return setup
        case "unreachable-tailscale":
            let host = "studio-mac.tail1234.ts.net"
            scenario.failure = (.reachingHost, .unreachable(host: host, detail: ""))
            var setup = ScenarioSetup(scenario)
            setup.primaryComputer = { $0.host = host }
            setup.tailscale = .off
            return setup
        case "hp-unavailable":
            scenario.offeredModes = [.standard]
            var setup = ScenarioSetup(scenario)
            setup.claimedModes = [.highPerformance, .standard]
            setup.primaryComputer = { $0.mode = .highPerformance }
            return setup
        case "fallback":
            scenario.offeredModes = [.standard]
            var setup = ScenarioSetup(scenario)
            setup.claimedModes = [.highPerformance, .standard]
            return setup
        case "unreliable-network":
            scenario.failure = (.startingMedia, .modeUnavailable(mode: .highPerformance, reason: .unreliableNetwork))
            var setup = ScenarioSetup(scenario)
            setup.claimedModes = [.highPerformance, .standard]
            return setup
        case "fit-to-device":
            var setup = ScenarioSetup(scenario)
            setup.primaryComputer = { $0.display = .fitToDevice }
            return setup
        case "busy":
            scenario.failure = (.startingMedia, .busy(detail: "Someone else is already viewing this Mac in High Performance mode."))
            var setup = ScenarioSetup(scenario)
            setup.primaryComputer = { $0.mode = .highPerformance }
            return setup
        case "tunnel-failed":
            scenario.failure = (.openingTunnel, .tunnelFailed(detail: "The SSH server refused the connection."))
            var setup = ScenarioSetup(scenario)
            setup.primaryComputer = { $0.tunnel.isEnabled = true }
            return setup
        case "local-network-denied":
            scenario.failure = (.reachingHost, .localNetworkDenied)
            var setup = ScenarioSetup(scenario)
            setup.discoveryDenied = true
            return setup
        case "drop":
            // The first session drops after a moment; reconnecting then takes long enough to look at.
            var first = scenario
            first.disconnect = (.seconds(3), .connectionLost(detail: ""))
            var later = scenario
            later.phaseDelay = .seconds(600)
            var setup = ScenarioSetup(first)
            setup.scenarios = [first, later]
            return setup
        case "drop-files", "drop-displays", "slow-files", "reconnect-fails":
            // Two displays and slow files, so that a panel can be open and a transfer under way when the session
            // drops. It then reconnects for as long as anyone looks, or fails once and works when tried again.
            // "slow-files" stays connected.
            scenario.displays = SimulationScenario.twoDisplays.displays
            scenario.transferRate = 1
            scenario.files = scenario.files.map { SimulationScenario.RemoteFile(path: $0.path, contents: Array(repeating: 32, count: 3000)) }
            var first = scenario
            let time = ["drop-files": 60, "drop-displays": 20, "reconnect-fails": 15][name]
            first.disconnect = time.map { (.seconds($0), .connectionLost(detail: "")) }
            var later = scenario
            var setup = ScenarioSetup(first)
            if name != "reconnect-fails" {
                later.phaseDelay = .seconds(600)
                setup.scenarios = [first, later]
            } else {
                later.failure = (.reachingHost, .tunnelFailed(detail: "The SSH server refused the connection."))
                setup.scenarios = [first, later, scenario]
            }
            return setup
        case "files-send-only":
            // File transfer that sends but cannot browse, as Screen Sharing's own does.
            scenario.fileTransferCanBrowse = false
            var setup = ScenarioSetup(scenario)
            setup.providesSSH = true
            return setup
        case "file-drag", "remote-drag":
            // A file on the Mac's desktop that takes a few seconds to move, so that transfers can
            // be watched. In "remote-drag" the Mac picks it up by itself a moment after
            // connecting, with another, for looking at the drop well without touching the screen.
            let movie = "/Users/demo/Documents/Holiday.mov"
            scenario.files.append(SimulationScenario.RemoteFile(path: movie, contents: [UInt8](repeating: 0x4D, count: 384 * 1024)))
            scenario.transferRate = 96 * 1024
            scenario.fileDrags?.file = movie
            if name == "remote-drag" {
                scenario.fileDrags?.automaticDrag = (.seconds(1), [movie, "/Users/demo/Documents/Readme.txt"])
            }
            return ScenarioSetup(scenario)
        case "omarchy", "omarchy-crowded", "omarchy-hidden", "omarchy-layouts", "omarchy-overlap", "omarchy-new", "omarchy-no-ssh", "omarchy-asleep", "omarchy-theme", "omarchy-ten", "omarchy-locked":
            // A Linux desktop shared by WayShare: workspaces and windows on the laptop deck. "omarchy-new"
            // does not know this device's SSH key yet, and "omarchy-no-ssh" has SSH off until the third try.
            // "omarchy-asleep" is locked: its screen goes black.
            // "omarchy-crowded" has more windows on its workspaces than their cards have room for.
            // "omarchy-layouts" has a workspace for each way to arrange windows, with tabs and a full-screen window.
            // "omarchy-hidden" has windows minimized and in the scratchpad.
            // "omarchy-theme" has a theme with a colour of its own, and so does "omarchy-ten", with ten workspaces. "omarchy-locked" locks a moment after
            // connecting, and unlocks for its user's password, "linux", and Return.
            if name == "omarchy-asleep" { scenario.displaysSleepAfter = .seconds(8) }
            scenario.desktopEnvironment = .hyprland
            scenario.remoteName = "Omarchy"
            scenario.fileTransferCanBrowse = false
            var setup = ScenarioSetup(scenario)
            setup.providesSSH = true
            setup.sshNeedsKey = name == "omarchy-new" || name == "omarchy-no-ssh"
            if name == "omarchy-no-ssh" { setup.sshRefusals = 2 }
            var desk = ScriptedHyprland.Desk(block: 0)
            desk.clients += [
                .init(address: "0xd1", app: "hyprland-dialog", title: "", workspace: 3, isOffScreen: true),
                .init(address: "0xd2", app: "hyprland-dialog", title: "", workspace: 3, isOffScreen: true),
                .init(address: "0xd3", app: "org.gnome.Calculator", title: "Calculator", workspace: 2, isOffScreen: true),
            ]
            if name == "omarchy-crowded" {
                desk.clients += [
                    .init(address: "0xa3", app: "foot", title: "~/app — htop", workspace: 1),
                    .init(address: "0xa4", app: "chromium", title: "Pull requests", workspace: 1),
                    .init(address: "0xa5", app: "foot", title: "~/notes — nvim Ideas for the spring release.md", workspace: 1),
                    .init(address: "0xa6", app: "org.gnome.Nautilus", title: "Downloads", workspace: 1),
                    .init(address: "0xa7", app: "obsidian", title: "Reading list", workspace: 1),
                    .init(address: "0xb3", app: "chromium", title: "Weather", workspace: 2),
                    .init(address: "0xb4", app: "foot", title: "~", workspace: 2),
                ]
            }
            if name == "omarchy-layouts" {
                desk.clients = [
                    .init(address: "0xa1", app: "foot", title: "~/app", workspace: 1),
                    .init(address: "0xa2", app: "dev.zed.Zed", title: "Deck.swift", workspace: 1),
                    .init(address: "0xa3", app: "chromium", title: "Pull requests", workspace: 1, group: "web"),
                    .init(address: "0xa4", app: "obsidian", title: "Reading list", workspace: 1, group: "web"),
                    .init(address: "0xb1", app: "chromium", title: "Dashboard", workspace: 2),
                    .init(address: "0xb2", app: "signal", title: "Signal", workspace: 2),
                    .init(address: "0xc1", app: "spotify", title: "Night Drive", workspace: 3),
                    .init(address: "0xc2", app: "foot", title: "btop", workspace: 3),
                    .init(address: "0xc3", app: "obsidian", title: "Ideas", workspace: 3),
                    .init(address: "0xc4", app: "chromium", title: "Weather", workspace: 3),
                    .init(address: "0xf1", app: "org.gnome.Nautilus", title: "Downloads", workspace: 4),
                    .init(address: "0xf2", app: "dev.zed.Zed", title: "Map.swift", workspace: 4, isFullScreen: true),
                ]
            }
            if name == "omarchy-overlap" {
                desk.focused = "0xa3"
                desk.clients = [
                    .init(address: "0xa1", app: "foot", title: "Terminal", workspace: 1),
                    .init(address: "0xa2", app: "obsidian", title: "Notes", workspace: 1, floatingFrame: (600, 400, 200, 120)),
                    .init(address: "0xa3", app: "signal", title: "Signal", workspace: 1, floatingFrame: (690, 380, 600, 600)),
                    .init(address: "0xa4", app: "spotify", title: "Music", workspace: 1, floatingFrame: (100, 380, 610, 600)),
                    .init(address: "0xb1", app: "chromium", title: "Dashboard", workspace: 2, floatingFrame: (740, 300, 1000, 710)),
                    .init(address: "0xb2", app: "dev.zed.Zed", title: "Deck.swift", workspace: 2, floatingFrame: (130, 110, 1000, 710)),
                ]
            }
            if name == "omarchy-hidden" {
                desk.clients = desk.clients.filter { !$0.isOffScreen } + [
                    .init(address: "0xe1", app: "obsidian", title: "Reading list", workspace: 1, hidden: .minimized),
                    .init(address: "0xe2", app: "foot", title: "btop", workspace: 1, hidden: .scratchpad),
                    .init(address: "0xe3", app: "foot", title: "~/notes — nvim Ideas for the spring release.md", workspace: 1, hidden: .scratchpad),
                ]
            }
            if name == "omarchy-theme" || name == "omarchy-ten" { desk.accent = "#7aa2f7" }
            if name == "omarchy-ten" {
                desk.clients += zip(4...10, ["foot", "obsidian", "chromium", "org.gnome.Nautilus", "foot", "dev.zed.Zed", "spotify"]).map { number, app in
                    .init(address: "0xf\(String(number, radix: 16))", app: app, title: "Workspace \(number)", workspace: number)
                }
            }
            if name == "omarchy-locked" { desk.password = "linux" }
            let hyprland = ScriptedHyprland(desk)
            setup.hyprland = hyprland
            if name == "omarchy-locked" { setup.lockScreen = ScriptedLockScreen(password: "linux", desktop: hyprland) }
            return setup
        case "mac-apps", "mac-apps-fit", "mac-spaces-one", "mac-spaces-eight", "mac-spaces-displays", "mac-spaces-backup", "mac-spaces-off", "mac-accent":
            // A Mac with Remote Login on: its Spaces and running apps on the Apps page, once signed in
            // over SSH. The backup's tells only what is on screen, and "mac-spaces-off" has the shortcuts
            // that move between them turned off. "mac-accent" has purple as its accent colour.
            // Screen Sharing's own file transfer sends, but cannot browse.
            scenario.fileTransferCanBrowse = false
            var setup = ScenarioSetup(scenario)
            setup.providesSSH = true
            var mac = switch name {
            case "mac-spaces-one": ScriptedMac.Mac()
            case "mac-spaces-eight": ScriptedMac.Mac.eightSpaces
            case "mac-spaces-displays": ScriptedMac.Mac.twoDisplays
            default: ScriptedMac.Mac.fourSpaces
            }
            // The session shows the displays that the Mac tells of.
            if name == "mac-spaces-displays" {
                scenario.displays = mac.displays.enumerated().map { index, display in
                    .init(name: display.name, pixelSize: PixelSize(width: Int(display.frame.width), height: Int(display.frame.height)), scale: 1)
                }
                setup.scenarios = [scenario]
            }
            mac.tellsEverySpace = name != "mac-spaces-backup"
            mac.canStep = name != "mac-spaces-off"
            if name == "mac-accent" { mac.accent = 5 }
            setup.mac = ScriptedMac(mac)
            if name == "mac-apps-fit" { setup.primaryComputer = { $0.display = .fitToDevice } }
            return setup
        case "locked", "locked-asleep":
            // The Mac locks a moment after connecting, and unlocks for its password and Return. Its
            // password needs Face ID, which the simulated device owner always passes.
            var setup = ScenarioSetup(scenario)
            setup.primaryComputer = { $0.passwordProtection.requiresUserPresence = true }
            setup.lockScreen = ScriptedLockScreen(password: scenario.account?.password ?? "", wakes: name == "locked" ? nil : .seconds(6))
            return setup
        case "locked-apps":
            // The same with Remote Login on, so that the Mac can be asked whether it is locked. Its password
            // needs no Face ID.
            scenario.fileTransferCanBrowse = false
            var setup = ScenarioSetup(scenario)
            setup.providesSSH = true
            let mac = ScriptedMac(.fourSpaces)
            setup.mac = mac
            setup.lockScreen = ScriptedLockScreen(password: scenario.account?.password ?? "", mac: mac)
            return setup
        case "password-field", "password-field-notice", "password-field-only", "password-field-closes", "password-field-drops":
            // An app's password field gets focus a moment after connecting, until Return. The Mac's own password
            // needs Face ID. With "password-field-only" there is none. The others are for typing on as the field closes or the
            // connection drops.
            let hasPassword = name != "password-field-only", end: Duration = .seconds(name == "password-field-drops" ? 24 : 20)
            if name == "password-field-drops" { scenario.disconnect = (end, .connectionLost(detail: "")) }
            if !hasPassword { scenario.account = nil }
            var setup = ScenarioSetup(scenario)
            setup.savesPasswords = hasPassword
            if hasPassword { setup.primaryComputer = { $0.passwordProtection.requiresUserPresence = true } }
            setup.lockScreen = ScriptedLockScreen(password: "", isAppsField: true, closes: name == "password-field-closes" ? end : nil)
            return setup
        case "remote-closed":
            scenario.disconnect = (.seconds(3), .remoteClosed(detail: nil))
            return ScenarioSetup(scenario)
        default:
            return nil
        }
    }
}
