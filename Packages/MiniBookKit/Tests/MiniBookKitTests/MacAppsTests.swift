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
        let commands: [MacCommand] = [.look, .activate("com.apple.mail"), .hide("com.apple.mail"), .quit("com.apple.mail"), .sleep, .icons(["com.apple.mail", "com.apple.finder"])]
        for command in commands {
            #expect(command.commandLine.hasPrefix("exec sh -c '") && command.commandLine.hasSuffix("'"))
            #expect(command.commandLine.count { $0 == "'" } == 2)
        }
        #expect(MacCommand.activate("com.apple.mail").commandLine.contains(#"open -b "com.apple.mail""#))
        #expect(!MacCommand.icons([#"a"); doShellScript("reboot"#]).commandLine.contains("reboot"))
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
    }
    #endif
}

@MainActor
@Suite(.timeLimit(.minutes(1))) struct MacDeskTests {
    private struct Shell: SSHSessionHandle {
        var server = Endpoint(host: "mac", port: 22)
        var answer: @Sendable (String) async throws -> Data
        func makeTunnel(to peer: Endpoint, hostFromServer: String) -> any TransportProvider { SimulatedTransport(peer: peer, isTunnelled: true) }
        func makeFileTransfer() -> any FileTransfer { fatalError("not used") }
        func run(_ command: String) async throws -> Data { try await answer(command) }
        func close() async {}
    }

    /// Gives up on a look at once, and is otherwise a real clock.
    private struct HastyClock: AppClock {
        var now: Date { Date() }
        var uptime: Double { ProcessInfo.processInfo.systemUptime }
        func sleep(for duration: Duration) async throws {
            try await Task.sleep(for: duration == MacDesk.patience ? .milliseconds(30) : duration)
        }
    }

    private func desk(_ scripted: ScriptedMac) -> MacDesk {
        let desk = MacDesk(clock: SystemClock())
        desk.connect(Shell { scripted.run($0) })
        return desk
    }

    @Test func itLooksOnlyWhileWatched() async throws {
        let scripted = ScriptedMac()
        let desk = desk(scripted)
        try await Task.sleep(for: .milliseconds(50))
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
        try await Task.sleep(for: .milliseconds(50))
        #expect(scripted.current.asked.count == asked)
    }

    @Test func theMacIsPutToSleep() async throws {
        let scripted = ScriptedMac()
        let desk = desk(scripted)
        desk.sleep()
        try await Task.sleep(for: .milliseconds(30))
        // Nothing has been seen to put to sleep.
        #expect(!scripted.current.isAsleep)
        #expect(await desk.look())
        desk.sleep()
        #expect(desk.isGoingToSleep)
        desk.sleep()
        try await waitUntil { scripted.current.isAsleep }
        #expect(scripted.current.asked.count { $0.contains("pmset sleepnow") } == 1)
        // Asleep, it answers nothing: once may be bad luck, and twice is not.
        #expect(await desk.look() && desk.hasReplied)
        #expect(!(await desk.look()))
    }

    /// A Mac that was never told to sleep can be told again.
    @Test func sleepThatWasNotSentCanBeAskedForAgain() async throws {
        let refuses = Mutex(true)
        let scripted = ScriptedMac()
        let desk = MacDesk(clock: SystemClock())
        desk.connect(Shell { command in
            if command.contains("pmset sleepnow"), refuses.withLock({ $0 }) { throw TransportError.tunnel(detail: "channel refused") }
            return scripted.run(command)
        })
        #expect(await desk.look())
        desk.sleep()
        #expect(desk.isGoingToSleep)
        try await waitUntil { !desk.isGoingToSleep }
        refuses.withLock { $0 = false }
        desk.sleep()
        try await waitUntil { scripted.current.isAsleep }
        #expect(desk.isGoingToSleep)
    }

    /// The Mac can be asleep before its answer to being told so gets out.
    @Test func sleepWithoutAnAnswerIsTakenAsAsleep() async throws {
        let scripted = ScriptedMac(), asked = Mutex(false)
        let desk = MacDesk(clock: SystemClock())
        desk.connect(Shell { command in
            guard command.contains("pmset sleepnow") else { return scripted.run(command) }
            asked.withLock { $0 = true }
            throw TransportError.closed
        })
        #expect(await desk.look())
        desk.sleep()
        try await waitUntil { asked.withLock { $0 } }
        try await Task.sleep(for: .milliseconds(50))
        #expect(desk.isGoingToSleep)
        // Nor does the connection going with it mean that it is awake.
        desk.connect(nil)
        #expect(desk.isGoingToSleep)
    }

    /// Waits for the Mac to fall asleep for a moment only, and is otherwise a real clock.
    private struct RestlessClock: AppClock {
        var now: Date { Date() }
        var uptime: Double { ProcessInfo.processInfo.systemUptime }
        func sleep(for duration: Duration) async throws {
            try await Task.sleep(for: duration == MacDesk.sleepLimit ? .milliseconds(200) : duration)
        }
    }

    /// A Mac that stayed up, or was woken, can be put to sleep again. Time in the background is no
    /// sign of that: nothing there notices that it has gone.
    @Test func aMacThatIsStillUpIsNoLongerGoingToSleep() async throws {
        let scripted = ScriptedMac()
        let desk = MacDesk(clock: RestlessClock())
        desk.connect(Shell { scripted.run($0) })
        #expect(await desk.look())
        desk.sleep()
        desk.setPaused(true)
        try await Task.sleep(for: .milliseconds(500))
        #expect(desk.isGoingToSleep)
        desk.setPaused(false)
        try await waitUntil { !desk.isGoingToSleep }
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
        let desk = MacDesk(clock: SystemClock())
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
        try await Task.sleep(for: .milliseconds(50))
        #expect(desk.icons.isEmpty)
        #expect(await desk.look())
        try await waitUntil { desk.icons.count == 7 }
    }

    /// Not forever, though, and not at the expense of what is running.
    @Test func iconsThatNeverComeAreAskedForAFewTimesAndHoldUpNothing() async throws {
        let scripted = ScriptedMac()
        let requests = Mutex(0)
        let desk = MacDesk(clock: SystemClock())
        desk.connect(Shell { command in
            if command.contains("URLForApplicationWithBundleIdentifier") {
                requests.withLock { $0 += 1 }
                throw TransportError.tunnel(detail: "output too long")
            }
            return scripted.run(command)
        })
        for _ in 0..<6 {
            #expect(await desk.look())
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(requests.withLock { $0 } == MacDesk.iconAttempts)
        #expect(desk.icons.isEmpty)
    }

    /// A Mac slow to draw icons is still asked what is running, and asking does not wait behind them.
    @Test func slowIconsDoNotHoldUpLooks() async throws {
        let scripted = ScriptedMac()
        let desk = MacDesk(clock: HastyClock())
        desk.connect(Shell { command in
            // Drawing goes on whether or not anybody still waits for it.
            if command.contains("URLForApplicationWithBundleIdentifier") { await Task.detached { try? await Task.sleep(for: .seconds(3)) }.value }
            return scripted.run(command)
        })
        #expect(await desk.look())
        // Past a look's patience, not an icon's.
        try await Task.sleep(for: .milliseconds(100))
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
        try await Task.sleep(for: .milliseconds(50))
        #expect(iconRequests() == 3)
        // A new connection keeps them.
        desk.connect(Shell { scripted.run($0) })
        #expect(await desk.look() && desk.icons.count == 18)
    }

    @Test func aBrokenConnectionIsReportedOnceAMacHadAnswered() async throws {
        let isBroken = Mutex(false)
        let scripted = ScriptedMac()
        let desk = MacDesk(clock: SystemClock())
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
        let desk = MacDesk(clock: SystemClock())
        desk.connect(Shell { command in isBad.withLock { $0 } ? Data("zsh: command not found: lsappinfo".utf8) : scripted.run(command) })
        #expect(await desk.look())
        isBad.withLock { $0 = true }
        #expect(await desk.look())
        #expect(!(await desk.look()))
    }
}

@MainActor
@Suite(.timeLimit(.minutes(1))) struct MacAppsSessionTests {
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
        #expect(model.frontAppID == "com.apple.Safari")

        model.switchToApp("com.apple.mail")
        #expect(model.frontAppID == "com.apple.mail")
        try await waitUntil { scripted.current.front == "com.apple.mail" }
        model.perform(MacShortcut.hide)
        try await waitUntil { scripted.current.apps[2].isHidden }
        model.quitApp("com.apple.Music")
        try await waitUntil { !scripted.current.apps.contains { $0.id == "com.apple.Music" } }
        try await waitUntil { model.macDesk.icons["com.apple.Safari"] != nil }
        #expect(keys(fixture.backend.sessions[0]).isEmpty)
        #expect(model.canSleepMac)
        model.sleepMac()
        #expect(!model.canSleepMac)
        try await waitUntil { scripted.current.isAsleep }
    }

    /// A session showing the Mac's apps, signed in over SSH.
    private func showingApps(_ fixture: Fixture) async throws -> SessionModel {
        let model = try await fixture.connectedModel()
        model.setDeckPage(.apps)
        model.setShowsWindows(true)
        try await waitUntil { model.prompts.pending != nil }
        model.prompts.reply(.trustHostKey(remember: true))
        try await waitUntil { model.macDesk.state != nil && !model.isOpeningWindows }
        return model
    }

    /// Hide and Quit go to the app shown in front, and never as keys to one the Mac brought forward meanwhile.
    @Test func hideAndQuitNeverFallBackToKeysWhileTheAppsAreShown() async throws {
        let scripted = ScriptedMac()
        let fixture = try Self.fixture(ssh: scripted)
        let model = try await showingApps(fixture)
        defer { model.disconnect() }
        #expect(model.canPerform(.hide) && model.canPerform(.quit))
        model.perform(MacShortcut.hide)
        #expect(model.frontAppID == nil)
        // Nothing in front to act on, so the keys are off.
        #expect(!model.canPerform(.hide) && !model.canPerform(.quit) && model.canPerform(.appSwitcher))
        model.perform(MacShortcut.quit)
        try await waitUntil { scripted.current.apps[1].isHidden }
        try await Task.sleep(for: .milliseconds(100))
        #expect(keys(fixture.backend.sessions[0]).isEmpty)
        #expect(!scripted.current.asked.contains { $0.contains("terminate") })
    }

    /// Whether the session was left alone after it was lost: ended, on its first connection.
    private func staysEnded(_ model: SessionModel, _ fixture: Fixture) async throws -> Bool {
        try await waitUntil { if case .ended = model.phase { true } else { false } }
        // Far longer than the pause before an automatic reconnect here.
        try await Task.sleep(for: .milliseconds(300))
        guard case .ended = model.phase else { return false }
        return fixture.backend.attempts == 1
    }

    /// Dialling a Mac wakes it, so one put to sleep from here is left alone until the user connects.
    @Test func aMacPutToSleepIsNotDialledAgainUntilTheUserAsks() async throws {
        let scripted = ScriptedMac()
        let fixture = try Self.fixture(ssh: scripted)
        let model = try await showingApps(fixture)
        defer { model.disconnect() }
        model.sleepMac()
        try await waitUntil { scripted.current.isAsleep }
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        #expect(try await staysEnded(model, fixture))
        // From the disconnected screen.
        model.reconnect()
        try await waitUntil { model.phase == .connected }
        #expect(fixture.backend.attempts == 2)
        // It is awake now: a connection it loses comes back by itself again.
        fixture.backend.sessions[1].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { fixture.backend.attempts == 3 && model.phase == .connected }
    }

    /// Put to sleep just before the app was left: coming back does not wake it either.
    @Test(arguments: [true, false]) func comingBackDoesNotDialAMacPutToSleep(sessionExpired: Bool) async throws {
        let scripted = ScriptedMac()
        let fixture = try Self.fixture(ssh: scripted)
        let model = try await showingApps(fixture)
        defer { model.disconnect() }
        model.sleepMac()
        try await waitUntil { scripted.current.isAsleep }
        model.sceneDidResignActive()
        model.sceneDidEnterBackground()
        if sessionExpired { await model.backgroundTimeExpired() }
        model.sceneWillEnterForeground()
        model.sceneDidBecomeActive()
        if !sessionExpired { fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: "")) }
        #expect(try await staysEnded(model, fixture))
        model.reconnect()
        try await waitUntil { model.phase == .connected }
        #expect(fixture.backend.attempts == 2)
    }

    /// Asked to sleep over a connection that could not carry it, the Mac is up, and so is reconnecting.
    @Test func aMacThatWasNeverToldToSleepIsDialledAgain() async throws {
        let scripted = ScriptedMac()
        var fixture = try Self.fixture()
        var server = ScriptedSSHConnector.Server()
        server.shell = { command in
            if command.contains("pmset sleepnow") { throw TransportError.tunnel(detail: "channel refused") }
            return scripted.run(command)
        }
        fixture.ssh = SSHServices(connector: ScriptedSSHConnector(server), hostKeys: InMemoryKnownHostsStore(), keys: SSHKeyStore(secrets: fixture.secrets))
        let model = try await showingApps(fixture)
        defer { model.disconnect() }
        model.sleepMac()
        try await waitUntil { model.canSleepMac }
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { fixture.backend.attempts == 2 && model.phase == .connected }
    }

    /// The connection for the apps goes first when the Mac does. Signing in again would wake it too.
    @Test func theAppsAreNotOpenedAgainOnAMacPutToSleep() async throws {
        let scripted = ScriptedMac()
        var fixture = try Self.fixture()
        var server = ScriptedSSHConnector.Server()
        server.shell = { command in
            if scripted.current.isAsleep { throw TransportError.closed }
            return scripted.run(command)
        }
        let connector = ScriptedSSHConnector(server)
        fixture.ssh = SSHServices(connector: connector, hostKeys: InMemoryKnownHostsStore(), keys: SSHKeyStore(secrets: fixture.secrets))
        let model = try await showingApps(fixture)
        defer { model.disconnect() }
        let logins = connector.logins.count
        model.sleepMac()
        try await waitUntil { scripted.current.isAsleep }
        model.macDesk.beginWatching()
        defer { model.macDesk.endWatching() }
        try await waitUntil { !model.files.isSignedIn }
        try await Task.sleep(for: .milliseconds(200))
        #expect(connector.logins.count == logins && !model.isOpeningWindows)
    }

    /// Folded like a laptop, the Apps page brings back the apps shown in an earlier session.
    @Test func savedAppsComeBackWithThePageFolded() async throws {
        let fixture = try Self.fixture()
        fixture.defaults.set(true, forKey: "session.windows.\(fixture.computer.id.uuidString)")
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        model.setDeckDocked(true)
        #expect(!model.showsWindows)
        model.setDeckPage(.apps)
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
        #expect(WorkspaceMapLayout.appsHeight(inDeckOf: 100) == nil)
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
