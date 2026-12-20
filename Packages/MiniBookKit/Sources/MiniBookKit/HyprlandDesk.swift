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
        /// What it calls itself, or the app where it says nothing.
        public var title: String
    }

    /// The workspace on the screen that has the focus. `nil` if it is not a numbered one.
    public var currentWorkspace: Int?
    public var focusedWindow: Window.ID?
    /// The windows on each numbered workspace that has any, in reading order.
    public var windows: [Int: [Window]]
    /// Where Omarchy gives every monitor workspaces 1 to 10 of its own, which ten of Hyprland's the
    /// screen with the focus has. `nil` if the numbers are Hyprland's, which all monitors share.
    var block: Int?

    /// Hyprland's own number for a workspace.
    func hyprlandNumber(of workspace: Int) -> Int { (block ?? 0) * 10 + workspace }

    /// The workspace a window is on.
    public func workspace(of window: Window.ID) -> Int? {
        windows.first { $0.value.contains { $0.id == window } }?.key
    }

    /// Every workspace a window can go to: all ten where the monitor has that many of its own.
    public var allWorkspaces: [Int] { block == nil ? shownWorkspaces : Array(1...10) }

    mutating func move(_ id: Window.ID, to workspace: Int) {
        guard let source = self.workspace(of: id), source != workspace,
              let index = windows[source]?.firstIndex(where: { $0.id == id }), let window = windows[source]?.remove(at: index)
        else { return }
        if windows[source]?.isEmpty == true { windows[source] = nil }
        windows[workspace, default: []].append(window)
        // The focus does not follow, and another window gets it only on the workspace it left.
        if focusedWindow == id { focusedWindow = nil }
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
    /// To a workspace by Hyprland's own number, leaving the focus where it is.
    case moveWindow(HyprlandState.Window.ID, toWorkspace: Int)
    case act(WindowAction, HyprlandState.Window.ID, isTapped: Bool)

    /// What can be done to the window with the focus.
    enum WindowAction: CaseIterable {
        case close
        case fullScreen
        case float
    }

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
        case .moveWindow(let id, let number):
            #"hl.dsp.window.move({ workspace = "\#(number)", follow = false, window = "address:\#(id)" })"#
        case .act(let action, let id, let isTapped):
            // The pointer takes the focus along, so it may have moved on from the window last shown to
            // have it. If that window has gone, this was one tap too many and is not for the next.
            isTapped ? Self.lua(action, window: #""address:\#(id)""#)
                : #"hl.get_window("address:\#(id)") and \#(Self.lua(action, window: "nil")) or hl.dsp.no_op()"#
        }
    }

    private static func lua(_ action: WindowAction, window: String) -> String {
        switch action {
        case .close: "hl.dsp.window.close({ window = \(window) })"
        case .fullScreen: #"hl.dsp.window.fullscreen({ mode = "fullscreen", window = \#(window) })"#
        case .float: #"hl.dsp.window.float({ action = "toggle", window = \#(window) })"#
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
                // Far more monitors than anyone has, and few enough to count with.
                if parts.count == 2, parts[1] == name, let block = Int(parts[0]), 0..<1000 ~= block { return block }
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
            guard id > 0 else { return nil }
            guard let block else { return id }
            let slot = id - block * 10
            return (1...10).contains(slot) ? slot : nil
        }
        let clients = answer.clients
            // An address goes back into a command line, so it has to be one.
            .filter { number($0.workspace.id) != nil && $0.mapped != false && isAddress($0.address) }
            .sorted { ($0.at ?? []).lexicographicallyPrecedes($1.at ?? []) }
        let windows = Dictionary(grouping: clients, by: { number($0.workspace.id) ?? 0 }).mapValues { clients in
            let apps = clients.map { appName(class: $0.class ?? "") }
            let counts = Dictionary(grouping: apps, by: \.self).mapValues(\.count)
            return zip(clients, apps).map { client, app in
                let title = (client.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let fullTitle = title.isEmpty ? app ?? String(localized: "Window", bundle: #bundle) : title
                let label = counts[app] == 1 ? app ?? fullTitle : fullTitle
                return HyprlandState.Window(id: client.address, label: label, title: fullTitle)
            }
        }
        return HyprlandState(
            currentWorkspace: (monitor?.activeWorkspace.id).flatMap(number),
            focusedWindow: answer.window.address.flatMap { isAddress($0) ? $0 : nil }, windows: windows,
            block: block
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

/// Watches and controls the windows of a Hyprland desktop, over an SSH connection to it that
/// belongs to somebody else.
///
/// It looks only while something shows what it finds: every ``interval``, and at once after
/// anything that changes the desktop.
@MainActor
@Observable
public final class HyprlandDesk {
    /// Why the connection may be of no more use.
    enum Loss: Sendable {
        case closed
        /// It may have ended unnoticed, and has not answered since.
        case silent
    }

    /// What the desktop looks like; `nil` without a connection, before the first answer, and when
    /// the answers stop making sense.
    public private(set) var state: HyprlandState?

    /// Called each time asking for what is on screen shows that the connection may be gone, with
    /// whether a desktop ever answered on it. Asking goes on until there is another, or none.
    @ObservationIgnored var onConnectionLost: ((Loss, Bool) -> Void)?

    @ObservationIgnored private let clock: any AppClock
    @ObservationIgnored private var line: Line?
    /// How many views show the windows. Folding the device replaces one deck with another, and the
    /// one going away may be the last to say so.
    @ObservationIgnored private var watchers = 0
    @ObservationIgnored private var isPaused = false
    @ObservationIgnored private var watch: Task<Void, Never>?
    static let interval: Duration = .seconds(2)
    /// This long without an answer, a request is given up.
    static let patience: Duration = .seconds(8)
    /// How long a shortcut takes to reach the desktop and have its effect.
    static let shortcutDelay: Duration = .milliseconds(300)

    /// One connection and what is known of it. Work left over from one that was replaced touches only
    /// its own.
    @MainActor private final class Line {
        let shell: any SSHSessionHandle
        /// The look under way, which everybody who wants one shares.
        var look: Task<Void, Never>?
        /// The last of the changes on their way. Each waits for the one before: commands sent
        /// together may run in any order.
        var change: Task<Void, Never>?
        /// How many changes were asked for, so that an answer from before one cannot undo it on screen.
        var changes = 0
        /// Commands given up that have not ended.
        var overdue = 0
        /// The connection may have ended without a word since the last answer. Otherwise one that
        /// does not answer is only slow, or the command is, and it is left to carry what else it carries.
        var isSuspect = false
        /// A desktop has answered.
        var hasAnswered = false
        /// The last answer made no sense. One can be bad luck, such as a monitor just coming or going.
        var isDoubtful = false

        init(_ shell: any SSHSessionHandle) { self.shell = shell }
    }

    init(clock: any AppClock) {
        self.clock = clock
    }

    func connect(_ shell: (any SSHSessionHandle)?) {
        line = shell.map { Line($0) }
        state = nil
        restart()
    }

    /// The app was away, or the session had to reconnect: whatever ended that may have ended the
    /// connection too.
    func suspectConnection() {
        line?.isSuspect = true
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
        request(.focusWorkspace(number, perMonitor: state?.block != nil))
    }

    func focus(_ window: HyprlandState.Window) {
        state?.focusedWindow = window.id
        request(.focusWindow(window.id))
    }

    /// Moves a window to a workspace by the number it had where the user saw it. The same number is
    /// another workspace once another monitor has the focus.
    func move(_ window: HyprlandState.Window.ID, to workspace: Int, on shown: HyprlandState) {
        guard let state, state.block == shown.block, let source = state.workspace(of: window), source != workspace else { return }
        self.state?.move(window, to: workspace)
        request(.moveWindow(window, toWorkspace: state.hyprlandNumber(of: workspace)))
    }

    /// Acts on the window with the focus, as a shortcut would, or on the one just tapped if the
    /// desktop has yet to answer for that.
    func perform(_ action: HyprlandCommand.WindowAction) {
        guard let window = state?.focusedWindow else { return }
        request(.act(action, window, isTapped: line?.change != nil))
        // The answer comes before a window has had the time to close.
        shortcutSent()
    }

    /// A shortcut that may have changed the windows was sent.
    func shortcutSent() {
        restart(after: Self.shortcutDelay)
    }

    /// Looks once, or waits for the look under way, and says whether there is a Hyprland to see.
    func look() async -> Bool {
        guard let line else { return false }
        let look = line.look ?? Task {
            while let change = line.change { await change.value }
            await ask(.look, on: line, after: line.changes)
            line.look = nil
        }
        line.look = look
        await look.value
        return state != nil
    }

    private var isWatched: Bool { watchers > 0 && !isPaused }

    private func restart(after delay: Duration? = nil) {
        watch?.cancel()
        watch = nil
        guard line != nil, isWatched else { return }
        let clock = clock
        watch = Task { [weak self] in
            if let delay {
                try? await clock.sleep(for: delay)
                guard !Task.isCancelled else { return }
                // One begun before the shortcut may not show what it did.
                await self?.line?.look?.value
            }
            while !Task.isCancelled {
                guard await self?.look() != nil else { return }
                try? await clock.sleep(for: Self.interval)
            }
        }
    }

    private func request(_ command: HyprlandCommand) {
        guard let line else { return }
        line.changes += 1
        let number = line.changes, before = line.change
        line.change = Task {
            await before?.value
            await ask(command, on: line, after: number)
            if line.changes == number { line.change = nil }
        }
    }

    /// Asks, and shows the answer unless something has changed since `changes`.
    private func ask(_ command: HyprlandCommand, on line: Line, after changes: Int) async {
        guard line === self.line else { return }
        let reply = await reply(to: command, on: line)
        guard line === self.line, line.changes == changes else { return }
        switch reply {
        case .desktop(let found):
            line.hasAnswered = true
            line.isDoubtful = false
            line.isSuspect = false
            if state != found { state = found }
        case .nonsense:
            if line.isDoubtful { state = nil }
            line.isDoubtful = true
        case .none(let loss):
            state = nil
            // Nobody misses what is not on screen. Whoever looks next finds out again.
            if isWatched, loss == .closed || line.isSuspect { onConnectionLost?(loss, line.hasAnswered) }
        }
    }

    private enum Reply: Sendable {
        case desktop(HyprlandState)
        /// Not Hyprland's answer, or none because just this command was refused.
        case nonsense
        case none(Loss)
    }

    /// Never waits longer than ``patience``, even for a command that ignores being cancelled.
    private func reply(to command: HyprlandCommand, on line: Line) async -> Reply {
        // Another would only wait behind it.
        guard line.overdue == 0 else { return .none(.silent) }
        let (replies, reply) = AsyncStream<Reply>.makeStream()
        let clock = clock
        let asking = Task {
            do {
                let output = try await line.shell.run(command.commandLine)
                reply.yield(HyprlandCommand.state(from: output).map(Reply.desktop) ?? .nonsense)
            } catch TransportError.closed {
                reply.yield(.none(.closed))
            } catch {
                reply.yield(.nonsense)
            }
        }
        let waiting = Task {
            try await clock.sleep(for: Self.patience)
            reply.yield(.none(.silent))
            line.overdue += 1
            await asking.value
            line.overdue -= 1
        }
        defer {
            asking.cancel()
            waiting.cancel()
        }
        for await reply in replies { return reply }
        return .nonsense
    }
}

/// The Omarchy shortcuts behind the workspace strip. They travel as key presses, so they work
/// without SSH.
public enum OmarchyShortcut: Sendable {
    case menu
    case apps
    case fullScreen
    case float
    case close

    /// What it does, for a shortcut that is about the window with the focus.
    var windowAction: HyprlandCommand.WindowAction? {
        switch self {
        case .fullScreen: .fullScreen
        case .float: .float
        case .close: .close
        case .menu, .apps: nil
        }
    }

    public var shortcut: Shortcut {
        switch self {
        case .fullScreen:
            Shortcut(id: "omarchy.fullScreen", title: String(localized: "Full Screen", bundle: #bundle), category: .windows, modifiers: .leftCommand, key: .f)
        case .close:
            Shortcut(id: "omarchy.close", title: String(localized: "Close Window", bundle: #bundle), category: .windows, modifiers: .leftCommand, key: .w)
        case .apps:
            Shortcut(id: "omarchy.apps", title: String(localized: "Apps", bundle: #bundle), category: .system, modifiers: [.leftCommand, .leftOption], key: .space)
        case .float:
            Shortcut(id: "omarchy.float", title: String(localized: "Float Window", bundle: #bundle), category: .windows, modifiers: .leftCommand, key: .t)
        case .menu:
            Shortcut(id: "omarchy.menu", title: String(localized: "Omarchy Menu", bundle: #bundle), category: .system, modifiers: .leftCommand, key: .space)
        }
    }

    /// Super and a digit, for workspaces 1 to 10 (0). The others have no shortcut.
    static func workspace(_ number: Int) -> Shortcut? {
        let digits: [KeyCode] = [.digit1, .digit2, .digit3, .digit4, .digit5, .digit6, .digit7, .digit8, .digit9, .digit0]
        guard digits.indices.contains(number - 1) else { return nil }
        return Shortcut(
            id: "omarchy.workspace.\(number)", title: "\(number)",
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

    func run(_ command: String) -> Data {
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
            } else if let match = plain.firstMatch(of: /(?:get_window\("address:(0x[0-9a-f]+)"\) and )?hl\.dsp\.window\.close\({ window = (?:nil|"address:(0x[0-9a-f]+)") }\)/) {
                let shown = match.1, exists = desk.clients.contains { $0.address == shown ?? "" }
                let target = match.2.map(String.init) ?? (exists ? desk.focused : nil)
                desk.clients.removeAll { $0.address == target }
                if desk.focused == target { desk.focused = desk.clients.first { $0.workspace == desk.current }?.address }
            } else if let match = plain.firstMatch(of: /window\.move\({ workspace = "(\d+)", follow = false, window = "address:(0x[0-9a-f]+)" }\)/),
                      let index = desk.clients.firstIndex(where: { $0.address == match.2 }), let workspace = Int(match.1) {
                desk.clients[index].workspace = workspace
                if desk.focused == desk.clients[index].address {
                    desk.focused = desk.clients.first { $0.workspace == desk.current }?.address
                }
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
            return (try? JSONSerialization.data(withJSONObject: answer)) ?? Data()
        }
    }
}
