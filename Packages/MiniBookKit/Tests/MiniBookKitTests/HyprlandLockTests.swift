// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopSimulated
import RemoteDesktopTransport
import Synchronization
import Testing
@testable import MiniBookKit

@Suite struct HyprlandLockTests {
    private func lock(viewers: String = "1", shell: String = "null", desktop: String = #"{"locked": true}"#, user: String = "demo") -> HyprlandLock? {
        HyprlandLock(from: Data(#"{"user":"\#(user)","viewers":\#(viewers),"shell":\#(shell),"desktop":\#(desktop)}"#.utf8))
    }

    @Test func theDesktopsOwnAnswerDecides() {
        #expect(lock()?.screen == lock(shell: #"{"authenticating":false,"fingerprint":false,"locked":true}"#)?.screen)
        #expect(lock()?.screen == .asking && lock()?.user == "demo")
        #expect(lock(desktop: "\n{\n    \"locked\": false\n}")?.screen == .unlocked)
        // Omarchy's shell knows of its own lock screen only.
        #expect(lock(shell: #"{"authenticating":true,"fingerprint":false}"#, desktop: #"{"locked":false}"#)?.screen == .unlocked)
        #expect(lock(shell: #"{"authenticating":true,"fingerprint":false}"#)?.screen == .locked)
        #expect(lock(shell: #"{"authenticating":true,"fingerprint":true}"#)?.screen == .asking)
        // What the viewer sees is another desktop.
        #expect(lock(viewers: "0")?.screen == .elsewhere)
    }

    /// Only a shell without a fingerprint reader tells that nobody else's password is being checked.
    @Test(arguments: [("null", false), (#"{"authenticating":false,"fingerprint":false}"#, true), (#"{"authenticating":false,"fingerprint":true}"#, false),
                      (#"{"authenticating":true,"fingerprint":true}"#, false)])
    func notEveryDesktopTellsOfAnotherPassword(shell: String, tells: Bool) {
        #expect(lock(shell: shell)?.screen == .asking && lock(shell: shell)?.tellsOfChecks == tells)
    }

    @Test func anythingUnclearIsNoAnswer() {
        #expect(HyprlandLock(from: Data()) == nil)
        #expect(lock(viewers: "") == nil)
        #expect(lock(desktop: "HYPRLAND_INSTANCE_SIGNATURE not set!") == nil && lock(desktop: "") == nil && lock(desktop: "{}") == nil)
        #expect(lock(user: "") == nil)
        // It was asked, and gave no answer or another.
        #expect(lock(shell: "") == nil && lock(shell: "{}") == nil)
    }

    @Test(arguments: [("checked 0\n", .right), ("checked 7\n", .wrong), ("checked 127\n", nil), ("checked 9\n", nil), ("checked \n", nil), ("", nil), ("0", nil), ("motd\nchecked 0\n", nil)] as [(String, LinuxPassword.Verdict?)])
    func onlyAClearVerdictCounts(output: String, verdict: LinuxPassword.Verdict?) {
        #expect(LinuxPassword.verdict(from: Data(output.utf8)) == verdict)
    }

    @Test func thePasswordEndsWithAZeroAndHasNone() {
        #expect(LinuxPassword.input("pä ss") == Data("pä ss".utf8) + [0])
        #expect(LinuxPassword.input("") == nil && LinuxPassword.input("a\0b") == nil)
    }

    #if os(macOS)
    /// The whole command lines, run by the shells an account may have, against tools that answer as Omarchy's do.
    private struct Machine: ~Copyable {
        let home = FileManager.default.temporaryDirectory.appending(path: "omarchy-lock-\(UUID().uuidString)")

        init(omarchyShell: String?, viewers: Int = 1, checkpwd: String? = nil) throws {
            for folder in ["bin", "omarchy/bin"] { try FileManager.default.createDirectory(at: home.appending(path: folder), withIntermediateDirectories: true) }
            try install("bin/systemctl", "echo HYPRLAND_INSTANCE_SIGNATURE=abc_1; echo OMARCHY_PATH=\(home.path)/omarchy; echo NOT_OMARCHY_PATH=x")
            try install("bin/hyprctl", #"[ "$HYPRLAND_INSTANCE_SIGNATURE $*" = "abc_1 locked -j" ] && printf "\n{\n    \"locked\": true\n}\n""#)
            try install("bin/ss", (0..<viewers).map { "echo '0 0 [::1]:5900 [::1]:\($0) users:((\"wayshare\",pid=1,fd=\($0)))'" }.joined(separator: "\n") + "\necho '0 0 1.2.3.4:22 1.2.3.5:9 users:((\"sshd\",pid=2,fd=4))'")
            try install("bin/id", "echo demo")
            // Not on every Mac.
            try install("bin/timeout", "shift; exec \"$@\"")
            if let omarchyShell { try install("omarchy/bin/omarchy-shell", omarchyShell) }
            if let checkpwd { try install("bin/unix_chkpwd", checkpwd) }
        }

        deinit { try? FileManager.default.removeItem(at: home) }

        private func install(_ name: String, _ script: String) throws {
            let file = home.appending(path: name)
            try Data("#!/bin/sh\n\(script)\n".utf8).write(to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }

        func run(_ commandLine: String, in shell: String, input: Data = Data()) throws -> Data {
            let process = Process(), output = Pipe(), given = Pipe()
            process.executableURL = URL(filePath: shell)
            process.arguments = ["-c", commandLine]
            process.environment = ["HOME": home.path, "PATH": "\(home.path)/bin:/usr/bin:/bin"]
            process.standardOutput = output
            process.standardInput = given
            try process.run()
            try given.fileHandleForWriting.write(contentsOf: input)
            try given.fileHandleForWriting.close()
            let data = try output.fileHandleForReading.readToEnd() ?? Data()
            process.waitUntilExit()
            return data
        }
    }

    @Test(arguments: [
        ("/bin/zsh", #"[ "$*" = "lock status" ] && echo '{"locked":true,"fingerprint":false,"authenticating":true}'"#, 1, .locked),
        ("/bin/sh", nil, 2, .asking), ("/bin/sh", nil, 0, .elsewhere),
        ("/bin/sh", "echo Target not found.", 1, nil), ("/bin/sh", "exit 1", 1, nil),
    ] as [(String, String?, Int, ScreenLock?)])
    func theQuestionWorksInARealShell(shell: String, omarchyShell: String?, viewers: Int, screen: ScreenLock?) throws {
        let machine = try Machine(omarchyShell: omarchyShell, viewers: viewers)
        #expect(HyprlandLock(from: try machine.run(HyprlandLock.commandLine(thoroughly: true), in: shell))?.screen == screen)
        let quick = HyprlandLock(from: try machine.run(HyprlandLock.commandLine(thoroughly: false), in: shell))
        #expect(quick?.screen == (viewers == 0 ? .elsewhere : .asking) && quick?.user == "demo")
    }

    /// The password is only in what the tool reads, whatever is in it.
    @Test(arguments: [("/bin/zsh", 0), ("/bin/sh", 7), ("/bin/sh", 9)]) func thePasswordIsCheckedInARealShell(shell: String, status: Int32) throws {
        let machine = try Machine(omarchyShell: nil, checkpwd: #"echo "$*" > "$HOME/asked"; cat > "$HOME/read"; echo noise; exit \#(status)"#)
        let password = #"it's "$HOME" `x` \ é"#
        let output = try machine.run(LinuxPassword.commandLine, in: shell, input: try #require(LinuxPassword.input(password)))
        #expect(LinuxPassword.verdict(from: output) == [0: .right, 7: .wrong][status])
        #expect(try String(contentsOf: machine.home.appending(path: "asked"), encoding: .utf8) == "demo nullok\n")
        #expect(try Data(contentsOf: machine.home.appending(path: "read")) == Data(password.utf8) + [0])
        #expect(!String(decoding: output, as: UTF8.self).contains("it's"))
    }

    @Test func withoutTheToolThereIsNoVerdict() throws {
        let machine = try Machine(omarchyShell: nil)
        let output = try machine.run(LinuxPassword.commandLine, in: "/bin/sh", input: Data([65, 0]))
        #expect(output == Data("checked 127\n".utf8) && LinuxPassword.verdict(from: output) == nil)
    }
    #endif

    /// The scripts are one single-quoted argument, so nothing in them may end the quotes.
    @Test func theCommandLinesAreOneArgumentForAnyShell() {
        for line in [HyprlandLock.commandLine(thoroughly: true), HyprlandLock.commandLine(thoroughly: false), LinuxPassword.commandLine] {
            #expect(line.hasPrefix("exec sh -c '") && line.hasSuffix("'") && line.count { $0 == "'" } == 2)
        }
    }
}

@MainActor
@Suite(.timeLimit(.minutes(10))) struct HyprlandDeskLockTests {
    private struct Shell: SSHSessionHandle {
        var server = Endpoint(host: "omarchy", port: 22)
        var answer: @Sendable (String, Data?) async throws -> Data
        func makeTunnel(to peer: Endpoint, hostFromServer: String) -> any TransportProvider { SimulatedTransport(peer: peer, isTunnelled: true) }
        func makeFileTransfer() -> any FileTransfer { fatalError("not used") }
        func run(_ command: String) async throws -> Data { try await answer(command, nil) }
        func run(_ command: String, input: Data) async throws -> Data { try await answer(command, input) }
        func close() async {}
    }

    @Test func itIsAskedWhetherOrNotItsWindowsAreShown() async {
        let scripted = ScriptedHyprland(.init(isLocked: true, isChecking: true, password: "right"))
        let desk = HyprlandDesk(clock: TurnClock())
        #expect(await desk.lock() == nil)
        #expect(await desk.check(password: "right") == nil)
        let commands = Mutex<[String]>([])
        desk.connect(Shell { command, input in
            commands.withLock { $0.append(command) }
            return input.map { scripted.run(command, input: $0) } ?? scripted.run(command)
        })
        #expect(await desk.lock()?.screen == .asking)
        #expect(await desk.lock(thoroughly: true)?.screen == .locked)
        #expect(await desk.check(password: "right") == .right)
        #expect(await desk.check(password: "wrong") == .wrong)
        #expect(await desk.check(password: "") == nil)
        #expect(commands.withLock { $0.count } == 4)
        #expect(!commands.withLock { $0.joined() }.contains("right"))
        scripted.change { $0.password = nil }
        #expect(await desk.check(password: "right") == nil)
    }

    /// One that never answers holds up neither the caller nor the windows.
    @Test func aQuestionThatIsStuckIsGivenUp() async {
        let scripted = ScriptedHyprland(), wasCancelled = Mutex(false)
        let desk = HyprlandDesk(clock: InstantClock())
        desk.connect(Shell { command, _ in
            guard command.contains("hyprctl locked") else { return scripted.run(command) }
            do { try await Task.sleep(for: .seconds(600)) } catch { wasCancelled.withLock { $0 = true } }
            return scripted.run(command)
        })
        #expect(await desk.lock() == nil)
        while !wasCancelled.withLock({ $0 }) { await Task.yield() }
    }

    @Test func anAnswerFromAConnectionThatWasReplacedCountsForNothing() async throws {
        let scripted = ScriptedHyprland(.init(isLocked: true)), isHeld = Mutex(true), held = Mutex(false)
        let desk = HyprlandDesk(clock: TurnClock())
        desk.connect(Shell { command, _ in
            held.withLock { $0 = true }
            while isHeld.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }
            return scripted.run(command)
        })
        let lock = Task { await desk.lock() }
        try await waitUntil { held.withLock { $0 } }
        desk.connect(nil)
        isHeld.withLock { $0 = false }
        #expect(await lock.value == nil)
    }
}
