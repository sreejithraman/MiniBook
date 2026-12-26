// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopSimulated
import RemoteDesktopTransport
import Synchronization
import Testing
@testable import MiniBookKit

@Suite struct HyprlandIconsTests {
    /// The script is one single-quoted argument, so nothing in it may end the quotes.
    @Test func iconsAreAskedForInOneArgumentAndOnlyByHarmlessNames() {
        let web = "chrome-mail.example.com__me@example.com-Default"
        let line = HyprlandIcons.commandLine(["foot", "1Password", web, "a$(reboot)", "it's", "-n", "..", "two words", "a\nb", "é", ""])
        #expect(line.hasPrefix("exec timeout 6 sh -c '") && line.hasSuffix("'") && line.count { $0 == "'" } == 2)
        #expect(line.contains("for class in foot 1Password \(web); do"))
        #expect(!HyprlandIcons.isClass(String(repeating: "a", count: 256)))
    }

    #if os(macOS)
    /// A home folder with apps in it, and stand-ins for the tools that draw, which note what they were given.
    private struct Desktop: ~Copyable {
        let home = FileManager.default.temporaryDirectory.appending(path: "omarchy icons \(UUID().uuidString)")
        var share: URL { home.appending(path: ".local/share") }
        static let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + Data("small".utf8)

        init(draws: Bool = true) throws {
            for folder in ["bin", ".local/share/applications", ".local/share/icons/hicolor/128x128/apps", ".local/share/icons/hicolor/scalable/apps"] {
                try FileManager.default.createDirectory(at: home.appending(path: folder), withIntermediateDirectories: true)
            }
            // Not on every Mac.
            try install("timeout", "shift; exec \"$@\"")
            guard draws else { return }
            for tool in ["magick", "rsvg-convert"] {
                try install(tool, #"echo "\#(tool) $*" >> "$HOME/drawn"; cat > /dev/null; printf "\211PNG\#(tool)""#)
            }
        }

        deinit { try? FileManager.default.removeItem(at: home) }

        func install(_ name: String, _ script: String) throws {
            let file = home.appending(path: "bin/\(name)")
            try Data("#!/bin/sh\n\(script)\n".utf8).write(to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }

        func app(_ file: String, _ lines: String...) throws {
            try Data((["[Desktop Entry]"] + lines).joined(separator: "\n").utf8).write(to: share.appending(path: "applications/\(file).desktop"))
        }

        func icon(_ name: String, _ contents: Data = Self.png) throws {
            try contents.write(to: share.appending(path: "icons/hicolor/\(name.hasSuffix(".svg") ? "scalable" : "128x128")/apps/\(name)"))
        }

        /// What was printed for each class.
        func icons(of classes: [String], in shell: String = "/bin/sh") throws -> [String: String] {
            let process = Process(), output = Pipe()
            process.executableURL = URL(filePath: shell)
            process.arguments = ["-c", HyprlandIcons.commandLine(classes)]
            process.environment = ["HOME": home.path, "PATH": "\(home.path)/bin:/usr/bin:/bin"]
            process.standardOutput = output
            try process.run()
            let data = try output.fileHandleForReading.readToEnd() ?? Data()
            process.waitUntilExit()
            return String(decoding: data, as: UTF8.self).split(separator: "\n").reduce(into: [:]) { result, line in
                let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
                result[String(parts[0])] = Data(base64Encoded: String(parts[1])).map { String(decoding: $0.dropFirst(4), as: UTF8.self) }
            }
        }

        var drawn: [Substring] { ((try? String(contentsOf: home.appending(path: "drawn"), encoding: .utf8)) ?? "").split(separator: "\n") }
    }

    private static let raw = "\r\n\u{1A}\nsmall"

    @Test(arguments: ["/bin/sh", "/bin/zsh"]) func anIconIsFoundAsTheLauncherFindsIt(shell: String) throws {
        let desktop = try Desktop()
        try desktop.app("foot", "Icon=foot")
        try desktop.icon("foot.svg")
        try desktop.app("signal-desktop", "StartupWMClass=Signal", "Icon=signal-desktop")
        try desktop.icon("signal-desktop.png")
        let web = desktop.home.appending(path: "Mail logo.png")
        try Desktop.png.write(to: web)
        try desktop.app("Mail", "Exec=launch https://mail.example.com/", "Icon=\(web.path)")
        try desktop.icon("obsidian.png")
        #expect(try desktop.icons(of: ["foot", "signal", "chrome-mail.example.com__-Default", "Obsidian", "nothing"], in: shell)
            == ["foot": "rsvg-convert", "signal": "magick", "chrome-mail.example.com__-Default": "magick", "Obsidian": "magick"])
        // The tools read what they are given, and never a file by its name.
        #expect(desktop.drawn.count == 4 && desktop.drawn.allSatisfy { !$0.contains("/") })
    }

    @Test func withoutTheToolsASmallPictureIsSentAsItIs() throws {
        let desktop = try Desktop(draws: false)
        try desktop.icon("small.png")
        try desktop.icon("large.png", Desktop.png + Data(count: 60_000))
        try desktop.icon("drawing.svg", Data("<svg/>".utf8))
        // Omarchy has its themes' drawings in the home folder, which comes first.
        try desktop.icon("both.svg", Data("<svg/>".utf8))
        let pixmaps = desktop.share.appending(path: "pixmaps")
        try FileManager.default.createDirectory(at: pixmaps, withIntermediateDirectories: true)
        try Desktop.png.write(to: pixmaps.appending(path: "both.png"))
        #expect(try desktop.icons(of: ["small", "large", "drawing", "both"]) == ["small": Self.raw, "both": Self.raw])
        // Or where one of them fails, or has too much to say.
        try desktop.install("magick", "exit 1")
        try desktop.install("rsvg-convert", "head -c 70000 /dev/zero")
        #expect(try desktop.icons(of: ["small", "large", "drawing"]) == ["small": Self.raw])
    }

    /// Any program can put a file where the apps are.
    @Test func onlyAPictureOfAReasonableSizeIsRead() throws {
        let desktop = try Desktop(), files = FileManager.default
        let secret = desktop.home.appending(path: "secret"), huge = desktop.home.appending(path: "huge.png"), pipe = desktop.home.appending(path: "pipe")
        try Data("secret".utf8).write(to: secret)
        try Desktop.png.write(to: huge)
        let handle = try FileHandle(forWritingTo: huge)
        try handle.truncate(atOffset: 3_000_000_000)
        try handle.close()
        #expect(mkfifo(pipe.path, 0o600) == 0 && mkfifo(desktop.share.appending(path: "applications/pipe.desktop").path, 0o600) == 0)
        for (name, icon) in ["secret": secret.path, "huge": huge.path, "pipe2": pipe.path, "device": "/dev/zero", "folder": desktop.home.path,
                             "above": "../../../../../../huge", "option": "-version", "command": "$(touch $HOME/ran)`touch $HOME/ran`"] {
            try desktop.app(name, "Icon=\(icon)")
        }
        let icons = desktop.share.appending(path: "icons/hicolor/128x128/apps")
        try files.createSymbolicLink(at: icons.appending(path: "linked-secret.png"), withDestinationURL: secret)
        try files.createSymbolicLink(at: icons.appending(path: "loop.png"), withDestinationURL: icons.appending(path: "loop.png"))
        try files.createSymbolicLink(at: icons.appending(path: "linked.png"), withDestinationURL: icons.appending(path: "real.png"))
        try desktop.icon("real.png")
        #expect(try desktop.icons(of: ["secret", "huge", "pipe", "pipe2", "device", "folder", "above", "option", "command", "linked-secret", "loop", "linked"]) == ["linked": "magick"])
        #expect(desktop.drawn.count == 1 && !files.fileExists(atPath: desktop.home.appending(path: "ran").path))
    }
    #endif
}

@MainActor
@Suite(.timeLimit(.minutes(10))) struct HyprlandDeskIconTests {
    private struct Shell: SSHSessionHandle {
        var server = Endpoint(host: "omarchy", port: 22)
        var answer: @Sendable (String) async throws -> Data
        func makeTunnel(to peer: Endpoint, hostFromServer: String) -> any TransportProvider { SimulatedTransport(peer: peer, isTunnelled: true) }
        func makeFileTransfer() -> any FileTransfer { fatalError("not used") }
        func run(_ command: String) async throws -> Data { try await answer(command) }
        func close() async {}
    }

    @Test func eachIconIsAskedForOnce() async throws {
        let scripted = ScriptedHyprland(), asked = Mutex<[String]>([])
        let desk = HyprlandDesk(clock: TurnClock())
        desk.connect(Shell { command in
            if HyprlandIcons.isRequest(command) { asked.withLock { $0.append(command) } }
            return scripted.run(command)
        })
        #expect(await desk.look())
        try await waitUntil { desk.icons["spotify"] != nil }
        #expect(desk.icons["chromium"] != nil && desk.icons["foot"] == nil)
        #expect(await desk.look())
        try await settle()
        #expect(asked.withLock { $0.count } == 1)
    }

    /// The windows are looked at and changed while the desktop is still at its icons.
    @Test func slowIconsHoldUpNothing() async throws {
        let scripted = ScriptedHyprland(), isAsking = Mutex(false)
        let desk = HyprlandDesk(clock: StillClock())
        desk.connect(Shell { command in
            guard HyprlandIcons.isRequest(command) else { return scripted.run(command) }
            isAsking.withLock { $0 = true }
            try await Task.sleep(for: .seconds(3600))
            return Data()
        })
        #expect(await desk.look())
        try await waitUntil { isAsking.withLock { $0 } }
        desk.focus(workspace: 2)
        try await waitUntil { desk.state?.focusedWindow == "0xb1" }
        #expect(await desk.look())
    }

    @Test func aRequestThatFailsIsMadeAgainAFewTimes() async throws {
        let scripted = ScriptedHyprland(), asked = Mutex(0)
        let desk = HyprlandDesk(clock: StillClock())
        desk.connect(Shell { command in
            guard HyprlandIcons.isRequest(command) else { return scripted.run(command) }
            asked.withLock { $0 += 1 }
            throw TransportError.timedOut
        })
        for attempt in 1...3 {
            #expect(await desk.look())
            try await waitUntil { asked.withLock { $0 } == attempt }
            try await settle()
        }
        #expect(await desk.look())
        try await settle()
        #expect(asked.withLock { $0 } == 3 && desk.icons.isEmpty && desk.state != nil)
    }
}
