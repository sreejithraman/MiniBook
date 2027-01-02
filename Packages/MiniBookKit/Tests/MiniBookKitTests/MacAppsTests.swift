// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopInteraction
import RemoteDesktopSimulated
import RemoteDesktopTransport
import Synchronization
import Testing
@testable import TailRemoteBackend
@testable import MiniBookKit

@Suite struct MacConsoleTests {
    /// The keys of a session that macOS 27.3 listed, changed by `changes`.
    private static func session(_ changes: [String: Any?] = [:]) -> [String: Any] {
        var session: [String: Any] = [
            "kCGSSessionOnConsoleKey": true, "kCGSessionLoginDoneKey": true, "kCGSSessionUserIDKey": 501,
            "kCGSSessionUserNameKey": "demo", "kCGSessionLongUserNameKey": "Demo Person",
        ]
        for (key, value) in changes { session[key] = value }
        return session
    }

    private static func lock(_ sessions: [[String: Any]], for user: String = "demo") throws -> ScreenLock? {
        MacConsole.lock(for: user, from: try PropertyListSerialization.data(fromPropertyList: sessions, format: .xml, options: 0))
    }

    @Test func aLockedSessionOnTheScreenIsLocked() throws {
        let locked = Self.session(["CGSSessionScreenIsLocked": true])
        #expect(try Self.lock([locked]) == .locked)
        #expect(try Self.lock([locked], for: "Demo") == .locked)
        #expect(try Self.lock([Self.session()]) == .unlocked)
        #expect(try Self.lock([Self.session(["CGSSessionScreenIsLocked": false])]) == .unlocked)
        #expect(try Self.lock([Self.session(["CGSSessionScreenIsLocked": true, "kCGSSessionSecureInputPID": 168])]) == .asking)
        #expect(try Self.lock([Self.session(["kCGSSessionSecureInputPID": 501])]) == .field, "of an app")
        #expect(try Self.lock([locked], for: "demo person") == .locked, "the full name signs in too")
        let away = Self.session(["kCGSSessionUserNameKey": "someone", "kCGSSessionOnConsoleKey": false])
        #expect(try Self.lock([away, locked]) == .locked)
    }

    /// Another account's full name can be this one's name, or its full name.
    @Test func aFullNameIsNotEnoughWhereTheAccountCounts() throws {
        func lock(_ user: String) throws -> ScreenLock? {
            let session = Self.session(["CGSSessionScreenIsLocked": true, "kCGSSessionSecureInputPID": 168, "kCGSSessionUserNameKey": "someone", "kCGSessionLongUserNameKey": "demo"])
            return MacConsole.lock(for: user, byAccountName: true, from: try PropertyListSerialization.data(fromPropertyList: [session], format: .xml, options: 0))
        }
        #expect(try lock("demo") == nil && lock("Someone") == .asking && lock("other") == .elsewhere)
    }

    @Test func anotherSessionOnTheScreenIsElsewhere() throws {
        let locked = Self.session(["CGSSessionScreenIsLocked": true])
        #expect(try Self.lock([locked], for: "someone") == .elsewhere)
        #expect(try Self.lock([Self.session(["CGSSessionScreenIsLocked": true, "kCGSessionLoginDoneKey": false])]) == .elsewhere)
        // Somebody else's session is on the screen, and this user's is locked behind it.
        let other = Self.session(["kCGSSessionUserNameKey": "someone", "kCGSessionLongUserNameKey": "Someone"])
        #expect(try Self.lock([other, Self.session(["CGSSessionScreenIsLocked": true, "kCGSSessionOnConsoleKey": false])]) == .elsewhere)
    }

    /// Of this user's own session.
    @Test func theProcessWithThePasswordFieldIsKnown() throws {
        func field(_ sessions: [[String: Any]]) throws -> Int? {
            MacConsole.answer(for: "demo", from: try PropertyListSerialization.data(fromPropertyList: sessions, format: .xml, options: 0))?.field
        }
        let other = Self.session(["kCGSSessionUserNameKey": "someone", "kCGSessionLongUserNameKey": "Someone", "kCGSSessionSecureInputPID": 7])
        #expect(try field([Self.session(["kCGSSessionSecureInputPID": 501])]) == 501)
        #expect(try field([Self.session()]) == nil && field([other]) == nil)
        #expect(try field([other, Self.session(["kCGSSessionOnConsoleKey": false, "kCGSSessionSecureInputPID": 501])]) == 501)
    }

    @Test func whateverIsNotClearSaysNothing() throws {
        let locked = Self.session(["CGSSessionScreenIsLocked": true])
        #expect(try Self.lock([locked], for: "") == nil)
        #expect(try Self.lock([]) == nil)
        #expect(try Self.lock([locked, locked]) == nil)
        for (key, value) in [("kCGSSessionOnConsoleKey", false), ("kCGSSessionOnConsoleKey", nil), ("kCGSessionLoginDoneKey", nil), ("kCGSSessionUserNameKey", nil)] as [(String, Bool?)] {
            var session = locked
            session[key] = value
            #expect(try Self.lock([session]) == nil, "\(key)")
        }
        for output in ["", "ioreg: command not found", "<plist version=\"1.0\"><dict/></plist>"] {
            #expect(MacConsole.lock(for: "demo", from: Data(output.utf8)) == nil)
        }
    }
}

@Suite struct MacStateTests {
    /// What `lsappinfo list` printed on macOS 27.2, shortened, and `pmset -g batt` on a MacBook.
    private static let answer = """
    minibook-apps
     1) "loginwindow" ASN:0x0-0x1d4f94dc:
        bundleID="com.apple.loginwindow"
        bundle path="/System/Library/CoreServices/loginwindow.app"
        executable path="/System/Library/CoreServices/loginwindow.app/Contents/MacOS/loginwindow"
        pid = 16097 token=[sess=198810 pid=16097 uid:0,0,4294967295 g:0,0 pV:122070497] type="UIElement" flavor=3 Version="3109.2.5" fileType="APPL" creator="lgnw" Arch=ARM64
        childASNs: ASN:0x0-0x1d5044e7: ASN:0x0-0x1d50d4f0:
        coalition: 196043
        checkin time = 2026/12/17 23:15:42 ( 3 days, 13 hours, 17 minutes, 32.2369 seconds ago )
     3) "universalaccessd" ASN:0x0-0x1d5034e6:
        bundleID=[ NULL ]
        bundle path="/usr/sbin/universalaccessd"
        pid = 18241 token=[sess=198810 pid=18241 uid:501,501,501 g:20,20 pV:122073116] !signalled type="BackgroundOnly" flavor=3 Version=[ NULL ]  fileType="????" creator="????" Arch=ARM64
     4) "Google Chrome" ASN:0x0-0x1d5044e7:
        bundleID="com.google.Chrome"
        bundle path="/Applications/Google Chrome.app"
        executable path="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
        pid = 18261 token=[sess=198810 pid=18261 uid:501,501,501 g:20,20 pV:122073237] type="Foreground" flavor=3 Version="8154.108" fileType="APPL" creator="rimZ" Arch=ARM64
        coalition: 196203  { 18261 18335 }
        parentASN="loginwindow" ASN:0x0-0x1d4f94dc:
     5) "Finder" ASN:0x0-0x1d51a4fd:
        bundleID="com.apple.finder"
        bundle path="/System/Library/CoreServices/Finder.app"
        pid = 18284 type="Foreground" flavor=3 Version="26.2" fileType="FNDR" creator="MACS" Arch=ARM64
    105) "Chess" ASN:0x0-0x1ea6da4f: (hidden)
        bundleID="com.apple.Chess"
        bundle path="/System/Applications/Chess.app"
        pid = 97038 token=[sess=198810 pid=97038 uid:501,501,501 g:20,20 pV:139240462] type="Foreground" flavor=3 Version="3.18" fileType="APPL" creator="mbch" Arch=ARM64 sandboxed
    106) "ChatGPT" ASN:0x0-0x1ea27a09: (in front)
        bundleID="com.openai.chat"
        bundle path="/Applications/ChatGPT.app"
        pid = 89374 type="Foreground" flavor=3 Version="1.0" Arch=ARM64
    minibook-battery
    Now drawing from 'Battery Power'
     -InternalBattery-0 (id=25493603)\t64%; discharging; 4:12 remaining present: true
    """

    @Test func appsOfTheDockAreReadInTheOrderTheyOpened() throws {
        let state = try #require(MacCommand.state(from: Data(Self.answer.utf8)))
        #expect(state.apps.map(\.name) == ["Google Chrome", "Finder", "Chess", "ChatGPT"])
        #expect(state.apps.map(\.isHidden) == [false, false, true, false])
        #expect(state.frontApp == "com.openai.chat" && state.front?.name == "ChatGPT")
        #expect(state.battery == MacState.Battery(percent: 64, isCharging: false, isOnPower: false))
        #expect(state.apps.first { $0.id == "com.apple.finder" }?.canQuit == false)
    }

    /// Whatever it is, it is only ever compared.
    @Test func versionsAreReadUnlessTheyMakeNoSense() throws {
        let state = try #require(MacCommand.state(from: Data(Self.answer.utf8)))
        #expect(state.apps.map(\.version) == ["8154.108", "26.2", "3.18", "1.0"])
        for odd in ["[ NULL ]", "\"\"", "\"1.0\u{7}\"", "\"１\"", "\"\(String(repeating: "1", count: 65))\""] {
            let answer = Self.answer.replacing("Version=\"3.18\"", with: "Version=\(odd)")
            #expect(try #require(MacCommand.state(from: Data(answer.utf8))).apps.map(\.version) == ["8154.108", "26.2", nil, "1.0"])
        }
    }

    /// App Review is told what is asked of the Mac. A change here may need a change there.
    @Test func aLookAsksForTheAccentColorTheAppsAndTheBatteryOnly() {
        #expect(MacCommand.look.commandLine == #"""
        exec sh -c 'printf "minibook-accent\n"; defaults read -g AppleAccentColor 2>/dev/null
        printf "minibook-apps\n"; lsappinfo list 2>/dev/null
        printf "minibook-battery\n"; pmset -g batt 2>/dev/null'
        """#)
    }

    @Test(arguments: [
        ("Now drawing from 'AC Power'\n -InternalBattery-0 (id=1)\t100%; charged; 0:00 remaining present: true", MacState.Battery(percent: 100, isCharging: false, isOnPower: true)),
        ("Now drawing from 'AC Power'\n -InternalBattery-0 (id=1)\t41%; charging; 1:02 remaining present: true", MacState.Battery(percent: 41, isCharging: true, isOnPower: true)),
        ("Now drawing from 'AC Power'\n -InternalBattery-0 (id=1)\t97%; finishing charge; 0:05 remaining present: true", MacState.Battery(percent: 97, isCharging: true, isOnPower: true)),
        ("Now drawing from 'AC Power'\n -InternalBattery-0 (id=1)\t80%; AC attached; not charging present: true", MacState.Battery(percent: 80, isCharging: false, isOnPower: true)),
        ("Now drawing from 'Battery Power'\n -InternalBattery-0 (id=1)\t999%; discharging; present: true", MacState.Battery(percent: 100, isCharging: false, isOnPower: false)),
    ])
    func theBatteryIsReadAsPmsetTellsIt(battery: String, expected: MacState.Battery) throws {
        let answer = Self.answer.components(separatedBy: "Now drawing")[0] + battery
        #expect(try #require(MacCommand.state(from: Data(answer.utf8))).battery == expected)
    }

    /// A Mac mini or a Mac Studio has none, and a Mac without `pmset` says nothing.
    @Test(arguments: ["Now drawing from 'AC Power'\n", "", "sh: pmset: command not found\n", " -InternalBattery-0 (id=1)\tlots%; charging;"])
    func aMacWithoutABatteryStillHasItsApps(battery: String) throws {
        let answer = Self.answer.components(separatedBy: "Now drawing")[0] + battery
        let state = try #require(MacCommand.state(from: Data(answer.utf8)))
        #expect(state.battery == nil && state.apps.count == 4)
    }

    /// The names and identifiers are another machine's to write, and an identifier goes back into a
    /// command line.
    @Test func identifiersThatCouldLeaveTheirQuotesAndAppsWithoutOneAreLeftOut() throws {
        let entries = [#"com.apple.x"; reboot; echo ""#, "com.apple.y' && reboot", "with space", "-flag", "[ NULL ]", ""].enumerated().map { index, id in
            """
             \(index + 1)) "App \(index)" ASN:0x0-0x\(index + 10):
                bundleID=\(id.hasPrefix("[") ? id : "\"\(id)\"")
                pid = 1 type="Foreground" flavor=3
            """
        }
        let answer = "minibook-apps\n" + entries.joined(separator: "\n") + """

         9) "" ASN:0x0-0x99:
            bundleID="com.example.nameless"
            pid = 1 type="Foreground" flavor=3
         10) "Mail" ASN:0x0-0x100: (in front)
            bundleID="com.apple.mail"
            pid = 1 type="Foreground" flavor=3
        """
        let state = try #require(MacCommand.state(from: Data(answer.utf8)))
        #expect(state.apps.map(\.id) == ["com.apple.mail"])
        #expect(!MacCommand.isBundleID(String(repeating: "a", count: 256)) && MacCommand.isBundleID("org.7-zip.7-Zip"))
        #expect(MacCommand.isBundleID("com.example.my_app"))
    }

    /// Two copies of one app are one to `open -b`, and the one in front is never hidden.
    @Test func copiesOfOneAppAreOneApp() throws {
        let answer = """
        minibook-apps
         1) "Xcode" ASN:0x0-0x1: (hidden)
            bundleID="com.apple.dt.Xcode"
            pid = 1 type="Foreground"
         2) "Xcode" ASN:0x0-0x2: (in front) (hidden)
            bundleID="com.apple.dt.Xcode"
            pid = 2 type="Foreground"
        """
        let state = try #require(MacCommand.state(from: Data(answer.utf8)))
        #expect(state.apps == [MacState.App(id: "com.apple.dt.Xcode", name: "Xcode", isHidden: false)])
        #expect(state.frontApp == "com.apple.dt.Xcode")
    }

    /// Before anybody has logged in at the Mac, or where there is no `lsappinfo`.
    @Test(arguments: ["", "minibook-apps\nminibook-battery\nNow drawing from 'AC Power'", "sh: lsappinfo: command not found", "minibook-apps\nsh: lsappinfo: command not found\n",
                      "minibook-apps\n 1) \"loginwindow\" ASN:0x0-0x1: \n    bundleID=\"com.apple.loginwindow\"\n    pid = 1 type=\"UIElement\""])
    func anythingElseIsNotAMacsDesktop(output: String) {
        #expect(MacCommand.state(from: Data(output.utf8)) == nil)
    }

    /// A PNG file of a picture this size, whose one line of pixels is all it holds. Its header is all
    /// a reader needs to say how big it is.
    private static func png(width: UInt32, height: UInt32) -> Data {
        func crc(_ bytes: Data) -> UInt32 {
            var crc: UInt32 = 0xFFFF_FFFF
            for byte in bytes {
                crc ^= UInt32(byte)
                for _ in 0..<8 { crc = crc & 1 == 1 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1 }
            }
            return ~crc
        }
        func chunk(_ type: String, _ body: Data) -> Data {
            let typed = Data(type.utf8) + body
            return withUnsafeBytes(of: UInt32(body.count).bigEndian) { Data($0) } + typed + withUnsafeBytes(of: crc(typed).bigEndian) { Data($0) }
        }
        var header = Data()
        for value in [width, height] { header += withUnsafeBytes(of: value.bigEndian) { Data($0) } }
        header += Data([8, 0, 0, 0, 0])
        // One empty, uncompressed line of grey: zlib's header, a stored block and its checksum.
        let pixels = Data([0x78, 0x01, 0x01, 0x02, 0x00, 0xFD, 0xFF, 0x00, 0x00, 0x00, 0x02, 0x00, 0x01])
        return Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + chunk("IHDR", header) + chunk("IDAT", pixels) + chunk("IEND", Data())
    }

    @Test func iconsAreTakenOnlyForTheAppsAskedAboutAndOnlyAsPNGFiles() {
        let png = Self.png(width: 120, height: 120)
        let output = [
            "com.apple.finder\t\(png.base64EncodedString())",
            "com.apple.mail\t\(Data("GIF89a".utf8).base64EncodedString())",
            "com.apple.Safari\tnot base64!",
            "com.example.unasked\t\(png.base64EncodedString())",
            "com.apple.Notes",
            "com.apple.Music\t\(Self.png(width: 100_000, height: 100_000).base64EncodedString())",
        ].joined(separator: "\n")
        let icons = MacCommand.icons(from: Data(output.utf8), asked: ["com.apple.finder", "com.apple.mail", "com.apple.Safari", "com.apple.Notes", "com.apple.Music"])
        #expect(icons == ["com.apple.finder": png])
    }

    /// The script is one single-quoted argument, so nothing in it may end the quotes.
    @Test func commandsAreOneArgumentForAnyShell() {
        let commands: [MacCommand] = [.look, .activate("com.apple.mail"), .hide("com.apple.mail"), .quit("com.apple.mail"), .sleep, .icons(["com.apple.mail", "com.apple.finder"]), .steps, .console, .consoleAndLook]
        for command in commands {
            #expect(command.commandLine.hasPrefix("exec sh -c '") && command.commandLine.hasSuffix("'"))
            #expect(command.commandLine.count { $0 == "'" } == 2)
        }
        #expect(MacCommand.activate("com.apple.mail").commandLine.contains(#"open -b "com.apple.mail""#))
        #expect(!MacCommand.icons([#"a"); doShellScript("reboot"#]).commandLine.contains("reboot"))
    }

    /// App Review is told so.
    @Test func checkingTheSpaceShortcutsReadsNothingElse() {
        let script = MacCommand.steps.commandLine
        for other in ["SkyLight", "CGS", "SLS", "CGWindow", "NSScreen", "NSRunningApplication", "AppleSpacesSwitchOnActivate"] { #expect(!script.contains(other)) }
        #expect(script.contains("AppleSymbolicHotKeys") == (MacSpacesScript.settings != nil))
    }

    #if os(macOS)
    /// Runs a command line as a login shell would, with `tools` first on the path.
    private func run(_ command: MacCommand, in shell: String, tools: URL? = nil, home: URL) throws -> Data {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(filePath: shell)
        process.arguments = ["-c", command.commandLine]
        process.environment = ["HOME": home.path, "PATH": (tools.map { "\($0.path):" } ?? "") + "/usr/bin:/bin:/usr/sbin:/sbin"]
        process.standardOutput = pipe
        try process.run()
        let output = try pipe.fileHandleForReading.readToEnd() ?? Data()
        process.waitUntilExit()
        return output
    }

    /// The whole command line, run by the shells an account may have, against tools that answer as
    /// the Mac's do and note what they were asked. `osascript` is the real one, so that the scripts
    /// are known to run, but the app they act on is one that is not running.
    @Test(arguments: ["/bin/sh", "/bin/zsh"]) func theCommandLinesWorkInARealShell(shell: String) throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "mac-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let tools = home.appending(path: "bin")
        try FileManager.default.createDirectory(at: tools, withIntermediateDirectories: true)
        func install(_ name: String, _ script: String) throws {
            let file = tools.appending(path: name)
            try Data("#!/bin/sh\n\(script)\n".utf8).write(to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
        try Data(Self.answer.utf8).write(to: home.appending(path: "answer"))
        try install("lsappinfo", #"[ "$1" = list ] && sed -n '/^ *[0-9]*) /,/^minibook-battery/p' "$HOME/answer" | sed '$d'"#)
        try install("pmset", #"[ "$1 $2" = "-g batt" ] && sed -n '/^minibook-battery/,$p' "$HOME/answer" | sed 1d"#)
        try install("open", #"printf "%s " "$@" > "$HOME/opened""#)
        try install("osascript", #"cat > "$HOME/script.js"; /usr/bin/osascript "$@" < "$HOME/script.js"; echo $? > "$HOME/status""#)

        let look = try #require(MacCommand.state(from: try run(.activate("com.apple.Chess"), in: shell, tools: tools, home: home)))
        #expect(look.frontApp == "com.openai.chat" && look.battery?.percent == 64)
        #expect(try String(contentsOf: home.appending(path: "opened"), encoding: .utf8) == "-b com.apple.Chess ")

        for (command, message) in [(MacCommand.hide("world.sree.minibook.nothing"), "hide"), (.quit("world.sree.minibook.nothing"), "terminate")] {
            #expect(MacCommand.state(from: try run(command, in: shell, tools: tools, home: home)) != nil)
            let script = try String(contentsOf: home.appending(path: "script.js"), encoding: .utf8)
            #expect(script.contains(#"runningApplicationsWithBundleIdentifier("world.sree.minibook.nothing")"#) && script.contains(".\(message);"))
            #expect(try String(contentsOf: home.appending(path: "status"), encoding: .utf8) == "0\n")
        }
    }

    /// The Mac running the tests has a desktop to look at, unless it is a server nobody is logged in to.
    private static var hasDesktop: Bool {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(filePath: "/usr/bin/lsappinfo")
        process.arguments = ["front"]
        process.standardOutput = pipe
        guard (try? process.run()) != nil else { return false }
        let output = (try? pipe.fileHandleForReading.readToEnd()) ?? nil
        process.waitUntilExit()
        return output.map { String(decoding: $0, as: UTF8.self).hasPrefix("ASN:") } ?? false
    }

    /// The real tools of the Mac running the tests: what they print is read, and the Finder's icon drawn.
    @Test(.enabled(if: MacStateTests.hasDesktop)) func thisMacsOwnToolsAreUnderstood() throws {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let state = try #require(MacCommand.state(from: try run(.look, in: "/bin/zsh", home: home)))
        #expect(state.apps.contains { $0.id == MacCommand.finder })
        let icons = MacCommand.icons(from: try run(.icons([MacCommand.finder]), in: "/bin/zsh", home: home), asked: [MacCommand.finder])
        #expect(icons[MacCommand.finder].map { $0.count > 1000 } == true)
        #expect((MacCommand.canStep(from: try run(.steps, in: "/bin/zsh", home: home)) != nil) == (MacSpacesScript.settings != nil))
    }
    #endif
}

@MainActor
@Suite(.timeLimit(.minutes(10))) struct MacDeskTests {
    private struct Shell: SSHSessionHandle {
        var server = Endpoint(host: "mac", port: 22)
        var answer: @Sendable (String) async throws -> Data
        func makeTunnel(to peer: Endpoint, hostFromServer: String) -> any TransportProvider { SimulatedTransport(peer: peer, isTunnelled: true) }
        func makeFileTransfer() -> any FileTransfer { fatalError("not used") }
        func run(_ command: String) async throws -> Data { try await answer(command) }
        func close() async {}
    }

    private func desk(_ scripted: ScriptedMac) -> MacDesk {
        let desk = MacDesk(clock: TurnClock())
        desk.connect(Shell { scripted.run($0) })
        return desk
    }

    @Test func itLooksOnlyWhileWatched() async throws {
        let scripted = ScriptedMac()
        let desk = desk(scripted)
        try await settle()
        #expect(scripted.current.asked.isEmpty && desk.state == nil)
        desk.beginWatching()
        try await waitUntil { desk.state != nil }
        #expect(desk.state?.apps.map(\.name) == ["Finder", "Safari", "Mail", "Xcode", "Music", "Messages", "Notes"])
        #expect(desk.state?.front?.name == "Safari" && desk.state?.apps.last?.isHidden == true)
        #expect(desk.state?.battery == MacState.Battery(percent: 82, isCharging: false, isOnPower: false))
        desk.endWatching()
    }

    /// Shown at once, and the Mac follows: a hidden app comes back, and one that has quit is opened.
    @Test func anAppIsSwitchedToAtOnceAndOnTheMac() async throws {
        let scripted = ScriptedMac()
        let desk = desk(scripted)
        desk.beginWatching()
        defer { desk.endWatching() }
        #expect(await desk.look())
        desk.activate("com.apple.Notes")
        #expect(desk.state?.frontApp == "com.apple.Notes" && desk.state?.apps.last?.isHidden == false)
        try await waitUntil { scripted.current.front == "com.apple.Notes" }
        #expect(scripted.current.asked.contains { $0.contains(#"open -b "com.apple.Notes""#) })
        #expect(await desk.look() && desk.state?.front?.name == "Notes")
    }

    @Test func anAppIsHiddenOrQuitAndTheFinderIsNeverQuit() async throws {
        let scripted = ScriptedMac()
        let desk = desk(scripted)
        #expect(await desk.look())
        desk.hide("com.apple.Safari")
        // The Mac decides which comes forward.
        #expect(desk.state?.frontApp == nil && desk.state?.apps[1].isHidden == true)
        try await waitUntil { scripted.current.apps[1].isHidden }
        desk.quit("com.apple.Music")
        try await waitUntil { scripted.current.apps.allSatisfy { $0.id != "com.apple.Music" } }
        #expect(await desk.look() && desk.state?.apps.contains { $0.id == "com.apple.Music" } == false)
        let asked = scripted.current.asked.count
        desk.quit(MacCommand.finder)
        desk.activate(#"com.apple.mail"; reboot; echo ""#)
        try await settle()
        #expect(scripted.current.asked.count == asked)
    }

    /// How often `desk` says that the Mac was put to sleep.
    private func sleeps(_ desk: MacDesk) async -> Int {
        var count = 0
        await desk.sleep { count += 1 }
        return count
    }

    @Test func theMacIsPutToSleepAfterTheChangesOnTheirWay() async throws {
        let scripted = ScriptedMac()
        let desk = desk(scripted)
        // Nothing has been seen to put to sleep.
        #expect(await sleeps(desk) == 0 && scripted.current.asked.isEmpty)
        #expect(await desk.look())
        desk.hide("com.apple.Safari")
        #expect(await sleeps(desk) == 1 && !desk.isGoingToSleep)
        #expect(scripted.current.isAsleep && scripted.current.apps[1].isHidden)
        #expect(scripted.current.asked.count { $0.contains("pmset sleepnow") } == 1)
    }

    /// A Mac that was never told to sleep, or that turned it down, can be told again.
    @Test(arguments: [false, true]) func sleepThatDidNotHappenCanBeAskedForAgain(byTheMac: Bool) async throws {
        let refuses = Mutex(true)
        let scripted = ScriptedMac()
        let desk = MacDesk(clock: TurnClock())
        desk.connect(Shell { command in
            if command.contains("pmset sleepnow"), refuses.withLock({ $0 }) {
                if byTheMac { return Data("refused\n".utf8) }
                throw TransportError.tunnel(detail: "channel refused")
            }
            return scripted.run(command)
        })
        #expect(await desk.look())
        #expect(await sleeps(desk) == 0 && !desk.isGoingToSleep)
        refuses.withLock { $0 = false }
        #expect(await sleeps(desk) == 1 && scripted.current.isAsleep)
    }

    /// `pmset` says so only with its exit status, which the connection doesn't pass on.
    @Test func aMacThatTurnsSleepDownSaysSo() throws {
        func output(pmset status: Int) throws -> String {
            let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let pmset = folder.appending(path: "pmset")
            try Data("#!/bin/sh\necho Sleeping now...\nexit \(status)\n".utf8).write(to: pmset)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: pmset.path)
            let process = Process(), pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", MacCommand.sleep.commandLine]
            process.environment = ["PATH": "\(folder.path):/usr/bin:/bin"]
            process.standardOutput = pipe
            try process.run()
            process.waitUntilExit()
            return String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        }
        #expect(try output(pmset: 0).isEmpty)
        #expect(try output(pmset: 71) == "refused\n")
    }

    /// Nor was one whose connection was replaced, or stuck, before the request's turn came.
    @Test func sleepIsNotSentOverAConnectionThatIsGone() async throws {
        let scripted = ScriptedMac(), isHeld = Mutex(true)
        let desk = MacDesk(clock: TurnClock())
        let shell = Shell { command in
            while command.contains("open -b"), isHeld.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }
            return scripted.run(command)
        }
        desk.connect(shell)
        #expect(await desk.look())
        desk.activate("com.apple.mail")
        async let count = sleeps(desk)
        try await waitUntil { desk.isGoingToSleep }
        desk.connect(shell)
        isHeld.withLock { $0 = false }
        #expect(await count == 0 && !scripted.current.isAsleep)
    }

    /// A connection that had already ended is no sign that the Mac fell asleep.
    @Test func aMacWhoseConnectionHadEndedIsNotTakenToBeAsleep() async throws {
        let scripted = ScriptedMac(), isClosed = Mutex(false)
        let desk = MacDesk(clock: TurnClock())
        desk.connect(Shell { command in
            if isClosed.withLock({ $0 }) { throw TransportError.closed }
            return scripted.run(command)
        })
        #expect(await desk.look())
        isClosed.withLock { $0 = true }
        #expect(await sleeps(desk) == 0 && !desk.isGoingToSleep && !scripted.current.isAsleep)
        #expect(desk.state == nil, "there is nothing to put to sleep until it is back")
    }

    /// Found by a change that was on its way first.
    @Test func aConnectionThatEndsWithTheChangeBeforeSleepIsNotAMacAsleep() async throws {
        let scripted = ScriptedMac()
        let desk = MacDesk(clock: TurnClock())
        desk.connect(Shell { command in
            if command.contains("open -b") { throw TransportError.closed }
            return scripted.run(command)
        })
        #expect(await desk.look())
        desk.activate("com.apple.mail")
        #expect(await sleeps(desk) == 0 && !scripted.current.isAsleep)
    }

    /// Asked for while the Mac is being asked whether it still answers.
    @Test func aChangeAskedForJustAfterSleepStillComesFirst() async throws {
        let scripted = ScriptedMac(), isHeld = Mutex(false), held = Mutex(0)
        let desk = MacDesk(clock: TurnClock())
        desk.connect(Shell { command in
            let isLook = command == MacCommand.look.commandLine
            if isLook, isHeld.withLock({ $0 }) { held.withLock { $0 += 1 } }
            while isLook, isHeld.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }
            if command.contains("open -b") { try await Task.sleep(for: .milliseconds(100)) }
            return scripted.run(command)
        })
        #expect(await desk.look())
        isHeld.withLock { $0 = true }
        async let count = sleeps(desk)
        try await waitUntil { held.withLock { $0 } == 1 }
        desk.activate("com.apple.mail")
        isHeld.withLock { $0 = false }
        #expect(await count == 1)
        let asked = scripted.current.asked
        let change = try #require(asked.firstIndex { $0.contains("open -b") })
        #expect(change < (try #require(asked.firstIndex { $0.contains("pmset sleepnow") })))
    }

    /// The Mac can be asleep before its answer gets out. Until that is settled it is asked nothing,
    /// which could wake it.
    @Test func aMacThatFallsAsleepWithoutAnAnswerIsAskedNothingMore() async throws {
        let scripted = ScriptedMac(), later = Mutex(0)
        // Only the waits between looks move the time on, so it could look several times before it gives up waiting.
        let desk = MacDesk(clock: StillClock { [interval = MacDesk.interval] in $0 == interval ? .passes : .held })
        desk.connect(Shell { command in
            guard command.contains("pmset sleepnow") else {
                if scripted.current.isAsleep { later.withLock { $0 += 1 } }
                return scripted.run(command)
            }
            _ = scripted.run(command)
            return try await neverAnswer()
        })
        desk.beginWatching()
        defer { desk.endWatching() }
        try await waitUntil { desk.state != nil }
        #expect(await sleeps(desk) == 1)
        #expect(later.withLock { $0 } == 0)
    }

    /// The answer printed straight after the change could still show the app as it was.
    @Test func changesLetTheMacSettleBeforeTheyLook() throws {
        for command in [MacCommand.activate("com.apple.mail"), .hide("com.apple.mail"), .quit("com.apple.mail")] {
            let script = command.commandLine
            #expect(try #require(script.range(of: "sleep 0.3")).lowerBound < (try #require(script.range(of: "lsappinfo list"))).lowerBound)
        }
    }

    /// Icons that did not come are asked for again after the next look; those that did, never.
    @Test func iconsThatDidNotComeAreAskedForAgain() async throws {
        let refusals = Mutex(1)
        let scripted = ScriptedMac()
        let desk = MacDesk(clock: TurnClock())
        desk.connect(Shell { command in
            if command.contains("URLForApplicationWithBundleIdentifier"), refusals.withLock({ count in
                guard count > 0 else { return false }
                count -= 1
                return true
            }) {
                throw TransportError.tunnel(detail: "channel refused")
            }
            return scripted.run(command)
        })
        #expect(await desk.look())
        try await waitUntil { refusals.withLock { $0 } == 0 }
        try await settle()
        #expect(desk.icons.isEmpty)
        #expect(await desk.look())
        try await waitUntil { desk.icons.count == 7 }
    }

    /// Not forever, though, and not at the expense of what is running.
    @Test func iconsThatNeverComeAreAskedForAFewTimesAndHoldUpNothing() async throws {
        let scripted = ScriptedMac()
        let requests = Mutex(0)
        let desk = MacDesk(clock: TurnClock())
        desk.connect(Shell { command in
            if command.contains("URLForApplicationWithBundleIdentifier") {
                requests.withLock { $0 += 1 }
                throw TransportError.tunnel(detail: "output too long")
            }
            return scripted.run(command)
        })
        try await waitUntil { _ = await desk.look(); return requests.withLock { $0 } == MacDesk.iconAttempts }
        for _ in 0..<3 {
            try await settle()
            #expect(await desk.look())
        }
        #expect(requests.withLock { $0 } == MacDesk.iconAttempts)
        #expect(desk.icons.isEmpty)
    }

    /// A Mac slow to draw icons is still asked what is running, and asking does not wait behind them.
    @Test func slowIconsDoNotHoldUpLooks() async throws {
        let scripted = ScriptedMac(), isDrawing = Mutex(true), asked = Mutex(false)
        defer { isDrawing.withLock { $0 = false } }
        let clock = StillClock()
        let desk = MacDesk(clock: clock)
        desk.connect(Shell { command in
            // Drawing goes on whether or not anybody still waits for it.
            if command.contains("URLForApplicationWithBundleIdentifier") {
                asked.withLock { $0 = true }
                await Task.detached { while isDrawing.withLock({ $0 }) { try? await Task.sleep(for: .milliseconds(5)) } }.value
            }
            return scripted.run(command)
        })
        #expect(await desk.look())
        try await waitUntil { asked.withLock { $0 } && clock.hasBegun(MacDesk.iconPatience) }
        // Past a look's patience, not an icon's.
        clock.advance(by: MacDesk.patience + .seconds(1))
        #expect(await desk.look())
        #expect(await desk.look() && desk.icons.isEmpty)
    }

    /// A few at a time, once each, and for apps opened later too.
    @Test func iconsAreFetchedOnceForEveryApp() async throws {
        var mac = ScriptedMac.Mac()
        mac.apps += (1...10).map { ScriptedMac.App(id: "com.example.app\($0)", name: "App \($0)") }
        let scripted = ScriptedMac(mac)
        let desk = desk(scripted)
        #expect(await desk.look())
        try await waitUntil { desk.icons.count == 17 }
        func iconRequests() -> Int { scripted.current.asked.count { $0.contains("URLForApplicationWithBundleIdentifier") } }
        #expect(iconRequests() == 2)
        #expect(desk.icons.values.allSatisfy { $0.starts(with: [0x89, 0x50, 0x4E, 0x47]) })
        desk.activate("com.apple.Terminal")
        try await waitUntil { desk.icons["com.apple.Terminal"] != nil }
        #expect(await desk.look())
        try await settle()
        #expect(iconRequests() == 3)
        // A new connection keeps them.
        desk.connect(Shell { scripted.run($0) })
        #expect(await desk.look() && desk.icons.count == 18)
    }

    @Test func aBrokenConnectionIsReportedOnceAMacHadAnswered() async throws {
        let isBroken = Mutex(false)
        let scripted = ScriptedMac()
        let desk = MacDesk(clock: TurnClock())
        let losses = Mutex<[Bool]>([])
        desk.onConnectionLost = { _, worked in losses.withLock { $0.append(worked) } }
        desk.connect(Shell { command in
            if isBroken.withLock({ $0 }) { throw TransportError.closed }
            return scripted.run(command)
        })
        desk.beginWatching()
        try await waitUntil { desk.state != nil }
        isBroken.withLock { $0 = true }
        try await waitUntil { desk.state == nil }
        try await waitUntil { !losses.withLock { $0 }.isEmpty }
        #expect(losses.withLock { $0 }.first == true)
        desk.endWatching()
    }

    /// One answer that is not a Mac's may be bad luck; two in a row are not.
    @Test func oneBadAnswerChangesNothing() async throws {
        let isBad = Mutex(false)
        let scripted = ScriptedMac()
        let desk = MacDesk(clock: TurnClock())
        desk.connect(Shell { command in isBad.withLock { $0 } ? Data("zsh: command not found: lsappinfo".utf8) : scripted.run(command) })
        #expect(await desk.look())
        isBad.withLock { $0 = true }
        #expect(await desk.look())
        #expect(!(await desk.look()))
    }
}

@MainActor
@Suite(.timeLimit(.minutes(10))) struct MacAppsSessionTests {
    private static func mac() -> SimulationScenario {
        var scenario = fastScenario()
        // Screen Sharing's own file transfer sends, but cannot browse.
        scenario.fileTransferCanBrowse = false
        return scenario
    }

    /// A Mac whose SSH server answers as its tools would, or none.
    private static func fixture(ssh scripted: ScriptedMac? = ScriptedMac()) throws -> Fixture {
        var fixture = try Fixture([mac()])
        fixture.repository.setKind(.macStudio, id: fixture.computer.id)
        if let scripted {
            var server = ScriptedSSHConnector.Server()
            server.shell = { scripted.run($0) }
            fixture.ssh = SSHServices(connector: ScriptedSSHConnector(server), hostKeys: InMemoryKnownHostsStore(), keys: SSHKeyStore(secrets: fixture.secrets))
        }
        return fixture
    }

    private func keys(_ session: SimulatedSession) -> [KeyCode?] {
        session.receivedInput.compactMap(\.key).filter { $0.phase == .down }.map(\.key)
    }

    @Test func onlyAMacGetsTheAppsPage() async throws {
        let mac = try await Self.fixture().connectedModel()
        #expect(mac.showsAppsPage && mac.deckPages == [.keyboard, .trackpad, .apps] && !mac.showsWorkspaceStrip)
        mac.disconnect()
        // Plain VNC says nothing of what it reaches.
        let unknown = try await Fixture([Self.mac()]).connectedModel()
        #expect(!unknown.showsAppsPage && unknown.deckPages == [.keyboard, .trackpad])
        unknown.disconnect()
        var watched = try Self.fixture()
        watched.computer.observeOnly = true
        let observer = try await watched.connectedModel()
        #expect(!observer.showsAppsPage)
        observer.disconnect()
        var omarchy = Self.mac()
        omarchy.desktopEnvironment = .hyprland
        let linux = try await Fixture([omarchy]).connectedModel()
        #expect(!linux.showsAppsPage && linux.deckPages == [.keyboard, .trackpad, .workspaces])
        linux.disconnect()
    }

    /// Without SSH the page's keys act on the app in front.
    @Test func withoutSSHThePagePressesShortcuts() async throws {
        let fixture = try Self.fixture(ssh: nil)
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        model.setDeckPage(.apps)
        #expect(model.deckPage == .apps && !model.offersWindows && !model.canSleepMac)
        for shortcut in [MacShortcut.appSwitcher, .hide, .quit, .spotlight] { model.perform(shortcut) }
        #expect(keys(fixture.backend.sessions[0]) == [.leftCommand, .tab, .leftCommand, .h, .leftCommand, .q, .leftCommand, .space])
    }

    /// From More too. Folded like a laptop a panel always shows, so the keyboard takes the page's place.
    @Test func thePagesCommandShowsAndHidesIt() async throws {
        let model = try await Self.fixture(ssh: nil).connectedModel()
        defer { model.disconnect() }
        for after in [nil, DeckPage.keyboard] {
            if after != nil { model.setDeckDocked(true) }
            model.run(.desktopPage(.apps))
            #expect(model.deckPage == .apps && model.isOn(.desktopPage(.apps)))
            model.run(.desktopPage(.apps))
            #expect(model.deckPage == after)
        }
    }

    @Test func withSSHThePageAsksTheMac() async throws {
        let scripted = ScriptedMac()
        let fixture = try Self.fixture(ssh: scripted)
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        model.setDeckPage(.apps)
        #expect(model.offersWindows && !model.showsWindows)
        model.setShowsWindows(true)
        try await waitUntil { model.prompts.pending != nil }
        model.prompts.reply(.trustHostKey(remember: true))
        try await waitUntil { model.macDesk.state != nil }
        model.macDesk.beginWatching()
        defer { model.macDesk.endWatching() }
        try await waitUntil { model.frontApp?.id == "com.apple.Safari" }
        #expect(model.desktopPage == .apps)

        model.switchToApp("com.apple.mail")
        #expect(model.frontApp?.id == "com.apple.mail")
        try await waitUntil { scripted.current.front == "com.apple.mail" }
        model.perform(MacShortcut.hide)
        try await waitUntil { scripted.current.apps[2].isHidden }
        model.quitApp("com.apple.Music")
        try await waitUntil { !scripted.current.apps.contains { $0.id == "com.apple.Music" } }
        try await waitUntil { model.macDesk.icons["com.apple.Safari"] != nil }
        #expect(keys(fixture.backend.sessions[0]).isEmpty)
        #expect(model.canSleepMac)
        model.sleepMac()
        try await waitUntil { scripted.current.isAsleep }
    }

    /// The row of apps keeps its place while the Mac is asked, and gives it back if the Mac has none to show.
    @Test(arguments: [true, false]) func theRowHasItsPlaceUnlessTheMacHasNoApps(answers: Bool) async throws {
        let fixture: Fixture
        if answers { fixture = try Self.fixture() } else {
            var silent = try Self.fixture(ssh: nil), server = ScriptedSSHConnector.Server()
            server.shell = { _ in Data("sh: lsappinfo: command not found\n".utf8) }
            silent.ssh = SSHServices(connector: ScriptedSSHConnector(server), hostKeys: InMemoryKnownHostsStore(), keys: SSHKeyStore(secrets: silent.secrets))
            fixture = silent
        }
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        model.setDeckPage(.apps)
        func offersSleep() -> Bool {
            SessionCommandCatalog.moreTiles(.collapsed, in: model.commandContext, hasMacState: model.hasMacState).contains(.sleep)
        }
        #expect(!model.hasAppRow && !offersSleep(), "Show Apps is off")
        model.setShowsWindows(true)
        try await waitUntil { model.prompts.pending != nil }
        #expect(!offersSleep())
        model.prompts.reply(.trustHostKey(remember: true))
        try await waitUntil { model.showsWindows }
        #expect(model.hasAppRow, "while it is asked")
        model.macDesk.beginWatching()
        defer { model.macDesk.endWatching() }
        // Without an answer of use the session stops asking, and the answer is gone with that.
        try await waitUntil { !model.isOpeningWindows }
        #expect(model.hasAppRow == answers && offersSleep() == answers)
        model.setShowsWindows(false)
        #expect(!model.hasAppRow)
    }

    /// With Show Apps already on, the session stays signed in to a Mac that doesn't say what runs, and goes on without the row.
    @Test func aMacWithoutAppsHasNoRowWithShowAppsOnFromBefore() async throws {
        var fixture = try Self.fixture(ssh: nil), server = ScriptedSSHConnector.Server()
        server.shell = { _ in Data("sh: lsappinfo: command not found\n".utf8) }
        fixture.ssh = SSHServices(connector: ScriptedSSHConnector(server), hostKeys: InMemoryKnownHostsStore(), keys: SSHKeyStore(secrets: fixture.secrets))
        fixture.defaults.set(true, forKey: "session.windows.\(fixture.computer.id.uuidString)")
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        model.setDeckPage(.apps)
        try await waitUntil { model.prompts.pending != nil }
        model.prompts.reply(.trustHostKey(remember: true))
        try await waitUntil { !model.isOpeningWindows }
        #expect(model.showsWindows)
        #expect(!model.hasAppRow && !model.hasMacState)
    }

    /// A session showing the Mac's apps, signed in over SSH.
    private func showingApps(_ fixture: Fixture) async throws -> SessionModel {
        let model = try await fixture.connectedModel()
        try await showApps(in: model)
        return model
    }

    private func showApps(in model: SessionModel) async throws {
        model.setDeckPage(.apps)
        model.setShowsWindows(true)
        try await waitUntil { model.prompts.pending != nil }
        model.prompts.reply(.trustHostKey(remember: true))
        try await waitUntil { model.macDesk.state != nil && !model.isOpeningWindows }
    }

    private func offer(_ model: SessionModel) -> UnlockOffer.Reason? { model.unlockOffer?.reason }

    private func typed(_ session: SimulatedSession) -> String {
        session.receivedInput.map { if case .text(let text) = $0 { text } else { "" } }.joined()
    }

    @Test func theSameLockReportedTwiceLeavesNewCompositionAlone() async throws {
        let scripted = ScriptedMac()
        scripted.change { $0.isLocked = true }
        let fixture = try Self.fixture(ssh: scripted)
        let model = try await showingApps(fixture)
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        try await waitUntil { model.isLockedAtItsScreen }
        var mark: String? = "か"
        model.takeMarkedText = {
            defer { mark = nil }
            return mark
        }
        let locked = model.inputRevision
        session.simulateNotice(.remoteScreenLocked(true))
        try await waitUntil { model.isRemoteScreenLocked }
        #expect(model.inputRevision == locked && mark != nil)
        scripted.change { $0.isLocked = false }
        try await waitUntil { !model.isLockedAtItsScreen }
        #expect(model.inputRevision > locked && mark == nil)
        mark = "な"
        let unlocked = model.inputRevision
        session.simulateNotice(.remoteScreenLocked(false))
        try await waitUntil { !model.isRemoteScreenLocked }
        #expect(model.inputRevision == unlocked && mark == "な")
        model.pressKey(.tab)
        #expect(typed(session) == "な")
    }

    /// Screen Sharing alone doesn't say so.
    @Test func aMacFoundLockedOverTheAppsConnectionIsOfferedThePassword() async throws {
        let scripted = ScriptedMac()
        scripted.change { $0.isLocked = true }
        var fixture = try Self.fixture(ssh: scripted)
        fixture.clock = Self.promptAnswers
        let model = try await showingApps(fixture)
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        try await waitUntil { offer(model) == .lockScreen }
        #expect(typed(session).isEmpty)
        model.answerUnlockOffer()
        try await waitUntil { typed(session) == "demo" && !model.isAnsweringUnlockOffer }
        #expect(keys(session) == [.leftShift, .returnOrEnter], "it wakes the lock screen first")
        #expect(offer(model) == nil)
        // Unlocked, and locked again: that is a new request.
        scripted.change { $0.isLocked = false }
        try await waitUntil { !model.isLockedAtItsScreen }
        #expect(offer(model) == nil)
        session.simulateNotice(.remoteScreenLocked(true))
        try await waitUntil { offer(model) == .lockScreen }
    }

    @Test(arguments: [("demo", false), ("someone", true), ("", true)])
    func noOfferWithoutThisUsersLockedSessionOnTheMacsScreen(user: String, isLocked: Bool) async throws {
        let scripted = ScriptedMac()
        scripted.change { ($0.user, $0.isLocked) = (user, isLocked) }
        let model = try await showingApps(try Self.fixture(ssh: scripted))
        defer { model.disconnect() }
        try await waitUntil { scripted.current.asked.contains(MacCommand.console.commandLine) }
        for _ in 0..<40 {
            try await settle()
            #expect(offer(model) == nil)
        }
        // Asked once in the time for two: only a locked Mac is asked again.
        #expect(scripted.current.asked.count { $0 == MacCommand.console.commandLine } == 1)
    }

    /// With Remote Management a Mac says that its screen is locked, but not that it is somebody else's.
    @Test(arguments: [false, true]) func anotherPersonsLockScreenGetsNoOffer(locksLater: Bool) async throws {
        let scripted = ScriptedMac()
        scripted.change { ($0.user, $0.isLocked) = ("someone", true) }
        let fixture = try Self.fixture(ssh: scripted)
        let model = try await showingApps(fixture)
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        if locksLater { try await waitUntil { scripted.current.asked.contains(MacCommand.console.commandLine) } }
        let asked = scripted.current.asked.count { $0 == MacCommand.console.commandLine }
        session.simulateNotice(.remoteScreenLocked(true))
        try await waitUntil { model.isRemoteScreenLocked }
        try await waitUntil { scripted.current.asked.count { $0 == MacCommand.console.commandLine } > asked && offer(model) == nil }
        for _ in 0..<20 {
            try await settle()
            #expect(offer(model) == nil)
        }
        // Then this user's own session is there, and locks.
        session.simulateNotice(.remoteScreenLocked(false))
        scripted.change { $0.user = "demo" }
        session.simulateNotice(.remoteScreenLocked(true))
        try await waitUntil { offer(model) == .lockScreen }
        #expect(typed(session).isEmpty)
    }

    /// Asked again after the tap: somebody may have unlocked it, or the connection may have gone quiet.
    @Test(arguments: ["unlocked", "switched", "failed", "silent", "noticed", "unlocking"])
    func nothingIsTypedUnlessTheMacIsStillLockedAfterTheTap(_ then: String) async throws {
        let scripted = ScriptedMac(), hasTapped = Mutex(false), asked = Mutex(0)
        scripted.change { $0.isLocked = true }
        let (model, fixture, _) = try await showingApps { command in
            guard command == MacCommand.console.commandLine, hasTapped.withLock({ $0 }) else { return scripted.run(command) }
            // As the Mac was when it was asked.
            let answer = scripted.run(command)
            if then == "unlocking" { scripted.change { $0.isLocked = false } }
            asked.withLock { $0 += 1 }
            switch then {
            case "failed": throw TransportError.closed
            case "silent": return try await neverAnswer()
            case "noticed": try await Task.sleep(for: .milliseconds(300))
            default: break
            }
            return answer
        }
        defer { model.disconnect() }
        try await waitUntil { offer(model) == .lockScreen }
        scripted.change {
            if then == "unlocked" { $0.isLocked = false }
            if then == "switched" { $0.user = "someone" }
            // The field closes first.
            if then == "unlocking" { $0.asksForPassword = false }
        }
        hasTapped.withLock { $0 = true }
        model.answerUnlockOffer()
        if then == "noticed" {
            try await waitUntil { asked.withLock { $0 } > 0 }
            scripted.change { $0.isLocked = false }
            fixture.backend.sessions[0].simulateNotice(.remoteSecureInput(false))
        }
        try await waitUntil { asked.withLock { $0 } > 0 && !model.isAnsweringUnlockOffer }
        #expect(offer(model) == nil && typed(fixture.backend.sessions[0]).isEmpty)
        // A clear answer is told.
        #expect(model.banner?.title == (["failed", "silent"].contains(then) ? nil : "Password Not Typed"))
    }

    /// The field closes after half a minute, and typing is for one that is open.
    @Test func theLockScreensFieldIsOpenedFirst() async throws {
        let scripted = ScriptedMac()
        scripted.change { ($0.isLocked, $0.asksForPassword) = (true, false) }
        var fixture = try Self.fixture(ssh: scripted)
        fixture.clock = Self.promptAnswers
        let model = try await showingApps(fixture)
        defer { model.disconnect() }
        try await waitUntil { offer(model) == .lockScreen }
        model.answerUnlockOffer()
        let session = fixture.backend.sessions[0]
        try await waitUntil { keys(session) == [.leftShift] }
        #expect(typed(session).isEmpty)
        scripted.change { $0.asksForPassword = true }
        try await waitUntil { typed(session) == "demo" && !model.isAnsweringUnlockOffer }
        #expect(keys(session) == [.leftShift, .returnOrEnter])
    }

    /// The Mac's word that its field is gone comes late.
    @Test func theFieldOfAnUnlockedMacIsNotOfferedMeanwhile() async throws {
        let scripted = ScriptedMac()
        scripted.change { $0.isLocked = true }
        let fixture = try Self.fixture(ssh: scripted)
        let model = try await showingApps(fixture)
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        session.simulateNotice(.remoteSecureInput(true))
        try await waitUntil { offer(model) == .lockScreen && model.isRemoteSecureInputActive }
        scripted.change { $0.isLocked = false }
        try await waitUntil { !model.isLockedAtItsScreen }
        #expect(offer(model) == nil && model.isRemoteSecureInputActive)
        session.simulateNotice(.remoteSecureInput(false))
        try await waitUntil { !model.isRemoteSecureInputActive }
        session.simulateNotice(.remoteSecureInput(true))
        try await waitUntil { offer(model) == .passwordField }
    }

    /// The person leaves MiniBook, or types the password in another way, while the Mac is asked.
    @Test(arguments: [false, true]) func theCheckAfterTheTapTypesNothingOnceItIsNotWanted(isTyped: Bool) async throws {
        let scripted = ScriptedMac(), hasTapped = Mutex(false), asked = Mutex(0)
        scripted.change { $0.isLocked = true }
        let (model, fixture, _) = try await showingApps { command in
            if command == MacCommand.console.commandLine, hasTapped.withLock({ $0 }) {
                asked.withLock { $0 += 1 }
                try await Task.sleep(for: .milliseconds(300))
            }
            return scripted.run(command)
        }
        defer { model.disconnect() }
        try await waitUntil { offer(model) == .lockScreen }
        hasTapped.withLock { $0 = true }
        model.answerUnlockOffer()
        try await waitUntil { asked.withLock { $0 } > 0 }
        if isTyped { model.typePassword("typed") } else { model.sceneDidEnterBackground() }
        try await waitUntil { !model.isAnsweringUnlockOffer }
        #expect(typed(fixture.backend.sessions[0]) == (isTyped ? "typed" : ""))
    }

    /// One answer that goes missing takes the offer, and the next brings it back.
    @Test func aLostAnswerDoesNotEndTheAsking() async throws {
        let scripted = ScriptedMac(), fails = Mutex(false)
        scripted.change { $0.isLocked = true }
        let (model, _, _) = try await showingApps { command in
            if command == MacCommand.console.commandLine, fails.withLock({ $0 }) { return Data() }
            return scripted.run(command)
        }
        defer { model.disconnect() }
        try await waitUntil { offer(model) == .lockScreen }
        fails.withLock { $0 = true }
        try await waitUntil { offer(model) == nil }
        fails.withLock { $0 = false }
        try await waitUntil { offer(model) == .lockScreen }
    }

    /// The Mac locks during the session and says so, or that a password field has focus. Its answer decides
    /// all the same.
    @Test(arguments: [
        ("lock", "asking", true), ("lock", "locked", false), ("lock", "unlocked", false), ("lock", "elsewhere", false), ("lock", "silent", false),
        ("field", "asking", true), ("field", "field", true), ("field", "unlocked", false), ("field", "elsewhere", true), ("field", "silent", false),
    ])
    func theMacsAnswerDecidesOverWhatItSaidBefore(said: String, answer: String, isTyped: Bool) async throws {
        let scripted = ScriptedMac()
        let (model, fixture, _) = try await showingApps(clock: Self.promptAnswers) { command in
            if command == MacCommand.console.commandLine, scripted.current.user == "silent" { return Data() }
            return scripted.run(command)
        }
        defer { model.disconnect() }
        for _ in 0..<5 { try await settle() }
        scripted.change {
            $0.isLocked = ["asking", "locked"].contains(answer)
            $0.asksForPassword = ["asking", "field"].contains(answer)
            if answer == "silent" || answer == "elsewhere" && said == "field" { $0.user = answer }
        }
        let session = fixture.backend.sessions[0]
        session.simulateNotice(said == "lock" ? .remoteScreenLocked(true) : .remoteSecureInput(true))
        // One that is locked says so as soon as it is asked.
        try await waitUntil { offer(model) == (said == "lock" || answer == "asking" ? .lockScreen : .passwordField) }
        // Somebody else's lock screen would take the offer away before the tap.
        if answer == "elsewhere" { scripted.change { $0.user = answer } }
        model.answerUnlockOffer()
        try await waitUntil { !model.isAnsweringUnlockOffer }
        #expect(typed(session) == (isTyped ? "demo" : "") && keys(session) == (answer == "asking" ? [.leftShift, .returnOrEnter] : answer == "locked" ? [.leftShift] : []))
        let isTold = !isTyped && (said == "field" || !["locked", "silent"].contains(answer))
        #expect(offer(model) == nil && (model.banner?.title == "Password Not Typed") == isTold)
        guard said == "lock", answer == "silent" else { return }
        scripted.change { ($0.user, $0.isLocked, $0.asksForPassword) = ("demo", true, nil) }
        try await waitUntil { offer(model) == .lockScreen }
    }

    /// With the apps put away, what the Mac says by itself counts again.
    @Test func anUnclearAnswerCountsOnlyWhileTheMacCanBeAsked() async throws {
        let scripted = ScriptedMac()
        let (model, fixture, _) = try await showingApps { $0 == MacCommand.console.commandLine ? Data() : scripted.run($0) }
        defer { model.disconnect() }
        fixture.backend.sessions[0].simulateNotice(.remoteScreenLocked(true))
        try await waitUntil { offer(model) == .lockScreen }
        model.answerUnlockOffer()
        try await waitUntil { !model.isAnsweringUnlockOffer }
        #expect(offer(model) == nil && typed(fixture.backend.sessions[0]).isEmpty)
        model.setShowsWindows(false)
        try await waitUntil { offer(model) == .lockScreen }
    }

    /// On another port it may be a different Mac than the one SSH reaches.
    @Test func aMacOnAnotherPortIsNotAsked() async throws {
        let scripted = ScriptedMac()
        scripted.change { $0.isLocked = true }
        var fixture = try Self.fixture(ssh: scripted)
        fixture.computer.port = 5901
        try fixture.secrets.setSecret("demo", for: .remoteDesktopPassword(for: fixture.computer))
        fixture.repository.save(fixture.computer, now: Date())
        fixture.repository.setKind(.macStudio, id: fixture.computer.id)
        let model = try await showingApps(fixture)
        defer { model.disconnect() }
        for _ in 0..<20 { try await settle() }
        #expect(offer(model) == nil && !scripted.current.asked.contains(MacCommand.console.commandLine))
    }

    /// The apps' connection can outlast a session.
    @Test func aMacStillLockedAfterReconnectingIsOfferedThePasswordAgain() async throws {
        let scripted = ScriptedMac()
        scripted.change { $0.isLocked = true }
        let fixture = try Self.fixture(ssh: scripted)
        let model = try await showingApps(fixture)
        defer { model.disconnect() }
        try await waitUntil { offer(model) == .lockScreen }
        model.answerUnlockOffer()
        try await waitUntil { typed(fixture.backend.sessions[0]) == "demo" }
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { fixture.backend.sessions.count == 2 && offer(model) == .lockScreen }
        #expect(typed(fixture.backend.sessions[1]).isEmpty)
    }

    /// Files keeps its connection once the apps are put away, but the Mac is then left alone.
    @Test func puttingTheAppsAwayTakesTheOfferWithThem() async throws {
        let scripted = ScriptedMac()
        scripted.change { $0.isLocked = true }
        let model = try await showingApps(try Self.fixture(ssh: scripted))
        defer { model.disconnect() }
        try await waitUntil { offer(model) == .lockScreen }
        model.setShowsWindows(false)
        #expect(offer(model) == nil)
    }

    /// The toolbar names the app in front only while it is known to be: not what the page last saw
    /// before it closed, nor what was in front before a ⌘Tab.
    @Test func theToolbarNamesNoAppUntilTheMacHasSaidWhichIsInFront() async throws {
        let scripted = ScriptedMac(), isHeldUp = Mutex(false), held = Mutex(0)
        // A look held up answers with what it saw as it was asked. Icons and Spaces, which may still be
        // on their way from when the page was open, are not held.
        let (model, _, _) = try await showingApps { command in
            let answer = scripted.run(command)
            guard command == MacCommand.look.commandLine, isHeldUp.withLock({ $0 }) else { return answer }
            held.withLock { $0 += 1 }
            while isHeldUp.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }
            return answer
        }
        defer { model.disconnect() }
        #expect(model.frontApp == nil && model.macDesk.state != nil, "nothing is watching yet")
        model.macDesk.beginWatching()
        try await waitUntil { model.frontApp?.name == "Safari" }
        model.macDesk.endWatching()
        #expect(model.frontApp == nil)

        // One look is still on its way from before the page opened again.
        isHeldUp.withLock { $0 = true }
        let early = Task { await model.macDesk.look() }
        try await waitUntil { held.withLock { $0 } == 1 }
        _ = scripted.run(#"open -b "com.apple.mail""#)
        model.macDesk.beginWatching()
        defer { model.macDesk.endWatching() }
        #expect(model.frontApp == nil && !model.canPerform(.quit))
        isHeldUp.withLock { $0 = false }
        _ = await early.value
        #expect(model.frontApp?.name != "Safari")
        try await waitUntil { model.frontApp?.name == "Mail" }

        model.perform(try #require(ShortcutCatalog.shortcut(withID: "system.appSwitcher")))
        #expect(model.frontApp == nil)
        // Nothing is quit on the strength of what was in front before.
        #expect(!model.canPerform(.quit))
        model.perform(MacShortcut.quit)
        _ = scripted.run(#"open -b "com.apple.Music""#)
        try await waitUntil { model.frontApp?.name == "Music" }
        #expect(!scripted.current.asked.contains { $0.contains("terminate") })

        // ⌘ latched on a keyboard on screen, then Tab on the toolbar.
        model.tapModifier(.command)
        model.pressKey(.tab)
        #expect(model.frontApp == nil && model.uiState.modifiers.isEmpty)
        try await waitUntil { model.frontApp?.name == "Music" }
        // Held on a hardware keyboard, the Mac switches only as ⌘ comes up.
        model.keyDown(.leftCommand, source: .hardware)
        model.keyDown(.tab, source: .hardware)
        model.keyUp(.tab, source: .hardware)
        #expect(model.frontApp == nil)
        try await waitUntil { model.frontApp?.name == "Music" }
        model.keyUp(.leftCommand, source: .hardware)
        #expect(model.frontApp == nil)
    }

    /// The Tab and the ⌘ of a ⌘Tab can be on different keyboards, and either ⌘ holds the Mac's switcher
    /// open. A look asked for before the last is up says nothing about after.
    @Test(arguments: [false, true]) func aSwitchWithKeysFromTwoKeyboardsEndsWithTheLastCommand(_ isLatchedToo: Bool) async throws {
        let scripted = ScriptedMac(), isHeldUp = Mutex(false), held = Mutex(0)
        let (model, _, _) = try await showingApps { command in
            let answer = scripted.run(command)
            guard command == MacCommand.look.commandLine, isHeldUp.withLock({ $0 }) else { return answer }
            held.withLock { $0 += 1 }
            while isHeldUp.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }
            return answer
        }
        defer { model.disconnect() }
        model.macDesk.beginWatching()
        defer { model.macDesk.endWatching() }
        try await waitUntil { model.frontApp?.name == "Safari" }

        model.keyDown(.rightCommand, source: .hardware)
        if isLatchedToo { model.tapModifier(.command) }
        model.pressKey(.tab)
        #expect(model.frontApp == nil && model.uiState.modifiers.isEmpty)
        // Until ⌘ is up Safari is still in front.
        try await waitUntil { model.frontApp?.name == "Safari" }
        isHeldUp.withLock { $0 = true }
        let early = Task { await model.macDesk.look() }
        try await waitUntil { held.withLock { $0 } > 0 }
        model.keyUp(.rightCommand, source: .hardware)
        #expect(model.frontApp == nil && !model.canPerform(.quit))
        _ = scripted.run(#"open -b "com.apple.mail""#)
        isHeldUp.withLock { $0 = false }
        _ = await early.value
        #expect(model.frontApp?.name != "Safari")
        try await waitUntil { model.frontApp?.name == "Mail" }
        #expect(!scripted.current.asked.contains { $0.contains("terminate") })
    }

    @Test(arguments: [false, true]) func loginPasswordFinishesBeforeAnAppChange(cancelled: Bool) async throws {
        let scripted = ScriptedMac(), hold = Mutex(false), asking = Mutex(false)
        let (model, fixture, _) = try await showingApps { command in
            if command == MacCommand.consoleAndLook.commandLine, hold.withLock({ $0 }) {
                asking.withLock { $0 = true }
                while hold.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(10)) }
            }
            return scripted.run(command)
        }
        defer { hold.withLock { $0 = false }; model.disconnect() }
        model.macDesk.beginWatching()
        defer { model.macDesk.endWatching() }
        try await waitUntil { model.frontApp != nil && model.hasLoginPassword }
        let front = try #require(model.frontApp?.id)
        let command = MacCommand.hide(front).commandLine
        hold.withLock { $0 = true }
        model.pasteLoginPassword()
        try await waitUntil { asking.withLock { $0 } && model.isAnsweringUnlockOffer }
        model.hideApp(front)
        #expect(model.frontApp?.id == front && model.banner?.title == "Waiting for Text")
        if cancelled { model.pressKey(.tab) }
        hold.withLock { $0 = false }
        try await waitUntil { !model.isAnsweringUnlockOffer }
        try await Task.sleep(for: .seconds(SessionModel.questionPatience))
        model.answerLoginPasswordQuestion(types: true)
        try await waitUntil { !model.isAnsweringUnlockOffer }
        _ = await model.macDesk.look()
        #expect(!scripted.current.asked.contains(command))
        #expect(model.inputTally.passwords == (cancelled ? 0 : 1))
        #expect(model.inputTally.typed.isEmpty)
        #expect(typed(fixture.backend.sessions[0]).isEmpty == cancelled)
        model.hideApp(front)
        _ = await model.macDesk.look()
        #expect(scripted.current.asked.filter { $0 == command }.count == 1)
    }

    enum SpeechEnd: CaseIterable { case stopped, cancelled, failed, timeout }

    @Test(arguments: SpeechEnd.allCases) func hideWaitsForDictationToEnd(_ end: SpeechEnd) async throws {
        let scripted = ScriptedMac(), engine = ManualDictation()
        var fixture = try Self.fixture(ssh: scripted)
        fixture.dictation = engine
        let model = try await showingApps(fixture)
        defer { model.disconnect() }
        model.macDesk.beginWatching()
        defer { model.macDesk.endWatching() }
        try await waitUntil { model.frontApp != nil }
        let front = try #require(model.frontApp?.id)
        let command = MacCommand.hide(front).commandLine
        model.startDictation()
        model.hideApp(front)
        #expect(model.isDictating && model.frontApp?.id == front && model.banner?.title == "Waiting for Text")
        if end == .cancelled {
            model.stopDictation()
        } else {
            engine.send(.listening)
            try await waitUntil { model.dictation?.phase == .listening }
            model.hideApp(front)
            #expect(model.banner?.message == "Stop dictation, then try again." && engine.finishes == 0)
            model.stopDictation()
            model.hideApp(front)
            #expect(model.banner?.message == "Wait for dictation to finish, then try again.")
            switch end {
            case .failed: engine.end(throwing: .interrupted)
            case .stopped:
                engine.send(.segment(DictationSegment("last", isFinal: true, start: 0, end: 1)))
                engine.end()
            case .timeout, .cancelled: break
            }
        }
        try await waitUntil { !model.isDictating }
        if end == .failed { #expect(model.dictation?.phase == .failed(.interrupted)) }
        #expect(model.banner?.title != "Waiting for Text")
        engine.send(.segment(DictationSegment("late", isFinal: true, start: 1, end: 2)))
        _ = await model.macDesk.look()
        #expect(!scripted.current.asked.contains(command))
        #expect(typed(fixture.backend.sessions[0]) == (end == .stopped ? "last" : ""))
        model.hideApp(front)
        _ = await model.macDesk.look()
        #expect(scripted.current.asked.filter { $0 == command }.count == 1)
    }

    @Test(arguments: [MacShortcut.hide, .quit], [true, false])
    func anAppStaysInFrontWhileAPasteHoldsTyping(_ shortcut: MacShortcut, succeeds: Bool) async throws {
        let scripted = ScriptedMac()
        let fixture = try Self.fixture(ssh: scripted)
        let model = try await showingApps(fixture)
        defer { model.disconnect() }
        model.macDesk.beginWatching()
        defer { model.macDesk.endWatching() }
        try await waitUntil { model.frontApp != nil }
        let front = try #require(model.frontApp?.id)
        let sync = HeldClipboard(succeeds: succeeds)
        model.clipboard.connected(sync, isEncrypted: true)
        model.paste("first", changeCount: nil)
        try await waitUntil { sync.isHoldingASend }
        model.insertText("rest")
        let before = model.inputRevision
        let command = (shortcut == .hide ? MacCommand.hide(front) : MacCommand.quit(front)).commandLine
        model.perform(shortcut)
        if shortcut == .hide { model.hideApp(front) } else { model.quitApp(front) }
        _ = await model.macDesk.look()
        #expect(model.inputRevision == before && scripted.current.front == front)
        #expect(model.banner?.kind == .information && !scripted.current.asked.contains(command))
        #expect(scripted.current.apps.contains { $0.id == front && !$0.isHidden })
        #expect(model.banner?.message == "Wait for typing or pasting to finish, then try again.")
        sync.finishSend()
        let session = fixture.backend.sessions[0]
        try await waitUntil { session.receivedInput.last == .text("rest") }
        #expect(keys(session).contains(.v) == succeeds)
        if !succeeds { #expect(model.banner?.title == "Couldn’t Paste") }
        #expect(!scripted.current.asked.contains(command))
        model.perform(shortcut)
        _ = await model.macDesk.look()
        #expect(!scripted.current.apps.contains { $0.id == front && !$0.isHidden })
        #expect(scripted.current.asked.filter { $0 == command }.count == 1)
    }

    private func expectQuitDismissal(_ model: SessionModel, named: Bool, by change: () -> Void) throws {
        model.askToQuit()
        let old = try #require(model.quitQuestion)
        #expect((old.app != nil) == named)
        change()
        #expect(model.quitQuestion == nil)
        model.quit(old)
    }

    @Test(arguments: [true, false]) func leavingAppsEndsTheQuitQuestion(named: Bool) async throws {
        let mac = ScriptedMac()
        let fixture = try Self.fixture(ssh: named ? mac : nil)
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        if named { try await showApps(in: model) }
        model.setDeckDocked(true)
        model.setDeckPage(.apps)
        model.macDesk.beginWatching()
        defer { model.macDesk.endWatching() }
        if named { try await waitUntil { model.frontApp != nil } }
        let hide = try #require(ShortcutCatalog.shortcut(withID: "windows.hide"))
        try expectQuitDismissal(model, named: named) { model.openMore(); model.controls.dropMore() }
        try expectQuitDismissal(model, named: named) { model.setDeckPage(.trackpad); model.setDeckPage(.apps) }
        try expectQuitDismissal(model, named: named) { model.setDeckPage(.keyboard); model.setDeckPage(.apps) }
        try expectQuitDismissal(model, named: named) { model.perform(hide) }
        try await settle()
        #expect(keys(fixture.backend.sessions[0]).filter { $0 == .h || $0 == .q } == [.h])
        #expect(!mac.current.asked.contains { $0.contains("terminate") })
    }

    @Test(arguments: [true, false]) func quitCannotWaitBehindAnAppSwitch(askFirst: Bool) async throws {
        let fixture = try Self.fixture(ssh: nil)
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        model.setDeckPage(.apps)
        let sync = HeldClipboard(succeeds: true)
        model.clipboard.connected(sync, isEncrypted: true)
        model.paste("first", changeCount: nil)
        try await waitUntil { sync.isHoldingASend }
        if !askFirst { model.perform(MacShortcut.appSwitcher) }
        model.askToQuit()
        let question = try #require(model.quitQuestion)
        if askFirst { model.perform(MacShortcut.appSwitcher) }
        model.quit(question)
        #expect(model.quitQuestion == nil)
        model.insertText("last")
        sync.finishSend()
        let session = fixture.backend.sessions[0]
        try await waitUntil { session.receivedInput.last == .text("last") }
        #expect(keys(session).filter { $0 == .v || $0 == .tab || $0 == .q } == [.v, .tab])
        model.quit(question)
        #expect(!keys(session).contains(.q))
        model.askToQuit()
        model.quit(try #require(model.quitQuestion))
        #expect(keys(session).count { $0 == .q } == 1)
    }

    @Test(arguments: [true, false]) func aClickOrSwipeDeliveredAfterAskingEndsQuit(swipe: Bool) async throws {
        let fixture = try Self.fixture(ssh: nil)
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        model.setDeckPage(.apps)
        let session = fixture.backend.sessions[0], sync = HeldClipboard(succeeds: true)
        model.clipboard.connected(sync, isEncrypted: true)
        model.paste("first", changeCount: nil)
        try await waitUntil { sync.isHoldingASend }
        if swipe {
            model.setDeckLayout(DeckLayout(in: ViewSize(width: 657, height: 420)), showsKeys: false)
            for (phase, dx, time) in [(TouchSample.Phase.began, 0.0, 1.0), (.moved, -60, 1.1), (.ended, -60, 1.2)] {
                model.handleTouches((1...3).map {
                    TouchSample(id: $0, phase: phase, location: ViewPoint(x: 200 + Double($0) * 50 + dx, y: 200), timestamp: time)
                }, on: .deck)
            }
        } else {
            model.pointerButtons(.primary, at: ViewPoint(x: 200, y: 200))
            model.pointerButtons([], at: ViewPoint(x: 200, y: 200))
        }
        func arrived() -> Bool {
            swipe ? keys(session).contains(.rightArrow) : session.receivedInput.contains { $0.pointer?.buttons == .primary }
        }
        #expect(!arrived())
        model.askToQuit()
        let old = try #require(model.quitQuestion)
        model.insertText("last")
        sync.finishSend()
        try await waitUntil { session.receivedInput.last == .text("last") }
        #expect(arrived() && model.quitQuestion == nil)
        model.quit(old)
        #expect(!keys(session).contains(.q))
        model.askToQuit()
        model.quit(try #require(model.quitQuestion))
        #expect(keys(session).count { $0 == .q } == 1)
    }

    @Test(arguments: [true, false]) func quitEndsWhenTheLastCommandReleasesTheSwitcher(releaseAll: Bool) async throws {
        let fixture = try Self.fixture(ssh: nil)
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        model.setDeckPage(.apps)
        let session = fixture.backend.sessions[0]
        model.keyDown(.rightCommand, source: .hardware)
        model.keyDown(.leftCommand, source: .hardware)
        model.pressKey(.tab)
        #expect(keys(session).contains(.tab))
        model.askToQuit()
        model.quit(try #require(model.quitQuestion))
        #expect(!keys(session).contains(.q))
        model.keyUp(.leftCommand, source: .hardware)
        try expectQuitDismissal(model, named: false) {
            if releaseAll { model.releaseAllInput() } else { model.keyUp(.rightCommand, source: .hardware) }
        }
        #expect(!keys(session).contains(.q))
        model.askToQuit()
        model.quit(try #require(model.quitQuestion))
        #expect(keys(session).count { $0 == .q } == 1)
    }

    @Test func inlineQuitNeverAddsOtherModifiersToCommandQ() async throws {
        let fixture = try Self.fixture(ssh: nil)
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        model.setDeckPage(.apps)
        let session = fixture.backend.sessions[0]
        func chords() -> [KeyModifiers] {
            session.receivedInput.compactMap(\.key).filter { $0.key == .q && $0.phase == .down }.map(\.modifiers)
        }
        model.keyDown(.rightControl, source: .hardware)
        model.askToQuit()
        model.quit(try #require(model.quitQuestion))
        #expect(chords().isEmpty && model.quitQuestion == nil)
        model.keyUp(.rightControl, source: .hardware)
        for locked in [false, true] {
            model.askToQuit()
            let question = try #require(model.quitQuestion)
            model.tapModifier(.shift)
            if locked { model.tapModifier(.shift) }
            #expect(model.uiState.modifiers.state(of: .shift) == (locked ? .locked : .oneShot))
            model.quit(question)
            #expect(chords().isEmpty && model.quitQuestion == nil)
            model.releaseAllInput()
        }
        model.dismissBanner()
        model.setCapsLock(true)
        model.releaseAllInput()
        model.askToQuit()
        let question = try #require(model.quitQuestion)
        model.quit(question)
        #expect(chords().isEmpty && model.quitQuestion == nil)
        #expect(model.banner?.message.contains("Turn off Caps Lock") == true)
        model.setCapsLock(false)
        model.quit(question)
        #expect(chords().isEmpty)
        model.askToQuit()
        model.quit(try #require(model.quitQuestion))
        #expect(chords() == [.leftCommand])
        model.keyDown(.rightCommand, source: .hardware)
        model.keyDown(.q, source: .hardware)
        model.keyUp(.q, source: .hardware)
        model.keyUp(.rightCommand, source: .hardware)
        model.perform(try #require(ShortcutCatalog.shortcut(withID: "windows.quit")))
        #expect(chords() == [.leftCommand, .rightCommand, .leftCommand])
    }

    @Test(arguments: [true, false]) func aLateAnswerLeavesTheNewQuestionAlone(named: Bool) async throws {
        let mac = ScriptedMac()
        let fixture = try Self.fixture(ssh: named ? mac : nil)
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        model.setDeckPage(.apps)
        if named { try await showApps(in: model) }
        model.macDesk.beginWatching()
        defer { model.macDesk.endWatching() }
        if named { try await waitUntil { model.frontApp != nil } }
        model.askToQuit()
        let first = try #require(model.quitQuestion)
        #expect(first.timed(voiceOver: false, switchControl: false) == first)
        #expect(first.timed(voiceOver: true, switchControl: false) == nil)
        #expect(first.timed(voiceOver: false, switchControl: true) == nil)
        #expect(first.timed(voiceOver: false, switchControl: false) == first)
        model.cancelQuit(first)
        model.askToQuit()
        let second = try #require(model.quitQuestion)
        #expect(first != second)
        model.cancelQuit(first)
        #expect(model.quitQuestion == second)
        model.quit(first)
        #expect(model.quitQuestion == second)
        if named {
            model.switchToApp("com.apple.mail")
            try await waitUntil { _ = await model.macDesk.look(); return model.frontApp?.id == "com.apple.mail" }
            model.askToQuit()
            let mail = try #require(model.quitQuestion)
            model.cancelQuit(first)
            model.quit(first)
            #expect(model.quitQuestion == mail)
        }
        try await settle()
        #expect(!keys(fixture.backend.sessions[0]).contains(.q))
        #expect(!mac.current.asked.contains { $0.contains("terminate") })
    }

    @Test(.enabled(if: MacSpacesScript.source != nil)) func changingSpacesWithTheSameAppEndsTheQuestion() async throws {
        let mac = ScriptedMac(.eightSpaces)
        let fixture = try Self.fixture(ssh: mac)
        let model = try await showingApps(fixture)
        defer { model.disconnect() }
        model.macDesk.beginWatching()
        defer { model.macDesk.endWatching() }
        try await waitUntil { await model.macDesk.lookAtMap(); return model.macDesk.map?.isCurrent(1) == true && model.frontApp != nil }
        model.askToQuit()
        let question = try #require(model.quitQuestion)
        mac.change { $0.displays[0].spaces[0].windows[0].frame.0 += 10 }
        await model.macDesk.lookAtMap()
        #expect(model.quitQuestion == question)
        for id in [5, 1] {
            mac.change { $0.displays[0].current = id }
            try await waitUntil { await model.macDesk.lookAtMap(); return model.macDesk.map?.isCurrent(id) == true }
            #expect(model.frontApp == question.app && model.quitQuestion == nil)
        }
        model.quit(question)
        try await settle()
        #expect(!mac.current.asked.contains { $0.contains("terminate") } && keys(fixture.backend.sessions[0]).isEmpty)
    }

    @Test(.enabled(if: MacSpacesScript.source != nil)) func losingTheMapEndsQuitEvenWhenTheSameAppReturns() async throws {
        let mac = ScriptedMac(.eightSpaces), missing = Mutex(false)
        let (model, fixture, _) = try await showingApps { command in
            if command.contains("CGWindowListCopyWindowInfo"), missing.withLock({ $0 }) { return Data() }
            return mac.run(command)
        }
        defer { model.disconnect() }
        model.macDesk.beginWatching()
        defer { model.macDesk.endWatching() }
        try await waitUntil { model.macDesk.map?.isCurrent(1) == true && model.frontApp != nil }
        model.askToQuit()
        let old = try #require(model.quitQuestion)
        missing.withLock { $0 = true }
        try await waitUntil { await model.macDesk.lookAtMap(); return model.macDesk.map == nil }
        #expect(model.frontApp == old.app && model.quitQuestion == nil)
        mac.change { $0.displays[0].current = 5 }
        missing.withLock { $0 = false }
        try await waitUntil { await model.macDesk.lookAtMap(); return model.macDesk.map != nil }
        #expect(model.frontApp == old.app && model.quitQuestion == nil)
        model.quit(old)
        try await settle()
        #expect(!mac.current.asked.contains { $0.contains("terminate") } && keys(fixture.backend.sessions[0]).isEmpty)
    }

    @Test(arguments: [true, false]) func aRestoredShellDoesNotRestoreTheQuitQuestion(answerWhileLost: Bool) async throws {
        let mac = ScriptedMac(), closed = Mutex(false)
        let (model, fixture, connector) = try await showingApps { command in
            if closed.withLock({ $0 }) { throw TransportError.closed }
            return mac.run(command)
        }
        defer { model.disconnect() }
        model.macDesk.beginWatching()
        defer { model.macDesk.endWatching() }
        try await waitUntil { model.frontApp != nil }
        model.askToQuit()
        let question = try #require(model.quitQuestion)
        let front = try #require(question.app)
        let (replies, resume) = AsyncStream<Void>.makeStream()
        defer { resume.finish() }
        let ready = Task { for await _ in replies {} }
        connector.server.shell = { command in
            await ready.value
            return mac.run(command)
        }
        closed.withLock { $0 = true }
        _ = await model.macDesk.look()
        try await waitUntil { connector.logins.count == 2 && model.macDesk.state == nil }
        #expect(model.quitQuestion == nil)
        if answerWhileLost { model.quit(question) }
        resume.finish()
        try await waitUntil { model.frontApp == front }
        #expect(model.quitQuestion == nil)
        model.quit(question)
        try await settle()
        #expect(!mac.current.asked.contains { $0.contains("terminate") } && keys(fixture.backend.sessions[0]).isEmpty)
        model.askToQuit()
        model.quit(try #require(model.quitQuestion))
        try await waitUntil { !mac.current.apps.contains { $0.id == front.id } }
        #expect(mac.current.asked.filter { $0.contains("terminate") } == [MacCommand.quit(front.id).commandLine])
        #expect(keys(fixture.backend.sessions[0]).isEmpty)
    }

    /// The question is about one app. Another in front ends it, and its answer then quits nothing.
    @Test(arguments: [true, false]) func quitIsForTheAppThatTheQuestionNamed(byMiniBook: Bool) async throws {
        let scripted = ScriptedMac()
        let fixture = try Self.fixture(ssh: scripted)
        let model = try await showingApps(fixture)
        defer { model.disconnect() }
        model.macDesk.beginWatching()
        defer { model.macDesk.endWatching() }
        try await waitUntil { model.frontApp != nil }
        let front = try #require(model.frontApp)
        func quits() -> [String] { scripted.current.asked.filter { $0.contains("terminate") } }

        model.askToQuit()
        let asked = try #require(model.quitQuestion)
        #expect(asked.app == front)
        model.cancelQuit(asked)
        #expect(model.quitQuestion == nil)
        model.quit(asked)
        model.askToQuit()
        let current = try #require(model.quitQuestion)
        // The person switches, or the Mac does.
        if byMiniBook { model.switchToApp("com.apple.mail") } else { scripted.change { $0.front = "com.apple.mail" } }
        try await waitUntil { _ = await model.macDesk.look(); return model.frontApp?.id == "com.apple.mail" }
        #expect(model.quitQuestion == nil)
        // Let the Mac bring it back without a local action cancelling the question.
        scripted.change { $0.front = front.id }
        try await waitUntil { _ = await model.macDesk.look(); return model.frontApp == front }
        #expect(model.quitQuestion == nil)
        model.quit(current)
        try await settle()
        #expect(quits().isEmpty)

        model.askToQuit()
        model.quit(try #require(model.quitQuestion))
        #expect(model.quitQuestion == nil)
        try await waitUntil { !scripted.current.apps.contains { $0.id == front.id } }
        #expect(quits() == [MacCommand.quit(front.id).commandLine] && keys(fixture.backend.sessions[0]).isEmpty)
    }

    /// Without SSH nobody knows which app that is, so the question goes as soon as MiniBook may have brought another forward.
    @Test func withoutSSHQuitAsksAboutTheAppInFront() async throws {
        let fixture = try Self.fixture(ssh: nil)
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        model.setDeckPage(.apps)
        let session = fixture.backend.sessions[0]
        let left = try #require(ShortcutCatalog.shortcut(withID: "system.spaceLeft"))
        try expectQuitDismissal(model, named: false) { model.perform(MacShortcut.hide) }
        try expectQuitDismissal(model, named: false) { model.perform(MacShortcut.appSwitcher) }
        try expectQuitDismissal(model, named: false) { model.perform(left) }
        try expectQuitDismissal(model, named: false) { model.goToSpace(2) }
        try expectQuitDismissal(model, named: false) { model.switchToApp("com.apple.mail") }
        try expectQuitDismissal(model, named: false) {
            // On another app's window, for all that is known.
            model.pointerButtons(.primary, at: ViewPoint(x: 200, y: 200))
            model.pointerButtons([], at: ViewPoint(x: 200, y: 200))
        }
        #expect(!keys(session).contains(.q))
        // ⌘Q of a keyboard asks nothing, and the question would be about the next app.
        model.askToQuit()
        let asked = try #require(model.quitQuestion)
        model.perform(MacShortcut.quit)
        #expect(model.quitQuestion == nil && keys(session).count { $0 == .q } == 1)
        model.quit(asked)
        #expect(keys(session).count { $0 == .q } == 1)
        // Anything else leaves it.
        model.askToQuit()
        model.perform(MacShortcut.spotlight)
        model.quit(try #require(model.quitQuestion))
        #expect(model.quitQuestion == nil && keys(session).count { $0 == .q } == 2)
    }

    /// Hide and Quit go to the app shown in front, and never as keys to one the Mac brought forward meanwhile.
    @Test func hideAndQuitNeverFallBackToKeysWhileTheAppsAreShown() async throws {
        let scripted = ScriptedMac()
        let fixture = try Self.fixture(ssh: scripted)
        let model = try await showingApps(fixture)
        defer { model.disconnect() }
        model.macDesk.beginWatching()
        defer { model.macDesk.endWatching() }
        try await waitUntil { model.frontApp != nil }
        #expect(model.canPerform(.hide) && model.canPerform(.quit))
        model.perform(MacShortcut.hide)
        #expect(model.frontApp?.id == nil)
        // Nothing in front to act on, so the keys are off.
        #expect(!model.canPerform(.hide) && !model.canPerform(.quit) && model.canPerform(.appSwitcher))
        model.perform(MacShortcut.quit)
        try await waitUntil { scripted.current.apps[1].isHidden }
        try await settle()
        #expect(keys(fixture.backend.sessions[0]).isEmpty)
        #expect(!scripted.current.asked.contains { $0.contains("terminate") })
    }

    /// Quit and Hide on the toolbar, or recorded for it, are for the app on its way to the front.
    @Test(.enabled(if: MacSpacesScript.source != nil)) func theToolbarQuitsNothingWhileAnotherAppComesForward() async throws {
        let scripted = ScriptedMac(.fourSpaces), isHeldUp = Mutex(false)
        let (model, fixture, _) = try await showingApps { command in
            while isHeldUp.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }
            return scripted.run(command)
        }
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        scripted.play(on: session)
        model.macDesk.beginWatching()
        defer { model.macDesk.endWatching() }
        try await waitUntil { model.macDesk.map != nil }
        let recorded = try #require(RecordedShortcut(.q, modifiers: .rightCommand))
        let pins: [SessionCommand] = [.shortcut(MacShortcut.quit.shortcut), .shortcut(MacShortcut.hide.shortcut), recorded.command]
        // A Space goes the same way as a shortcut for one.
        model.setPasswordEntryPresented(true)
        model.setPasswordEntryPresented(false)
        model.goToSpace(2)
        #expect(model.holdsKeysBack && model.macDesk.destination == nil)
        try await waitUntil { !model.holdsKeysBack }
        isHeldUp.withLock { $0 = true }
        model.goToSpace(2)
        for pin in pins { #expect(model.run(pin) == .disabled) }
        #expect(session.receivedInput.compactMap(\.key).isEmpty)
        #expect(try model.run(.shortcut(#require(ShortcutCatalog.shortcut(withID: "system.spotlight")))) == .done)
        isHeldUp.withLock { $0 = false }
        try await waitUntil { model.macDesk.destination == nil }
        #expect(scripted.current.displays[0].current == 2 && !keys(session).contains(.q) && !keys(session).contains(.h))
        try await waitUntil { !model.macDesk.isChangingApps }

        // Nor once the Space is no longer waited for, with the page closed, or for an app of the list.
        isHeldUp.withLock { $0 = true }
        model.switchToApp("com.apple.Safari")
        #expect(model.macDesk.destination == nil && pins.allSatisfy { model.run($0) == .disabled })
        #expect(!keys(session).contains(.q) && !keys(session).contains(.h))
        isHeldUp.withLock { $0 = false }
        try await waitUntil { !model.macDesk.isChangingApps }
        for pin in pins { #expect(model.run(pin) == .done) }
        #expect(keys(session).contains(.q) && keys(session).contains(.h))
    }

    /// The card foot, window, menu and VoiceOver action all go through goToSpace.
    @Test(.enabled(if: MacSpacesScript.source != nil), arguments: [false, true])
    func fittedTailRemoteLeavesAnUnshownSpaceAlone(primary: Bool) async throws {
        let monitor = "AAAAAAAA-0000-0000-0000-000000000001", fitted = "BBBBBBBB-0000-0000-0000-000000000002"
        var desktop = ScriptedMac.Mac.twoDisplays
        desktop.displays[0].id = fitted
        desktop.displays[1].id = monitor
        desktop.displays[1].frame.x = primary ? 0 : 1512
        desktop.displays[1].frame.y = 0
        desktop.displays[0].frame.x = primary ? -1512 : 0
        let mac = ScriptedMac(desktop)
        var fixture = try Self.fixture(ssh: mac)
        fixture.computer.display = .fitToDevice
        let model = try await showingApps(fixture)
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        mac.play(on: session)
        model.macDesk.beginWatching()
        defer { model.macDesk.endWatching() }
        try await waitUntil { model.macDesk.map?.showsEverySpace == true }
        let chosen = TailRemoteHost.Display(id: "virtual", isVirtual: true)
        let screen = TailRemoteHost.Display(id: monitor.lowercased(), primary: primary, isVirtual: false)
        model.tailRemoteDisplays = TailRemoteBackend.MacDisplays(shown: chosen, available: [screen])
        let requests = mac.current.asked.count
        // Cover both arguments used by the card and varied window, menu and accessibility targets.
        for (space, app) in [(6, nil), (5, "com.apple.dt.Xcode"), (6, "com.apple.finder"), (8, "com.apple.MobileSMS")] as [(Int, String?)] {
            model.goToSpace(space, bringing: app)
            #expect(model.macDesk.destination == nil)
            #expect(model.banner?.title == "Space on Another Display")
            #expect(model.banner?.message.contains("Fit This Device") == primary)
            model.dismissBanner()
        }
        try await settle()
        #expect(mac.current.displays[0].current == 1)
        #expect(mac.current.displays[1].current == 5 && mac.current.pointer == 0 && mac.current.front == "com.apple.Safari")
        #expect(!mac.current.asked.dropFirst(requests).contains { $0.contains("CGWarpMouseCursorPosition") || $0.contains("open -b") })
        #expect(keys(session).isEmpty)
        model.goToSpace(2)
        try await waitUntil { mac.current.displays[0].current == 2 && model.macDesk.destination == nil }
        for app in ["com.apple.Safari", "com.apple.mail", "com.apple.Safari"] {
            model.goToSpace(1, bringing: app)
            try await waitUntil { mac.current.front == app && mac.current.displays[0].current == 1 && model.macDesk.destination == nil }
        }
        // A newly connected display is not in the session’s inventory.
        model.tailRemoteDisplays = TailRemoteBackend.MacDisplays(shown: chosen, available: [.init(id: UUID().uuidString)])
        model.goToSpace(6)
        try await waitUntil { mac.current.displays[1].current == 6 }
    }

    @Test(.enabled(if: MacSpacesScript.source != nil), arguments: [false, true])
    func theSimpleListAndComputersDisplaysKeepTheirAppActions(simple: Bool) async throws {
        var desktop = ScriptedMac.Mac.twoDisplays
        desktop.displays[0].id = UUID().uuidString
        desktop.displays[1].id = UUID().uuidString
        desktop.tellsEverySpace = !simple
        let mac = ScriptedMac(desktop)
        var fixture = try Self.fixture(ssh: mac)
        fixture.computer.display = simple ? .fitToDevice : .remoteDisplays
        let model = try await showingApps(fixture)
        defer { model.disconnect() }
        model.macDesk.beginWatching()
        defer { model.macDesk.endWatching() }
        try await waitUntil { model.macDesk.map?.showsEverySpace == !simple }
        let shown = TailRemoteHost.Display(id: desktop.displays[0].id, primary: true)
        let other = TailRemoteHost.Display(id: desktop.displays[1].id)
        model.tailRemoteDisplays = simple
            ? .init(shown: .init(id: "virtual", isVirtual: true), available: [other])
            : .init(shown: shown, available: [shown, other])
        let target = try #require(model.macDesk.map?.displays.last?.current)
        model.goToSpace(target, bringing: "com.apple.dt.Xcode")
        try await waitUntil { mac.current.front == "com.apple.dt.Xcode" }
        #expect(model.banner?.title != "Space on Another Display")
    }

    enum Interruption: CaseIterable { case movedPointer, clicked, typed, sessionLost, switchedApps, steppedByHand }

    /// What happens while the Mac's pointer is on its way to another display, for longer than anybody expects.
    /// Moving the pointer is not yet being at something else. No key stays down.
    @Test(.enabled(if: MacSpacesScript.source != nil), arguments: Interruption.allCases)
    func aSpaceOnAnotherDisplayIsGivenUpForWhatThePersonDoesInstead(_ interruption: Interruption) async throws {
        let scripted = ScriptedMac(.twoDisplays), isHeldUp = Mutex(true), waiting = Mutex(0)
        let (model, fixture, _) = try await showingApps { command in
            if command.contains("CGWarpMouseCursorPosition") {
                waiting.withLock { $0 += 1 }
                while isHeldUp.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }
            }
            return scripted.run(command)
        }
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        model.macDesk.beginWatching()
        defer { model.macDesk.endWatching() }
        try await waitUntil { model.macDesk.map != nil }
        model.goToSpace(6)
        try await waitUntil { waiting.withLock { $0 } > 0 }
        let place = ViewPoint(x: 100, y: 100)
        switch interruption {
        case .movedPointer: model.pointerMoved(to: place)
        case .clicked:
            model.pointerButtons(.primary, at: place)
            model.pointerButtons([], at: place)
        case .typed: model.pressKey(.a)
        case .sessionLost:
            session.simulateDisconnect(.connectionLost(detail: ""))
            try await waitUntil { fixture.backend.attempts == 2 && model.phase == .connected }
        case .switchedApps: model.perform(MacShortcut.appSwitcher)
        case .steppedByHand: model.perform(MacSpaceStep.previous.shortcut)
        }
        #expect((model.macDesk.destination != nil) == [.movedPointer, .clicked, .typed].contains(interruption))
        try await Task.sleep(for: MacDesk.busyPatience + .milliseconds(100))
        isHeldUp.withLock { $0 = false }
        try await waitUntil { model.macDesk.destination == nil }
        // Control stays down for a moment after the last arrow.
        try await waitUntil {
            let keys = fixture.backend.sessions.last?.receivedInput.compactMap(\.key) ?? []
            return keys.count(where: { $0.phase == .down }) == keys.count(where: { $0.phase == .up })
        }
        try await settle()
        for each in fixture.backend.sessions {
            #expect(keys(each).contains(.rightArrow) == (interruption == .movedPointer && each === session))
            let keys = each.receivedInput.compactMap(\.key)
            if each === fixture.backend.sessions.last { #expect(keys.count(where: { $0.phase == .down }) == keys.count(where: { $0.phase == .up })) }
        }
    }

    /// A paste holds up the keys behind it, which are still those of the way.
    @Test(.enabled(if: MacSpacesScript.source != nil)) func aPasteDoesNotStopTheWayToASpace() async throws {
        let scripted = ScriptedMac(.fourSpaces)
        let (model, fixture, _) = try await showingApps { scripted.run($0) }
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        scripted.play(on: session)
        model.macDesk.beginWatching()
        defer { model.macDesk.endWatching() }
        try await waitUntil { model.macDesk.map != nil }
        let press = try #require(model.macDesk.pressArrow)
        var hasPasted = false
        model.macDesk.pressArrow = { step in
            if !hasPasted {
                hasPasted = true
                model.pasteFromHardwareKeyboard("Copied here", changeCount: nil)
            }
            press(step)
        }
        // Pressed before the tap, however late a paste lets it through.
        model.pasteFromHardwareKeyboard("Copied here", changeCount: nil)
        model.perform(MacShortcut.appSwitcher)
        model.goToSpace(4)
        try await waitUntil { model.macDesk.destination == nil }
        #expect(hasPasted && keys(session).count(where: { $0 == .rightArrow }) == 3 && scripted.current.displays[0].current == 4)
    }

    /// A session on the first of four Spaces with a paste on its way to the Mac, and how often a trip has waited for it.
    @MainActor private final class HeldPaste {
        let model: SessionModel, session: SimulatedSession, scripted: ScriptedMac, sync = HeldClipboard(succeeds: true)
        var waits = 0
        init(_ model: SessionModel, _ session: SimulatedSession, _ scripted: ScriptedMac) { (self.model, self.session, self.scripted) = (model, session, scripted) }

        /// Taps a Space, whose way is found but not begun while the paste holds up its keys.
        func tap(_ space: MacMap.Space.ID) async throws {
            let isHeldUp = model.macDesk.areKeysHeldUp
            model.macDesk.areKeysHeldUp = { [weak self] in
                guard isHeldUp?() == true else { return false }
                self?.waits += 1
                return true
            }
            model.goToSpace(space)
            try await waitUntil { self.waits > 0 }
            #expect(model.macDesk.destination == space)
        }
    }

    private func heldPaste() async throws -> HeldPaste {
        let scripted = ScriptedMac(.fourSpaces)
        let (model, fixture, _) = try await showingApps { scripted.run($0) }
        let paste = HeldPaste(model, fixture.backend.sessions[0], scripted)
        scripted.play(on: paste.session)
        model.macDesk.beginWatching()
        try await waitUntil { model.macDesk.map != nil }
        model.clipboard.connected(paste.sync, isEncrypted: true)
        model.paste("Copied here", changeCount: nil)
        try await waitUntil { paste.sync.isHoldingASend }
        return paste
    }

    /// Typed before the tap, it is not what the person does after it, however late it comes.
    @Test(.enabled(if: MacSpacesScript.source != nil)) func textAPasteHeldUpBeforeTheTapKeepsTheWay() async throws {
        let paste = try await heldPaste(), model = paste.model, session = paste.session
        defer { model.disconnect() }
        model.insertText("rest")
        try await paste.tap(3)
        try await Task.sleep(for: MacDesk.busyPatience + .milliseconds(100))
        #expect(!typed(session).contains("rest"))
        paste.sync.finishSend()
        try await waitUntil { model.macDesk.destination == nil }
        #expect(typed(session) == "rest" && keys(session).count(where: { $0 == .rightArrow }) == 2)
        #expect(paste.scripted.current.displays[0].current == 3 && model.banner == nil)
    }

    /// Pressed before the tap, it takes the Mac to another Space than the one the way was found from.
    @Test(.enabled(if: MacSpacesScript.source != nil), arguments: [false, true])
    func anArrowAPasteHeldUpBeforeTheTapStillLeadsThere(isClosed: Bool) async throws {
        let paste = try await heldPaste(), model = paste.model, session = paste.session
        defer { model.disconnect() }
        model.perform(MacSpaceStep.next.shortcut)
        try await paste.tap(3)
        #expect(!keys(session).contains(.rightArrow))
        if isClosed { model.macDesk.endWatching() }
        paste.sync.finishSend()
        try await waitUntil { model.macDesk.destination == nil }
        // The Mac follows a moment later, also what would be one too many.
        try await Task.sleep(for: .milliseconds(300))
        #expect(paste.scripted.current.displays[0].current == 3 && keys(session).count(where: { $0 == .rightArrow }) == 2)
        #expect(model.banner == nil)
    }

    /// Given after the tap, it takes the place of the way also where a paste holds it up.
    @Test(.enabled(if: MacSpacesScript.source != nil)) func anArrowAPasteHeldUpAfterTheTapEndsTheWay() async throws {
        let paste = try await heldPaste(), model = paste.model, session = paste.session
        defer { model.disconnect() }
        try await paste.tap(4)
        model.perform(MacSpaceStep.next.shortcut)
        #expect(model.macDesk.destination == 4 && !keys(session).contains(.rightArrow))
        paste.sync.finishSend()
        try await waitUntil { model.macDesk.destination == nil }
        try await Task.sleep(for: .milliseconds(600))
        #expect(paste.scripted.current.displays[0].current == 2 && keys(session).count(where: { $0 == .rightArrow }) == 1)
        #expect(model.banner == nil)
    }

    @Test(.enabled(if: MacSpacesScript.source != nil)) func aSpaceThatIsNotReachedIsToldOf() async throws {
        let scripted = ScriptedMac(.twoDisplays)
        let (model, fixture, _) = try await showingApps { scripted.run($0) }
        defer { model.disconnect() }
        model.macDesk.beginWatching()
        defer { model.macDesk.endWatching() }
        try await waitUntil { model.macDesk.map != nil }
        scripted.change { $0.holdsPointer = true }
        model.goToSpace(6)
        try await waitUntil { model.banner != nil }
        #expect(model.banner?.title == "Couldn’t Go to That Space" && model.macDesk.destination == nil)
        #expect(keys(fixture.backend.sessions[0]).isEmpty)
    }

    /// Control-arrow goes to another Space from any keyboard or button, with another app in front there.
    @Test func goingToAnotherSpaceForgetsTheAppInFront() async throws {
        let isBroken = Mutex(false), scripted = ScriptedMac(.fourSpaces)
        let (model, fixture, _) = try await showingApps { command in
            isBroken.withLock { $0 } && command.contains("lsappinfo") ? Data() : scripted.run(command)
        }
        defer { model.disconnect() }
        model.macDesk.beginWatching()
        defer { model.macDesk.endWatching() }
        for press in [
            { model.step(.next) },
            {
                model.keyDown(.leftControl, source: .hardware)
                model.keyDown(.rightArrow, source: .hardware)
                model.keyUp(.rightArrow, source: .hardware)
                model.keyUp(.leftControl, source: .hardware)
            },
        ] {
            try await waitUntil { model.canPerform(.quit) }
            press()
            #expect(model.frontApp == nil && !model.canPerform(.quit))
        }
        model.pressKey(.rightArrow)
        #expect(keys(fixture.backend.sessions[0]).count(where: { $0 == .rightArrow }) == 3)
        guard MacSpacesScript.source != nil else { return }
        // The Mac's own settings leave no way there, which only a banner can tell.
        scripted.change { ($0.canStep, $0.followsApps) = (false, false) }
        try await waitUntil { model.macDesk.map != nil }
        let revision = model.inputRevision
        var marked = "かな"
        model.takeMarkedText = {
            defer { marked = "" }
            return marked
        }
        model.goToSpace(1)
        try await waitUntil { model.macDesk.destination == nil }
        #expect(model.inputRevision == revision && marked == "かな")
        model.goToSpace(4)
        try await waitUntil { model.banner?.title == "Space Shortcuts Are Off" }
        #expect(model.inputRevision == revision && marked == "かな")
        model.takeMarkedText = nil
        scripted.change { ($0.canStep, $0.followsApps) = (true, true) }
        // Nor do the keys take over where the Mac stops answering on the way.
        try await waitUntil { model.canPerform(.quit) && model.macDesk.map != nil }
        isBroken.withLock { $0 = true }
        model.goToSpace(4)
        for _ in 0..<2 where model.macDesk.state != nil { _ = await model.macDesk.look() }
        #expect(model.macDesk.state == nil && model.macDesk.destination == 4)
        #expect(!model.canPerform(.quit) && !model.canPerform(.hide))
        model.perform(MacShortcut.quit)
        #expect(!keys(fixture.backend.sessions[0]).contains(.q))
    }

    /// How often the setting alone was asked for.
    private func checks(_ scripted: ScriptedMac) -> Int { scripted.current.asked.count { $0 == MacCommand.steps.commandLine } }

    private nonisolated static let spaceButtons = ["system.spaceLeft", "system.spaceRight"].compactMap(ShortcutCatalog.shortcut(withID:))

    /// The page learned that the shortcuts are off, and is closed when a pinned button is tapped.
    @Test(.enabled(if: MacSpacesScript.settings != nil), arguments: spaceButtons)
    func aPinnedSpaceButtonSaysThatTheMacsShortcutsAreOff(_ button: Shortcut) async throws {
        var mac = ScriptedMac.Mac.fourSpaces
        mac.canStep = false
        let scripted = ScriptedMac(mac)
        let (model, fixture, _) = try await showingApps { scripted.run($0) }
        defer { model.disconnect() }
        func arrows() -> Int { keys(fixture.backend.sessions[0]).count { $0 == button.key } }
        model.macDesk.beginWatching()
        try await waitUntil { model.macDesk.map != nil }
        model.macDesk.endWatching()
        let maps = scripted.current.asked.count { $0.contains("CGWindowListCopyWindowInfo") }

        #expect(model.run(.shortcut(button)) == .done && arrows() == 1, "the key does not wait for the check")
        try await waitUntil { model.banner?.title == "Space Shortcuts Are Off" }
        #expect(checks(scripted) == 0, "the page had already asked")
        // Once told, a person may have turned them on: that is asked about anew, until they are.
        model.dismissBanner()
        model.run(.shortcut(button))
        try await waitUntil { model.banner != nil }
        model.dismissBanner()
        scripted.change { $0.canStep = true }
        for _ in 0..<3 {
            model.run(.shortcut(button))
            try await waitUntil { checks(scripted) == 2 }
            try await settle()
        }
        #expect(model.banner == nil && checks(scripted) == 2 && arrows() == 5)
        #expect(scripted.current.asked.count { $0.contains("CGWindowListCopyWindowInfo") } == maps, "the Spaces are the page's to ask for")
    }

    /// Told on the page, too, a person may have turned them on by the time they use the toolbar.
    @Test(.enabled(if: MacSpacesScript.settings != nil)) func whatThePageHasExplainedIsAskedAboutAnew() async throws {
        let scripted = ScriptedMac(.fourSpaces)
        scripted.change { $0.canStep = false }
        let (model, _, _) = try await showingApps { scripted.run($0) }
        defer { model.disconnect() }
        model.macDesk.beginWatching()
        try await waitUntil { model.macDesk.map != nil }
        model.macDesk.endWatching()
        model.step(.next)
        #expect(model.banner?.title == "Space Shortcuts Are Off")
        model.dismissBanner()
        scripted.change { $0.canStep = true }
        model.run(.shortcut(Self.spaceButtons[1]))
        try await waitUntil { checks(scripted) == 1 }
        try await settle()
        #expect(model.banner == nil)
    }

    /// With no clear answer the keys are pressed and nothing is said, and the Mac is not asked again.
    @Test(arguments: ["", "null", "0", "sh: osascript: command not found", nil])
    func aPinnedSpaceButtonSaysNothingWithoutAClearAnswer(_ answer: String?) async throws {
        let scripted = ScriptedMac(.fourSpaces)
        let (model, fixture, _) = try await showingApps { command in
            let known = scripted.run(command)
            guard command == MacCommand.steps.commandLine else { return known }
            guard let answer else { throw TransportError.tunnel(detail: "channel refused") }
            return Data(answer.utf8)
        }
        defer { model.disconnect() }
        for button in Self.spaceButtons { #expect(model.run(.shortcut(button)) == .done) }
        try await waitUntil { MacSpacesScript.settings == nil || checks(scripted) == 1 }
        try await settle()
        model.run(.shortcut(Self.spaceButtons[0]))
        try await settle()
        #expect(model.banner == nil && checks(scripted) <= 1 && model.macDesk.state != nil)
        #expect(keys(fixture.backend.sessions[0]).count { $0 == .leftArrow || $0 == .rightArrow } == 3)
    }

    /// Only over a connection the person asked to see apps with, which is never made for this.
    @Test func aPinnedSpaceButtonNeverSignsIn() async throws {
        let scripted = ScriptedMac(.fourSpaces)
        scripted.change { $0.canStep = false }
        let model = try await Self.fixture(ssh: scripted).connectedModel()
        defer { model.disconnect() }
        for _ in 0..<2 { model.run(.shortcut(Self.spaceButtons[0])) }
        try await settle()
        #expect(model.prompts.pending == nil && model.banner == nil && scripted.current.asked.isEmpty)

        try await showApps(in: model)
        model.macDesk.beginWatching()
        try await waitUntil { model.macDesk.map != nil }
        model.macDesk.endWatching()
        model.setShowsWindows(false)
        model.run(.shortcut(Self.spaceButtons[0]))
        try await settle()
        #expect(model.prompts.pending == nil && model.banner == nil && checks(scripted) == 0)
    }

    /// A recorded combination is only those keys, which an app may have a use of its own for.
    @Test func aRecordedControlArrowIsNotExplained() async throws {
        let scripted = ScriptedMac(.fourSpaces)
        scripted.change { $0.canStep = false }
        let (model, _, _) = try await showingApps { scripted.run($0) }
        defer { model.disconnect() }
        for key in [KeyCode.leftArrow, .digit1] {
            #expect(model.run(try #require(RecordedShortcut(key, modifiers: .leftControl)).command) == .done)
        }
        try await settle()
        #expect(model.banner == nil && checks(scripted) == 0)
    }

    /// Pressed twice in a row, Control starts Dictation on a Mac.
    @Test(.enabled(if: MacSpacesScript.source != nil)) func controlIsHeldAllTheWayToASpace() async throws {
        let scripted = ScriptedMac(.fourSpaces)
        let (model, fixture, _) = try await showingApps { scripted.run($0) }
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        scripted.play(on: session)
        model.macDesk.beginWatching()
        defer { model.macDesk.endWatching() }
        try await waitUntil { model.macDesk.map != nil }
        func strokes() -> [String] {
            session.receivedInput.compactMap(\.key).map { "\($0.key == .leftControl ? "control" : $0.key == .rightArrow ? "right" : "other") \($0.phase)" }
        }
        model.goToSpace(4)
        try await waitUntil { strokes().last == "control up" }
        #expect(strokes() == ["control down"] + Array(repeating: ["right down", "right up"], count: 3).joined() + ["control up"])
        try await waitUntil { model.macDesk.destination == nil }
        #expect(scripted.current.displays[0].current == 4)

        // Whatever else is pressed on the way is not pressed with Control.
        model.goToSpace(1)
        try await waitUntil { strokes().last == "other down" && strokes().count > 8 }
        model.pressKey(.a)
        let typed = try #require(session.receivedInput.compactMap(\.key).last { $0.key == .a && $0.phase == .down })
        #expect(!typed.modifiers.hasControl && strokes().suffix(3).first == "control up")

        // Control Center covers the app without sending it to the background.
        try await waitUntil { model.macDesk.destination == nil }
        let far = scripted.current.displays[0].current == 1 ? 4 : 1, before = strokes().count
        model.goToSpace(far)
        try await waitUntil { strokes().count >= before + 3 }
        model.sceneDidResignActive()
        #expect(session.receivedInput.last == .releaseAll && model.macDesk.destination == nil)
        try await Task.sleep(for: .milliseconds(500))
        #expect(session.receivedInput.last == .releaseAll)
        model.sceneDidBecomeActive()
    }

    /// So do two quick taps on a button or key for a Space or Mission Control, unless it stays down between them.
    @Test(arguments: [false, true]) func quickTapsPressControlOnce(isFnLocked: Bool) async throws {
        let (model, fixture, _) = try await showingApps { [scripted = ScriptedMac(.fourSpaces)] in scripted.run($0) }
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        func strokes() -> [KeyEvent] { session.receivedInput.compactMap(\.key) }
        func controlDowns() -> [KeyEvent] { strokes().filter { $0.key == .leftControl && $0.phase == .down } }
        let missionControl = try #require(ShortcutCatalog.shortcut(withID: "system.missionControl"))
        // It stays on this device.
        if isFnLocked { for _ in 0..<2 { model.tapModifier(.function) } }
        let taps: [() -> Void] = [{ model.step(.next) }, { model.step(.next) }, { model.step(.previous) }, { model.run(.shortcut(missionControl)) }]
        for (index, tap) in taps.enumerated() {
            tap()
            // Before and after its key has come up.
            try await Task.sleep(for: .milliseconds(index == 0 ? 20 : 150))
        }
        #expect(controlDowns().count == 1 && strokes().last?.key == .upArrow)
        #expect(strokes().filter { $0.phase == .down }.dropFirst().map(\.key) == [.rightArrow, .rightArrow, .leftArrow, .upArrow])
        #expect(strokes().filter { $0.phase == .down }.dropFirst().allSatisfy { $0.modifiers.hasControl })
        // It does not stay down for good, and then not for what else is pressed.
        try await waitUntil { strokes().last?.key == .leftControl && strokes().last?.phase == .up }
        model.step(.next)
        model.pressKey(.a)
        let last = strokes().suffix(4)
        #expect(controlDowns().count == 2 && last.map(\.key) == [.rightArrow, .leftControl, .a, .a] && last.last?.modifiers.hasControl == false)
    }

    /// The Mac's answers take no time on it, however busy the computer that runs the tests, and nor does the wait for
    /// a lock screen that never asks.
    private static var promptAnswers: StillClock { StillClock { $0 == SessionModel.fieldInterval ? .passes : .usual } }

    /// A session showing apps whose Mac answers with `shell`, and pauses before it reconnects by itself.
    private func showingApps(from scenarios: [SimulationScenario]? = nil, reconnectingAfter delay: Duration = .milliseconds(10), clock: any AppClock = TurnClock(), shell: @escaping @Sendable (String) async throws -> Data) async throws -> (SessionModel, Fixture, ScriptedSSHConnector) {
        var fixture = try Self.fixture()
        if let scenarios { fixture.backend = RecordingBackend(scenarios) }
        fixture.reconnection.initialDelay = delay
        fixture.reconnection.maximumDelay = delay
        fixture.clock = clock
        var server = ScriptedSSHConnector.Server()
        server.shell = shell
        let connector = ScriptedSSHConnector(server)
        fixture.ssh = SSHServices(connector: connector, hostKeys: InMemoryKnownHostsStore(), keys: SSHKeyStore(secrets: fixture.secrets))
        return (try await showingApps(fixture), fixture, connector)
    }

    /// Any connection wakes a sleeping Mac: the session and the one for the apps end, nothing is asked
    /// or dialled again, and leaving the app and returning changes nothing. Connecting still works.
    @Test func puttingTheMacToSleepEndsTheSessionUntilTheUserConnects() async throws {
        let scripted = ScriptedMac()
        let (model, fixture, connector) = try await showingApps { scripted.run($0) }
        defer { model.disconnect() }
        model.macDesk.beginWatching()
        defer { model.macDesk.endWatching() }
        let logins = connector.logins.count
        model.sleepMac()
        try await waitUntil { model.phase == .ended(.userInitiated) }
        #expect(!model.files.isSignedIn && !model.canSleepMac)
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        model.sceneDidResignActive()
        model.sceneDidEnterBackground()
        await model.backgroundTimeExpired()
        model.sceneWillEnterForeground()
        model.sceneDidBecomeActive()
        try await Task.sleep(for: .milliseconds(300))
        #expect(model.phase == .ended(.userInitiated))
        #expect(fixture.backend.attempts == 1 && connector.logins.count == logins)
        #expect(scripted.current.asked.last?.contains("pmset sleepnow") == true)

        // From the disconnected screen. A connection lost after that comes back by itself again.
        model.reconnect()
        try await waitUntil { model.phase == .connected }
        #expect(fixture.backend.attempts == 2)
        fixture.backend.sessions[1].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { fixture.backend.attempts == 3 && model.phase == .connected }
    }

    /// The connection for files can outlast the screen's. What was dropped before is not sent over it, and
    /// the next session says so, but not after Sleep.
    @Test(arguments: [false, true]) func aDropIsNotSentOverAFilesConnectionThatSurvives(sleeps: Bool) async throws {
        let scripted = ScriptedMac()
        let (model, fixture, connector) = try await showingApps { scripted.run($0) }
        defer { model.disconnect() }
        let logins = connector.logins.count
        #expect(model.files.isSignedIn)
        let source = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).txt")
        try Data("contents".utf8).write(to: source)
        defer { try? FileManager.default.removeItem(at: source) }
        let copy = try StagedUpload(copying: source)
        let (copying, gate) = AsyncStream<Void>.makeStream()
        defer { gate.finish() }
        model.fileDrags.connected(nil)
        #expect(model.fileDrags.drop(names: ["a.txt"], at: ViewPoint(x: 200, y: 150)) {
            for await _ in copying {}
            return [copy]
        })
        if sleeps {
            model.sleepMac()
            try await waitUntil { model.phase == .ended(.userInitiated) }
            model.reconnect()
        } else {
            fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        }
        try await waitUntil { fixture.backend.sessions.count == 2 && model.phase == .connected }
        if !sleeps { #expect(model.files.isSignedIn && model.transfers.isAvailable && connector.logins.count == logins) }
        gate.finish()
        try await waitUntil { !FileManager.default.fileExists(atPath: copy.file.path) }
        try await Task.sleep(for: .milliseconds(50))
        #expect(model.transfers.items.isEmpty)
        #expect(model.banner?.message == (sleeps ? nil : "“a.txt” wasn’t sent because the connection closed. Drop it again."))
    }

    @Test(arguments: [false, true])
    func endingFilesCancelsADropBegunAfterTheScreenDisconnected(sleeps: Bool) async throws {
        let scripted = ScriptedMac(), isHeld = Mutex(true)
        let (model, fixture, _) = try await showingApps(from: [Self.mac(), fastScenario()]) { command in
            if command == SSHFileTransfer.command { return Data("found:/Users/demo/Downloads".utf8) }
            let answer = scripted.run(command)
            while command.contains("pmset sleepnow"), isHeld.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }
            return answer
        }
        defer {
            isHeld.withLock { $0 = false }
            model.disconnect()
        }
        if sleeps {
            model.sleepMac()
            try await waitUntil { scripted.current.isAsleep }
        }
        fixture.backend.sessions[0].simulateDisconnect(.remoteClosed(detail: nil))
        try await waitUntil { if case .ended = model.phase { true } else { false } }
        try #require(model.files.isSignedIn && model.transfers.isAvailable)
        let folder = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func staged(_ name: String) throws -> StagedUpload {
            let url = folder.appending(path: name)
            try Data("contents".utf8).write(to: url)
            return try StagedUpload(copying: url)
        }
        let copy = try staged("a.txt")
        let (copying, gate) = AsyncStream<Void>.makeStream()
        defer { gate.finish() }
        try #require(model.fileDrags.drop(names: ["a.txt"], at: ViewPoint(x: 200, y: 150)) {
            for await _ in copying {}
            return [copy]
        })
        if sleeps {
            isHeld.withLock { $0 = false }
            try await waitUntil { model.phase == .ended(.userInitiated) }
        } else {
            model.disconnect()
        }
        model.reconnect()
        try await waitUntil { model.phase == .connected }
        gate.finish()
        try await waitUntil { !FileManager.default.fileExists(atPath: copy.file.path) }
        #expect(model.transfers.items.map(\.state) == [])
        #expect(!model.transfers.hasActivity && model.banner == nil)
        let files = try #require(fixture.backend.sessions[1].capabilities.fileTransfer.value)
        let downloads = try await files.defaultUploadDirectory()
        #expect(try await files.list(directory: downloads).isEmpty)

        let fresh = try staged("fresh.txt")
        let id = model.transfers.upload(fresh, to: model.files.usualDestination)
        try await waitUntil { model.transfers.items.first { $0.id == id }?.state == .finished }
        #expect(try await files.list(directory: downloads).map(\.name) == ["fresh.txt"])
        #expect(!FileManager.default.fileExists(atPath: fresh.file.path))
    }

    /// Siri, a widget or a control: the session that says Disconnected is still the Mac's.
    @Test func askingToConnectAfterSleepConnectsAgain() async throws {
        let fixture = try Self.fixture()
        let sessions = SessionStore {
            .init(
                ladder: fixture.ladder, secrets: fixture.secrets, pasteboard: fixture.pasteboard,
                clock: fixture.clock, repository: fixture.repository, defaults: fixture.defaults
            )
        }
        let model = sessions.open(fixture.computer)
        defer { model.disconnect() }
        try await waitUntil { model.phase == .connected }
        try await showApps(in: model)
        model.sleepMac()
        try await waitUntil { model.phase == .ended(.userInitiated) }
        sessions.request(fixture.computer)
        try await waitUntil { model.phase == .connected }
        #expect(sessions.presented === model && fixture.backend.attempts == 2)
    }

    enum AskedAgain: CaseIterable {
        case whileTheSessionIsUp, whileItRedials, onceItHasEnded, onceItIsClosed, beforeLeavingTheApp
    }

    /// From Siri, a widget, a control or the library, before the Mac has answered that it was told to
    /// sleep: the Mac is wanted after all, and woken. It answers other connections for a moment after it was
    /// told. With the app away by then, it is left alone until the return.
    @Test(arguments: AskedAgain.allCases)
    func askingToConnectWhileTheMacFallsAsleepConnectsAgain(asked: AskedAgain) async throws {
        let scripted = ScriptedMac(), isHeld = Mutex(true), wakes = Mutex(0), answersLeft = Mutex(1)
        var fixture = try Self.fixture()
        fixture.computer.wakeAddress = HardwareAddress("3c:22:fb:5d:9a:10")
        fixture.repository.save(fixture.computer, now: Date(timeIntervalSince1970: 0))
        var server = ScriptedSSHConnector.Server()
        server.shell = { command in
            let answer = scripted.run(command)
            while command.contains("pmset sleepnow"), isHeld.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }
            return answer
        }
        fixture.ssh = SSHServices(connector: ScriptedSSHConnector(server), hostKeys: InMemoryKnownHostsStore(), keys: SSHKeyStore(secrets: fixture.secrets))
        let network = NetworkSurroundings(
            reach: { _ in
                guard scripted.current.isAsleep, wakes.withLock({ $0 }) == 0 else { return }
                if answersLeft.withLock({ $0 -= 1; return $0 }) < 0 { throw TransportError.unreachable(detail: "") }
            },
            wake: { _, _ in wakes.withLock { $0 += 1 } }
        )
        let (sleeps, departures) = (RecentSleeps(), RecentDepartures())
        let sessions = SessionStore { [fixture] in
            var dependencies = SessionModel.Dependencies(
                ladder: fixture.ladder, secrets: fixture.secrets, pasteboard: fixture.pasteboard,
                clock: fixture.clock, repository: fixture.repository, defaults: fixture.defaults
            )
            dependencies.network = network
            dependencies.recentSleeps = sleeps
            dependencies.recentDepartures = departures
            // The redial by itself is still to come.
            dependencies.reconnection = ReconnectionPolicy(attempts: 1, initialDelay: .seconds(600), maximumDelay: .seconds(600), jitter: 0)
            return dependencies
        }
        let model = sessions.open(fixture.computer)
        defer { sessions.disconnect() }
        try await waitUntil { model.phase == .connected }
        try await showApps(in: model)
        model.sleepMac()
        try await waitUntil { scripted.current.isAsleep }
        switch asked {
        case .whileTheSessionIsUp, .beforeLeavingTheApp: break
        case .whileItRedials:
            fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
            try await waitUntil { if case .reconnecting = model.phase { true } else { false } }
        case .onceItHasEnded:
            fixture.backend.sessions[0].simulateDisconnect(.remoteClosed(detail: nil))
            try await waitUntil { if case .ended = model.phase { true } else { false } }
        case .onceItIsClosed: model.disconnect()
        }
        sessions.request(fixture.computer)
        if asked == .beforeLeavingTheApp {
            model.sceneDidResignActive()
            model.sceneDidEnterBackground()
        }
        isHeld.withLock { $0 = false }
        if asked == .beforeLeavingTheApp {
            try await waitUntil { model.phase == .ended(.userInitiated) }
            try await settle()
            #expect(model.phase == .ended(.userInitiated) && fixture.backend.attempts == 1)
            model.sceneWillEnterForeground()
            model.sceneDidBecomeActive()
        }
        try await waitUntil(timeout: .seconds(20)) {
            #expect(sessions.presented?.phase != .connecting(.closingLastSession))
            return fixture.backend.attempts == 2 && sessions.presented?.phase == .connected
        }
        #expect((sessions.presented === model) == (asked != .onceItIsClosed))
        #expect(wakes.withLock { $0 } == 1)
    }

    /// Never told to sleep, the Mac needs no second session, then or on a later return to the app.
    @Test func askingToConnectDuringASleepThatFailsConnectsNothingLater() async throws {
        let scripted = ScriptedMac(), isHeld = Mutex(true), isAsked = Mutex(false)
        let (model, fixture, _) = try await showingApps { command in
            guard command.contains("pmset sleepnow") else { return scripted.run(command) }
            isAsked.withLock { $0 = true }
            while isHeld.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }
            throw TransportError.tunnel(detail: "channel refused")
        }
        defer { model.disconnect() }
        model.sleepMac()
        try await waitUntil { isAsked.withLock { $0 } }
        model.askedForAgain()
        fixture.backend.sessions[0].simulateDisconnect(.remoteClosed(detail: nil))
        try await waitUntil { if case .ended = model.phase { true } else { false } }
        isHeld.withLock { $0 = false }
        try await waitUntil { !model.macDesk.isGoingToSleep }
        model.sceneDidResignActive()
        model.sceneDidEnterBackground()
        model.sceneWillEnterForeground()
        model.sceneDidBecomeActive()
        try await settle()
        #expect(model.phase == .ended(.remoteClosed(detail: nil)) && fixture.backend.attempts == 1)
    }

    /// The session can be lost to the Mac falling asleep before the answer that it was told to.
    @Test func aReconnectUnderWayStopsOnceTheMacIsAsleep() async throws {
        let scripted = ScriptedMac(), isHeld = Mutex(true), delay = Duration.seconds(30)
        let clock = StillClock(runs: true) { $0 == delay ? .held : .usual }
        let (model, fixture, _) = try await showingApps(reconnectingAfter: delay, clock: clock) { command in
            let answer = scripted.run(command)
            while command.contains("pmset sleepnow"), isHeld.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }
            return answer
        }
        defer { model.disconnect() }
        model.sleepMac()
        try await waitUntil { scripted.current.isAsleep }
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { if case .reconnecting = model.phase { clock.waits(for: delay) == 1 } else { false } }
        isHeld.withLock { $0 = false }
        try await waitUntil { model.phase == .ended(.userInitiated) }
        clock.advance(by: delay)
        try await settle()
        #expect(fixture.backend.attempts == 1 && model.phase == .ended(.userInitiated))
    }

    /// Nor does the connection for its apps stay open where the session had ended by then, by the Mac's
    /// hand or after the last try to get it back. Nothing dials the Mac again until the user does.
    @Test(arguments: [DisconnectReason.remoteClosed(detail: nil), .connectionLost(detail: "")])
    func nothingIsLeftOpenToAMacThatFellAsleepAfterItsSession(reason: DisconnectReason) async throws {
        let scripted = ScriptedMac(), isHeld = Mutex(true)
        let (model, fixture, connector) = try await showingApps(from: [Self.mac(), Self.unreachable]) { command in
            let answer = scripted.run(command)
            while command.contains("pmset sleepnow"), isHeld.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }
            return answer
        }
        defer { model.disconnect() }
        let logins = connector.logins.count
        model.sleepMac()
        try await waitUntil { scripted.current.isAsleep }
        fixture.backend.sessions[0].simulateDisconnect(reason)
        try await waitUntil {
            switch model.phase {
            case .ended, .failed: true
            default: false
            }
        }
        #expect(model.files.isSignedIn, "a file may still be on its way over it")
        let attempts = fixture.backend.attempts
        isHeld.withLock { $0 = false }
        try await waitUntil { !model.files.isSignedIn }
        #expect(model.phase == .ended(.userInitiated))
        model.sceneDidResignActive()
        model.sceneDidEnterBackground()
        model.sceneWillEnterForeground()
        model.sceneDidBecomeActive()
        try await settle()
        #expect(fixture.backend.attempts == attempts && connector.logins.count == logins)
    }

    /// The user wants the Mac after all, and sees what comes of that rather than of the sleep.
    @Test func connectingAgainBeforeTheMacHasSaidItIsAsleepIsLeftAlone() async throws {
        let scripted = ScriptedMac(), isHeld = Mutex(true), answered = Mutex(false)
        let (model, fixture, _) = try await showingApps(from: [Self.mac(), Self.unreachable]) { command in
            let answer = scripted.run(command)
            guard command.contains("pmset sleepnow") else { return answer }
            while isHeld.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }
            answered.withLock { $0 = true }
            return answer
        }
        defer { model.disconnect() }
        model.sleepMac()
        try await waitUntil { scripted.current.isAsleep }
        fixture.backend.sessions[0].simulateDisconnect(.remoteClosed(detail: nil))
        try await waitUntil { if case .ended = model.phase { true } else { false } }
        model.reconnect()
        try await waitUntil { if case .failed = model.phase { true } else { false } }
        isHeld.withLock { $0 = false }
        try await waitUntil { answered.withLock { $0 } && !model.macDesk.isGoingToSleep }
        guard case .failed = model.phase else {
            Issue.record("expected the failure, got \(model.phase)")
            return
        }
    }

    private static var unreachable: SimulationScenario {
        var scenario = fastScenario()
        scenario.failure = (.reachingHost, .unreachable(host: "test.local", detail: ""))
        return scenario
    }

    /// Asked to sleep over a connection that had just ended, the Mac is up: its session goes on, and its
    /// apps come back.
    @Test func sleepOverAConnectionThatHadEndedKeepsTheSession() async throws {
        let scripted = ScriptedMac(), isClosed = Mutex(false)
        let (model, _, connector) = try await showingApps { command in
            if isClosed.withLock({ $0 }) { throw TransportError.closed }
            return scripted.run(command)
        }
        defer { model.disconnect() }
        model.setDeckPage(.apps)
        model.macDesk.beginWatching()
        defer { model.macDesk.endWatching() }
        // The next connection works.
        connector.server.shell = { scripted.run($0) }
        isClosed.withLock { $0 = true }
        model.sleepMac()
        try await waitUntil { connector.logins.count == 2 && model.canSleepMac }
        #expect(model.phase == .connected && !scripted.current.isAsleep)
    }

    /// Asked to sleep over a connection that could not carry it, or turning it down, the Mac is up: the
    /// session goes on and says so, and reconnects by itself when lost.
    @Test(arguments: [false, true]) func aMacThatDoesNotGoToSleepKeepsItsSession(byTheMac: Bool) async throws {
        let scripted = ScriptedMac(), refusals = Mutex(0)
        let (model, fixture, _) = try await showingApps { command in
            if command.contains("pmset sleepnow") {
                refusals.withLock { $0 += 1 }
                if byTheMac { return Data("refused\n".utf8) }
                throw TransportError.tunnel(detail: "channel refused")
            }
            return scripted.run(command)
        }
        defer { model.disconnect() }
        model.sleepMac()
        try await waitUntil { refusals.withLock { $0 } == 1 && model.canSleepMac }
        #expect(model.phase == .connected && fixture.backend.attempts == 1)
        #expect(model.banner?.title == "Couldn’t Put the Mac to Sleep")
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { fixture.backend.attempts == 2 && model.phase == .connected }
    }

    /// Asked for before Sleep was chosen, the Mac is still put to sleep.
    @Test func askingToConnectCountsOnlyForTheSleepOnItsWay() async throws {
        let scripted = ScriptedMac()
        let (model, fixture, _) = try await showingApps { scripted.run($0) }
        defer { model.disconnect() }
        // Opened again while it was simply connected.
        model.askedForAgain()
        model.sleepMac()
        try await waitUntil { model.phase == .ended(.userInitiated) }
        try await settle()
        #expect(model.phase == .ended(.userInitiated) && fixture.backend.attempts == 1)
    }

    /// Every panel has the apps at its top, so the first one brings back those shown in an earlier session.
    @Test func savedAppsComeBackWithTheFirstPanel() async throws {
        let fixture = try Self.fixture()
        fixture.defaults.set(true, forKey: "session.windows.\(fixture.computer.id.uuidString)")
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        #expect(model.deckPage == nil && !model.showsWindows)
        model.setDeckDocked(true)
        try await waitUntil { model.prompts.pending != nil }
        model.prompts.reply(.trustHostKey(remember: true))
        try await waitUntil { model.macDesk.state != nil }
    }

    /// Like the map of an Omarchy desktop's workspaces: chosen once, it is the trackpad's page with
    /// this Mac from then on, and the apps come without being asked for.
    @Test func theAppsPageAndTheAppsAreRemembered() async throws {
        let fixture = try Self.fixture()
        let model = try await fixture.connectedModel()
        model.setDeckPage(.apps)
        model.setShowsWindows(true)
        try await waitUntil { model.prompts.pending != nil }
        model.prompts.reply(.trustHostKey(remember: true))
        try await waitUntil { model.macDesk.state != nil && !model.isOpeningWindows }
        model.setDeckPage(.keyboard)
        #expect(model.trackpadPage == .apps)
        model.disconnect()
        let next = try await fixture.connectedModel()
        defer { next.disconnect() }
        #expect(next.trackpadPage == .apps)
        next.setDeckPage(next.trackpadPage)
        #expect(next.showsWindows)
        try await waitUntil { next.macDesk.state != nil || next.prompts.pending != nil }
        if next.prompts.pending != nil { next.prompts.reply(.trustHostKey(remember: true)) }
        try await waitUntil { next.macDesk.state != nil }
    }

    @Test func aRefusedSignInSaysThatAppsArentAvailable() async throws {
        var fixture = try Self.fixture()
        var server = ScriptedSSHConnector.Server()
        server.failure = .failed("Remote Login is off.")
        fixture.ssh = SSHServices(connector: ScriptedSSHConnector(server), hostKeys: InMemoryKnownHostsStore(), keys: SSHKeyStore(secrets: fixture.secrets))
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        model.setDeckPage(.apps)
        model.setShowsWindows(true)
        try await waitUntil { model.banner != nil }
        #expect(model.banner?.title == "Apps Aren’t Available" && model.windowSetup == nil)
    }
}

@Suite struct AppsPageLayoutTests {
    /// Where the apps do not fit, the keys still do, above a trackpad.
    @Test func aShortDeckKeepsTheKeys() {
        #expect(WorkspaceMapLayout.appsHeight(inDeckOf: 600) == WorkspaceMapLayout.cardsHeight(inDeckOf: 600))
        #expect(WorkspaceMapLayout.cardsHeight(inDeckOf: 234) == nil && WorkspaceMapLayout.appsHeight(inDeckOf: 234) == 0)
        #expect(WorkspaceMapLayout.appsHeight(inDeckOf: 120) == 0 && WorkspaceMapLayout.appsHeight(inDeckOf: 119) == nil)
    }
}

/// The commands over SSH to a real Mac, signed in as someone whose desktop is on its screen
/// (`Scripts/with-test-host.sh Scripts/test.sh --live --filter MacLiveTests`). They act only on
/// Chess, which they open and quit, and never put the Mac to sleep.
@Suite(.enabled(if: LiveMacShell.path != nil), .serialized) struct MacLiveTests {

    private static let chess = "com.apple.Chess"

    private func run(_ command: MacCommand) throws -> Data {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(filePath: try #require(LiveMacShell.path))
        process.arguments = [command.commandLine]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let output = try pipe.fileHandleForReading.readToEnd() ?? Data()
        process.waitUntilExit()
        return output
    }

    private func look(after command: MacCommand = .look, until isDone: (MacState) -> Bool = { _ in true }) throws -> MacState {
        var state = try #require(MacCommand.state(from: try run(command)))
        // Over a slow link the Mac may not have finished by the time it answers.
        for _ in 0..<10 where !isDone(state) {
            Thread.sleep(forTimeInterval: 0.5)
            state = try #require(MacCommand.state(from: try run(.look)))
        }
        return state
    }

    @Test func theScreensAppsAreSeenSwitchedHiddenAndQuit() throws {
        let before = try look()
        // In front may be none of them: an app without a place in the Dock, or nothing at all.
        #expect(before.apps.contains { $0.id == MacCommand.finder })
        // Somebody's game is left alone.
        try #require(!before.apps.contains { $0.id == Self.chess })

        let opened = try look(after: .activate(Self.chess)) { $0.frontApp == Self.chess }
        #expect(opened.frontApp == Self.chess)
        let hidden = try look(after: .hide(Self.chess)) { $0.apps.first { $0.id == Self.chess }?.isHidden == true }
        #expect(hidden.apps.first { $0.id == Self.chess }?.isHidden == true)
        let quit = try look(after: .quit(Self.chess)) { !$0.apps.contains { $0.id == Self.chess } }
        #expect(!quit.apps.contains { $0.id == Self.chess })
        if let front = before.frontApp { _ = try run(.activate(front)) }
    }

    /// Finding only what is on screen is a failure here, as it is how a macOS that changed the
    /// undocumented calls would show.
    @Test(.enabled(if: MacSpacesScript.source != nil)) func everySpaceIsSeen() throws {
        guard case .map(let map) = MacMap.reading(from: try run(.map(everySpace: true))) else {
            Issue.record("no Spaces, or in motion")
            return
        }
        #expect(map.showsEverySpace && map.displays.allSatisfy { !$0.spaces.isEmpty })
        guard case .map(let shown) = MacMap.reading(from: try run(.map(everySpace: false))) else {
            Issue.record("nothing on screen, or in motion")
            return
        }
        #expect(!shown.showsEverySpace && shown.displays.map(\.id) == map.displays.map(\.id))
        // One script agrees with the other on what is on screen.
        #expect(shown.displays.map { Set($0.spaces[0].windows.map(\.id)) } == map.displays.map { display in
            Set(display.spaces.first { $0.id == display.current }?.windows.map(\.id) ?? [])
        })
    }

    @Test func iconsAreDrawnOverSSH() throws {
        let ids = [MacCommand.finder, "com.apple.Safari"]
        let icons = MacCommand.icons(from: try run(.icons(ids)), asked: Set(ids))
        #expect(icons[MacCommand.finder] != nil)
    }
}

/// `Scripts/test-host-shell.sh`, when the tests run against a real Mac.
enum LiveMacShell {
    static let path: String? = {
        let environment = ProcessInfo.processInfo.environment
        return environment["MINIBOOK_TEST_HOST"] == nil ? nil : environment["MINIBOOK_MAC_SHELL"]
    }()
}
