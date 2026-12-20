// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Observation
import RemoteDesktopCore
public import RemoteDesktopInteraction
import Synchronization

/// The workspaces of a Hyprland desktop and the windows on them, at one moment.
public struct HyprlandState: Sendable, Hashable {
    public struct Window: Sendable, Hashable, Identifiable {
        /// Hyprland's address for the window, "0x" and hexadecimal digits.
        public var id: String
        /// What to call it on a button: the app, or the title where the app has several here.
        public var label: String
        public var title: String
    }

    /// The workspace on the screen that has the focus. `nil` if it is not a numbered one.
    public var currentWorkspace: Int?
    public var focusedWindow: Window.ID?
    /// The windows on each numbered workspace that has any, in reading order.
    public var windows: [Int: [Window]]
    /// Whether the numbers are those of the screen with the focus, as Omarchy gives every monitor
    /// its own 1 to 10. Otherwise they are Hyprland's, which all the monitors share.
    var isNumberedPerMonitor: Bool

    init(currentWorkspace: Int? = nil, focusedWindow: Window.ID? = nil, windows: [Int: [Window]] = [:], isNumberedPerMonitor: Bool = false) {
        self.currentWorkspace = currentWorkspace
        self.focusedWindow = focusedWindow
        self.windows = windows
        self.isNumberedPerMonitor = isNumberedPerMonitor
    }

    /// The workspaces worth a button: the first five, which Omarchy's bar always shows too, every
    /// other one with windows, and the current one.
    public var shownWorkspaces: [Int] {
        Set(1...5).union(windows.keys).union(currentWorkspace.map { [$0] } ?? []).sorted()
    }
}

/// What is asked of Hyprland over SSH, and how its answer reads.
enum HyprlandCommand {
    /// Anything that changes the desktop is followed by a look at it, in one round trip.
    case look
    case focusWorkspace(Int, perMonitor: Bool)
    case focusWindow(HyprlandState.Window.ID)

    /// A command line for any login shell. A login over SSH is not part of the desktop's session,
    /// so it asks the user's service manager which Hyprland is the one on screen.
    var commandLine: String {
        var script = #"""
        export HYPRLAND_INSTANCE_SIGNATURE="$(systemctl --user show-environment | sed -n "s/^HYPRLAND_INSTANCE_SIGNATURE=//p")"

        """#
        if let dispatch {
            script += "hyprctl dispatch \"\(dispatch.replacing("\"", with: "\\\""))\" >/dev/null\n"
        }
        script += #"""
        printf "{\"clients\":"; hyprctl clients -j
        printf ",\"monitors\":"; hyprctl monitors -j
        printf ",\"window\":"; hyprctl activewindow -j
        printf ",\"blocks\":\"%s\"}" "$(cut -f1,2 "${XDG_STATE_HOME:-$HOME/.local/state}/omarchy/monitor-workspaces" 2>/dev/null | tr "\t\n" ":,")"
        """#
        return "exec sh -c '\(script)'"
    }

    var dispatch: String? {
        switch self {
        case .look: nil
        // What Omarchy's own shortcut does.
        case .focusWorkspace(let number, perMonitor: true): "o.workspaces.focus(\(number))"
        case .focusWorkspace(let number, perMonitor: false): #"hl.dsp.focus({ workspace = "\#(number)" })"#
        case .focusWindow(let id): #"hl.dsp.focus({ window = "address:\#(id)" })"#
        }
    }

    private struct Answer: Decodable {
        struct Place: Decodable { var id: Int }
        struct Client: Decodable {
            var address: String
            var mapped: Bool?
            var at: [Int]?
            var workspace: Place
            var `class`: String?
            var title: String?
        }
        struct Monitor: Decodable {
            var name: String?
            var focused: Bool
            var activeWorkspace: Place
        }
        struct Focus: Decodable { var address: String? }

        var clients: [Client]
        var monitors: [Monitor]
        var window: Focus
        /// "0:eDP-1,1:HDMI-A-1," where Omarchy numbers workspaces per monitor: each monitor owns
        /// the ten after ten times its block.
        var blocks: String?

        func block(of monitor: Monitor?) -> Int? {
            guard let name = monitor?.name, let blocks else { return nil }
            for entry in blocks.split(separator: ",") {
                let parts = entry.split(separator: ":", maxSplits: 1)
                if parts.count == 2, parts[1] == name { return Int(parts[0]) }
            }
            return nil
        }
    }

    /// `nil` when the answer is not Hyprland's: no Hyprland is running, or this is another system.
    static func state(from output: Data) -> HyprlandState? {
        guard let answer = try? JSONDecoder().decode(Answer.self, from: output) else { return nil }
        let monitor = answer.monitors.first(where: \.focused)
        let block = answer.block(of: monitor)
        // Scratchpads have negative numbers. Another monitor's workspaces are not on this screen.
        func number(_ id: Int) -> Int? {
            guard let block else { return id > 0 ? id : nil }
            let slot = id - block * 10
            return (1...10).contains(slot) ? slot : nil
        }
        let clients = answer.clients
            // An address goes back into a command line, so it has to be one.
            .filter { number($0.workspace.id) != nil && $0.mapped != false && isAddress($0.address) }
            .sorted { ($0.at ?? []).lexicographicallyPrecedes($1.at ?? []) }
        let windows = Dictionary(grouping: clients, by: { number($0.workspace.id) ?? 0 }).mapValues { clients in
            let apps = clients.map { appName(class: $0.class ?? "") }
            return zip(clients, apps).map { client, app in
                let title = (client.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let isOnlyOne = apps.count { $0 == app } == 1
                let label = (isOnlyOne ? app : nil) ?? (title.isEmpty ? app : title)
                return HyprlandState.Window(id: client.address, label: label ?? String(localized: "Window", bundle: #bundle), title: title)
            }
        }
        return HyprlandState(
            currentWorkspace: (monitor?.activeWorkspace.id).flatMap(number),
            focusedWindow: answer.window.address, windows: windows,
            isNumberedPerMonitor: block != nil
        )
    }

    private static func isAddress(_ text: String) -> Bool {
        text.hasPrefix("0x") && text.count > 2 && text.dropFirst(2).allSatisfy { $0.isASCII && $0.isHexDigit }
    }

    /// "org.gnome.Nautilus" is Nautilus and "foot" is Foot. A web app's class spells out its
    /// address, so it has no name of its own and goes by its title.
    private static func appName(class name: String) -> String? {
        guard !name.contains("__"), let last = name.split(separator: ".").last else { return nil }
        return last.prefix(1).uppercased() + last.dropFirst()
    }
}

/// Watches and controls the windows of a Hyprland desktop, over an SSH connection to it.
///
/// It looks only while something shows what it finds: every ``interval``, and at once after
/// anything that changes the desktop.
@MainActor
@Observable
public final class HyprlandDesk {
    /// What the desktop looks like; `nil` without a connection, or before the first answer.
    public private(set) var state: HyprlandState?

    /// Called when the connection turned out to be gone, with whether it had worked before.
    @ObservationIgnored var onConnectionLost: ((Bool) -> Void)?

    @ObservationIgnored private let clock: any AppClock
    @ObservationIgnored private var shell: (any SSHSessionHandle)?
    /// How many views show the windows. Folding the device replaces one deck with another, and the
    /// one going away may be the last to say so.
    @ObservationIgnored private var watchers = 0
    @ObservationIgnored private var isPaused = false
    @ObservationIgnored private var watch: Task<Void, Never>?
    /// Bumped with every request, so that a look begun before a change cannot undo it on screen.
    @ObservationIgnored private var latest = 0

    static let interval: Duration = .seconds(2)
    /// A connection that a spell in the background ended often says nothing at all. This long
    /// without an answer means it is gone.
    static let patience: Duration = .seconds(8)
    /// How long a shortcut takes to reach the desktop and have its effect.
    static let shortcutDelay: Duration = .milliseconds(300)

    init(clock: any AppClock) {
        self.clock = clock
    }

    func connect(_ shell: (any SSHSessionHandle)?) {
        latest += 1
        self.shell = shell
        state = nil
        restart()
    }

    /// A view that shows the windows appeared. Balance with ``endWatching()``.
    public func beginWatching() {
        watchers += 1
        if watchers == 1 { restart() }
    }

    public func endWatching() {
        watchers -= 1
        if watchers == 0 { restart() }
    }

    /// Nothing is asked while the app is in the background.
    func setPaused(_ paused: Bool) {
        guard isPaused != paused else { return }
        isPaused = paused
        restart()
    }

    func focus(workspace number: Int) {
        // Shown at once: over a slow connection the answer is too late to feel like a button.
        state?.currentWorkspace = number
        state?.focusedWindow = nil
        request(.focusWorkspace(number, perMonitor: state?.isNumberedPerMonitor == true))
    }

    func focus(_ window: HyprlandState.Window) {
        state?.focusedWindow = window.id
        request(.focusWindow(window.id))
    }

    /// A shortcut that may have changed the windows was sent.
    func shortcutSent() {
        guard state != nil else { return }
        let clock = clock
        Task { [weak self] in
            try? await clock.sleep(for: Self.shortcutDelay)
            self?.request(.look)
        }
    }

    /// Looks once, and says whether there is a Hyprland to see.
    func look() async -> Bool {
        await ask(.look)
        return state != nil
    }

    private func restart() {
        watch?.cancel()
        watch = nil
        guard shell != nil, watchers > 0, !isPaused else { return }
        let clock = clock
        watch = Task { [weak self] in
            while !Task.isCancelled {
                guard await self?.ask(.look) == true else { return }
                try? await clock.sleep(for: Self.interval)
            }
        }
    }

    private func request(_ command: HyprlandCommand) {
        // Counted now rather than when the task runs: an older answer may be waiting to be read.
        let token = nextToken()
        Task { await ask(command, token: token) }
    }

    private func nextToken() -> Int {
        latest += 1
        return latest
    }

    /// Returns whether it is worth asking again.
    @discardableResult
    private func ask(_ command: HyprlandCommand, token: Int? = nil) async -> Bool {
        guard let shell else { return false }
        let token = token ?? nextToken()
        let clock = clock
        let timeout = Task { [weak self] in
            try await clock.sleep(for: Self.patience)
            self?.connectionLost(token)
        }
        defer { timeout.cancel() }
        do {
            let answer = try await shell.run(command.commandLine)
            // Something newer was asked meanwhile, and its answer is the one to show.
            guard token == latest else { return true }
            let found = HyprlandCommand.state(from: answer.output)
            if state != found { state = found }
            return found != nil
        } catch {
            guard !Task.isCancelled else { return false }
            connectionLost(token)
            return token != latest
        }
    }

    private func connectionLost(_ token: Int) {
        guard token == latest, shell != nil else { return }
        let worked = state != nil
        state = nil
        onConnectionLost?(worked)
    }
}

/// The Omarchy shortcuts behind the workspace strip. They travel as key presses, so they work
/// without SSH.
public enum OmarchyShortcut: CaseIterable, Sendable {
    case fullScreen
    case close
    case menu

    public var shortcut: Shortcut {
        switch self {
        case .fullScreen:
            Shortcut(id: "omarchy.fullScreen", title: String(localized: "Full Screen", bundle: #bundle), category: .windows, modifiers: .leftCommand, key: .f)
        case .close:
            Shortcut(id: "omarchy.close", title: String(localized: "Close Window", bundle: #bundle), category: .windows, modifiers: .leftCommand, key: .w)
        case .menu:
            Shortcut(id: "omarchy.menu", title: String(localized: "Omarchy Menu", bundle: #bundle), category: .system, modifiers: .leftCommand, key: .space)
        }
    }

    /// Super and a digit, for workspaces 1 to 10 (0). The others have no shortcut.
    static func workspace(_ number: Int) -> Shortcut? {
        let digits: [KeyCode] = [.digit1, .digit2, .digit3, .digit4, .digit5, .digit6, .digit7, .digit8, .digit9, .digit0]
        guard digits.indices.contains(number - 1) else { return nil }
        return Shortcut(
            id: "omarchy.workspace.\(number)", title: String(localized: "Workspace \(number)", bundle: #bundle),
            category: .windows, modifiers: .leftCommand, key: digits[number - 1]
        )
    }
}

/// A Hyprland desktop that exists only in memory, for tests and the simulated environment. It
/// answers ``HyprlandCommand``s as `hyprctl` would.
final class ScriptedHyprland: Sendable {
    struct Client: Sendable {
        var address: String
        var app: String
        var title: String
        var workspace: Int
    }

    struct Desk: Sendable {
        /// The monitor's block of ten where Omarchy numbers workspaces per monitor.
        var block: Int?
        var current = 1
        var focused: String? = "0xa1"
        var clients = [
            Client(address: "0xa1", app: "foot", title: "~/app", workspace: 1),
            Client(address: "0xa2", app: "dev.zed.Zed", title: "Deck.swift", workspace: 1),
            Client(address: "0xb1", app: "chromium", title: "Dashboard", workspace: 2),
            Client(address: "0xb2", app: "signal", title: "Signal", workspace: 2),
            Client(address: "0xc1", app: "spotify", title: "Night Drive", workspace: 3),
        ]
    }

    private let desk: Mutex<Desk>

    init(_ desk: Desk = Desk()) {
        self.desk = Mutex(desk)
    }

    func run(_ command: String) -> SSHCommandOutput {
        desk.withLock { desk in
            let plain = command.replacing("\\\"", with: "\"")
            let workspace = plain.firstMatch(of: /focus\({ workspace = "(\d+)" }\)/).flatMap { Int($0.1) }
                ?? plain.firstMatch(of: /o\.workspaces\.focus\((\d+)\)/).flatMap { Int($0.1) }.map { (desk.block ?? 0) * 10 + $0 }
            if let workspace {
                desk.current = workspace
                desk.focused = desk.clients.first { $0.workspace == workspace }?.address
            } else if let match = plain.firstMatch(of: /focus\({ window = "address:(0x[0-9a-f]+)" }\)/),
                      let client = desk.clients.first(where: { $0.address == match.1 }) {
                desk.current = client.workspace
                desk.focused = client.address
            }
            let answer: [String: Any] = [
                "clients": desk.clients.enumerated().map { index, client in
                    ["address": client.address, "class": client.app, "title": client.title, "mapped": true,
                     "at": [index * 100, 0], "workspace": ["id": client.workspace]] as [String: Any]
                },
                "monitors": [["name": "HEADLESS-1", "focused": true, "activeWorkspace": ["id": desk.current]] as [String: Any]],
                "window": desk.focused.map { ["address": $0] } ?? [:],
                "blocks": desk.block.map { "0:HDMI-A-1,\($0):HEADLESS-1," } ?? "",
            ]
            return SSHCommandOutput(output: (try? JSONSerialization.data(withJSONObject: answer)) ?? Data())
        }
    }
}
