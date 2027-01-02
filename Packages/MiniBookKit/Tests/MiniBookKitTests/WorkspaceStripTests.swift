// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopInteraction
import RemoteDesktopSimulated
import RemoteDesktopTransport
import Synchronization
import Testing
@testable import MiniBookKit

@Suite struct HyprlandStateTests {
    private func state(clients: String, current: Int = 1, focused: String = #"{"address":"0xa"}"#) -> HyprlandState? {
        HyprlandCommand.state(from: Data("""
        {"clients":[\(clients)],"monitors":[{"focused":false,"activeWorkspace":{"id":9}},
        {"focused":true,"activeWorkspace":{"id":\(current)}}],"window":\(focused)}
        """.utf8))
    }

    private func client(_ address: String, _ app: String, _ title: String, workspace: Int = 1, x: Int = 0, mapped: Bool = true) -> String {
        #"{"address":"\#(address)","class":"\#(app)","title":"\#(title)","mapped":\#(mapped),"at":[\#(x),0],"workspace":{"id":\#(workspace),"name":"x"},"pid":1}"#
    }

    @Test func windowsAreReadInScreenOrderUnderTheirApps() throws {
        let state = try #require(state(clients: [
            client("0xb", "org.gnome.Nautilus", "Home", x: 500), client("0xa", "foot", "~/app", x: 10), client("0xc", "chromium", "News", workspace: 21),
        ].joined(separator: ",")))
        #expect(state.currentWorkspace == 1)
        #expect(state.focusedWindow == "0xa")
        #expect(state.windows[1]?.map(\.label) == ["Foot", "Nautilus"])
        #expect(state.windows[21]?.map(\.label) == ["Chromium"])
        #expect(state.shownWorkspaces == [1, 2, 3, 4, 5, 21])
    }

    @Test func windowsOfOneAppAndWebAppsGoByTheirTitles() throws {
        let state = try #require(state(clients: [
            client("0xa", "foot", "~/app"), client("0xb", "foot", "~/notes", x: 1), client("0xc", "chrome-chatgpt.com__-Default", "ChatGPT", x: 2),
        ].joined(separator: ",")))
        #expect(state.windows[1]?.map(\.label) == ["~/app", "~/notes", "ChatGPT"])
    }

    /// In a list of titles, each says whose it is, but not twice.
    @Test func aTitleComesWithItsAppUnlessItIsTheSame() throws {
        let state = try #require(state(clients: [
            client("0xa", "spotify", "Night Drive"), client("0xb", "signal", "Signal", x: 1), client("0xc", "foot", "", x: 2),
        ].joined(separator: ",")))
        #expect(state.windows[1]?.map(\.title) == ["Night Drive", "Signal", "Foot"])
        #expect(state.windows[1]?.map(\.app) == ["Spotify", nil, nil])
    }

    /// Omarchy gives each monitor ten workspaces and numbers them 1 to 10 in its bar.
    @Test func workspacesAreNumberedAsTheMonitorsOwnBarDoes() throws {
        let json = """
        {"clients":[\(client("0xa", "foot", "a", workspace: 21)),\(client("0xb", "zed", "b", workspace: 30)),\(client("0xc", "signal", "c", workspace: 2))],
        "monitors":[{"name":"HDMI-A-1","focused":false,"activeWorkspace":{"id":2}},{"name":"HEADLESS-1","focused":true,"activeWorkspace":{"id":21}}],
        "window":{"address":"0xa"},"blocks":"0:HDMI-A-1,1:,2:HEADLESS-1,"}
        """
        let state = try #require(HyprlandCommand.state(from: Data(json.utf8)))
        #expect(state.block == 2 && state.currentWorkspace == 1)
        #expect(state.hyprlandNumber(of: 10) == 30)
        #expect(state.windows.mapValues { $0.map(\.label) } == [1: ["Foot"], 10: ["Zed"]])
        #expect(state.shownWorkspaces == [1, 2, 3, 4, 5, 10] && state.allWorkspaces == Array(1...10))

        // A monitor the file does not know, or no such file, leaves Hyprland's numbers.
        let plain = try #require(HyprlandCommand.state(from: Data(json.replacing("2:HEADLESS-1", with: "").utf8)))
        #expect(plain.block == nil && plain.hyprlandNumber(of: 21) == 21 && plain.currentWorkspace == 21)
        #expect(plain.windows.keys.sorted() == [2, 21, 30])
        #expect(plain.shownWorkspaces == [1, 2, 3, 4, 5, 21, 30] && plain.allWorkspaces == Array(1...10) + [21, 30])
    }

    /// Scratchpads have negative numbers, and an address goes back into a command line.
    @Test func scratchpadsUnmappedWindowsAndOddAddressesAreLeftOut() throws {
        #expect(state(clients: "", focused: #"{"address":"0xa; reboot"}"#)?.focusedWindow == nil)
        let state = try #require(state(clients: [
            client("0xa", "foot", "a", workspace: -98), client("0xb", "foot", "b", mapped: false), client("0xa; reboot", "foot", "c"), client("", "foot", "d"),
        ].joined(separator: ","), current: -98, focused: "{}"))
        #expect(state.windows.isEmpty)
        #expect(state.currentWorkspace == nil && state.focusedWindow == nil)
        #expect(state.shownWorkspaces == [1, 2, 3, 4, 5])
    }

    /// Hyprland 0.57 numbers only numbered workspaces. A window in the scratchpad, in the Quake console,
    /// minimised to the dock or on a named workspace comes without one, and is no reason to lose the rest.
    @Test(arguments: [("special", "special:scratchpad"), ("special", "special:minimized"), ("special", "special:qconsole"), ("named", "web")])
    func windowsOnWorkspacesWithoutANumberAreLeftOut(type: String, name: String) throws {
        func state(on current: String) throws -> HyprlandState {
            try #require(HyprlandCommand.state(from: Data("""
            {"clients":[{"address":"0xa","mapped":true,"at":[10,10],"size":[800,600],"workspace":{"address":"1","id":1,"type":"normal","name":"1"},"floating":false,"class":"foot","title":"a"},
            {"address":"0xb","mapped":true,"at":[-9000,10],"size":[800,600],"workspace":{"address":"\(name)","type":"\(type)","name":"\(name)"},"floating":true,"class":"foot","title":"b"}],
            "monitors":[{"name":"DP-1","focused":true,"activeWorkspace":\(current),"x":0,"y":0,"width":1920,"height":1080,"scale":1.0,"transform":0}],
            "window":{"address":"0xb"},"accent":"#7aa2f7"}
            """.utf8)))
        }
        let known = try state(on: #"{"address":"1","id":1,"type":"normal","name":"1"}"#)
        #expect(known.currentWorkspace == 1 && known.windows.mapValues { $0.map(\.id) } == [1: ["0xa"]])
        #expect(known.offScreen.isEmpty && known.accent != nil)
        // Nor does a named workspace on screen take the others along.
        let elsewhere = try state(on: #"{"address":"web","type":"named","name":"web"}"#)
        #expect(elsewhere.currentWorkspace == nil && elsewhere.windows[1]?.count == 1)
    }

    /// Omarchy's own words for where they are. The console's windows belong to it, and it has a key.
    @Test func minimizedAndScratchpadWindowsAreApartFromTheWorkspaces() throws {
        func client(_ address: String, _ app: String, on workspace: String) -> String {
            #"{"address":"\#(address)","mapped":true,"at":[12,38],"size":[1096,580],"workspace":\#(workspace),"floating":false,"class":"\#(app)","title":"\#(app)"}"#
        }
        func special(_ name: String, _ id: Int?) -> String { #"{\#(id.map { #""id":\#($0),"# } ?? #""type":"special","#)"name":"special:\#(name)"}"# }
        // Before Hyprland 0.57 they had negative numbers.
        for ids in [[nil, nil, nil], [-98, -97, -96]] as [[Int?]] {
            let state = try #require(HyprlandCommand.state(from: Data("""
            {"clients":[\(client("0xa", "foot", on: #"{"id":1,"name":"1"}"#)),\(client("0xb", "zed", on: special("minimized", ids[0]))),
            \(client("0xc", "signal", on: special("scratchpad", ids[1]))),\(client("0xd", "spotify", on: special("scratchpad", ids[1]))),
            \(client("0xe", "agent", on: special("qconsole", ids[2])))],
            "monitors":[{"name":"DP-1","focused":true,"activeWorkspace":{"id":1,"name":"1"},"x":0,"y":0,"width":1920,"height":1080,"scale":1.0}],"window":{"address":"0xa"}}
            """.utf8)))
            #expect(state.windows.mapValues { $0.map(\.id) } == [1: ["0xa"]])
            #expect(state.hidden.mapValues { $0.map(\.id) } == [.minimized: ["0xb"], .scratchpad: ["0xc", "0xd"]])
            #expect(state.offScreen.isEmpty)
        }
    }

    /// Hyprland's "not responding" dialogs were found tens of thousands of points to the left of the
    /// only monitor, where they filled the map with windows that could not be seen.
    @Test(arguments: [
        (at: "-43179,1354", floating: true, isShown: false), (at: "-43179,1354", floating: false, isShown: true),
        (at: "-500,10", floating: true, isShown: true), (at: "-550,10", floating: true, isShown: false),
        // The first monitor is 1000 points wide at its scale, and the second 600 as it is turned.
        (at: "1599,10", floating: true, isShown: true), (at: "1600,10", floating: true, isShown: false),
        (at: "1100,990", floating: true, isShown: true), (at: "10,990", floating: true, isShown: false),
        (at: "\(Int.max),\(Int.min)", floating: true, isShown: false), (at: "", floating: true, isShown: true),
    ])
    func floatingWindowsNoMonitorShowsAreApartFromTheWorkspaces(at: String, floating: Bool, isShown: Bool) throws {
        func state(_ first: String) throws -> HyprlandState {
            try #require(HyprlandCommand.state(from: Data("""
            {"clients":[{"address":"0xa","class":"hyprland-dialog","title":"","mapped":true,"at":[\(at)],"size":[550,151],"floating":\(floating),"workspace":{"id":1}}],
            "monitors":[{"focused":true,"activeWorkspace":{"id":1}\(first)},
            {"focused":false,"activeWorkspace":{"id":2},"x":1000,"y":0,"width":1000,"height":600,"scale":1.0,"transform":1}],"window":{"address":"0xa"}}
            """.utf8)))
        }
        let known = try state(#","x":0,"y":0,"width":2000,"height":1200,"scale":2.0,"transform":0"#)
        #expect((known.windows[1] != nil) == isShown && (known.focusedWindow != nil) == isShown && known.offScreen.isEmpty == isShown)
        #expect((known.windows[1] ?? known.offScreen).map(\.title) == ["Hyprland Message"])
        // A monitor that does not say where it is may be showing it.
        #expect(try state("").windows[1]?.count == 1)
    }

    /// The answer is another machine's to write, so no number in it may be too big to count with.
    @Test(arguments: [("9223372036854775807", 21), ("-1", 21), ("1", Int.min), ("1", Int.max)])
    func numbersNoDesktopHasAreLeftOut(block: String, workspace: Int) throws {
        let json = """
        {"clients":[\(client("0xa", "foot", "a", workspace: workspace))],
        "monitors":[{"name":"HEADLESS-1","focused":true,"activeWorkspace":{"id":\(workspace)}}],"window":{},"blocks":"\(block):HEADLESS-1,"}
        """
        let state = try #require(HyprlandCommand.state(from: Data(json.utf8)))
        #expect(state.windows.keys.allSatisfy { $0 == 21 } && state.shownWorkspaces.starts(with: [1, 2, 3, 4, 5]))
    }

    @Test(arguments: ["", "{\"clients\":HYPRLAND_INSTANCE_SIGNATURE not set!", "command not found"])
    func anythingElseIsNotADesktop(output: String) {
        #expect(HyprlandCommand.state(from: Data(output.utf8)) == nil)
    }

    private func window(_ id: String, isMessage: Bool = false) -> HyprlandState.Window {
        HyprlandState.Window(id: id, label: "", title: "", isMessage: isMessage)
    }

    /// The desktop may have changed since it was looked at. Another window can have a message's
    /// address, and Hyprland crashes when it centres a window whose monitor is gone.
    @Test func windowsAreLookedAtAgainBeforeTheyAreClosedOrCentred() {
        let close = HyprlandCommand.closeWindows([window("0xa1", isMessage: true), window("0xa2")]).commandLine.replacing("\\\"", with: "\"")
        #expect(close.contains(#"(hl.get_window("address:0xa1") or {}).class == "hyprland-dialog" and hl.dsp.window.kill({ window = "address:0xa1" })"#))
        #expect(close.contains(#"hl.get_window("address:0xa2") and hl.dsp.window.close({ window = "address:0xa2" })"#))
        // Whatever has the focus by then says which of the two it takes.
        let act = HyprlandCommand.act(.close, shown: "0xa1").commandLine.replacing("\\\"", with: "\"")
        #expect(act.contains(#"((hl.get_active_window() or {}).class == "hyprland-dialog" and hl.dsp.window.kill() or hl.dsp.window.close())"#))
        let bring = HyprlandCommand.bringWindow("0xa1", toWorkspace: 21).commandLine.replacing("\\\"", with: "\"")
        #expect(bring.contains(#"(hl.get_window("address:0xa1") or {}).monitor and hl.dsp.window.center({ window = "address:0xa1" })"#))
        // One that floats would otherwise come back behind the windows floating there.
        let unhide = HyprlandCommand.unhideWindow("0xa1", toWorkspace: 21).commandLine.replacing("\\\"", with: "\"")
        #expect(unhide.contains(#"(hl.get_window("address:0xa1") or {}).floating and hl.dsp.window.alter_zorder({ mode = "top", window = "address:0xa1" })"#))
    }

    /// They are counted where they can be brought to, so without that they stay on their workspace.
    @Test(arguments: ["", #"{"focused":true,"activeWorkspace":{"id":-1337},"x":0,"y":0,"width":1920,"height":1080,"scale":1.0}"#])
    func noWindowIsOffScreenWithoutACurrentWorkspace(monitors: String) throws {
        let state = try #require(HyprlandCommand.state(from: Data("""
        {"clients":[{"address":"0xa","class":"foot","title":"","mapped":true,"at":[-9000,0],"size":[550,151],"floating":true,"workspace":{"id":1}}],
        "monitors":[\(monitors)],"window":{}}
        """.utf8)))
        #expect(state.offScreen.isEmpty && state.windows[1]?.count == 1)
    }

    /// The script is one single-quoted argument, so nothing in it may end the quotes.
    @Test func commandsAreOneArgumentForAnyShell() {
        let actions = HyprlandCommand.WindowAction.allCases.map { HyprlandCommand.act($0, shown: "0xa1") }
        for command in actions + [HyprlandCommand.look, .bringWindow("0xa1", toWorkspace: 21), .unhideWindow("0xa1", toWorkspace: 21), .closeWindows([window("0xa1", isMessage: true), window("0xa2")]), .focusWorkspace(21, perMonitor: false), .focusWorkspace(2, perMonitor: true), .focusWindow("0xa1"), .moveWindow("0xa1", toWorkspace: 22)] {
            #expect(command.commandLine.hasPrefix("exec sh -c '") && command.commandLine.hasSuffix("'"))
            #expect(command.commandLine.count { $0 == "'" } == 2)
        }
        #expect(HyprlandCommand.focusWorkspace(21, perMonitor: false).commandLine.contains(#"hyprctl dispatch "hl.dsp.focus({ workspace = \"21\" })""#))
    }

    #if os(macOS)
    /// The whole command line, run by the shells an account may have, against tools that answer as
    /// Omarchy's do and note what they were asked. Omarchy kept its theme elsewhere before version 4.
    @Test(arguments: [
        ("accent = \"#7aa2f7\"\ncursor = \"#c0caf5\"", nil, "#7aa2f7"), ("\taccent\t=  '#7aa2f7' # blue", nil, "#7aa2f7"),
        ("accent_2 = \"#000000\"\naccent=\"#7aa2f7\"", nil, "#7aa2f7"), ("accent = \"#7aa2f7ff\"", nil, nil), ("accent = \"#7aa2f7 x\"", nil, nil), ("accent = \"teal\"", nil, nil),
        (nil, "accent = \"#7daea3\"", "#7daea3"), ("accent = \"#7aa2f7\"", "accent = \"#7daea3\"", "#7aa2f7"), ("cursor = \"#c0caf5\"", "accent = \"#7daea3\"", nil), (nil, nil, nil),
    ] as [(String?, String?, String?)]) func theCommandLineWorksInARealShell(theme: (file: String?, older: String?, accent: String?)) throws {
        try checkCommandLine(shell: "/bin/zsh", theme: theme, blocks: (2, nil), current: 1)
    }

    /// Hyprland knows only tiled layouts, so Omarchy saves its own for a workspace, or for all without one.
    @Test(arguments: [
        (["21": "mode = \"floating\""], .floating), (["default": "default = \"floating\""], .floating),
        (["21": "mode = \"dwindle\"", "default": "default = \"floating\""], .tiling),
        // Omarchy 4.0's, which Hyprland has too.
        (["21": "layout = \"dwindle\""], .scrolling), (["21": "mode = \"master\""], nil), (["22": "mode = \"floating\""], .scrolling),
        // Edited by hand. A second line would end the answer's text early, and the windows with it.
        (["21": "mode = \"floating\"\n-- mode = \"dwindle\""], .floating),
    ] as [([String: String], HyprlandState.Layout?)])
    func theLayoutIsOmarchysOrElseHyprlands(files: [String: String], layout: HyprlandState.Layout?) throws {
        try checkCommandLine(shell: "/bin/sh", theme: (nil, nil, nil), blocks: (2, nil), current: 1, layouts: files, layout: layout)
    }

    /// Hyprland lists only workspaces that have been opened. The rest will open as Omarchy says.
    @Test(arguments: [("", .tiling, .tiling), ("default:floating,23:scrolling,", .floating, .scrolling)] as [(String, HyprlandState.Layout, HyprlandState.Layout)])
    func aWorkspaceYetToBeOpenedHasItsLayoutToo(modes: String, second: HyprlandState.Layout, third: HyprlandState.Layout) throws {
        let state = try #require(HyprlandCommand.state(from: Data(#"""
        {"clients":[],"monitors":[{"name":"DP-1","focused":true,"activeWorkspace":{"id":21}}],"window":{},"blocks":"2:DP-1,",
        "workspaces":[{"id":21,"tiledLayout":"scrolling"}],"modes":"\#(modes)"}
        """#.utf8)))
        #expect(state.layouts[2] == second && state.layouts[3] == third && state.layouts.count == 10)
        let simulated = HyprlandCommand.state(from: ScriptedHyprland(.init()).run(HyprlandCommand.look.commandLine))
        #expect(simulated?.layouts[2] == .floating && simulated?.layouts[4] == .tiling)
    }

    /// Omarchy 4.6 keeps the monitors' blocks in another file than 4.5, and moves them there. Omarchy 4.0
    /// has none, as its monitors share their workspaces.
    @Test(arguments: [(2, nil, 1), (nil, 2, 1), (2, 7, 1), (nil, nil, 21)] as [(Int?, Int?, Int)])
    func theMonitorsBlockIsReadWhereverOmarchyKeepsIt(block: Int?, older: Int?, current: Int) throws {
        try checkCommandLine(shell: "/bin/sh", theme: (nil, nil, nil), blocks: (block, older), current: current)
    }

    private func checkCommandLine(shell: String, theme: (file: String?, older: String?, accent: String?), blocks: (block: Int?, older: Int?), current: Int,
                                  layouts: [String: String] = [:], layout: HyprlandState.Layout? = .scrolling) throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "omarchy-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let tools = home.appending(path: "bin"), omarchy = home.appending(path: ".local/state/omarchy")
        for folder in [tools, omarchy] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        func install(_ name: String, _ script: String) throws {
            let file = tools.appending(path: name)
            try Data("#!/bin/sh\n\(script)\n".utf8).write(to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
        try install("systemctl", "echo OTHER=1; echo HYPRLAND_INSTANCE_SIGNATURE=abc_1")
        try install("hyprctl", """
        [ "$HYPRLAND_INSTANCE_SIGNATURE" = abc_1 ] || exit 1
        case "$1" in
        dispatch) printf "%s" "$2" > "$HOME/dispatched"; echo ok ;;
        *) cat "$HOME/$1.json" ;;
        esac
        """)
        for (name, answer) in [
            ("clients", #"[\#(client("0xa", "foot", #"it is a \"test\""#, workspace: 21))]"#),
            ("monitors", #"[{"name":"DP-1","focused":true,"activeWorkspace":{"id":21}}]"#),
            ("activewindow", #"{"address":"0xa"}"#), ("workspaces", #"[{"id":21,"tiledLayout":"scrolling"},{"name":"special:scratchpad","tiledLayout":"dwindle"}]"#),
        ] { try Data(answer.utf8).write(to: home.appending(path: "\(name).json")) }
        try FileManager.default.createDirectory(at: omarchy.appending(path: "monitors"), withIntermediateDirectories: true)
        for (file, block) in [("monitor-workspaces", blocks.older), ("monitors/workspaces", blocks.block)] {
            guard let block else { continue }
            try Data("0\tHDMI-A-1\tOne monitor\n1\t\tOne unplugged\n\(block)\tDP-1\tAnother monitor\n".utf8).write(to: omarchy.appending(path: file))
        }
        try FileManager.default.createDirectory(at: omarchy.appending(path: "workspace-layouts"), withIntermediateDirectories: true)
        for (name, line) in layouts {
            try Data("o.workspace_mode({ workspace = \"\(name)\", \(line) })\n".utf8).write(to: omarchy.appending(path: "workspace-layouts/\(name).lua"))
        }
        for (file, place) in [(theme.file, ".local/state"), (theme.older, ".config")] {
            guard let file else { continue }
            let folder = home.appending(path: "\(place)/omarchy/current/theme")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(file.utf8).write(to: folder.appending(path: "colors.toml"))
        }

        let process = Process(), pipe = Pipe()
        process.executableURL = URL(filePath: shell)
        process.arguments = ["-c", HyprlandCommand.focusWindow("0xa").commandLine]
        process.environment = ["HOME": home.path, "PATH": "\(tools.path):/usr/bin:/bin"]
        process.standardOutput = pipe
        try process.run()
        let output = try pipe.fileHandleForReading.readToEnd() ?? Data()
        process.waitUntilExit()
        let state = try #require(HyprlandCommand.state(from: output))
        #expect(state.currentWorkspace == current && state.windows[current]?.map(\.title) == [#"it is a "test""#])
        #expect(state.accent?.hex == theme.accent)
        #expect(state.layouts[current] == layout)
        #expect(try String(contentsOf: home.appending(path: "dispatched"), encoding: .utf8) == #"hl.dsp.focus({ window = "address:0xa" })"#)
    }
    #endif
}

@MainActor
@Suite(.timeLimit(.minutes(10))) struct HyprlandDeskTests {
    struct Shell: SSHSessionHandle {
        var server = Endpoint(host: "omarchy", port: 22)
        var answer: @Sendable (String) async throws -> Data
        func makeTunnel(to peer: Endpoint, hostFromServer: String) -> any TransportProvider { SimulatedTransport(peer: peer, isTunnelled: true) }
        func makeFileTransfer() -> any FileTransfer { fatalError("not used") }
        func run(_ command: String) async throws -> Data { try await answer(command) }
        func close() async {}
    }

    @Test func itLooksOnlyWhileWatched() async throws {
        let asked = Mutex(0)
        let scripted = ScriptedHyprland()
        let desk = HyprlandDesk(clock: TurnClock())
        desk.connect(Shell { command in
            asked.withLock { $0 += 1 }
            return scripted.run(command)
        })
        try await settle()
        #expect(asked.withLock { $0 } == 0 && desk.state == nil)
        desk.beginWatching()
        desk.beginWatching()
        desk.endWatching()
        try await waitUntil { desk.state != nil }
        #expect(desk.state?.currentWorkspace == 1)
        #expect(desk.state?.windows[1]?.map(\.label) == ["Foot", "Zed"])
        desk.endWatching()
    }

    @Test func aWorkspaceIsShownAtOnceAndAnOlderAnswerDoesNotUndoIt() async throws {
        let scripted = ScriptedHyprland(), isHeld = Mutex(false), held = Mutex(0)
        let desk = HyprlandDesk(clock: TurnClock())
        desk.connect(Shell { command in
            // The look is answered after the change that follows it was asked for.
            let answer = scripted.run(command)
            guard !command.contains("dispatch"), isHeld.withLock({ $0 }) else { return answer }
            held.withLock { $0 += 1 }
            while isHeld.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }
            return answer
        })
        #expect(await desk.look())
        isHeld.withLock { $0 = true }
        let look = Task { await desk.look() }
        try await waitUntil { held.withLock { $0 } == 1 }
        desk.focus(workspace: 2)
        #expect(desk.state?.currentWorkspace == 2)
        isHeld.withLock { $0 = false }
        _ = await look.value
        #expect(desk.state?.currentWorkspace == 2)
        try await waitUntil { desk.state?.focusedWindow == "0xb1" }
    }

    /// An older answer can be back already, and only waiting for its turn, when a button is tapped.
    @Test func anAnswerThatArrivedBeforeTheTapDoesNotUndoItEither() async throws {
        let scripted = ScriptedHyprland()
        let (gate, opener) = AsyncStream<Void>.makeStream()
        let isGated = Mutex(false), isWaiting = Mutex(false)
        let desk = HyprlandDesk(clock: TurnClock())
        desk.connect(Shell { command in
            let answer = scripted.run(command)
            if !command.contains("dispatch"), isGated.withLock({ $0 }) {
                isWaiting.withLock { $0 = true }
                for await _ in gate { break }
            }
            return answer
        })
        #expect(await desk.look())
        isGated.withLock { $0 = true }
        let look = Task { await desk.look() }
        try await waitUntil { isWaiting.withLock { $0 } }
        opener.finish()
        // Keeps the main actor busy while the answer queues for it.
        usleep(100_000)
        desk.focus(workspace: 2)
        _ = await look.value
        #expect(desk.state?.currentWorkspace == 2)
        try await waitUntil { desk.state?.focusedWindow == "0xb1" }
    }

    @Test func aWorkspaceOfTheMonitorsOwnIsReachedByItsNumber() async throws {
        let clients = [ScriptedHyprland.Client(address: "0xa1", app: "foot", title: "", workspace: 21),
                       ScriptedHyprland.Client(address: "0xb1", app: "zed", title: "", workspace: 22)]
        let scripted = ScriptedHyprland(.init(block: 2, current: 21, clients: clients))
        let desk = HyprlandDesk(clock: TurnClock())
        desk.connect(Shell { scripted.run($0) })
        #expect(await desk.look())
        #expect(desk.state?.currentWorkspace == 1)
        desk.focus(workspace: 2)
        try await waitUntil { desk.state?.focusedWindow == "0xb1" }
        #expect(desk.state?.currentWorkspace == 2)
    }

    /// The window goes to the monitor's own workspace of that number, and the focus stays.
    @Test func aMovedWindowIsShownThereAtOnceAndGoesThere() async throws {
        let clients = [ScriptedHyprland.Client(address: "0xa1", app: "foot", title: "", workspace: 21),
                       ScriptedHyprland.Client(address: "0xa2", app: "zed", title: "", workspace: 21)]
        let scripted = ScriptedHyprland(.init(block: 2, current: 21, clients: clients))
        let commands = Mutex<[String]>([])
        let desk = HyprlandDesk(clock: TurnClock())
        desk.connect(Shell { command in
            commands.withLock { $0.append(command) }
            return scripted.run(command)
        })
        #expect(await desk.look())
        let shown = try #require(desk.state)
        desk.move("0xa1", to: 4, on: shown)
        #expect(desk.state?.windows.mapValues { $0.map(\.id) } == [1: ["0xa2"], 4: ["0xa1"]])
        #expect(desk.state?.currentWorkspace == 1 && desk.state?.focusedWindow == nil)
        try await waitUntil { desk.state?.focusedWindow == "0xa2" }
        #expect(desk.state?.workspace(of: "0xa1") == 4 && desk.state?.currentWorkspace == 1)
        #expect(commands.withLock { $0.last }?.contains(#"workspace = \"24\", follow = false"#) == true)

        // Where it already is, or a window that has gone, is not worth asking about. Shown on another
        // monitor the number is not this workspace's.
        func moves() -> Int { commands.withLock { $0.count { $0.contains("dispatch") } } }
        let asked = moves()
        desk.move("0xa1", to: 4, on: shown)
        desk.move("0xff", to: 2, on: shown)
        var other = shown
        other.block = nil
        desk.move("0xa1", to: 2, on: other)
        #expect(await desk.look())
        #expect(moves() == asked)
    }

    /// Whichever monitor's workspace they are lost on.
    @Test func windowsOffScreenAreBroughtToTheWorkspaceOnScreenOrClosed() async throws {
        typealias Client = ScriptedHyprland.Client
        let scripted = ScriptedHyprland(.init(block: 2, current: 21, clients: [
            Client(address: "0xa1", app: "foot", title: "", workspace: 21),
            Client(address: "0xd1", app: "hyprland-dialog", title: "", workspace: 3, isOffScreen: true),
            Client(address: "0xd2", app: "hyprland-dialog", title: "", workspace: 22, isOffScreen: true),
            Client(address: "0xd3", app: "zed", title: "Notes", workspace: 3, isOffScreen: true),
        ]))
        let commands = Mutex<[String]>([])
        let desk = HyprlandDesk(clock: TurnClock())
        desk.connect(Shell { command in
            commands.withLock { $0.append(command) }
            return scripted.run(command)
        })
        desk.beginWatching()
        defer { desk.endWatching() }
        try await waitUntil { desk.state != nil }
        #expect(desk.state?.offScreen.map(\.isMessage) == [true, true, false])
        #expect(desk.state?.windows.mapValues { $0.map(\.id) } == [1: ["0xa1"]])

        let lost = try #require(desk.state?.offScreen)
        desk.bring("0xd3")
        #expect(desk.state?.focusedWindow == "0xd3" && desk.state?.workspace(of: "0xd3") == 1 && desk.state?.offScreen.count == 2)
        // Brought back, it is no longer one of those to be closed.
        desk.closeOffScreen(lost)
        try await waitUntil { desk.state?.offScreen.isEmpty == true }
        #expect(desk.state?.windows.mapValues { Set($0.map(\.id)) } == [1: ["0xa1", "0xd3"]] && desk.state?.focusedWindow == "0xd3")
        #expect(commands.withLock { $0.contains { $0.contains(#"workspace = \"21\", follow = false"#) } })

        // Neither is a window that is on screen, or gone.
        func changes() -> Int { commands.withLock { $0.count { $0.contains("dispatch") } } }
        let made = changes()
        desk.bring("0xa1")
        desk.closeOffScreen(lost)
        #expect(await desk.look())
        #expect(changes() == made)
    }

    @Test func aHiddenWindowComesBackToTheWorkspaceOnScreen() async throws {
        let scripted = ScriptedHyprland(.init(block: 2, current: 21, clients: [
            .init(address: "0xa1", app: "foot", title: "~", workspace: 21),
            .init(address: "0xb1", app: "zed", title: "Deck.swift", workspace: 0, hidden: .minimized),
            .init(address: "0xb2", app: "signal", title: "Signal", workspace: 0, hidden: .scratchpad),
        ]))
        let desk = HyprlandDesk(clock: SystemClock())
        desk.connect(Shell { scripted.run($0) })
        #expect(await desk.look())
        #expect(desk.state?.hidden.mapValues { $0.map(\.id) } == [.minimized: ["0xb1"], .scratchpad: ["0xb2"]])
        desk.unhide("0xb1")
        // At once, and still so once Hyprland has answered.
        for _ in 0..<2 {
            #expect(desk.state?.hidden.keys.sorted { "\($0)" < "\($1)" } == [.scratchpad])
            #expect(desk.state?.windows[1]?.map(\.id) == ["0xa1", "0xb1"] && desk.state?.focusedWindow == "0xb1")
            #expect(await desk.look())
        }
        // Brought back by someone else meanwhile, it stays where it is.
        desk.unhide("0xa1")
        #expect(desk.state?.windows[1]?.count == 2)
    }

    @Test func aBrokenConnectionIsReportedOnce() async throws {
        let isBroken = Mutex(false)
        let scripted = ScriptedHyprland()
        let desk = HyprlandDesk(clock: TurnClock())
        var lost: [Bool] = []
        desk.onConnectionLost = { [unowned desk] loss, worked in
            if loss == .closed { lost.append(worked) }
            desk.connect(nil)
        }
        desk.connect(Shell { command in
            if isBroken.withLock({ $0 }) { throw TransportError.closed }
            return scripted.run(command)
        })
        #expect(await desk.look())
        isBroken.withLock { $0 = true }
        // Nobody is told about windows that are not on screen.
        #expect(await desk.look() == false)
        #expect(lost.isEmpty && desk.state == nil)
        desk.beginWatching()
        defer { desk.endWatching() }
        try await waitUntil { lost == [true] }
    }

    /// A shortcut asks for a fresh look, but not at the cost of the first, which says whether this
    /// is a desktop at all.
    @Test func aShortcutDuringTheFirstLookDoesNotSpoilIt() async throws {
        let scripted = ScriptedHyprland()
        let desk = HyprlandDesk(clock: TurnClock())
        desk.connect(Shell { command in
            try await Task.sleep(for: HyprlandDesk.shortcutDelay + .milliseconds(200))
            return scripted.run(command)
        })
        desk.beginWatching()
        defer { desk.endWatching() }
        async let first = desk.look()
        try await Task.sleep(for: .milliseconds(20))
        desk.shortcutSent()
        #expect(await first)
    }

    /// A monitor coming or going can spoil one answer, and a refused command is not a lost connection.
    @Test func oneBadAnswerChangesNothingAndTheNextGoodOneIsShown() async throws {
        let isBad = Mutex(false), refuses = Mutex(false)
        let scripted = ScriptedHyprland()
        let desk = HyprlandDesk(clock: TurnClock())
        desk.onConnectionLost = { _, _ in Issue.record("The connection is fine.") }
        desk.connect(Shell { command in
            if refuses.withLock({ $0 }) { throw TransportError.unreachable(detail: "refused") }
            return isBad.withLock { $0 } ? Data("{\"clients\":".utf8) : scripted.run(command)
        })
        #expect(await desk.look())
        isBad.withLock { $0 = true }
        #expect(await desk.look())
        refuses.withLock { $0 = true }
        #expect(await desk.look() == false)
        refuses.withLock { $0 = false }
        isBad.withLock { $0 = false }
        #expect(await desk.look())
    }

    /// The tunnel's connection can be fine while one command hangs on it for good.
    @Test func aCommandThatNeverAnswersIsGivenUpAndAskedAgain() async throws {
        let asked = Mutex(0)
        let desk = HyprlandDesk(clock: InstantClock())
        var losses = 0
        desk.onConnectionLost = { loss, _ in if loss == .silent { losses += 1 } }
        desk.connect(Shell { _ in
            asked.withLock { $0 += 1 }
            // Deaf to being cancelled, as a blocked channel is.
            await withUnsafeContinuation { (_: UnsafeContinuation<Void, Never>) in }
            return Data()
        })
        desk.suspectConnection()
        desk.beginWatching()
        try await waitUntil { losses > 20 }
        desk.endWatching()
        // It keeps a channel on the connection, so nothing more is sent until it ends.
        #expect(asked.withLock { $0 } == 1)
    }

    /// Commands sent together may run in any order, and a look among them must not undo what they do.
    @Test func changesAreMadeInOrderHoweverFastTheyAreAskedFor() async throws {
        let order = Mutex<[String]>([])
        let scripted = ScriptedHyprland()
        let desk = HyprlandDesk(clock: TurnClock())
        desk.connect(Shell { command in
            let digit = command.firstMatch(of: /workspace = ..(\d)/).map { String($0.1) }
            // The first is the slowest.
            if digit == "2" { try await Task.sleep(for: .milliseconds(80)) }
            order.withLock { $0.append(digit ?? "look") }
            return scripted.run(command)
        })
        #expect(await desk.look())
        for number in [2, 4, 5, 3] + Array(repeating: 1, count: 8) + [3] { desk.focus(workspace: number) }
        #expect(desk.state?.currentWorkspace == 3)
        #expect(await desk.look())
        #expect(desk.state?.focusedWindow == "0xc1")
        #expect(order.withLock { $0 } == ["look", "2", "4", "5", "3"] + Array(repeating: "1", count: 8) + ["3", "look"])
    }

    @Test func everybodyWhoLooksAtOnceSharesOneLook() async throws {
        let asked = Mutex(0), isHeld = Mutex(true)
        let scripted = ScriptedHyprland()
        let desk = HyprlandDesk(clock: TurnClock())
        desk.connect(Shell { command in
            asked.withLock { $0 += 1 }
            while isHeld.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }
            return scripted.run(command)
        })
        async let first = desk.look()
        desk.beginWatching()
        async let second = desk.look()
        try await waitUntil { asked.withLock { $0 } > 0 }
        try await settle()
        isHeld.withLock { $0 = false }
        #expect(await first)
        #expect(await second)
        #expect(asked.withLock { $0 } == 1)
        desk.endWatching()
    }
}

/// File transfer whose uploads wait to be let go.
private final class HeldFiles: FileTransfer {
    private let held = Mutex<[AsyncThrowingStream<TransferProgress, any Error>.Continuation]>([])
    var isBusy: Bool { held.withLock { !$0.isEmpty } }
    let canBrowse = true

    func defaultUploadDirectory() async throws -> String { "/home/sam" }
    func list(directory: String) async throws -> [RemoteFileEntry] { [] }
    func upload(from localFile: URL, toDirectory remoteDirectory: String) -> AsyncThrowingStream<TransferProgress, any Error> {
        AsyncThrowingStream { continuation in held.withLock { $0.append(continuation) } }
    }
    func download(_ remotePath: String, to localFile: URL) -> AsyncThrowingStream<TransferProgress, any Error> {
        AsyncThrowingStream { $0.finish() }
    }
    func finish() { held.withLock { $0 }.forEach { $0.finish() } }
}

@MainActor
@Suite(.timeLimit(.minutes(10))) struct WorkspaceStripSessionTests {
    private static func omarchy() -> SimulationScenario {
        var scenario = fastScenario()
        scenario.desktopEnvironment = .hyprland
        scenario.fileTransferCanBrowse = false
        return scenario
    }

    /// `sessions` connections to one Omarchy desktop, whose SSH server lists its windows.
    private static func withSSH(sessions: Int = 1, _ adjust: (inout ScriptedSSHConnector.Server) -> Void = { _ in }) throws -> (Fixture, ScriptedSSHConnector) {
        var server = ScriptedSSHConnector.Server()
        let scripted = ScriptedHyprland()
        server.shell = { scripted.run($0) }
        adjust(&server)
        let connector = ScriptedSSHConnector(server)
        var fixture = try Fixture(Array(repeating: omarchy(), count: sessions))
        fixture.ssh = SSHServices(connector: connector, hostKeys: InMemoryKnownHostsStore(), keys: SSHKeyStore(secrets: fixture.secrets))
        return (fixture, connector)
    }

    /// A connected session folded like a laptop, as the strip needs.
    private func docked(_ fixture: Fixture) async throws -> SessionModel {
        let model = try await fixture.connectedModel()
        model.setDeckDocked(true)
        return model
    }

    private func trust(_ model: SessionModel) async throws {
        try await waitUntil { model.prompts.pending != nil }
        model.prompts.reply(.trustHostKey(remember: true))
        try await waitUntil { model.desk.state != nil }
    }

    private func keys(_ session: SimulatedSession) -> [KeyCode?] {
        session.receivedInput.compactMap(\.key).filter { $0.phase == .down }.map(\.key)
    }

    @Test func onlyAHyprlandDesktopGetsTheStrip() async throws {
        let mac = try await Fixture().connectedModel()
        #expect(!mac.showsWorkspaceStrip && !mac.offersWindows && !mac.callsCommandSuper)
        mac.disconnect()
        let linux = try await docked(Fixture([Self.omarchy()]))
        #expect(linux.showsWorkspaceStrip && linux.callsCommandSuper)
        linux.disconnect()
        var fixture = try Fixture([Self.omarchy()])
        fixture.computer.observeOnly = true
        let watched = try await docked(fixture)
        #expect(!watched.showsWorkspaceStrip)
        watched.disconnect()
    }

    @Test(arguments: [false, true], [false, true])
    func aWindowSuggestionSpendsSuperOnce(withWindows: Bool, locked: Bool) async throws {
        let (fixture, _) = try Self.withSSH()
        let model = try await docked(fixture)
        defer { model.disconnect() }
        if withWindows {
            model.setShowsWindows(true)
            try await trust(model)
            try #require(model.desk.state?.focusedWindow != nil)
        }
        model.tapModifier(.command)
        if locked { model.tapModifier(.command) }
        model.perform(try #require(model.modifierSuggestions.first { $0.omarchy == .fullScreen }))
        #expect(model.uiState.modifiers.state(of: .command) == (locked ? .locked : .off))
        let session = fixture.backend.sessions[0]
        if locked { model.tapModifier(.command) }
        model.insertText("w")
        let events = session.receivedInput.compactMap(\.key)
        #expect(events.filter { $0.key == .leftCommand }.map(\.phase) == [.down, .up])
        #expect(events.contains { $0.key == .f } == !withWindows)
        #expect(session.receivedInput.last == .text("w"))
    }

    @Test func aRejectedWindowActionLeavesSuperReady() async throws {
        let (fixture, _) = try Self.withSSH()
        let model = try await docked(fixture)
        defer { model.disconnect() }
        model.setShowsWindows(true)
        try await trust(model)
        model.goToWorkspace(3)
        model.tapModifier(.command)
        #expect(!model.perform(OmarchyShortcut.close))
        #expect(model.uiState.modifiers.state(of: .command) == .oneShot)
    }

    @Test func withoutSSHTheStripPressesShortcuts() async throws {
        let fixture = try Fixture([Self.omarchy()])
        let model = try await docked(fixture)
        defer { model.disconnect() }
        model.goToWorkspace(2)
        model.goToWorkspace(10)
        model.perform(OmarchyShortcut.menu)
        // No shortcut reaches this one, so nothing is pressed.
        model.goToWorkspace(21)
        #expect(keys(fixture.backend.sessions[0]) == [.leftCommand, .digit2, .leftCommand, .digit0, .leftCommand, .space])
    }

    @Test func withSSHTheStripAsksHyprland() async throws {
        let (fixture, _) = try Self.withSSH()
        let model = try await docked(fixture)
        defer { model.disconnect() }
        #expect(model.offersWindows && !model.showsWindows)
        model.setShowsWindows(true)
        try await trust(model)
        #expect(model.showsWindows)
        model.goToWorkspace(3)
        try await waitUntil { model.desk.state?.focusedWindow == "0xc1" }
        let window = try #require(model.desk.state?.windows[2]?.last)
        model.focusWindow(window)
        try await waitUntil { model.desk.state?.currentWorkspace == 2 }
        #expect(keys(fixture.backend.sessions[0]).isEmpty)

        // The next session with this computer shows them without being asked.
        let next = try await docked(fixture)
        try await waitUntil { next.desk.state != nil }
        next.setShowsWindows(false)
        #expect(next.desk.state == nil && !next.showsWindows)
        next.disconnect()
        let last = try await docked(fixture)
        #expect(!last.showsWindows)
        last.disconnect()
    }

    private func useField(of model: SessionModel) {
        model.setPasswordEntryPresented(true)
        model.setPasswordEntryPresented(false)
    }

    private func swipe(_ model: SessionModel, _ dx: Double, _ dy: Double, on surface: SessionModel.TouchSurface = .deck) {
        model.setDeckLayout(DeckLayout(in: ViewSize(width: 657, height: 420)), showsKeys: false)
        for (phase, moved, time) in [(TouchSample.Phase.began, 0.0, 1.0), (.moved, 1, 1.1), (.ended, 1, 1.2)] {
            model.handleTouches((1...3).map {
                TouchSample(id: $0, phase: phase, location: ViewPoint(x: 200 + Double($0) * 50 + dx * moved, y: 200 + dy * moved), timestamp: time)
            }, on: surface)
        }
    }

    /// Its apps have no use for the gesture, which a Mac's Screen Sharing passes on.
    @Test func aPinchOnTheTrackpadZoomsTheDesktopHereUnlessItIsAMac() async throws {
        for (fixture, zooms) in [(try Fixture([Self.omarchy()]), true), (try Fixture(), false)] {
            #expect(!fixture.makeModel().zoomsWithTrackpad, "it may be a Mac until it has answered")
            let model = try await fixture.connectedModel()
            model.setInputPanel(.trackpad)
            model.setDeckLayout(DeckLayout(in: ViewSize(width: 400, height: 300), mapHeight: 0), showsKeys: false)
            let before = model.uiState.viewport.scale
            func pair(_ phase: TouchSample.Phase, spread: Double, _ time: Double) -> [TouchSample] {
                [
                    TouchSample(id: 1, phase: phase, location: ViewPoint(x: 200 - spread, y: 200), timestamp: time),
                    TouchSample(id: 2, phase: phase, location: ViewPoint(x: 200 + spread, y: 200), timestamp: time),
                ]
            }
            model.handleTouches(pair(.began, spread: 30, 1), on: .deck, hitTested: true)
            model.handleTouches(pair(.moved, spread: 60, 1.1), on: .deck, hitTested: true)
            model.handleTouches(pair(.moved, spread: 90, 1.2), on: .deck, hitTested: true)
            model.handleTouches(pair(.ended, spread: 90, 1.3), on: .deck, hitTested: true)
            #expect(model.zoomsWithTrackpad == zooms)
            #expect((model.uiState.viewport.scale > before * 1.5) == zooms)
            #expect(zooms || model.uiState.viewport.scale == before)
            model.disconnect()
        }
    }

    @Test func threeFingersSwipeAsOnTheDesktopsOwnTrackpad() async throws {
        let mac = try Fixture()
        let onMac = try await docked(mac)
        for (dx, dy) in [(-60.0, 0.0), (60, 0), (0, -60), (0, 60)] { swipe(onMac, dx, dy) }
        #expect(keys(mac.backend.sessions[0]) == [.leftControl, .rightArrow, .leftControl, .leftArrow, .leftControl, .upArrow, .leftControl, .downArrow])
        onMac.disconnect()

        let omarchy = try Fixture([Self.omarchy()])
        let model = try await docked(omarchy)
        for (dx, dy) in [(-60.0, 0.0), (60, 0), (0, -60), (0, 60)] { swipe(model, dx, dy) }
        #expect(keys(omarchy.backend.sessions[0]) == [
            .leftShift, .leftCommand, .tab, .leftCommand, .tab, .leftCommand, .graveAccent, .leftCommand, .space,
        ])
        model.disconnect()
    }

    /// A swipe goes the same way as other shortcuts.
    @Test(arguments: ["Mac", "Omarchy", "Omarchy with SSH"]) func aSwipeFollowsTheOnScreenKeys(on desktop: String) async throws {
        let withSSH = desktop == "Omarchy with SSH", clock = StillClock(runs: true) { _ in .usual }
        let scripted = ScriptedHyprland()
        var fixture = switch desktop {
        case "Mac": try Fixture()
        case "Omarchy": try Fixture([Self.omarchy()])
        default: try Self.withSSH { $0.shell = { scripted.run($0) } }.0
        }
        fixture.clock = clock
        let model = try await docked(fixture)
        defer { model.disconnect() }
        if withSSH {
            model.setShowsWindows(true)
            try await trust(model)
        }
        clock.stop()
        let session = fixture.backend.sessions[0], start = model.desk.state?.currentWorkspace
        useField(of: model)
        // Not there and back, which would be where it began.
        for (dx, dy) in [(60.0, 0.0), (60, 0), (0, -60), (0, 60)] { swipe(model, dx, dy) }
        #expect(model.holdsKeysBack && keys(session).isEmpty)
        if withSSH {
            #expect(await model.desk.look())
            #expect(model.desk.state?.currentWorkspace == start)
        }
        clock.advance(by: .milliseconds(501))
        swipe(model, 60, 0)
        if withSSH {
            #expect(await model.desk.look())
            #expect(model.desk.state?.currentWorkspace == start.map { $0 + 1 } && keys(session).isEmpty)
        } else {
            #expect(!keys(session).isEmpty)
        }
    }

    /// The workspaces' and windows' own buttons, with and without the windows.
    @Test(arguments: [false, true]) func aWorkspaceFollowsTheOnScreenKeys(withWindows: Bool) async throws {
        var (fixture, _) = try Self.withSSH()
        let clock = StillClock(runs: true) { _ in .usual }
        fixture.clock = clock
        let model = try await docked(fixture)
        defer { model.disconnect() }
        if withWindows {
            model.setShowsWindows(true)
            try await trust(model)
        }
        let session = fixture.backend.sessions[0], start = model.desk.state, window = start?.windows[2]?.last
        clock.stop()
        useField(of: model)
        clock.advance(by: .milliseconds(499))
        model.goToWorkspace(3)
        if let window { model.focusWindow(window) }
        #expect(model.desk.state == start && keys(session).isEmpty)
        clock.advance(by: .milliseconds(2))
        model.goToWorkspace(3)
        #expect(withWindows ? model.desk.state?.currentWorkspace == 3 : keys(session) == [.leftCommand, .digit3])
        if let window {
            model.focusWindow(window)
            #expect(model.desk.state?.focusedWindow == window.id)
        }
    }

    @Test func withSSHSwipesGoToTheWorkspaceNextDoor() async throws {
        let scripted = ScriptedHyprland()
        let (fixture, _) = try Self.withSSH { $0.shell = { scripted.run($0) } }
        let model = try await docked(fixture)
        defer { model.disconnect() }
        model.setShowsWindows(true)
        try await trust(model)
        for (dx, workspace) in [(-60.0, 1), (60, 2), (60, 3), (-60, 2)] {
            swipe(model, dx, 0)
            #expect(await model.desk.look())
            #expect(model.desk.state?.currentWorkspace == workspace)
        }
        // Changed at the computer since the last look.
        _ = scripted.run(HyprlandCommand.focusWorkspace(6, perMonitor: false).commandLine)
        swipe(model, 60, 0)
        #expect(await model.desk.look())
        #expect(model.desk.state?.currentWorkspace == 7)
        #expect(keys(fixture.backend.sessions[0]).isEmpty)
    }

    @Test func pointingAtAnotherHyprlandWindowCommitsBeforeThePointerMoves() async throws {
        let (fixture, _) = try Self.withSSH()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        var marked = "かな"
        model.takeMarkedText = {
            defer { marked = "" }
            return marked
        }
        let revision = model.inputRevision
        let frame = try #require(session.layout.displays.first).frameInDesktop
        session.simulateRemotePointerMove(to: PixelPoint(x: Double(frame.x + 30), y: Double(frame.y + 20)))
        try await waitUntil { model.uiState.pointer == PixelPoint(x: 30, y: 20) }
        #expect(marked == "かな" && model.inputRevision == revision)
        model.pointerMoved(to: ViewPoint(x: 100, y: 75))
        #expect(session.receivedInput.first == .text("かな") && session.receivedInput.last?.pointer != nil)
        #expect(model.inputRevision > revision)
        let next = model.inputRevision
        model.pointerMoved(to: ViewPoint(x: 130, y: 75))
        #expect(model.inputRevision > next)
        model.pointerButtons(.primary, at: ViewPoint(x: 130, y: 75))
        model.pointerButtons([], at: ViewPoint(x: 130, y: 75))
        #expect(session.receivedInput.filter { $0 == .text("かな") }.count == 1)
    }

    @Test func aStageSwipeWithAnExternalDisplaySettlesTextBeforeChangingWorkspace() async throws {
        let (fixture, _) = try Self.withSSH()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        model.externalScreenChanged(ExternalScreen(size: ViewSize(width: 1920, height: 1080), scale: 1), preferredMode: .externalOnly)
        model.setInputPanel(.systemKeyboard)
        model.setShowsWindows(true)
        try await trust(model)
        let before = model.inputRevision
        var marked = "か"
        model.takeMarkedText = {
            defer { marked = "" }
            return marked
        }
        swipe(model, 60, 0, on: .stage)
        #expect(await model.desk.look())
        #expect(fixture.backend.sessions[0].receivedInput.contains(.text("か")))
        #expect(model.inputRevision > before && model.desk.state?.currentWorkspace == 1)
        #expect(model.banner?.kind == .information)
        model.takeMarkedText = nil
        swipe(model, 60, 0, on: .stage)
        #expect(await model.desk.look())
        #expect(model.desk.state?.currentWorkspace == 2)
    }

    @Test(arguments: [true, false]) func closeCannotOvertakeTypingAfterAPaste(succeeds: Bool) async throws {
        let closes = Mutex(0), scripted = ScriptedHyprland()
        let (fixture, _) = try Self.withSSH {
            $0.shell = { command in
                if command.contains("dispatch") { closes.withLock { $0 += 1 } }
                return scripted.run(command)
            }
        }
        let model = try await docked(fixture)
        defer { model.disconnect() }
        model.setShowsWindows(true)
        try await trust(model)
        let front = try #require(model.desk.state?.focusedWindow)
        let sync = HeldClipboard(succeeds: succeeds)
        model.clipboard.connected(sync, isEncrypted: true)
        model.paste("first", changeCount: nil)
        try await waitUntil { sync.isHoldingASend }
        model.insertText("rest")
        let before = model.inputRevision
        var marked = "か"
        model.takeMarkedText = {
            defer { marked = "" }
            return marked
        }
        #expect(!model.perform(OmarchyShortcut.close))
        #expect(marked == "か")
        #expect(await model.desk.look())
        #expect(model.desk.state?.focusedWindow == front && model.inputRevision == before)
        #expect(model.banner?.kind == .information && closes.withLock { $0 } == 0)
        #expect(model.banner?.message == "Wait for typing or pasting to finish, then try again.")
        sync.finishSend()
        let session = fixture.backend.sessions[0]
        try await waitUntil { session.receivedInput.last == .text("rest") }
        #expect(keys(session).contains(.v) == succeeds)
        #expect(closes.withLock { $0 } == 0)
        if !succeeds { #expect(model.banner?.title == "Couldn’t Paste") }
        #expect(!model.perform(OmarchyShortcut.close))
        #expect(marked.isEmpty && session.receivedInput.suffix(2) == [.text("rest"), .text("か")])
        #expect(closes.withLock { $0 } == 0)
        #expect(model.perform(OmarchyShortcut.close))
        #expect(await model.desk.look())
        #expect(model.desk.state?.focusedWindow != front && closes.withLock { $0 } == 1)
    }

    /// The combination was asked for, not what Omarchy does with it.
    @Test func aRecordedCombinationIsPressedEvenWhereAWindowActionHasItsKeys() async throws {
        let (fixture, _) = try Self.withSSH()
        let model = try await docked(fixture)
        defer { model.disconnect() }
        model.setShowsWindows(true)
        try await trust(model)
        let recorded = try #require(RecordedShortcut(.t, modifiers: .leftCommand))
        model.setPinnedCommands([recorded.command, .omarchy(.float)])
        #expect(model.pinnedCommands == [.recorded(recorded), .omarchy(.float)])
        // No window has the focus until the workspace's answer.
        model.goToWorkspace(3)
        let before = model.inputRevision
        var marked = "未"
        model.takeMarkedText = { defer { marked = "" }; return marked }
        #expect(model.run(.omarchy(.float)) == .disabled)
        #expect(marked == "未" && model.inputRevision == before)
        model.takeMarkedText = nil
        #expect(keys(fixture.backend.sessions[0]).isEmpty)
        #expect(model.run(.recorded(recorded)) == .done)
        try await waitUntil { keys(fixture.backend.sessions[0]) == [.leftCommand, .t] }
        try await waitUntil { model.desk.state?.focusedWindow != nil }
        #expect(model.run(.omarchy(.float)) == .done)
        #expect(await model.desk.look())
        #expect(keys(fixture.backend.sessions[0]) == [.leftCommand, .t], "over SSH")
    }

    /// Shortcuts travel faster than commands and answers, and must not close another window.
    @Test func closingAWindowClosesNoOtherHoweverOftenItIsTapped() async throws {
        let isHeld = Mutex(true)
        let scripted = ScriptedHyprland()
        let (fixture, _) = try Self.withSSH {
            $0.shell = { command in
                while command.contains("dispatch"), isHeld.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }
                return scripted.run(command)
            }
        }
        let model = try await docked(fixture)
        defer { model.disconnect() }
        model.setShowsWindows(true)
        try await trust(model)
        let window = try #require(model.desk.state?.windows[2]?.last)
        // Text still being composed is for the window that had the focus, though no key is pressed.
        var settled = 0
        model.takeMarkedText = { settled += 1; return nil }
        let revision = model.inputRevision
        model.focusWindow(window)
        #expect(settled == 1 && model.inputRevision == revision + 1)
        model.perform(OmarchyShortcut.close)
        #expect(settled == 2 && model.inputRevision == revision + 2)
        model.takeMarkedText = nil
        // Tapped again because nothing happened.
        model.perform(OmarchyShortcut.close)
        model.perform(OmarchyShortcut.menu)
        isHeld.withLock { $0 = false }
        #expect(await model.desk.look())
        let left = model.desk.state?.windows.values.flatMap { $0.map(\.id) }.sorted()
        #expect(left == ["0xa1", "0xa2", "0xb1", "0xc1"] && model.desk.state?.focusedWindow == "0xb1")
        // Only the menu is a key press.
        #expect(keys(fixture.backend.sessions[0]) == [.leftCommand, .space])

        // The pointer has moved on to another window since the last look, and then that one is meant,
        // whatever else is under way.
        _ = scripted.run(HyprlandCommand.focusWindow("0xc1").commandLine)
        model.moveWindow("0xa2", toWorkspace: 4, on: try #require(model.desk.state))
        model.perform(OmarchyShortcut.close)
        #expect(await model.desk.look())
        #expect(model.desk.state?.windows[3] == nil && model.desk.state?.windows[2]?.map(\.id) == ["0xb1"])

        // The window shown has closed by itself, and the next one is not meant.
        model.goToWorkspace(2)
        #expect(await model.desk.look())
        _ = scripted.run(HyprlandCommand.act(.close, shown: "0xb1").commandLine)
        _ = scripted.run(HyprlandCommand.focusWindow("0xa1").commandLine)
        model.perform(OmarchyShortcut.close)
        #expect(await model.desk.look())
        #expect(model.desk.state?.windows.mapValues { $0.map(\.id) } == [1: ["0xa1"], 4: ["0xa2"]])

        // Until it is known which window has the focus there is none to close.
        model.goToWorkspace(1)
        model.perform(OmarchyShortcut.close)
        #expect(await model.desk.look())
        #expect(model.desk.state?.windows[1]?.count == 1)
    }

    @Test func theMapIsAPageOfTheLaptopDeckOnlyForOmarchyAndIsRemembered() async throws {
        let (fixture, _) = try Self.withSSH(sessions: 2)
        let model = try await fixture.connectedModel()
        model.setDeckDocked(true)
        #expect(model.deckPages == [.keyboard, .trackpad, .workspaces] && model.deckPage == .keyboard)
        model.setDeckPage(.workspaces)
        #expect(model.deckPage == .workspaces && model.uiState.deckSurface == .trackpad)
        // The keyboard shortcut goes to the keys and back to the same page.
        model.toggleInputPanel()
        #expect(model.deckPage == .keyboard)
        model.toggleInputPanel()
        #expect(model.deckPage == .workspaces)
        model.disconnect()

        let next = try await fixture.connectedModel()
        next.setDeckDocked(true)
        #expect(next.deckPage == .workspaces)
        next.setDeckPage(.trackpad)
        #expect(next.deckPage == .trackpad)
        next.disconnect()

    }

    @Test func choosingTheKeyboardKeepsTheMapFromAnEarlierVersion() async throws {
        let (fixture, _) = try Self.withSSH(sessions: 2)
        fixture.defaults.set(true, forKey: "session.workspaceMap.\(fixture.computer.id.uuidString)")
        let model = try await docked(fixture)
        #expect(model.deckPage == .workspaces)
        model.setDeckPage(.keyboard)
        model.disconnect()

        let next = try await docked(fixture)
        defer { next.disconnect() }
        #expect(next.deckPage == .keyboard)
        next.toggleInputPanel()
        #expect(next.deckPage == .workspaces)
    }

    /// Computers share the choice of keyboard or trackpad, and a Mac knows nothing of the map.
    @Test func choosingTheMapChangesNothingForOtherComputers() async throws {
        let (omarchy, _) = try Self.withSSH(sessions: 2)
        var macs = try Fixture([fastScenario(), fastScenario()])
        macs.defaults = omarchy.defaults
        let model = try await docked(omarchy)
        model.setDeckPage(.workspaces)
        // The fold brings the map back, and the keyboard once that was chosen.
        model.setDeckDocked(false)
        model.setDeckDocked(true)
        #expect(model.deckPage == .workspaces)
        model.setDeckPage(.keyboard)
        model.setDeckDocked(false)
        model.setDeckDocked(true)
        #expect(model.deckPage == .keyboard)
        model.setDeckPage(.workspaces)
        model.disconnect()

        let mac = try await docked(macs)
        mac.setDeckPage(.workspaces)
        #expect(mac.deckPages == [.keyboard, .trackpad] && mac.deckPage == .keyboard)
        mac.setDeckPage(.trackpad)
        mac.setDeckPage(.keyboard)
        mac.disconnect()

        let next = try await docked(omarchy)
        #expect(next.deckPage == .workspaces)
        next.disconnect()
    }

    /// Unfolded, the keyboard, the trackpad and the map are panels, and each offers the windows for the row at its top.
    @Test func theMapIsAPanelUnfoldedAndTheWayBackFromTheKeyboard() async throws {
        let (fixture, _) = try Self.withSSH(sessions: 2)
        let model = try await fixture.connectedModel()
        #expect(model.deckPage == nil && model.trackpadPage == .trackpad && !model.offersWindows)
        model.setDeckPage(.workspaces)
        #expect(model.deckPage == .workspaces && model.uiState.hasOverlayDeck && model.offersWindows)
        model.setDeckPage(.keyboard)
        #expect(model.uiState.isKeyboardRequested && model.offersWindows)
        #expect(model.deckPage == .keyboard && model.trackpadPage == .workspaces)
        model.setInputPanel(.hidden)
        #expect(model.deckPage == nil)
        model.setDeckPage(model.trackpadPage)
        #expect(model.deckPage == .workspaces)
        model.disconnect()

        // The next session has the panel as it was left.
        let next = try await fixture.connectedModel()
        defer { next.disconnect() }
        #expect(next.deckPage == .workspaces)
        next.setDeckPage(.trackpad)
        #expect(next.deckPage == .trackpad && next.uiState.inputPanel == .trackpad && next.offersWindows)
    }

    /// The choice of the map unfolded is kept for this computer, and does not bring it up in a fold
    /// that was last used with the keyboard.
    @Test func theFoldKeepsItsOwnChoiceOfTheKeyboard() async throws {
        let (fixture, _) = try Self.withSSH()
        let model = try await docked(fixture)
        defer { model.disconnect() }
        model.setDeckPage(.trackpad)
        model.setDeckPage(.keyboard)
        model.setDeckDocked(false)
        model.setDeckPage(.workspaces)
        model.setDeckDocked(true)
        #expect(model.deckPage == .keyboard)
        model.setDeckDocked(false)
        #expect(model.deckPage == .workspaces)
    }

    @Test func aComputerThatNoLongerHasAMapFoldsToTheKeyboardOnceChosen() async throws {
        let fixture = try Fixture([Self.omarchy(), fastScenario()])
        let before = try await docked(fixture)
        before.setDeckPage(.workspaces)
        before.disconnect()
        let model = try await docked(fixture)
        defer { model.disconnect() }
        #expect(model.deckPage == .trackpad)
        model.setDeckPage(.keyboard)
        model.setDeckDocked(false)
        model.setDeckDocked(true)
        #expect(model.deckPage == .keyboard)
    }

    /// The trackpad is not in the same place on both pages.
    @Test func changingPagesLetsGoOfWhatIsBeingDragged() async throws {
        let fixture = try Fixture([Self.omarchy()])
        let model = try await docked(fixture)
        defer { model.disconnect() }
        model.setDeckPage(.trackpad)
        func touch(_ phase: TouchSample.Phase, x: Double, at time: Double) {
            model.handleTouches([TouchSample(id: 1, phase: phase, location: ViewPoint(x: x, y: 100), timestamp: time)], on: .deck)
        }
        func pointers() -> [PointerEvent] { fixture.backend.sessions[0].receivedInput.compactMap(\.pointer) }
        // A tap, and a second one that goes on to drag.
        touch(.began, x: 100, at: 1)
        touch(.ended, x: 100, at: 1.05)
        touch(.began, x: 100, at: 1.15)
        for step in 1...5 { touch(.moved, x: 100 + Double(step) * 10, at: 1.15 + Double(step) * 0.02) }
        #expect(pointers().last?.buttons == .primary)
        model.setDeckPage(.workspaces)
        #expect(pointers().last?.buttons == [])
        let count = pointers().count
        touch(.moved, x: 300, at: 1.4)
        #expect(pointers().count == count)
    }

    @Test func windowsLostWithTheSessionComeBackWithIt() async throws {
        let (fixture, connector) = try Self.withSSH(sessions: 2)
        let model = try await docked(fixture)
        defer { model.disconnect() }
        // As the strip does while it is on screen.
        model.desk.beginWatching()
        defer { model.desk.endWatching() }
        model.setShowsWindows(true)
        try await trust(model)
        // The connection dies between two looks, so it is the reconnected session that finds out.
        await connector.handles[0].close()
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { fixture.backend.attempts == 2 && model.phase == .connected }
        try await waitUntil { connector.logins.count == 2 && model.desk.state != nil }
        #expect(model.showsWindows && model.banner == nil)
    }

    /// Picture in Picture reconnects in the background, where signing in could not ask for anything.
    @Test func windowsWaitForTheAppToBeOnScreen() async throws {
        let (fixture, connector) = try Self.withSSH(sessions: 2)
        fixture.defaults.set(true, forKey: "session.windows.\(fixture.computer.id.uuidString)")
        let model = try await docked(fixture)
        defer { model.disconnect() }
        try await trust(model)
        model.files.signOut()
        model.pictureInPictureChanged(isActive: true)
        model.sceneDidResignActive()
        model.sceneDidEnterBackground()
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { fixture.backend.attempts == 2 && model.phase == .connected }
        #expect(connector.logins.count == 1 && !model.showsWindows)
        model.sceneWillEnterForeground()
        model.sceneWillEnterForeground()
        model.sceneDidBecomeActive()
        try await waitUntil { connector.logins.count == 2 && model.desk.state != nil }
    }

    /// The server can take its time to show a key nobody has trusted yet.
    @Test func aSignInUnderWayWhenTheAppLeavesWaitsForItsReturn() async throws {
        var (fixture, connector) = try Self.withSSH()
        let unhurried = Unhurried(inner: connector)
        fixture.ssh = SSHServices(connector: unhurried, hostKeys: InMemoryKnownHostsStore(), keys: SSHKeyStore(secrets: fixture.secrets))
        let model = try await docked(fixture)
        defer { model.disconnect() }
        model.setShowsWindows(true)
        try await waitUntil { unhurried.entered.withLock { $0 } == 1 }
        model.pictureInPictureChanged(isActive: true)
        model.sceneDidResignActive()
        model.sceneDidEnterBackground()
        unhurried.open()
        try await waitUntil { connector.logins.count == 1 }
        try await settle()
        #expect(model.prompts.pending == nil && !model.showsWindows)
        // Opened flat, there is nowhere to show them yet.
        model.setDeckDocked(false)
        model.sceneWillEnterForeground()
        model.sceneWillEnterForeground()
        model.sceneDidBecomeActive()
        #expect(!model.showsWindows)
        model.setDeckDocked(true)
        try await trust(model)
        #expect(connector.logins.count == 2)
    }

    /// The one attempt made when the connection was lost can come before the server is back.
    @Test func windowsComeBackWithTheAppAfterAServerThatWasDown() async throws {
        let (fixture, connector) = try Self.withSSH()
        let model = try await docked(fixture)
        defer { model.disconnect() }
        model.desk.beginWatching()
        defer { model.desk.endWatching() }
        model.setShowsWindows(true)
        try await trust(model)
        connector.server.failure = .unreachable(.timedOut)
        await connector.handles[0].close()
        try await waitUntil { connector.logins.count == 2 && !model.showsWindows }
        connector.server.failure = nil
        model.pictureInPictureChanged(isActive: true)
        model.sceneDidResignActive()
        model.sceneDidEnterBackground()
        model.sceneWillEnterForeground()
        model.sceneWillEnterForeground()
        model.sceneDidBecomeActive()
        try await waitUntil { connector.logins.count == 3 && model.desk.state != nil }

        // One that turns the login down would only do so again, and could ask for a passphrase each time.
        connector.server.failure = .authenticationFailed
        await connector.handles[1].close()
        try await waitUntil { connector.logins.count == 4 && !model.showsWindows }
        model.setDeckDocked(false)
        model.setDeckDocked(true)
        #expect(!model.showsWindows && connector.logins.count == 4)
    }

    /// The connection is the one Files uses, so closing it would cut off whatever it is moving.
    @Test func hidingTheWindowsOrARefusedCommandLeavesFilesConnected() async throws {
        let refuses = Mutex(false)
        let scripted = ScriptedHyprland()
        let (fixture, connector) = try Self.withSSH {
            $0.shell = { command in
                if refuses.withLock({ $0 }) { throw TransportError.unreachable(detail: "refused") }
                return scripted.run(command)
            }
        }
        let model = try await docked(fixture)
        defer { model.disconnect() }
        // Signed in by Files. The windows are not shown until somebody asks for them.
        model.files.signIn()
        try await waitUntil { model.prompts.pending != nil }
        model.prompts.reply(.trustHostKey(remember: true))
        try await waitUntil { model.files.isSignedIn }
        #expect(!model.showsWindows && model.offersWindows)
        model.setShowsWindows(true)
        try await waitUntil { model.desk.state != nil }
        refuses.withLock { $0 = true }
        _ = await model.desk.look()
        _ = await model.desk.look()
        #expect(model.desk.state == nil && model.showsWindows)
        model.setShowsWindows(false)
        #expect(!model.showsWindows && model.files.isSignedIn)
        #expect(connector.logins.count == 1 && connector.handles[0].isClosed == false)
    }

    @Test func savedWindowsComeWithTheFirstPanelUnfolded() async throws {
        let (fixture, _) = try Self.withSSH()
        fixture.defaults.set(true, forKey: "session.windows.\(fixture.computer.id.uuidString)")
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        #expect(model.deckPage == nil && !model.showsWindows)
        model.setDeckPage(.trackpad)
        try await trust(model)
        #expect(model.showsWindows)
    }

    /// Nothing is signed in for, and nobody asked anything, while there is no strip to show it in.
    @Test func savedWindowsWaitForTheFoldAndOneRefusalIsEnough() async throws {
        let (fixture, connector) = try Self.withSSH(sessions: 2)
        fixture.defaults.set(true, forKey: "session.windows.\(fixture.computer.id.uuidString)")
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        #expect(!model.showsWindows && !model.offersWindows)
        model.setDeckDocked(true)
        try await waitUntil { model.prompts.pending != nil }
        model.prompts.reply(.cancel)
        try await waitUntil { !model.showsWindows }
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { fixture.backend.attempts == 2 && model.phase == .connected }
        #expect(!model.showsWindows && connector.logins.count == 1)
    }

    /// Asks for windows of a desktop that turns this device down, up to the offer to set it up.
    private func offeredSetup(_ model: SessionModel) async throws {
        model.setShowsWindows(true)
        try await waitUntil { model.prompts.pending != nil }
        model.prompts.reply(.trustHostKey(remember: true))
        try await waitUntil { !model.showsWindows }
        try #require(model.windowSetup != nil)
    }

    private func finishSetup(_ model: SessionModel) async throws {
        try await waitUntil { model.windowSetup?.isTerminalOpening == false }
        model.finishWindowSetup()
    }

    private func typed(_ session: SimulatedSession) -> String {
        session.receivedInput.map { if case .text(let text) = $0 { text } else { "" } }.joined()
    }

    /// There is no terminal to go on in until its shortcut has gone there.
    @Test func theSetupGoesOnOnceTheTerminalWasAskedFor() async throws {
        let (fixture, _) = try Self.withSSH { $0.acceptsOnlyKeys = true }
        let model = try await docked(fixture)
        defer { model.disconnect() }
        try await offeredSetup(model)
        let session = fixture.backend.sessions[0]
        model.setPasswordEntryPresented(true)
        model.setPasswordEntryPresented(false)
        model.beginWindowSetup()
        #expect(model.windowSetup?.command != nil && model.windowSetup?.hasTerminal == false && model.windowSetup?.isTerminalOpening == false)
        model.finishWindowSetup()
        #expect(keys(session).isEmpty && typed(session).isEmpty)
        try await waitUntil { !model.holdsKeysBack }
        model.beginWindowSetup()
        #expect(model.windowSetup?.hasTerminal == true && keys(session) == [.leftCommand, .returnOrEnter])
    }

    @Test func aDesktopThatTurnsThisDeviceDownIsSetUpFromTheSession() async throws {
        var (fixture, connector) = try Self.withSSH { $0.acceptsOnlyKeys = true }
        fixture.clock = HastyClock()
        let model = try await docked(fixture)
        defer { model.disconnect() }
        try await offeredSetup(model)
        #expect(model.windowSetup?.need == .key && model.windowSetup?.command == nil && model.windowSetup?.problem == nil && model.banner == nil)
        #expect(fixture.repository.record(id: fixture.computer.id)?.configuration.tunnel.keyName == nil)

        model.beginWindowSetup()
        let command = try #require(model.windowSetup?.command)
        let store = SSHKeyStore(secrets: fixture.secrets)
        let key = try #require(try store.all().first)
        #expect(command.contains("\(key.type) \(try #require(key.publicKey).base64EncodedString()) "))
        #expect(key.storage.protection == .thisDeviceOnly)
        let session = fixture.backend.sessions[0]
        #expect(fixture.repository.record(id: fixture.computer.id)?.configuration.tunnel.keyName == nil)
        // Nothing is typed before the user has seen the terminal.
        #expect(keys(session) == [.leftCommand, .returnOrEnter] && typed(session).isEmpty)

        // Nor by a second tap, which finds the next button in the same place.
        model.finishWindowSetup()
        #expect(model.windowSetup != nil && typed(session).isEmpty)
        model.setFilesPresented(true)
        #expect(!model.uiState.isFilesPresented && !model.canPresent(.gestureGuide))

        try await finishSetup(model)
        #expect(model.windowSetup == nil && model.isOpeningWindows)
        #expect(typed(session) == command && keys(session).last == .returnOrEnter)
        try await waitUntil { model.desk.state != nil }
        #expect(connector.logins.last?.privateKey == (try store.privateKey(named: key.name)))
        // Kept for Files and for later sessions.
        #expect(fixture.repository.record(id: fixture.computer.id)?.configuration.tunnel.keyName == key.name)
    }

    /// The key is for the SSH server that was set up, and doesn't replace one chosen since.
    @Test(arguments: [{ $0.tunnel.host = "gateway.local" }, { $0.tunnel.keyName = "Chosen" }] as [@Sendable (inout ComputerConfiguration) -> Void])
    func aSetupLeavesTheSSHSettingsChangedInAnotherWindow(change: @Sendable (inout ComputerConfiguration) -> Void) async throws {
        var (fixture, _) = try Self.withSSH { $0.acceptsOnlyKeys = true }
        fixture.clock = HastyClock()
        let model = try await docked(fixture)
        defer { model.disconnect() }
        try await offeredSetup(model)
        model.beginWindowSetup()
        var edited = try #require(fixture.repository.record(id: fixture.computer.id)).configuration
        change(&edited)
        fixture.repository.save(edited, now: Date())
        model.copyWindowSetupCommand()
        #expect(model.computer.tunnel.keyName != nil, "for this session")
        #expect(fixture.repository.record(id: edited.id)?.configuration == edited)
    }

    @Test func aSetupThatDidNotWorkIsOfferedAgainWithTheSameKey() async throws {
        var (fixture, connector) = try Self.withSSH { $0.acceptsOnlyKeys = true }
        fixture.clock = HastyClock()
        let model = try await docked(fixture)
        defer { model.disconnect() }
        try await offeredSetup(model)
        model.beginWindowSetup()
        let command = model.windowSetup?.command
        connector.server.failure = .authenticationFailed
        try await finishSetup(model)
        try await waitUntil { model.windowSetup != nil }
        #expect(model.windowSetup?.problem != nil && !model.showsWindows && connector.logins.count == 2)
        model.beginWindowSetup()
        #expect(model.windowSetup?.command == command && model.windowSetup?.problem == nil)

        model.copyWindowSetupCommand()
        #expect(model.windowSetup == nil && model.banner != nil)
        let text = try #require(command)
        let pasteboard = fixture.pasteboard
        try await waitUntil { () async -> Bool in await pasteboard.items == [ClipboardItem(text: text)] }
        #expect(typed(fixture.backend.sessions[0]) == text)
    }

    /// A key of the user's own is used as it is, and its name, which can be anything, stays out of the shell.
    @Test func theKeyChosenForTheComputerIsTheOneAdded() async throws {
        var (fixture, _) = try Self.withSSH { $0.failure = .authenticationFailed }
        let store = SSHKeyStore(secrets: fixture.secrets)
        let key = try store.generate(named: "mine'; touch pwned; '")
        fixture.computer.tunnel.keyName = key.name
        let model = try await docked(fixture)
        defer { model.disconnect() }
        model.setShowsWindows(true)
        try await waitUntil { model.windowSetup != nil }
        model.beginWindowSetup()
        let command = try #require(model.windowSetup?.command)
        #expect(command.contains(try #require(key.publicKey).base64EncodedString()) && !command.contains("pwned"))
        #expect(try store.all().count == 1)

        // A choice is made only once the command is used.
        model.cancelWindowSetup()
        #expect(fixture.repository.record(id: fixture.computer.id)?.configuration.tunnel.keyName == nil)
        #expect(model.windowSetup == nil)
    }

    @Test func everyComputerGetsMiniBooksOwnKeyAndNoneThatOnlySharesItsName() throws {
        let store = SSHKeyStore(secrets: InMemorySecretStore())
        let brought = try store.generate(named: "MiniBook", storage: SSHKeyStorage(protection: .thisDeviceOnly))
        let own = try store.setupKey(chosen: nil)
        #expect(own.name != brought.name)
        #expect(try store.setupKey(chosen: nil) == own)
        #expect(try store.setupKey(chosen: brought.name).name == brought.name)
        #expect(try store.all().count == 2)
    }

    @Test func aPasswordTurnedDownForGoodIsNotKeptWhenTheKeyWorks() async throws {
        var (fixture, connector) = try Self.withSSH { $0.password = "right" }
        fixture.clock = HastyClock()
        let saved = SecretKey.sshPassword(for: fixture.computer, server: fixture.computer.fileAccessTarget.server)
        try fixture.secrets.setSecret("from before", for: saved)
        let model = try await docked(fixture)
        defer { model.disconnect() }
        model.setShowsWindows(true)
        try await waitUntil { model.prompts.pending != nil }
        model.prompts.reply(.trustHostKey(remember: true))
        while model.windowSetup == nil {
            try await waitUntil { model.prompts.pending != nil || model.windowSetup != nil }
            if model.prompts.pending != nil { model.prompts.reply(.credentials(username: "demo", password: "wrong"), remember: true) }
        }
        connector.server.acceptsOnlyKeys = true
        model.beginWindowSetup()
        try await finishSetup(model)
        try await waitUntil { model.desk.state != nil }
        #expect(try fixture.secrets.secret(for: saved) == "from before")
    }

    /// The key chosen for a computer belongs to its tunnel, when that goes through another server.
    @Test func noSetupIsOfferedWhereItsKeyWouldNotBeUsed() async throws {
        var (fixture, _) = try Self.withSSH { $0.failure = .authenticationFailed }
        fixture.computer.tunnel.host = "gateway.example"
        let model = try await docked(fixture)
        defer { model.disconnect() }
        model.setShowsWindows(true)
        try await waitUntil { model.banner != nil }
        #expect(model.windowSetup == nil)
    }

    /// Whether the app asked or the user did.
    @Test func turningDownWindowsAskedForIsNotForgottenOnReconnecting() async throws {
        let (fixture, connector) = try Self.withSSH(sessions: 2) { $0.delay = .milliseconds(50) }
        fixture.defaults.set(true, forKey: "session.windows.\(fixture.computer.id.uuidString)")
        let model = try await docked(fixture)
        defer { model.disconnect() }
        model.setShowsWindows(true)
        try await waitUntil { model.prompts.pending != nil }
        model.prompts.reply(.cancel)
        try await waitUntil { !model.showsWindows }
        let logins = connector.logins.count
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { fixture.backend.attempts == 2 && model.phase == .connected }
        try await settle()
        #expect(!model.showsWindows && connector.logins.count == logins)
    }

    // MARK: Turning SSH on

    /// A desktop with SSH off, which knows only keys once it is on, up to the offer to turn it on.
    private func offeredSSH(
        _ failure: TransportError = .refused, adjust: (inout Fixture) throws -> Void = { _ in }
    ) async throws -> (SessionModel, Fixture, ScriptedSSHConnector) {
        var (fixture, connector) = try Self.withSSH {
            $0.failure = .unreachable(failure)
            Self.leaveOnlyKeys(in: &$0)
        }
        fixture.clock = HastyClock()
        try adjust(&fixture)
        let model = try await docked(fixture)
        model.setShowsWindows(true)
        try await waitUntil { !model.isOpeningWindows }
        return (model, fixture, connector)
    }

    /// As Omarchy's command does.
    private static func leaveOnlyKeys(in server: inout ScriptedSSHConnector.Server) {
        server.acceptsOnlyKeys = true
        let desktop = server.shell
        server.shell = { $0.contains("PasswordAuthentication") ? Data("\(WindowSetup.onlyKeys)\n".utf8) : try await desktop?($0) ?? Data() }
    }

    private func enterCommand(_ model: SessionModel) async throws {
        model.beginWindowSetup()
        try await finishSetup(model)
    }

    @Test(arguments: [.refused, .timedOut, .unreachable(detail: "")] as [TransportError])
    func sshThatDoesNotAnswerIsTurnedOnFromTheSession(failure: TransportError) async throws {
        let (model, fixture, connector) = try await offeredSSH(failure)
        defer { model.disconnect() }
        // The whole command is there to read before anything happens at the desktop.
        let setup = try #require(model.windowSetup)
        let command = try #require(setup.command)
        let store = SSHKeyStore(secrets: fixture.secrets)
        let key = try #require(try store.all().first)
        #expect(setup.need == .ssh && !setup.hasTerminal && model.banner == nil)
        #expect(command == #"omarchy-setup-security-sshd --key="\#(key.type) \#(try #require(key.publicKey).base64EncodedString()) MiniBook""#)
        let session = fixture.backend.sessions[0]
        #expect(keys(session).isEmpty && typed(session).isEmpty)
        model.finishWindowSetup()
        #expect(model.windowSetup != nil && typed(session).isEmpty, "there is no terminal yet")

        model.beginWindowSetup()
        #expect(keys(session) == [.leftCommand, .returnOrEnter] && typed(session).isEmpty)
        model.finishWindowSetup()
        #expect(model.windowSetup != nil && typed(session).isEmpty, "a second tap types nothing")

        // Entered for the user to read: MiniBook never presses Return.
        try await finishSetup(model)
        #expect(typed(session) == command && keys(session).filter { $0 == .returnOrEnter }.count == 1)
        #expect(model.windowSetup == nil && model.sshStartup?.problem == nil && model.sshStartup?.isCopied == false)
        try await settle()
        #expect(connector.logins.count == 1, "nothing connects before the user says so")

        model.connectAfterSSHStartup()
        try await waitUntil { !model.isOpeningWindows }
        #expect(model.sshStartup?.problem != nil && model.windowSetup == nil && model.banner == nil && !model.showsWindows)

        connector.server.failure = nil
        model.connectAfterSSHStartup()
        #expect(model.sshStartup?.problem == nil)
        try await trust(model)
        #expect(model.sshStartup == nil && model.showsWindows && connector.logins.count == 3)
        #expect(connector.logins.last?.privateKey == (try store.privateKey(named: key.name)))
        #expect(fixture.repository.record(id: fixture.computer.id)?.configuration.tunnel.keyName == key.name)
        #expect(typed(session) == command && keys(session).count == 2)
    }

    /// iOS keeping MiniBook off the network says nothing about SSH, Omarchy's command only knows port 22,
    /// and a tunnel's server can be another computer.
    @Test(arguments: [(22, "", .localNetworkDenied), (2222, "", .refused), (22, "gateway.example", .refused)] as [(UInt16, String, TransportError)])
    func turningSSHOnIsOnlyOfferedWhereItWouldHelp(port: UInt16, server: String, failure: TransportError) async throws {
        let (model, _, _) = try await offeredSSH(failure) {
            $0.computer.tunnel.port = port
            $0.computer.tunnel.host = server
        }
        defer { model.disconnect() }
        #expect(model.windowSetup == nil && model.banner != nil && !model.canTurnOnSSH)
    }

    /// Windows left showing are signed in for unasked, which may fail without a word.
    @Test func turningSSHOnIsNotOfferedUnasked() async throws {
        var (fixture, connector) = try Self.withSSH { $0.failure = .unreachable(.refused) }
        fixture.clock = HastyClock()
        fixture.defaults.set(true, forKey: "session.windows.\(fixture.computer.id.uuidString)")
        let model = try await docked(fixture)
        defer { model.disconnect() }
        try await waitUntil { connector.logins.count == 1 && !model.isOpeningWindows }
        #expect(model.windowSetup == nil && model.banner == nil)
        model.setShowsWindows(true)
        try await waitUntil { model.windowSetup != nil }

        // Nor is it tried again by itself while the user is at it.
        try await enterCommand(model)
        let logins = connector.logins.count
        connector.server.failure = nil
        model.sceneDidEnterBackground()
        model.sceneWillEnterForeground()
        model.sceneDidBecomeActive()
        model.setDeckDocked(false)
        model.setDeckDocked(true)
        try await settle()
        #expect(connector.logins.count == logins && model.sshStartup != nil)
    }

    @Test func turningSSHOnIsOfferedAgainAfterCancelling() async throws {
        let (model, fixture, connector) = try await offeredSSH()
        defer { model.disconnect() }
        let command = model.windowSetup?.command
        model.cancelWindowSetup()
        #expect(model.windowSetup == nil && model.sshStartup == nil && fixture.repository.record(id: fixture.computer.id)?.configuration.tunnel.keyName == nil)

        model.setShowsWindows(true)
        try await waitUntil { model.windowSetup != nil }
        #expect(model.windowSetup?.command == command)
        #expect(try SSHKeyStore(secrets: fixture.secrets).all().count == 1)
        try await enterCommand(model)
        let logins = connector.logins.count
        model.cancelSSHStartup()
        #expect(model.sshStartup == nil && !model.isOpeningWindows)
        try await settle()
        #expect(connector.logins.count == logins && model.windowSetup == nil)
        model.setShowsWindows(true)
        try await waitUntil { model.windowSetup != nil }
    }

    @Test func aConnectionOnItsWayStopsWithTheOffer() async throws {
        let (model, _, connector) = try await offeredSSH()
        defer { model.disconnect() }
        try await enterCommand(model)
        connector.server.delay = .seconds(60)
        connector.server.failure = nil
        model.connectAfterSSHStartup()
        #expect(model.isOpeningWindows)
        model.cancelSSHStartup()
        #expect(!model.isOpeningWindows && !model.showsWindows && model.sshStartup == nil)
    }

    @Test func theCommandCanBeCopiedInstead() async throws {
        let (model, fixture, connector) = try await offeredSSH()
        defer { model.disconnect() }
        model.beginWindowSetup()
        let command = try #require(model.windowSetup?.command)
        model.copyWindowSetupCommand()
        #expect(model.sshStartup?.isCopied == true && model.banner == nil && typed(fixture.backend.sessions[0]).isEmpty)
        let pasteboard = fixture.pasteboard
        try await waitUntil { () async -> Bool in await pasteboard.items == [ClipboardItem(text: command)] }
        connector.server.failure = nil
        model.connectAfterSSHStartup()
        try await trust(model)
        #expect(model.sshStartup == nil)
    }

    /// As when the command ran for another user there. That is the other setup's to solve.
    @Test func aDesktopThatAnswersButTurnsTheKeyDownIsOfferedTheKeyAgain() async throws {
        let (model, _, connector) = try await offeredSSH()
        defer { model.disconnect() }
        try await enterCommand(model)
        connector.server.failure = .authenticationFailed
        model.connectAfterSSHStartup()
        try await waitUntil { model.windowSetup != nil }
        #expect(model.windowSetup?.need == .key && model.windowSetup?.problem != nil && model.sshStartup == nil)
    }

    /// Files signed in for, up to the bar that waits for the user.
    private func startedForFiles(adjust: (inout Fixture) throws -> Void = { _ in }) async throws -> (SessionModel, Fixture, ScriptedSSHConnector) {
        var (fixture, connector) = try Self.withSSH {
            $0.failure = .unreachable(.refused)
            Self.leaveOnlyKeys(in: &$0)
        }
        fixture.clock = HastyClock()
        try adjust(&fixture)
        let model = try await docked(fixture)
        #expect(!model.canTurnOnSSH, "nobody tried yet")
        model.setFilesPresented(true)
        model.files.signIn()
        try await waitUntil { model.canTurnOnSSH }
        model.turnOnSSHForFiles()
        #expect(!model.uiState.isFilesPresented && model.windowSetup?.need == .ssh)
        try await enterCommand(model)
        return (model, fixture, connector)
    }

    @Test func filesThatAreTurnedDownAreSetUpWithTheKeyToo() async throws {
        let (model, fixture, connector) = try await startedForFiles()
        defer { model.disconnect() }
        connector.server.failure = .authenticationFailed
        model.connectAfterSSHStartup()
        try await waitUntil { model.windowSetup != nil }
        #expect(model.windowSetup?.need == .key && model.windowSetup?.isForFiles == true && model.sshStartup == nil)
        connector.server.failure = nil
        try await enterCommand(model)
        #expect(keys(fixture.backend.sessions[0]).last == .returnOrEnter)
        try await waitUntil { model.prompts.pending != nil }
        model.prompts.reply(.trustHostKey(remember: true))
        try await waitUntil { model.uiState.isFilesPresented }
        #expect(model.files.isSignedIn && !model.showsWindows)
    }

    @Test func cancellingStopsAConnectionForFilesAlsoWithWindowsAskedForMeanwhile() async throws {
        let (model, _, connector) = try await startedForFiles()
        defer { model.disconnect() }
        connector.server.delay = .milliseconds(100)
        connector.server.failure = nil
        model.connectAfterSSHStartup()
        model.setShowsWindows(true)
        model.cancelSSHStartup()
        #expect(!model.isOpeningWindows)
        try await Task.sleep(for: .milliseconds(200))
        #expect(!model.files.isSignedIn && !model.uiState.isFilesPresented && model.prompts.pending == nil)
    }

    @Test func filesOfferItTooAndComeBack() async throws {
        let (model, fixture, connector) = try await startedForFiles { fixture in
            var guest = ComputerConfiguration(name: "Guest", host: fixture.computer.host, username: "guest")
            guest.tunnel.isEnabled = true
            fixture.repository.save(guest, now: Date())
        }
        defer { model.disconnect() }
        model.connectAfterSSHStartup()
        try await waitUntil { model.sshStartup?.problem != nil }
        #expect(!model.uiState.isFilesPresented)
        connector.server.failure = nil
        model.connectAfterSSHStartup()
        try await waitUntil { model.prompts.pending != nil }
        model.prompts.reply(.trustHostKey(remember: true))
        try await waitUntil { model.uiState.isFilesPresented }
        #expect(model.files.isSignedIn && model.sshStartup == nil && !model.showsWindows)
        // Told of once Files no longer cover it.
        try await waitUntil { fixture.defaults.string(forKey: SessionModel.keyOnItsWayKey(of: fixture.computer.id)) == nil }
        #expect(model.banner == nil)
        model.setFilesPresented(false)
        #expect(model.banner?.message.contains("Guest") == true)
    }

    /// Only keys can sign in from then on, so nothing on this device is left with a password that worked.
    @Test func otherSavedComputersForTheDesktopGetTheKeyOrAreNamed() async throws {
        func other(_ name: String, change: (inout ComputerConfiguration) -> Void) -> ComputerConfiguration {
            var other = ComputerConfiguration(name: name, host: "")
            change(&other)
            return other
        }
        var others: [ComputerConfiguration] = []
        let (model, fixture, connector) = try await offeredSSH { fixture in
            fixture.computer.awayHost = "desktop.vpn"
            _ = try SSHKeyStore(secrets: fixture.secrets).generate(named: "Mine")
            let desktop = fixture.computer
            others = [
                other("Same Account") { $0.host = desktop.host.uppercased(); $0.username = desktop.username },
                other("Behind It") { $0.host = "inner.local"; $0.tunnel.isEnabled = true; $0.tunnel.host = desktop.host; $0.tunnel.username = desktop.username },
                other("Own Key") { $0.host = desktop.host; $0.username = desktop.username; $0.tunnel.keyName = "Mine" },
                other("Deleted Key") { $0.host = desktop.host; $0.username = desktop.username; $0.tunnel.keyName = "Gone" },
                other("From Outside") { $0.host = "desktop.vpn"; $0.username = desktop.username },
                other("Another Account") { $0.host = desktop.host; $0.username = "guest"; $0.tunnel.isEnabled = true },
                other("No SSH") { $0.host = desktop.host; $0.username = "guest" },
                other("Elsewhere") { $0.host = "elsewhere.local"; $0.username = desktop.username; $0.tunnel.isEnabled = true },
            ]
            for other in others { fixture.repository.save(other, now: Date()) }
        }
        defer { model.disconnect() }
        try await enterCommand(model)
        // Also when the user cancels after running the command, and connects later.
        model.cancelSSHStartup()
        connector.server.failure = nil
        model.setShowsWindows(true)
        try await trust(model)
        try await waitUntil { model.banner != nil }
        let key = try #require(model.computer.tunnel.keyName)
        let names = others.map { fixture.repository.record(id: $0.id)?.configuration.tunnel.keyName }
        #expect(names == [key, key, "Mine", key, key, nil, nil, nil])
        let message = try #require(model.banner?.message)
        #expect(message.contains("Another Account") && !message.contains("No SSH") && !message.contains("Elsewhere"))
    }

    /// SSH was only slow to answer, or it is Omarchy 4.0.0, which leaves passwords on.
    @Test func nothingIsPassedOnWhilePasswordsStillWork() async throws {
        let (model, fixture, connector) = try await offeredSSH { fixture in
            fixture.repository.save(ComputerConfiguration(name: "Same Account", host: fixture.computer.host, username: fixture.computer.username), now: Date())
        }
        defer { model.disconnect() }
        try await enterCommand(model)
        connector.server.failure = nil
        let scripted = ScriptedHyprland()
        connector.server.shell = { $0.contains("PasswordAuthentication") ? Data() : scripted.run($0) }
        model.connectAfterSSHStartup()
        try await trust(model)
        try await settle()
        #expect(model.showsWindows && model.banner == nil)
        #expect(fixture.repository.records().map(\.configuration).allSatisfy { $0.id == fixture.computer.id || $0.tunnel.keyName == nil })
    }

    @Test func theOfferEndsWithTheSession() async throws {
        let (model, fixture, _) = try await offeredSSH()
        defer { model.disconnect() }
        try await enterCommand(model)
        #expect(model.sshStartup != nil)
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { model.sshStartup == nil }
    }

    /// Gives up on a command soon where one hangs, and hurries a few other waits.
    private struct HastyClock: AppClock {
        var hangs: @Sendable () -> Bool = { false }
        var now: Date { Date() }
        var uptime: Double { ProcessInfo.processInfo.systemUptime }
        func sleep(for duration: Duration) async throws {
            if await duration == HyprlandDesk.patience {
                while !hangs() { try await Task.sleep(for: .milliseconds(5)) }
                return try await TurnClock().sleep(for: .milliseconds(30))
            }
            let hurries = await [HyprlandDesk.interval, SessionModel.setupDelay, SessionModel.terminalDelay].contains(duration)
            try await TurnClock().sleep(for: hurries ? .milliseconds(10) : duration)
        }
    }

    /// A desktop that hangs says nothing about the connection, unless that may have ended unnoticed.
    /// Even then a file on its way goes first.
    @Test func aConnectionThatOnlyWentQuietIsReplacedAfterTheAppWasAwayAndNotUnderATransfer() async throws {
        let hangs = Mutex(false)
        let scripted = ScriptedHyprland()
        let files = HeldFiles()
        var (fixture, connector) = try Self.withSSH {
            $0.files = files
            $0.shell = { command in
                while hangs.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }
                return scripted.run(command)
            }
        }
        fixture.clock = HastyClock { hangs.withLock { $0 } }
        let model = try await docked(fixture)
        defer { model.disconnect() }
        model.desk.beginWatching()
        defer { model.desk.endWatching() }
        model.setShowsWindows(true)
        try await trust(model)

        hangs.withLock { $0 = true }
        try await waitUntil { model.desk.state == nil }
        try await settle()
        #expect(model.files.isSignedIn && connector.logins.count == 1)

        let file = FileManager.default.temporaryDirectory.appending(path: "strip-\(UUID().uuidString).txt")
        try Data("x".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        _ = model.transfers.upload(file)
        try await waitUntil { files.isBusy }
        model.sceneDidResignActive()
        model.sceneDidEnterBackground()
        model.sceneWillEnterForeground()
        model.sceneWillEnterForeground()
        model.sceneDidBecomeActive()
        try await settle()
        #expect(model.files.isSignedIn && connector.handles[0].isClosed == false)

        files.finish()
        try await waitUntil(timeout: .seconds(10)) { connector.handles[0].isClosed }
        hangs.withLock { $0 = false }
        try await waitUntil { model.desk.state != nil }
        #expect(connector.logins.count == 2)
    }

    @Test func aChangeOfTheBackEndsFileTransferLeavesTheWindowsAlone() async throws {
        let (fixture, _) = try Self.withSSH()
        let model = try await docked(fixture)
        defer { model.disconnect() }
        model.setShowsWindows(true)
        try await trust(model)
        model.files.setBuiltIn(nil)
        #expect(model.desk.state != nil)
    }

    @Test func aFailedSignInSaysWhy() async throws {
        let (fixture, _) = try Self.withSSH { $0.failure = .failed("The server hung up.") }
        let model = try await docked(fixture)
        defer { model.disconnect() }
        model.setShowsWindows(true)
        try await waitUntil { model.banner != nil }
        #expect(!model.showsWindows && model.offersWindows && model.windowSetup == nil)
        #expect(model.banner?.message == "The server hung up.")
    }
}

@Suite struct WorkspaceMapLayoutTests {
    private let size = ViewSize(width: 653, height: 196)

    @Test(arguments: [11, 13, 17])
    func emptyCardsDoNotCrowdOutWindowsInASidePanel(count: Int) {
        let size = ViewSize(width: 294, height: 150)
        let layout = WorkspaceMapLayout(workspaces: Array(1...count), current: 6, empty: [1, 2, 3, 4, 5], in: size)
        #expect(layout.cards[5].frame.width >= layout.cards[0].frame.width)
        for card in layout.cards {
            #expect(card.frame.width > 0 && card.frame.maxX <= size.width + 0.01)
            #expect(layout.workspace(at: card.frame.center) == card.workspace)
        }
    }

    /// A window can be dragged to any card, so all of them are in view, apart and inside the map.
    @Test(arguments: [1...1, 1...5, 1...6, 1...7, 1...10, 1...13]) func everyCardIsInView(workspaces: ClosedRange<Int>) {
        let layout = WorkspaceMapLayout(workspaces: Array(workspaces), current: workspaces.upperBound, in: size)
        #expect(layout.cards.map(\.workspace) == Array(workspaces))
        for card in layout.cards {
            #expect(card.frame.minX >= 0 && card.frame.maxX <= size.width + 0.01 && card.frame.minY >= 0 && card.frame.maxY <= size.height + 0.01)
            #expect(layout.workspace(at: card.frame.center) == card.workspace)
        }
        #expect(Set(layout.cards.map(\.frame.minY)).count == (workspaces.count > 6 ? 2 : 1))
    }

    @Test func theCurrentWorkspaceIsTheWidestAndGapsAreNobodys() {
        let layout = WorkspaceMapLayout(workspaces: [1, 2, 3, 4, 5], current: 2, in: size)
        #expect(layout.cards.max { $0.frame.width < $1.frame.width }?.workspace == 2)
        #expect(layout.workspace(at: ViewPoint(x: layout.cards[0].frame.maxX + 4, y: 50)) == nil)
        #expect(layout.workspace(at: ViewPoint(x: 50, y: 300)) == nil)
        #expect(WorkspaceMapLayout(workspaces: [1], current: nil, in: ViewSize(width: 0, height: 0)).cards.isEmpty)
    }

    /// A phone's width has room for names only in two rows.
    @Test func aNarrowDeckHasTwoRowsOfCards() {
        let five = WorkspaceMapLayout(workspaces: [1, 2, 3, 4, 5], current: 2, in: ViewSize(width: 386, height: 200))
        #expect(five.cards.filter { $0.frame.minY == 0 }.map(\.workspace) == [1, 2, 3])
        #expect(five.cards.allSatisfy { $0.frame.width >= 74 && $0.frame.maxX <= 386.01 })
        // The current one is wider only by what the others can spare.
        let ten = WorkspaceMapLayout(workspaces: Array(1...10), current: 2, in: ViewSize(width: 386, height: 200))
        #expect(ten.cards.map { $0.frame.width.rounded() } == [64, 98, 64, 64, 64, 71, 71, 71, 71, 71])
        #expect(ten.cards.map(\.workspace) == Array(1...10))
        // Empty ones make way, but can still be dropped on.
        let some = WorkspaceMapLayout(workspaces: Array(1...10), current: 1, empty: [4, 5, 6, 7, 8, 9, 10], in: ViewSize(width: 386, height: 200))
        #expect(some.cards.map { $0.frame.width.rounded() } == [180, 95, 95, 48, 48, 48, 48, 48, 48, 48])
        #expect(some.cards.map(\.frame.height) == [148, 148, 148, 44, 44, 44, 44, 44, 44, 44])
        #expect(some.cards.allSatisfy { $0.frame.maxX <= 386.01 })
    }

    @Test func aNarrowMapGivesTheCurrentWorkspaceWhatTheOthersCanSpare() {
        // Beside the desktop.
        let layout = WorkspaceMapLayout(workspaces: Array(1...10), current: 1, empty: [6, 7, 8, 9, 10], in: ViewSize(width: 366, height: 150))
        let widths = layout.cards.prefix(5).map(\.frame.width)
        #expect(widths.dropFirst().allSatisfy { abs($0 - 64) < 0.01 } && abs(widths[0] - 78) < 0.01)
        #expect(abs((layout.cards[4].frame.x + widths[4]) - 366) < 0.01)
    }

    /// The map on every iPhone held upright and on its side, on an iPad and a Duo in a panel, beside the desktop and in Full View.
    private static let maps = [
        ViewSize(width: 304, height: 166), ViewSize(width: 359, height: 217), ViewSize(width: 359, height: 166), ViewSize(width: 377, height: 173), ViewSize(width: 386, height: 179),
        ViewSize(width: 414, height: 190), ViewSize(width: 424, height: 196), ViewSize(width: 284, height: 166), ViewSize(width: 294, height: 214),
        ViewSize(width: 366, height: 200), ViewSize(width: 653, height: 196), ViewSize(width: 740, height: 214), ViewSize(width: 1016, height: 214), ViewSize(width: 1360, height: 214),
    ]
    private struct Use: Sendable, CustomTestStringConvertible {
        var count: Int
        var filled: Set<Int>
        var current: Int
        var testDescription: String { "\(count): \(filled.sorted()), on \(current)" }
        var workspaces: [Int] { Set(1...count).union(filled).union([current]).sorted() }
        var empty: Set<Int> { Set(workspaces).subtracting(filled) }
    }
    private static let uses = [5, 10].flatMap { count in [
        Use(count: count, filled: [1, 2, 3], current: 1), Use(count: count, filled: [1, 2, 3], current: 5), Use(count: count, filled: [count - 1, count], current: count),
        Use(count: count, filled: [1, 4, 7], current: 4), Use(count: count, filled: [1], current: 1), Use(count: count, filled: [2], current: 4),
        Use(count: count, filled: Set(1...count), current: 2), Use(count: count, filled: [], current: 1),
    ] }

    @Test(arguments: maps, uses)
    private func theWorkspacesWithWindowsHaveTheRoom(size: ViewSize, use: Use) {
        let numbers = use.workspaces, small = use.filled.isEmpty ? [] : use.empty.subtracting([use.current])
        let cards = WorkspaceMapLayout(workspaces: numbers, current: use.current, empty: use.empty, in: size).cards
        #expect(cards.map(\.workspace) == numbers)
        for (card, next) in zip(cards, cards.dropFirst()) {
            // Left to right and row by row, apart from each other.
            #expect(next.frame.y == card.frame.y ? next.frame.x >= card.frame.maxX + 2 : next.frame.y >= card.frame.maxY + 7.99 && next.frame.x == 0)
        }
        for card in cards {
            #expect(card.frame.width >= 43.99 && card.frame.height >= 43.99, "\(card)")
            #expect(card.frame.x >= 0 && card.frame.maxX <= size.width + 0.01 && card.frame.maxY <= size.height + 0.01, "\(card)")
            if small.contains(card.workspace) { #expect(min(card.frame.width, card.frame.height) <= 44.01, "\(card)") }
        }
        let rows = Dictionary(grouping: cards, by: \.frame.y).values
        #expect(rows.count <= 2 && rows.allSatisfy { Set($0.map(\.frame.height)).count == 1 })
        for row in rows where row.allSatisfy({ small.contains($0.workspace) }) { #expect(row[0].frame.height == 44) }
        if use.filled.contains(use.current), let current = cards.first(where: { $0.workspace == use.current }) {
            #expect(rows.first { $0.contains(current) }?.allSatisfy { $0.frame.width <= current.frame.width + 0.01 } == true)
        }
        if small.isEmpty, numbers.count == 5 || numbers.count == 10 {
            #expect(Set(cards.map { ($0.frame.height * 100).rounded() }).count == 1)
            #expect(rows.count == 1 || rows.allSatisfy { $0.count >= numbers.count / 2 })
        }
    }

    /// Full View on an iPhone held upright: two in a row, as large as each other whichever is current, over a low row of the
    /// empty ones. Selecting one moves no card.
    @Test(arguments: [1, 2, 3, 5]) func aTallMapHasRowsInPlaceOfNarrowCards(current: Int) {
        let size = ViewSize(width: 386, height: 620)
        let cards = WorkspaceMapLayout(workspaces: Array(1...5), current: current, empty: [5], in: size).cards
        #expect(cards.map(\.workspace) == [1, 2, 3, 4, 5] && cards.map(\.frame.y) == [0, 0, 288, 288, 576])
        #expect(cards.prefix(4).allSatisfy { $0.frame.width == 189 && $0.frame.height == 280 })
        #expect(cards[4].frame == ViewRect(x: 0, y: 576, width: 386, height: 44))
    }

    private static let tallMaps = [ViewSize(width: 304, height: 420), ViewSize(width: 359, height: 520), ViewSize(width: 386, height: 620), ViewSize(width: 424, height: 700), ViewSize(width: 366, height: 500)]

    /// Empty ones between the others, also the current one: all in order, apart, in view and reached by a dragged window.
    @Test(arguments: tallMaps, uses + [
        Use(count: 5, filled: [1, 3, 5], current: 2), Use(count: 5, filled: [1, 3, 5], current: 3), Use(count: 5, filled: [1, 2], current: 5),
        Use(count: 10, filled: [1, 2, 3, 8], current: 7), Use(count: 13, filled: Set(1...13), current: 9), Use(count: 10, filled: [2, 5, 6, 9], current: 2),
    ])
    private func everyWorkspaceOfATallMapIsInOrderAndReached(size: ViewSize, use: Use) {
        let layout = WorkspaceMapLayout(workspaces: use.workspaces, current: use.current, empty: use.empty, in: size), cards = layout.cards
        #expect(cards.map(\.workspace) == use.workspaces)
        for (card, next) in zip(cards, cards.dropFirst()) {
            #expect(next.frame.y == card.frame.y ? next.frame.x >= card.frame.maxX + 2 : next.frame.y >= card.frame.maxY + 7.99 && next.frame.x == 0)
        }
        // Thirteen with windows don't fit in such rows on the smallest: there they are as narrow as on any other map.
        let least = size.width < 320 && use.filled.count == 13 ? 36 : 43.99
        for card in cards {
            #expect(min(card.frame.width, card.frame.height) >= least && card.frame.maxX <= size.width + 0.01 && card.frame.maxY <= size.height + 0.01, "\(card)")
            for point in [card.frame.center, ViewPoint(x: card.frame.minX + 1, y: card.frame.minY + 1), ViewPoint(x: card.frame.maxX - 1, y: card.frame.maxY - 1)] {
                #expect(layout.dropTarget(at: point) == card.workspace)
            }
            // Room for the button for the windows put away.
            if card.workspace == use.current { #expect(card.frame.width >= 80 || card.frame.height >= 65, "\(card)") }
        }
    }

    /// Even when a panel grows taller than it is wide, only Full View can add rows.
    @Test func onlyATallMapHasThoseRows() {
        func rows(_ size: ViewSize) -> Int { Set(WorkspaceMapLayout(workspaces: Array(1...5), current: 1, empty: [5], in: size).cards.map(\.frame.y)).count }
        for deck in stride(from: 0.0, through: 1500, by: 0.5) {
            #expect((WorkspaceMapLayout.workspacesHeight(inDeckOf: deck) ?? 0) <= WorkspaceMapLayout.highestInADeck)
        }
        for height in [235.0, 236, 387, 620] {
            let cards = WorkspaceMapLayout(workspaces: Array(1...5), current: 1, empty: [5],
                                           in: ViewSize(width: 386, height: height), inDeck: true).cards
            #expect(Set(cards.map(\.frame.y)).count == 2)
        }
        #expect(rows(ViewSize(width: 200, height: 235)) == 2)
        #expect(Self.maps.allSatisfy { $0.width > $0.height && rows($0) <= 2 })
        #expect(rows(ViewSize(width: 386, height: 386)) == 2 && rows(ViewSize(width: 386, height: 620)) == 3)
    }

    /// Two windows above each other, both by name, on an iPhone 17 Pro.
    @Test func aWorkspaceAboveEmptyOnesShowsBothItsWindows() {
        let cards = WorkspaceMapLayout(workspaces: Array(1...5), current: 1, empty: [4, 5], in: ViewSize(width: 386, height: 179)).cards
        let tiles = WorkspaceMapLayout.tiles(for: 2, in: cards[1].frame.size, isCurrent: false)
        #expect(tiles.frames.count == 2 && tiles.more == nil && tiles.frames.allSatisfy { $0.width >= 64 && $0.height >= 44 - 0.01 })
    }

    /// For a little more room no workspace goes to the other row.
    @Test func theRowsBreakWhereTheWorkspacesWithWindowsGetClearlyMore() {
        func first(_ filled: Set<Int>, of count: Int) -> Int {
            let cards = WorkspaceMapLayout(workspaces: Array(1...count), current: filled.min(), empty: Set(1...count).subtracting(filled), in: ViewSize(width: 386, height: 179)).cards
            return cards.count { $0.frame.y == 0 }
        }
        #expect(first([1, 2, 3], of: 10) == 3 && first([8, 9, 10], of: 10) == 7)
        #expect([[1], [1, 2], [1, 2, 3], [1, 2, 3, 5], [3, 4, 5], [1, 4]].allSatisfy { first($0, of: 5) == 3 })
        #expect(first(Set(1...10), of: 10) == 5)
    }

    @Test func anEmptyWorkspaceIsReachedFromAroundIt() {
        let layout = WorkspaceMapLayout(workspaces: Array(1...10), current: 1, empty: Set(4...10), in: ViewSize(width: 386, height: 179))
        let small = layout.cards[5].frame, large = layout.cards[0].frame
        #expect(layout.dropTarget(at: ViewPoint(x: small.center.x, y: small.minY - 3)) == 6 && layout.dropTarget(at: ViewPoint(x: small.maxX + 3, y: small.center.y)) == 6)
        #expect(layout.dropTarget(at: ViewPoint(x: large.maxX + 3, y: 20)) == nil && layout.dropTarget(at: large.center) == 1)
    }

    /// Ten in use leave the current card as narrow as the others: a closed iPhone Duo, a panel beside the
    /// desktop, and the same on a taller screen.
    @Test(arguments: [ViewSize(width: 366, height: 150), ViewSize(width: 294, height: 150), ViewSize(width: 294, height: 214)], [0, 1, 3])
    func theButtonForWindowsPutAwayLeavesRoomForTheNumberAndAWindow(size: ViewSize, windows: Int) {
        let layout = WorkspaceMapLayout(workspaces: Array(1...10), current: 10, in: size)
        var card = ViewSize(width: layout.cards[9].frame.width, height: layout.cards[9].frame.height)
        let place = WorkspaceMapLayout.awayPlace(in: card, windows: windows)
        #expect(place == (windows == 0 || size.height > 150 ? .bottom : .tightHeader))
        if place == .bottom { card.height -= WorkspaceMapLayout.headerHeight }
        let tiles = WorkspaceMapLayout.tiles(for: windows, in: card, isCurrent: true, headerReserve: place == .bottom ? 0 : card.width)
        #expect(tiles.frames.count + (tiles.more == nil ? 0 : 1) == min(windows, tiles.frames.isEmpty ? 1 : 2))
        #expect((tiles.frames + [tiles.more].compactMap(\.self)).allSatisfy { $0.height >= 30 })
        #expect(card.width - WorkspaceMapLayout.tightNumberWidth >= 25)
        #expect(WorkspaceMapLayout.awayPlace(in: ViewSize(width: 80, height: 71), windows: 1) == .header)
    }

    @Test func aCardWithRoomForOneWindowShowsItAndCountsTheRestInItsHeader() {
        let card = ViewSize(width: 71, height: 94)
        let tiles = WorkspaceMapLayout.tiles(for: 3, in: card, isCurrent: false)
        #expect(tiles.frames.count == 1 && tiles.more == ViewRect(x: 36, y: 0, width: 35, height: 30))
        #expect(WorkspaceMapLayout.tiles(for: 1, in: card, isCurrent: false).more == nil)
        // With no room there, the count has the window's place.
        let crowded = WorkspaceMapLayout.tiles(for: 3, in: card, isCurrent: true, headerReserve: 44)
        #expect(crowded.frames.isEmpty && crowded.more?.y == 30)
    }

    /// The button for more windows matters more than the sign of the layout.
    @Test func theLayoutsSignTakesNoRoomFromTheOtherWindows() {
        #expect(WorkspaceMapLayout.hasRoomForLayout(in: 68, windows: 1) && !WorkspaceMapLayout.hasRoomForLayout(in: 68, windows: 2))
        #expect(!WorkspaceMapLayout.hasRoomForLayout(in: 44, windows: 0))
        let card = ViewSize(width: 78, height: 90), start = WorkspaceMapLayout.numberWidth + WorkspaceMapLayout.layoutWidth
        #expect(WorkspaceMapLayout.hasRoomForLayout(in: card.width, windows: 9))
        #expect(WorkspaceMapLayout.tiles(for: 9, in: ViewSize(width: 78, height: 60), isCurrent: false, numberWidth: start).more?.x == start)
    }

    @Test func theMapNeedsRoomForItsButtonsAndATrackpad() {
        #expect(WorkspaceMapLayout.cardsHeight(inDeckOf: 301) == nil)
        #expect(WorkspaceMapLayout.cardsHeight(inDeckOf: 302) == 150)
        #expect(WorkspaceMapLayout.cardsHeight(inDeckOf: 900) == 214)
    }

    @Test func theWorkspacesHaveTheirPageToThemselvesWhereATrackpadWouldBeTooSmall() {
        func pad(_ deck: Double) -> Double? {
            WorkspaceMapLayout.workspacesHeight(inDeckOf: deck).flatMap { cards in
                DeckLayout(in: ViewSize(width: 386, height: deck), mapHeight: cards + WorkspaceMapLayout.rowSpacing + WorkspaceMapLayout.actionsHeight).trackpadRegions.first?.height
            }
        }
        #expect(WorkspaceMapLayout.workspacesHeight(inDeckOf: 215) == nil)
        #expect(WorkspaceMapLayout.workspacesHeight(inDeckOf: 216) == 166 && pad(216) == nil)
        #expect(WorkspaceMapLayout.workspacesHeight(inDeckOf: 285) == 235 && pad(285) == nil)
        #expect(WorkspaceMapLayout.workspacesHeight(inDeckOf: 286) == 166 && pad(286) == 64)
        #expect(WorkspaceMapLayout.workspacesHeight(inDeckOf: 333) == 197 && pad(333) == 80)
        #expect(WorkspaceMapLayout.workspacesHeight(inDeckOf: 900) == 214)
        // What a panel is taller than that is for the one of them that is at the bottom.
        for spare in [0.0, 27, 70, 120] {
            for deck in [216.0, 277, 285] {
                let cards = WorkspaceMapLayout.workspacesHeight(inDeckOf: deck, spare: spare) ?? 0
                #expect(cards == deck - 50 + spare)
                #expect(DeckLayout(in: ViewSize(width: 386, height: deck + spare), mapHeight: cards + 50).trackpadRegions.isEmpty)
            }
            #expect(WorkspaceMapLayout.workspacesHeight(inDeckOf: 286, spare: spare) == 166)
            #expect(WorkspaceMapLayout.workspacesHeight(inDeckOf: 215, spare: spare) == nil)
        }
    }

    /// Beside each other where one above the other doesn't fit, before any is only counted.
    @Test func aWideCardShowsItsWindowsThoughItIsNotTheCurrentOne() {
        let low = ViewSize(width: 160, height: 80)
        let two = WorkspaceMapLayout.tiles(for: 2, in: low, isCurrent: false)
        #expect(two.more == nil && two.frames.count == 2 && two.frames[0].y == two.frames[1].y)
        #expect(two.frames[0].maxX <= two.frames[1].minX && two.frames.allSatisfy { $0.width >= 64 && $0.maxX <= 155.01 })
        let three = WorkspaceMapLayout.tiles(for: 3, in: low, isCurrent: false)
        #expect(three.frames.count == 1 && three.more?.y == three.frames[0].y)
        // With room for two rows, two stay above each other.
        let high = ViewSize(width: 160, height: 120)
        #expect(Set(WorkspaceMapLayout.tiles(for: 2, in: high, isCurrent: false).frames.map(\.x)).count == 1)
        let four = WorkspaceMapLayout.tiles(for: 4, in: high, isCurrent: false)
        #expect(four.more == nil && four.frames.count == 4)
    }

    @Test func windowsThatDoNotFitAreBehindTheLastPlace() {
        let card = ViewSize(width: 105, height: 196)
        let few = WorkspaceMapLayout.tiles(for: 3, in: card, isCurrent: false)
        #expect(few.frames.count == 3 && few.more == nil && Set(few.frames.map(\.x)).count == 1)
        let many = WorkspaceMapLayout.tiles(for: 9, in: card, isCurrent: false)
        #expect(many.frames.count == 3 && many.more != nil)
        let current = WorkspaceMapLayout.tiles(for: 2, in: ViewSize(width: 200, height: 196), isCurrent: true)
        #expect(Set(current.frames.map(\.y)).count == 1)
        #expect(WorkspaceMapLayout.tiles(for: 0, in: card, isCurrent: true).frames.isEmpty)
        for frame in few.frames + many.frames + [many.more].compactMap({ $0 }) + current.frames {
            #expect(frame.width >= 32 && frame.height >= 32 && frame.maxY <= 196)
        }
    }
}
