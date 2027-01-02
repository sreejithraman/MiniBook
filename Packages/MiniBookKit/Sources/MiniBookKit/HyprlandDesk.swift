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
        /// Its app, unless the title already is.
        public var app: String?
        /// A box Hyprland itself put up, such as for an app that is not responding. There is no work
        /// in it to lose, and closing it answers nothing.
        public var isMessage = false
        /// What the app calls itself to the desktop, by which its icon is known. `nil` where there is none to ask for.
        public var appID: String?
        /// Where it is on its monitor. `nil` where that is not known.
        public var place: Place?
        /// The same for all the windows that share a frame as tabs.
        public var group: Window.ID?
        public var isFrontTab = false
    }

    /// Where a window is on its monitor, and what it covers.
    public struct Place: Sendable, Hashable {
        /// In shares of the monitor without what its bar takes. It can reach past it, as in a scrolling layout.
        public var frame: ViewRect
        /// Those higher up cover the others.
        public var level = 0
        public var isFloating = false
        /// Full screen or maximized.
        public var isFullScreen = false
        /// A scrolling layout can carry a maximized or full-screen window past the monitor edge.
        var coversMonitor = false
        /// Stays in view over a full-screen window.
        public var isOverFullScreen = false
        /// Not drawn at all, as a terminal whose place the app started from it has taken.
        public var isConcealed = false
    }

    /// Where Omarchy keeps windows that are on no workspace. Its console is another such place, with
    /// windows that belong to it.
    public enum HiddenPlace: String, Sendable, Hashable, CaseIterable {
        case minimized, scratchpad
    }

    /// How a workspace arranges its windows, by Omarchy's names in its files.
    public enum Layout: String, Sendable, Hashable, CaseIterable {
        case tiling = "dwindle", floating, scrolling
    }

    /// The workspace on the screen that has the focus. `nil` if it is not a numbered one.
    public var currentWorkspace: Int?
    public var focusedWindow: Window.ID?
    /// The windows on each numbered workspace that has any, in reading order.
    public var windows: [Int: [Window]]
    /// The layout of each workspace known to have one of these.
    public var layouts: [Int: Layout] = [:]
    /// Windows that no monitor shows, whichever workspace they belong to. They are not in ``windows``.
    public var offScreen: [Window] = []
    /// Windows put away, by where they are. They are not in ``windows``.
    public var hidden: [HiddenPlace: [Window]] = [:]
    /// Where Omarchy gives every monitor workspaces 1 to 10 of its own, which ten of Hyprland's the
    /// screen with the focus has. `nil` if the numbers are Hyprland's, which all monitors share.
    var block: Int?
    /// The accent of Omarchy's theme.
    var accent: DesktopColor?

    /// Hyprland's own number for a workspace.
    func hyprlandNumber(of workspace: Int) -> Int { (block ?? 0) * 10 + workspace }

    /// The workspace a window is on.
    public func workspace(of window: Window.ID) -> Int? {
        windows.first { $0.value.contains { $0.id == window } }?.key
    }

    /// Every workspace a window can go to: ten, and any after them in use where the monitors share the numbers.
    public var allWorkspaces: [Int] { Set(1...10).union(shownWorkspaces).sorted() }

    mutating func move(_ id: Window.ID, to workspace: Int) {
        guard let source = self.workspace(of: id), source != workspace,
              let window = windows[source]?.first(where: { $0.id == id })
        else { return }
        // Hyprland moves all the tabs of a group together.
        let isMoved = { (other: Window) in other.id == id || window.group != nil && other.group == window.group }
        var moved = windows[source]?.filter(isMoved) ?? []
        windows[source]?.removeAll(where: isMoved)
        if windows[source]?.isEmpty == true { windows[source] = nil }
        // Where its layout puts them there, only the next answer says.
        for index in moved.indices { moved[index].place = nil }
        windows[workspace, default: []] += moved
        // The focus does not follow, and another window gets it only on the workspace it left.
        if moved.contains(where: { $0.id == focusedWindow }) { focusedWindow = nil }
    }

    mutating func bring(_ id: Window.ID) {
        guard let currentWorkspace, let index = offScreen.firstIndex(where: { $0.id == id }) else { return }
        var window = offScreen.remove(at: index)
        window.place = nil
        windows[currentWorkspace, default: []].append(window)
        focusedWindow = id
    }

    mutating func unhide(_ id: Window.ID) {
        guard let currentWorkspace, let place = hidden.first(where: { $0.value.contains { $0.id == id } })?.key,
              let index = hidden[place]?.firstIndex(where: { $0.id == id }), var window = hidden[place]?.remove(at: index)
        else { return }
        window.place = nil
        if hidden[place]?.isEmpty == true { hidden[place] = nil }
        windows[currentWorkspace, default: []].append(window)
        focusedWindow = id
    }

    /// The workspaces worth a button: the first five, which Omarchy's bar always shows too, every
    /// other one with windows, and the current one.
    public var shownWorkspaces: [Int] {
        Set(1...5).union(windows.keys).union(currentWorkspace.map { [$0] } ?? []).sorted()
    }
}

/// The class of Hyprland's own messages, such as "Application Not Responding". It will not close
/// those ("not closeable yet (noclosefor)") but kills them itself once they are over, so they are
/// killed here too. That answers neither of their buttons.
private let messageClass = "hyprland-dialog"

/// What is asked of Hyprland over SSH, and how its answer reads.
enum HyprlandCommand {
    /// Anything that changes the desktop is followed by a look at it, in one round trip.
    case look
    case focusWorkspace(Int, perMonitor: Bool)
    /// To the workspace before or after the one on screen, empty ones included.
    case stepWorkspace(Int)
    case focusWindow(HyprlandState.Window.ID)
    /// To a workspace by Hyprland's own number, leaving the focus where it is.
    case moveWindow(HyprlandState.Window.ID, toWorkspace: Int)
    /// To the middle of the screen a workspace is on, by Hyprland's own number, with the focus.
    case bringWindow(HyprlandState.Window.ID, toWorkspace: Int)
    case closeWindows([HyprlandState.Window])
    /// From where it is put away to a workspace, by Hyprland's own number, with the focus.
    case unhideWindow(HyprlandState.Window.ID, toWorkspace: Int)
    /// To the window with the focus, if the one last shown to have it is still there.
    case act(WindowAction, shown: HyprlandState.Window.ID)

    /// What can be done to the window with the focus.
    enum WindowAction: CaseIterable {
        case close
        case fullScreen
        case float

        var lua: String {
            switch self {
            case .close: #"((hl.get_active_window() or {}).class == "\#(messageClass)" and hl.dsp.window.kill() or hl.dsp.window.close())"#
            case .fullScreen: #"hl.dsp.window.fullscreen({ mode = "fullscreen" })"#
            case .float: #"hl.dsp.window.float({ action = "toggle" })"#
            }
        }
    }

    /// A command line for any login shell. A login over SSH is not part of the desktop's session,
    /// so it asks the user's service manager which Hyprland is the one on screen.
    var commandLine: String {
        var script = #"""
        export HYPRLAND_INSTANCE_SIGNATURE="$(systemctl --user show-environment | sed -n "s/^HYPRLAND_INSTANCE_SIGNATURE=//p")"

        """#
        for dispatch in dispatches {
            script += "hyprctl dispatch \"\(dispatch.replacing("\"", with: "\\\""))\" >/dev/null\n"
        }
        // Before version 4, Omarchy kept its theme in the second of these. Version 4.6 moved the
        // monitors' blocks there from the second of theirs.
        script += #"""
        theme="$HOME/.local/state/omarchy/current"; [ -d "$theme" ] || theme="$HOME/.config/omarchy/current"
        state="${XDG_STATE_HOME:-$HOME/.local/state}/omarchy"
        printf "{\"clients\":"; hyprctl clients -j
        printf ",\"monitors\":"; hyprctl monitors -j
        printf ",\"window\":"; hyprctl activewindow -j
        printf ",\"workspaces\":"; hyprctl workspaces -j
        printf ",\"modes\":\""; for file in "$state"/workspace-layouts/*.lua; do
        mode="$(sed -n -e "s/.*mode = .\([a-z]*\).*/\1/p" -e "s/.*default = .\([a-z]*\).*/\1/p" "$file" 2>/dev/null | head -n 1)"
        name="${file##*/}"; [ -z "$mode" ] || printf "%s:%s," "${name%.lua}" "$mode"; done; printf "\""
        printf ",\"accent\":\"%s\"" "$(sed -n "s/^[[:space:]]*accent[[:space:]]*=[[:space:]]*.\(#[0-9a-fA-F]\{6\}\)[^0-9A-Za-z[:space:]].*/\1/p" "$theme/theme/colors.toml" 2>/dev/null | head -n 1)"
        printf ",\"blocks\":\"%s\"}" "$({ cut -f1,2 "$state/monitors/workspaces" || cut -f1,2 "$state/monitor-workspaces"; } 2>/dev/null | tr "\t\n" ":,")"
        """#
        return "exec sh -c '\(script)'"
    }

    /// What Hyprland is to do, in order.
    private var dispatches: [String] {
        switch self {
        case .look: []
        // What Omarchy's own shortcut does.
        case .focusWorkspace(let number, perMonitor: true): ["o.workspaces.focus(\(number))"]
        case .focusWorkspace(let number, perMonitor: false): [#"hl.dsp.focus({ workspace = "\#(number)" })"#]
        // As Omarchy's own swipe has it.
        case .stepWorkspace(let step): [#"hl.dsp.focus({ workspace = "r\#(step < 0 ? "" : "+")\#(step)" })"#]
        case .focusWindow(let id): [Self.focus(id)]
        case .moveWindow(let id, let number): [Self.move(id, to: number)]
        case .bringWindow(let id, let number):
            [
                Self.move(id, to: number),
                // A pinned window keeps a monitor that was unplugged, unless it changes workspace.
                // Hyprland 0.56 crashes when asked to centre a window on a monitor that is gone.
                #"(hl.get_window("address:\#(id)") or {}).monitor and hl.dsp.window.center({ window = "address:\#(id)" }) or hl.dsp.no_op()"#,
                Self.focus(id),
            ]
        // As Omarchy's dock brings back a minimized window. Raising a tiled one would change the order
        // its shortcuts go through the windows in.
        case .unhideWindow(let id, let number):
            [
                Self.move(id, to: number),
                Self.focus(id),
                #"(hl.get_window("address:\#(id)") or {}).floating and hl.dsp.window.alter_zorder({ mode = "top", window = "address:\#(id)" }) or hl.dsp.no_op()"#,
            ]
        case .closeWindows(let windows):
            windows.map { window in
                // Another window may have a message's address by now, and work in it.
                window.isMessage
                    ? #"(hl.get_window("address:\#(window.id)") or {}).class == "\#(messageClass)" and hl.dsp.window.kill({ window = "address:\#(window.id)" }) or hl.dsp.no_op()"#
                    : #"hl.get_window("address:\#(window.id)") and hl.dsp.window.close({ window = "address:\#(window.id)" }) or hl.dsp.no_op()"#
            }
        case .act(let action, shown: let id):
            // The pointer takes the focus along, so another window may have it by now. If the one shown
            // has gone, though, this was a tap too many and is not for the next.
            [#"hl.get_window("address:\#(id)") and \#(action.lua) or hl.dsp.no_op()"#]
        }
    }

    private static func focus(_ id: HyprlandState.Window.ID) -> String { #"hl.dsp.focus({ window = "address:\#(id)" })"# }

    private static func move(_ id: HyprlandState.Window.ID, to workspace: Int) -> String {
        #"hl.dsp.window.move({ workspace = "\#(workspace)", follow = false, window = "address:\#(id)" })"#
    }

    private struct Answer: Decodable {
        /// Only a numbered workspace has a number. A scratchpad's or a named one's was negative before
        /// Hyprland 0.57, which leaves it out.
        struct Place: Decodable {
            var id: Int?
            var name: String?
        }
        struct Client: Decodable {
            var address: String
            var mapped: Bool?
            var at: [Int]?
            var size: [Int]?
            var floating: Bool?
            var workspace: Place
            var `class`: String?
            var title: String?
            var monitor: Lenient<Int>?
            /// 0 for neither, otherwise maximized or full screen.
            var fullscreen: Lenient<Int>?
            var allowedOverFullscreen: Lenient<Bool>?
            var pinned: Lenient<Bool>?
            var hidden: Lenient<Bool>?
            /// Not so for the tabs of a group behind the one in view.
            var acceptsInput: Lenient<Bool>?
            /// Every tab of its group, in order, itself among them. Empty without one.
            var grouped: Lenient<[String]>?
            var group: String? { grouped?.value.flatMap { $0.count > 1 ? $0.first : nil } }
            /// 0 for the last one that had the focus.
            var focusHistoryID: Lenient<Int>?

            var isMessage: Bool { self.class == messageClass }
        }
        /// Worth having, and no reason to lose the windows where it reads otherwise.
        struct Lenient<Value: Decodable>: Decodable {
            var value: Value?
            init(from decoder: any Decoder) throws { value = try? decoder.singleValueContainer().decode(Value.self) }
        }
        struct Monitor: Decodable {
            var id: Lenient<Int>?
            var name: String?
            var focused: Bool
            var activeWorkspace: Place
            var x: Int?
            var y: Int?
            /// In pixels and before any rotation, unlike everything else here.
            var width: Int?
            var height: Int?
            var scale: Double?
            var transform: Int?
            /// What the bar and the like take, from the left, top, right and bottom, in the coordinates windows have.
            var reserved: Lenient<[Double]>?

            /// Where windows are tiled.
            var usableFrame: CGRect? {
                guard let frame else { return nil }
                guard let reserved = reserved?.value, reserved.count == 4, reserved.allSatisfy({ $0 >= 0 }),
                      reserved[0] + reserved[2] < frame.width, reserved[1] + reserved[3] < frame.height
                else { return frame }
                return CGRect(x: frame.minX + reserved[0], y: frame.minY + reserved[1],
                              width: frame.width - reserved[0] - reserved[2], height: frame.height - reserved[1] - reserved[3])
            }

            /// Where it is among the others, in the coordinates windows have. `nil` if it does not say.
            var frame: CGRect? {
                guard let x, let y, let width, let height, let scale, width > 0, height > 0, scale > 0 else { return nil }
                let size = CGSize(width: Double(width) / scale, height: Double(height) / scale)
                let isTurned = (transform ?? 0) % 2 != 0
                return CGRect(
                    x: Double(x), y: Double(y),
                    width: isTurned ? size.height : size.width, height: isTurned ? size.width : size.height
                )
            }
        }
        struct Focus: Decodable { var address: String? }
        struct Workspace: Decodable {
            var id: Int?
            var tiledLayout: String?
        }

        var clients: [Client]
        var monitors: [Monitor]
        var window: Focus
        /// "0:eDP-1,1:HDMI-A-1," where Omarchy numbers workspaces per monitor: each monitor owns
        /// the ten after ten times its block.
        var blocks: String?
        var accent: String?
        var workspaces: [Workspace]?
        /// "3:floating,default:scrolling," as Omarchy saved them. Hyprland knows only of tiled layouts, and
        /// floating is not one.
        var modes: String?

        /// Found as Omarchy's own command does, also for a workspace that has yet to be opened. `nil` for a
        /// layout Omarchy does not offer.
        var layout: (Int) -> HyprlandState.Layout? {
            guard let workspaces else { return { _ in nil } }
            let saved = (modes ?? "").split(separator: ",").reduce(into: [Substring: String]()) { result, entry in
                let parts = entry.split(separator: ":")
                if parts.count == 2 { result[parts[0]] = String(parts[1]) }
            }
            return { id in
                let mode = saved["\(id)"] ?? saved["default"] ?? workspaces.first { $0.id == id }?.tiledLayout
                return HyprlandState.Layout(rawValue: mode ?? "dwindle")
            }
        }

        /// The windows that float where no monitor is, as Hyprland's own dialogs can after monitors
        /// come and go. One that is tiled comes into view when it gets the focus, however far a
        /// scrolling layout has put it.
        func offScreen(_ clients: [Client]) -> [Client] {
            let frames = monitors.compactMap(\.frame)
            // Between one monitor and the next there may be none.
            guard !frames.isEmpty, frames.count == monitors.count else { return [] }
            return clients.filter { client in
                guard client.floating == true, let at = client.at, let size = client.size, at.count == 2, size.count == 2 else { return false }
                let window = CGRect(x: Double(at[0]), y: Double(at[1]), width: Double(size[0]), height: Double(size[1]))
                return !frames.contains { $0.intersects(window) }
            }
        }

        /// Hyprland lists its windows from the bottom up, and draws the tiled ones first, then those that float and
        /// then those pinned.
        var places: [String: HyprlandState.Place] {
            var places: [String: HyprlandState.Place] = [:]
            for (index, client) in clients.enumerated() {
                guard let at = client.at, let size = client.size, at.count == 2, size.count == 2, size[0] > 0, size[1] > 0 else { continue }
                // Without its number, only where there is no other it could be on.
                let id = client.monitor?.value
                guard let monitor = id == nil ? (monitors.count == 1 ? monitors[0] : nil) : monitors.first(where: { $0.id?.value == id }),
                      let area = monitor.usableFrame
                else { continue }
                let isFloating = client.floating == true, isPinned = isFloating && client.pinned?.value == true
                let mode = client.fullscreen?.value ?? 0
                // Maximized windows can leave gaps in logical units, independent of display scale.
                let gap = mode == 1 ? 10.0 : 0
                let frame = CGRect(x: Double(at[0]), y: Double(at[1]), width: Double(size[0]), height: Double(size[1]))
                let interior = area.insetBy(dx: max(gap, area.width * 0.01), dy: max(gap, area.height * 0.01))
                places[client.address] = HyprlandState.Place(
                    frame: ViewRect(x: (frame.minX - area.minX) / area.width, y: (frame.minY - area.minY) / area.height,
                                    width: frame.width / area.width, height: frame.height / area.height),
                    level: index + (isPinned ? 2 : isFloating ? 1 : 0) * clients.count, isFloating: isFloating,
                    isFullScreen: mode > 0, coversMonitor: mode > 0 && frame.contains(interior),
                    isOverFullScreen: isPinned || isFloating && client.allowedOverFullscreen?.value == true,
                    // Some versions say so of the tabs behind the one in view, too.
                    isConcealed: client.hidden?.value == true && client.group == nil
                )
            }
            return places
        }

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
        // Another monitor's workspaces are not on this screen.
        func number(_ id: Int?) -> Int? {
            guard let id, id > 0 else { return nil }
            guard let block else { return id }
            let slot = id - block * 10
            return (1...10).contains(slot) ? slot : nil
        }
        let mapped = answer.clients
            // An address goes back into a command line, so it has to be one.
            .filter { $0.mapped != false && isAddress($0.address) }
            .sorted { ($0.at ?? []).lexicographicallyPrecedes($1.at ?? []) }
        let clients = mapped.filter { ($0.workspace.id ?? 0) > 0 }
        let hidden = Dictionary(grouping: mapped) { client in
            HyprlandState.HiddenPlace.allCases.first { client.workspace.name == "special:\($0.rawValue)" }
        }
        let places = answer.places
        func named(_ clients: [Answer.Client]) -> [HyprlandState.Window] {
            let groups = Dictionary(grouping: clients.filter { $0.group != nil }, by: \.group)
            let frontTabs = Set(groups.values.compactMap { tabs in
                let visible = tabs.filter { $0.hidden?.value != true }
                let takingInput = visible.filter { $0.acceptsInput?.value != false }
                // Behind a full-screen window none of them takes input.
                func age(_ client: Answer.Client) -> Int { client.focusHistoryID?.value.flatMap { $0 >= 0 ? $0 : nil } ?? .max }
                return (takingInput.isEmpty ? visible : takingInput).min { age($0) < age($1) }?.address
            })
            let apps = clients.map { $0.isMessage ? String(localized: "Hyprland Message", bundle: #bundle) : appName(class: $0.class ?? "") }
            let counts = Dictionary(grouping: apps, by: \.self).mapValues(\.count)
            return zip(clients, apps).map { client, app in
                let title = (client.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let fullTitle = title.isEmpty ? app ?? String(localized: "Window", bundle: #bundle) : title
                let label = counts[app] == 1 ? app ?? fullTitle : fullTitle
                return HyprlandState.Window(id: client.address, label: label, title: fullTitle, app: app == fullTitle ? nil : app, isMessage: client.isMessage,
                                            appID: client.class.flatMap { !client.isMessage && HyprlandIcons.isClass($0) ? $0 : nil },
                                            place: places[client.address], group: client.group, isFrontTab: frontTabs.contains(client.address))
            }
        }
        let currentWorkspace = number(monitor?.activeWorkspace.id)
        // Lost on another monitor's workspace is as lost as on this one's. They are brought to the
        // current one, so without it they stay on their own.
        let offScreen = currentWorkspace == nil ? [] : answer.offScreen(clients)
        let lost = Set(offScreen.map(\.address))
        let shown = clients.filter { number($0.workspace.id) != nil && !lost.contains($0.address) }
        let windows = Dictionary(grouping: shown, by: { number($0.workspace.id) ?? 0 }).mapValues(named)
        let layout = answer.layout
        return HyprlandState(
            currentWorkspace: currentWorkspace,
            // Nobody means one they cannot see by the buttons for the window with the focus.
            focusedWindow: answer.window.address.flatMap { isAddress($0) && !lost.contains($0) ? $0 : nil },
            windows: windows,
            layouts: Set(1...10).union(windows.keys).union(currentWorkspace.map { [$0] } ?? []).reduce(into: [:]) { $0[$1] = layout((block ?? 0) * 10 + $1) },
            offScreen: named(offScreen),
            hidden: hidden.reduce(into: [:]) { result, group in if let place = group.key { result[place] = named(group.value) } }, block: block, accent: answer.accent.flatMap { DesktopColor(hex: $0) }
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
public final class HyprlandDesk: Desk {
    /// What the desktop looks like; `nil` without a connection, before the first answer, and when
    /// the answers stop making sense.
    public private(set) var state: HyprlandState?

    /// The apps' icons as PNG files, by ``HyprlandState/Window/appID``. Fetched once and kept for the session.
    public private(set) var icons: [String: Data] = [:]

    /// The workspaces to offer: Omarchy's first five until it is known what there is.
    public var shownWorkspaces: [Int] { state?.shownWorkspaces ?? Array(1...5) }

    /// Called only once the request has a target, before changing even the local selection.
    @ObservationIgnored var beforeWindowChange: (() -> Bool)?
    @ObservationIgnored var onConnectionLost: ((DeskLoss, Bool) -> Void)?
    @ObservationIgnored var onAccent: ((DesktopColor?) -> Void)?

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
    /// The same for whether it is locked, once the user waits for that: Omarchy's shell alone may take two seconds.
    static let lockPatience: Duration = .seconds(5)
    /// How long a shortcut takes to reach the desktop and have its effect.
    static let shortcutDelay: Duration = .milliseconds(300)
    /// After as many requests for icons without an answer, a connection is asked for no more.
    private static let iconAttempts = 3
    /// More apps than anyone has. The windows' own programs name them, and each icon is kept.
    private static let mostIcons = 200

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
        /// The apps this connection has answered about, whether or not they have an icon.
        var iconsAsked: Set<String> = []
        var isFetchingIcons = false
        /// Requests for icons that got no answer.
        var iconFailures = 0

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

    func setPaused(_ paused: Bool) {
        guard isPaused != paused else { return }
        isPaused = paused
        restart()
    }

    func focus(workspace number: Int) {
        // Shown at once: over a slow connection the answer is too late to feel like a button.
        guard beforeWindowChange?() != false else { return }
        state?.currentWorkspace = number
        state?.focusedWindow = nil
        request(.focusWorkspace(number, perMonitor: state?.block != nil))
    }

    /// Counted by Hyprland: the workspace may have changed since the last look.
    func step(by step: Int) {
        guard beforeWindowChange?() != false else { return }
        state?.focusedWindow = nil
        request(.stepWorkspace(step))
    }

    func focus(_ window: HyprlandState.Window) {
        guard beforeWindowChange?() != false else { return }
        state?.focusedWindow = window.id
        request(.focusWindow(window.id))
    }

    /// Moves a window to a workspace by the number it had where the user saw it. The same number is
    /// another workspace once another monitor has the focus.
    func move(_ window: HyprlandState.Window.ID, to workspace: Int, on shown: HyprlandState) {
        guard let state, state.block == shown.block, let source = state.workspace(of: window), source != workspace else { return }
        guard beforeWindowChange?() != false else { return }
        self.state?.move(window, to: workspace)
        request(.moveWindow(window, toWorkspace: state.hyprlandNumber(of: workspace)))
    }

    /// Brings a window that is off screen to the workspace on screen.
    func bring(_ window: HyprlandState.Window.ID) {
        guard let state, let workspace = state.currentWorkspace, state.offScreen.contains(where: { $0.id == window }) else { return }
        guard beforeWindowChange?() != false else { return }
        self.state?.bring(window)
        request(.bringWindow(window, toWorkspace: state.hyprlandNumber(of: workspace)))
    }

    /// Brings a window that was put away to the workspace on screen.
    func unhide(_ window: HyprlandState.Window.ID) {
        guard let state, let workspace = state.currentWorkspace, state.hidden.values.joined().contains(where: { $0.id == window }) else { return }
        guard beforeWindowChange?() != false else { return }
        self.state?.unhide(window)
        request(.unhideWindow(window, toWorkspace: state.hyprlandNumber(of: workspace)))
    }

    /// Closes windows that are off screen. One that has been brought back since is left alone.
    func closeOffScreen(_ windows: [HyprlandState.Window]) {
        guard let state else { return }
        let lost = windows.filter { window in state.offScreen.contains { $0.id == window.id && $0.isMessage == window.isMessage } }
        guard !lost.isEmpty else { return }
        guard beforeWindowChange?() != false else { return }
        request(.closeWindows(lost))
        // The answer comes before they have had the time to close.
        shortcutSent()
    }

    /// Acts on the window with the focus, as a shortcut would. After a tap on a window that is the
    /// one, as changes are made in order. False if none is known to have it.
    func perform(_ action: HyprlandCommand.WindowAction) -> Bool {
        guard let window = state?.focusedWindow, beforeWindowChange?() != false else { return false }
        request(.act(action, shown: window))
        // The answer comes before a window has had the time to close.
        shortcutSent()
        return true
    }

    /// A shortcut that may have changed the windows was sent.
    func shortcutSent() {
        restart(after: Self.shortcutDelay)
    }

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

    /// Whether the desktop is at its lock screen, asked just now. `nil` without a clear answer in time.
    func lock(thoroughly: Bool = false, within patience: Duration = HyprlandDesk.patience) async -> HyprlandLock? {
        await answer(within: patience) { try await $0.run(HyprlandLock.commandLine(thoroughly: thoroughly)) }.flatMap(HyprlandLock.init)
    }

    /// Whether it is the password of the user whose desktop this is. `nil` where the computer couldn't tell in time.
    func check(password: String) async -> LinuxPassword.Verdict? {
        guard let input = LinuxPassword.input(password) else { return nil }
        return await answer(within: Self.patience) { try await $0.run(LinuxPassword.commandLine, input: input) }.flatMap(LinuxPassword.verdict)
    }

    /// What a command that changes nothing on the desktop printed. It waits for no other and holds none up.
    private func answer(within patience: Duration, _ ask: @escaping @Sendable (any SSHSessionHandle) async throws -> Data) async -> Data? {
        // Another would only wait behind the one that is stuck.
        guard let line, line.overdue == 0 else { return nil }
        let (answers, answer) = AsyncStream<Data?>.makeStream()
        let asking = Task { [shell = line.shell] in _ = answer.yield(try? await ask(shell)) }
        let waiting = Task { [clock] in
            try await clock.sleep(for: patience)
            answer.yield(nil)
        }
        defer {
            asking.cancel()
            waiting.cancel()
        }
        for await answer in answers { return line === self.line ? answer : nil }
        return nil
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
            onAccent?(found.accent)
            fetchIcons(for: found, on: line)
        case .nonsense:
            if line.isDoubtful { state = nil }
            line.isDoubtful = true
        case .none(let loss):
            state = nil
            // Nobody misses what is not on screen. Whoever looks next finds out again.
            if isWatched, loss == .closed || line.isSuspect { onConnectionLost?(loss, line.hasAnswered) }
        }
    }

    /// A few at a time, beside everything else. The next look asks for the rest.
    private func fetchIcons(for state: HyprlandState, on line: Line) {
        guard !line.isFetchingIcons, line.iconFailures < Self.iconAttempts else { return }
        let room = Self.mostIcons - max(icons.count, line.iconsAsked.count)
        let windows = [Array(state.windows.values.joined()), state.offScreen, Array(state.hidden.values.joined())].joined()
        let wanted = Set(Set(windows.compactMap(\.appID)).subtracting(icons.keys).subtracting(line.iconsAsked).sorted().prefix(max(0, min(HyprlandIcons.perRequest, room))))
        guard !wanted.isEmpty else { return }
        line.isFetchingIcons = true
        Task {
            let output = await answer(within: Self.patience) { try await $0.run(HyprlandIcons.commandLine, input: HyprlandIcons.input(wanted.sorted())) }
            line.isFetchingIcons = false
            let asked = output.map { wanted.intersection(HyprlandIcons.classes(in: $0)) } ?? []
            guard let output, !asked.isEmpty else {
                line.iconFailures += 1
                return
            }
            line.iconsAsked.formUnion(asked)
            let found = MacCommand.icons(from: output, asked: wanted)
            if !found.isEmpty { icons.merge(found) { $1 } }
        }
    }

    private enum Reply: Sendable {
        case desktop(HyprlandState)
        /// Not Hyprland's answer, or none because just this command was refused.
        case nonsense
        case none(DeskLoss)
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
public enum OmarchyShortcut: Sendable, CaseIterable {
    case menu
    case apps
    case fullScreen
    case float
    case close
    case terminal

    /// What it does, for a shortcut that is about the window with the focus.
    var windowAction: HyprlandCommand.WindowAction? {
        switch self {
        case .fullScreen: .fullScreen
        case .float: .float
        case .close: .close
        case .menu, .apps, .terminal: nil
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
        case .terminal:
            Shortcut(id: "omarchy.terminal", title: String(localized: "Terminal", bundle: #bundle), category: .system, modifiers: .leftCommand, key: .returnOrEnter)
        case .menu:
            Shortcut(id: "omarchy.menu", title: String(localized: "Omarchy Menu", bundle: #bundle), category: .system, modifiers: .leftCommand, key: .space)
        }
    }

    static let nextWorkspace = Shortcut(id: "omarchy.nextWorkspace", title: String(localized: "Next Workspace", bundle: #bundle), category: .windows, modifiers: .leftCommand, key: .tab)
    static let previousWorkspace = Shortcut(id: "omarchy.previousWorkspace", title: String(localized: "Previous Workspace", bundle: #bundle), category: .windows, modifiers: [.leftShift, .leftCommand], key: .tab)
    /// The terminal that drops down from the top, since Omarchy 4.5.
    static let console = Shortcut(id: "omarchy.console", title: String(localized: "Console", bundle: #bundle), category: .system, modifiers: .leftCommand, key: .graveAccent)

    /// To the dock: since Omarchy 4.5 on a floating workspace, and since 4.6 on any while the dock is on.
    static let minimize = Shortcut(id: "omarchy.minimize", title: String(localized: "Minimize Window", bundle: #bundle), category: .windows, modifiers: .leftCommand, key: .m)

    public static let layout = Shortcut(id: "omarchy.layout", title: String(localized: "Change Layout", bundle: #bundle), category: .windows, modifiers: .leftCommand, key: .l)

    /// Those worth a button on the toolbar, besides the ones with a case here.
    static let buttons: [Shortcut] = [minimize, layout] + ["scratchpad", "clipboard", "screenshot", "lock"].compactMap { name in
        more.first { $0.id == "omarchy.\(name)" }
    }

    /// More of Omarchy's own shortcuts: those that have been the same in every Omarchy 4.
    static let more: [Shortcut] = [
        Shortcut(id: "omarchy.keybindings", title: String(localized: "Keybindings", bundle: #bundle), category: .system, modifiers: .leftCommand, key: .k),
        Shortcut(id: "omarchy.clipboard", title: String(localized: "Clipboard Manager", bundle: #bundle), category: .system, modifiers: [.leftControl, .leftCommand], key: .v),
        Shortcut(id: "omarchy.emojis", title: String(localized: "Emojis", bundle: #bundle), category: .system, modifiers: [.leftControl, .leftCommand], key: .e),
        Shortcut(id: "omarchy.theme", title: String(localized: "Theme", bundle: #bundle), category: .system, modifiers: [.leftControl, .leftShift, .leftCommand], key: .space),
        Shortcut(id: "omarchy.background", title: String(localized: "Background", bundle: #bundle), category: .system, modifiers: [.leftControl, .leftCommand], key: .space),
        Shortcut(id: "omarchy.lock", title: String(localized: "Lock Screen", bundle: #bundle), category: .system, modifiers: [.leftControl, .leftCommand], key: .l),
        Shortcut(id: "omarchy.system", title: String(localized: "System Menu", bundle: #bundle), category: .system, modifiers: .leftCommand, key: .escape),

        Shortcut(id: "omarchy.browser", title: String(localized: "Browser", bundle: #bundle), category: .windows, modifiers: [.leftShift, .leftCommand], key: .returnOrEnter),
        Shortcut(id: "omarchy.fileManager", title: String(localized: "File Manager", bundle: #bundle), category: .windows, modifiers: [.leftShift, .leftCommand], key: .f),
        Shortcut(id: "omarchy.nextWindow", title: String(localized: "Next Window", bundle: #bundle), category: .windows, modifiers: .leftOption, key: .tab),
        Shortcut(id: "omarchy.fullWidth", title: String(localized: "Full Width", bundle: #bundle), category: .windows, modifiers: [.leftOption, .leftCommand], key: .f),
        Shortcut(id: "omarchy.popOut", title: String(localized: "Pop Window Out", bundle: #bundle), category: .windows, modifiers: .leftCommand, key: .o),
        Shortcut(id: "omarchy.split", title: String(localized: "Change Split", bundle: #bundle), category: .windows, modifiers: .leftCommand, key: .j),
        layout,
        nextWorkspace,
        previousWorkspace,
        Shortcut(id: "omarchy.scratchpad", title: String(localized: "Scratchpad", bundle: #bundle), category: .windows, modifiers: .leftCommand, key: .s),
        Shortcut(id: "omarchy.toScratchpad", title: String(localized: "Move to Scratchpad", bundle: #bundle), category: .windows, modifiers: [.leftOption, .leftCommand], key: .s),

        Shortcut(id: "omarchy.screenshot", title: String(localized: "Screenshot", bundle: #bundle), category: .screenshots, modifiers: [], key: .printScreen),
        Shortcut(id: "omarchy.screenRecording", title: String(localized: "Screen Recording", bundle: #bundle), category: .screenshots, modifiers: .leftOption, key: .printScreen),
        Shortcut(id: "omarchy.copyText", title: String(localized: "Copy Text on Screen", bundle: #bundle), category: .screenshots, modifiers: [.leftControl, .leftCommand], key: .printScreen),
        Shortcut(id: "omarchy.colorPicker", title: String(localized: "Color Picker", bundle: #bundle), category: .screenshots, modifiers: .leftCommand, key: .printScreen),
    ]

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
    typealias Frame = (x: Int, y: Int, width: Int, height: Int)

    struct Client: Sendable {
        var address: String
        var app: String
        var title: String
        var workspace: Int
        /// Floats far to the left of the only monitor.
        var isOffScreen = false
        /// Put away, whatever ``workspace`` says.
        var hidden: HyprlandState.HiddenPlace?
        /// The windows with the same are tabs in one place, the first of them in view.
        var group: String?
        var isFullScreen = false
        var floatingFrame: Frame?

        func sharesTabs(with other: Client) -> Bool {
            group != nil && group == other.group && workspace == other.workspace && hidden == other.hidden
        }
    }

    struct Desk: Sendable {
        var user = "demo"
        var isLocked = false
        /// Somebody has just entered a password at the lock screen.
        var isChecking = false
        /// A fingerprint reader is set up, and whether Omarchy has the shell that tells of either.
        var hasFingerprintReader = false, hasShell = true
        /// How many are connected to its WayShare.
        var viewers = 1
        /// The user's password. `nil` where there is no tool to check it with.
        var password: String?
        /// The monitor's block of ten where Omarchy numbers workspaces per monitor.
        var block: Int?
        var current = 1
        var focused: String? = "0xa1"
        /// As its theme's file has it.
        var accent = ""
        /// By Hyprland's own number.
        var layouts: [Int: HyprlandState.Layout] = [1: .tiling, 2: .floating, 3: .scrolling]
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

    /// Changes the desktop as somebody at it would.
    func change(_ change: (inout Desk) -> Void) {
        desk.withLock { change(&$0) }
    }

    func run(_ command: String, input: Data) -> Data {
        if command == HyprlandIcons.commandLine { return Self.icons(of: HyprlandIcons.classes(in: input)) }
        guard command == LinuxPassword.commandLine else { return Data() }
        let password = desk.withLock(\.password)
        return Data("checked \(password.map { input == LinuxPassword.input($0) ? 0 : 7 } ?? 127)\n".utf8)
    }

    func run(_ command: String) -> Data {
        desk.withLock { desk in
            if command.contains("hyprctl locked") {
                let shell = command.contains("omarchy-shell") && desk.hasShell ? #"{"authenticating":\#(desk.isChecking),"fingerprint":\#(desk.hasFingerprintReader)}"# : "null"
                return Data(#"{"user":"\#(desk.user)","viewers":\#(desk.viewers),"shell":\#(shell),"desktop":{"locked":\#(desk.isLocked)}}"#.utf8)
            }
            for line in command.replacing("\\\"", with: "\"").split(separator: "\n") { Self.follow(line, on: &desk) }
            let frames = Self.frames(on: desk)
            let answer: [String: Any] = [
                "clients": desk.clients.map { client in
                    guard let frame = frames[client.address] else { preconditionFailure("Missing simulated window frame") }
                    return ["address": client.address, "class": client.app, "title": client.title, "mapped": true,
                     "at": [frame.x, frame.y], "size": [frame.width, frame.height],
                     "floating": client.isOffScreen || client.floatingFrame != nil || desk.layouts[client.workspace] == .floating, "monitor": 0, "fullscreen": client.isFullScreen ? 2 : 0,
                     "grouped": desk.clients.filter { client.sharesTabs(with: $0) }.map(\.address),
                     "workspace": client.hidden.map { ["type": "special", "name": "special:\($0.rawValue)"] } ?? ["id": client.workspace]] as [String: Any]
                },
                "monitors": [["id": 0, "name": "HEADLESS-1", "reserved": [0, 26, 0, 0], "focused": true, "activeWorkspace": ["id": desk.current],
                              "x": 0, "y": 0, "width": 1920, "height": 1080, "scale": 1, "transform": 0] as [String: Any]],
                "window": desk.focused.map { ["address": $0] } ?? [:],
                "accent": desk.accent,
                "workspaces": Set(desk.clients.filter { $0.hidden == nil }.map(\.workspace) + [desk.current]).sorted().map {
                    ["id": $0, "tiledLayout": desk.layouts[$0] == .scrolling ? "scrolling" : "dwindle"] as [String: Any]
                },
                "modes": desk.layouts.map { "\($0.key):\($0.value.rawValue)," }.joined(),
                "blocks": desk.block.map { "0:HDMI-A-1,\($0):HEADLESS-1," } ?? "",
            ]
            return (try? JSONSerialization.data(withJSONObject: answer)) ?? Data()
        }
    }

    /// The left, top, width and height of each window, as the layout of its workspace has them.
    private static func frames(on desk: Desk) -> [String: Frame] {
        var frames: [String: Frame] = [:]
        let gap = 10, area = (x: 10, y: 36, width: 1900, height: 1034)
        for (workspace, clients) in Dictionary(grouping: desk.clients, by: \.workspace) {
            var places: [[ScriptedHyprland.Client]] = []
            for client in clients where !client.isOffScreen && client.hidden == nil {
                if let frame = client.floatingFrame { frames[client.address] = frame; continue }
                if let index = places.firstIndex(where: { client.sharesTabs(with: $0[0]) }) { places[index].append(client) } else { places.append([client]) }
            }
            var rest = area
            // The one with the focus is in view.
            let column = area.width * 2 / 5, focus = places.firstIndex { $0.contains { $0.address == desk.focused } } ?? 0
            let offset = max(0, (focus + 1) * (column + gap) - gap - area.width)
            for (index, tabs) in places.enumerated() {
                var frame: Frame
                switch desk.layouts[workspace] {
                case .scrolling where places.count > 1: frame = (area.x + index * (column + gap) - offset, area.y, column, area.height)
                case .floating: frame = (160 + index % 5 * 330, 110 + index % 3 * 190, 900, 560)
                default:
                    frame = rest
                    if index < places.count - 1 {
                        if rest.width >= rest.height {
                            frame.width = (rest.width - gap) / 2
                            rest = (rest.x + frame.width + gap, rest.y, rest.width - frame.width - gap, rest.height)
                        } else {
                            frame.height = (rest.height - gap) / 2
                            rest = (rest.x, rest.y + frame.height + gap, rest.width, rest.height - frame.height - gap)
                        }
                    }
                }
                for client in tabs { frames[client.address] = client.isFullScreen ? (0, 0, 1920, 1080) : frame }
            }
            for client in clients where client.isOffScreen { frames[client.address] = (-40_000, 0, 550, 150) }
            for client in clients where client.hidden != nil && !client.isOffScreen { frames[client.address] = area }
        }
        return frames
    }

    /// Made-up icons, with none for the terminal and the calculator.
    private static func icons(of classes: [String]) -> Data {
        let colors: [String: (Double, Double, Double)] = [
            "chromium": (0.26, 0.52, 0.96), "dev.zed.Zed": (0.13, 0.35, 0.85), "signal": (0.23, 0.46, 0.94), "spotify": (0.11, 0.73, 0.33),
            "obsidian": (0.49, 0.23, 0.93), "org.gnome.Nautilus": (0.2, 0.6, 0.86),
        ]
        let lines = classes.flatMap { name in
            [name] + (colors[name].flatMap { ScriptedMac.icon(initial: String((name.split(separator: ".").last ?? "").prefix(1)).uppercased(), color: $0) }
                .map { ["\(name)\t\($0.base64EncodedString())"] } ?? [])
        }
        return Data(lines.joined(separator: "\n").utf8)
    }

    private static func follow(_ plain: Substring, on desk: inout Desk) {
        let workspace = plain.firstMatch(of: /focus\({ workspace = "(\d+)" }\)/).flatMap { Int($0.1) }
            ?? plain.firstMatch(of: /o\.workspaces\.focus\((\d+)\)/).flatMap { Int($0.1) }.map { (desk.block ?? 0) * 10 + $0 }
            ?? plain.firstMatch(of: /focus\({ workspace = "r([+-]\d+)" }\)/).flatMap { Int($0.1) }.map { max(1, desk.current + $0) }
        if let workspace {
            desk.current = workspace
            desk.focused = desk.clients.first { $0.workspace == workspace && $0.hidden == nil }?.address
        } else if let match = plain.firstMatch(of: /focus\({ window = "address:(0x[0-9a-f]+)" }\)/),
                  let client = desk.clients.first(where: { $0.address == match.1 }) {
            desk.current = client.workspace
            desk.focused = client.address
        } else if let match = plain.firstMatch(of: /get_window\("address:(0x[0-9a-f]+)"\) and .* hl\.dsp\.window\.close\(\)/) {
            if desk.clients.contains(where: { $0.address == match.1 }) {
                desk.clients.removeAll { $0.address == desk.focused }
                desk.focused = desk.clients.first { $0.workspace == desk.current }?.address
            }
        } else if let match = plain.firstMatch(of: /window\.move\({ workspace = "(\d+)", follow = false, window = "address:(0x[0-9a-f]+)" }\)/),
                  let index = desk.clients.firstIndex(where: { $0.address == match.2 }), let workspace = Int(match.1) {
            let source = desk.clients[index]
            var movedFocus = false
            for member in desk.clients.indices where member == index || source.sharesTabs(with: desk.clients[member]) {
                if desk.focused == desk.clients[member].address { movedFocus = true }
                desk.clients[member].workspace = workspace
                desk.clients[member].hidden = nil
            }
            if movedFocus {
                desk.focused = desk.clients.first { $0.workspace == desk.current && $0.hidden == nil && !$0.isOffScreen }?.address
            }
        } else if let match = plain.firstMatch(of: /window\.center\({ window = "address:(0x[0-9a-f]+)" }\)/),
                  let index = desk.clients.firstIndex(where: { $0.address == match.1 }) {
            desk.clients[index].isOffScreen = false
        } else if let match = plain.firstMatch(of: /window\.(close|kill)\({ window = "address:(0x[0-9a-f]+)" }\)/) {
            // Hyprland refuses to close its own messages.
            desk.clients.removeAll { $0.address == match.2 && (match.1 == "kill" || $0.app != messageClass) }
        }
    }
}
