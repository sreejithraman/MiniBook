// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopSimulated
import Synchronization
import Testing
@testable import MiniBookKit

private func omarchy() -> SimulationScenario {
    var scenario = fastScenario(.standard)
    scenario.desktopEnvironment = .hyprland
    return scenario
}

/// What a computer does with its display off: it takes the connection and hangs up without a word.
private func dark() -> SimulationScenario {
    var scenario = omarchy()
    scenario.failure = (.negotiating, .closedUnanswered(host: "test.local"))
    return scenario
}

/// A computer whose display is off, or whatever else `answer` says of it.
@MainActor
private struct Desk {
    var fixture: Fixture
    let connector: ScriptedSSHConnector
    let hostKeys = InMemoryKnownHostsStore()
    let commands: Commands

    final class Commands: Sendable {
        private let state = Mutex<[String]>([])
        var all: [String] { state.withLock { $0 } }
        func note(_ command: String) { state.withLock { $0.append(command) } }
        /// How often the display was asked to come on.
        var wakes: Int { all.count { $0 == DisplayWake.commandLine } }
    }

    init(_ scenarios: [SimulationScenario], answer: String = "turnedOn\n", isTrusted: Bool = true, usesWindows: Bool = true, _ adjust: (inout ScriptedSSHConnector.Server) -> Void = { _ in }) async throws {
        let commands = Commands(), scripted = ScriptedHyprland()
        self.commands = commands
        var server = ScriptedSSHConnector.Server()
        server.shell = { command in
            commands.note(command)
            return command == DisplayWake.commandLine ? Data(answer.utf8) : scripted.run(command)
        }
        adjust(&server)
        connector = ScriptedSSHConnector(server)
        fixture = try Fixture(scenarios)
        fixture.kind = .omarchy
        fixture.ssh = SSHServices(connector: connector, hostKeys: hostKeys, keys: SSHKeyStore(secrets: fixture.secrets))
        if isTrusted { await hostKeys.remember(server.hostKey, for: Endpoint(host: "test.local", port: 22)) }
        if usesWindows { fixture.defaults.set(true, forKey: "session.windows.\(fixture.computer.id.uuidString)") }
    }

    /// Connects through SSH to the computer itself, which the simulated transports leave out.
    mutating func throughATunnel(host: String = "") async throws -> SessionModel {
        fixture.computer.tunnel.isEnabled = true
        fixture.computer.tunnel.host = host
        try fixture.secrets.setSecret("demo", for: .remoteDesktopPassword(for: fixture.computer))
        var registry = BackendRegistry()
        registry.register(fixture.backend)
        registry.fallbackBackendID = SimulatedBackend.backendID
        await hostKeys.remember(connector.server.hostKey, for: fixture.computer.tunnelServer)
        var dependencies = SessionModel.Dependencies(
            ladder: ConnectionLadder(registry: registry, transports: LiveTransportFactory(ssh: try #require(fixture.ssh))),
            secrets: fixture.secrets, pasteboard: fixture.pasteboard, clock: TurnClock(), repository: fixture.repository, defaults: fixture.defaults
        )
        dependencies.mutesAudio = true
        let model = SessionModel(computer: fixture.computer, kind: fixture.kind, dependencies: dependencies)
        model.windowScreenChanged(showsHDR: false)
        model.start()
        return model
    }
}

private extension SessionModel {
    var showsDisplayMayBeOff: Bool {
        if case .failed(.closedUnanswered) = phase { true } else { false }
    }
}

@MainActor
@Suite(.timeLimit(.minutes(10))) struct DisplayWakeTests {
    // MARK: Without a tunnel

    @Test func aDarkComputerIsWokenOverSSHAndConnectedTo() async throws {
        let desk = try await Desk([dark(), omarchy()])
        let model = try await desk.fixture.connectedModel()
        defer { model.disconnect() }
        #expect(desk.fixture.backend.attempts == 2 && desk.commands.wakes == 1)
        #expect(desk.connector.handles[0].isClosed && model.prompts.pending == nil)
    }

    @Test func itIsTriedOnce() async throws {
        let desk = try await Desk([dark()])
        let model = try await desk.fixture.startedModel { $0.showsDisplayMayBeOff }
        #expect(desk.fixture.backend.attempts == 2 && desk.commands.wakes == 1)
        // Try Again is a new request.
        model.perform(.retry)
        try await waitUntil { desk.fixture.backend.attempts == 4 && model.showsDisplayMayBeOff }
        #expect(desk.commands.wakes == 2)
    }

    /// Someone may have pressed a key in the meantime.
    @Test func aDisplayThatIsOnByThenIsConnectedToAgain() async throws {
        let desk = try await Desk([dark(), omarchy()], answer: "wasOn\n")
        let model = try await desk.fixture.connectedModel()
        defer { model.disconnect() }
        #expect(desk.fixture.backend.attempts == 2)
    }

    @Test func aComputerWithoutHyprlandIsNotConnectedToAgain() async throws {
        let desk = try await Desk([dark()], answer: "")
        _ = try await desk.fixture.startedModel { $0.showsDisplayMayBeOff }
        #expect(desk.fixture.backend.attempts == 1 && desk.commands.wakes == 1)
    }

    @Test func onlyThisFailureSignsInAnywhere() async throws {
        var scenario = omarchy()
        scenario.failure = (.negotiating, .unreachable(host: "test.local", detail: ""))
        let desk = try await Desk([scenario])
        _ = try await desk.fixture.startedModel { if case .failed = $0.phase { true } else { false } }
        #expect(desk.connector.logins.isEmpty && desk.fixture.backend.attempts == 1)
    }

    @Test func nobodyIsSignedInWithoutHavingAskedForWindows() async throws {
        let desk = try await Desk([dark()], usesWindows: false)
        _ = try await desk.fixture.startedModel { $0.showsDisplayMayBeOff }
        #expect(desk.connector.logins.isEmpty && desk.fixture.backend.attempts == 1)
    }

    @Test func anUnknownServerIsNotAskedAbout() async throws {
        let desk = try await Desk([dark()], isTrusted: false)
        let asked = Mutex(0)
        let model = desk.fixture.makeModel()
        model.prompts.onPending = { asked.withLock { $0 += 1 } }
        model.start()
        try await waitUntil { model.showsDisplayMayBeOff }
        #expect(asked.withLock { $0 } == 0 && desk.commands.all.isEmpty)
    }

    @Test(arguments: [("demo", nil), ("another", "another")] as [(String, String?)])
    func theSavedPasswordsSignIn(password: String, saved: String?) async throws {
        let desk = try await Desk([dark(), omarchy()]) { $0.password = password }
        if let saved { try desk.fixture.secrets.setSecret(saved, for: .sshPassword(for: desk.fixture.computer, server: Endpoint(host: "test.local", port: 22))) }
        let model = try await desk.fixture.connectedModel()
        defer { model.disconnect() }
        #expect(desk.commands.wakes == 1)
    }

    @Test func aPasswordNobodySavedIsNotAskedFor() async throws {
        let desk = try await Desk([dark()]) { $0.password = "unknown" }
        let asked = Mutex(0)
        let model = desk.fixture.makeModel()
        model.prompts.onPending = { asked.withLock { $0 += 1 } }
        model.start()
        try await waitUntil { model.showsDisplayMayBeOff }
        #expect(asked.withLock { $0 } == 0 && desk.commands.all.isEmpty && desk.fixture.backend.attempts == 1)
        #expect(desk.fixture.secrets.hasSecret(for: .remoteDesktopPassword(for: desk.fixture.computer)), "a wrong guess removes nothing")
    }

    @Test func aPasswordBehindFaceIDIsLeftAlone() async throws {
        var desk = try await Desk([dark()]) { $0.password = "demo" }
        let owner = CountingOwner()
        desk.fixture.owner = owner.authentication
        desk.fixture.computer.passwordProtection.requiresUserPresence = true
        desk.fixture.repository.save(desk.fixture.computer, now: .now)
        _ = try await desk.fixture.startedModel { $0.showsDisplayMayBeOff }
        #expect(owner.asked == 0 && desk.commands.all.isEmpty)
    }

    @Test func aMacIsNeverWokenAndSaysWhatItAlwaysDid() async throws {
        var desk = try await Desk([dark()])
        desk.fixture.kind = .macMini
        desk.fixture.reconnection.attempts = 0
        let model = try await desk.fixture.startedModel { if case .failed = $0.phase { true } else { false } }
        guard case .failed(let failure) = model.phase else { return }
        let host = desk.fixture.computer.host
        #expect(failure == .closed(host: host))
        #expect(failure.message == ConnectionFailure.unreachable(host: host, detail: "The Mac closed the connection.").message)
        #expect(desk.connector.logins.isEmpty)
    }

    /// A poor connection would otherwise keep a locked computer's display on.
    @Test func aSessionThatDroppedWakesNothingUntilTheUserAsks() async throws {
        let desk = try await Desk([omarchy(), dark(), dark(), omarchy()], usesWindows: true)
        let model = try await desk.fixture.connectedModel()
        defer { model.disconnect() }
        desk.fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { model.showsDisplayMayBeOff }
        #expect(desk.commands.wakes == 0 && desk.fixture.backend.attempts == 2)
        model.perform(.retry)
        try await waitUntil { model.phase == .connected }
        #expect(desk.commands.wakes == 1)
    }

    // MARK: Through a tunnel

    @Test func theTunnelTurnsTheDisplayOnWhileConnecting() async throws {
        var desk = try await Desk([omarchy()], usesWindows: false)
        let model = try await desk.throughATunnel()
        defer { model.disconnect() }
        try await waitUntil { model.phase == .connected && desk.commands.wakes == 1 }
        #expect(desk.fixture.backend.attempts == 1 && desk.connector.logins.count == 1)
    }

    /// A monitor may take longer to come on than the computer waits for a picture.
    @Test func aSlowMonitorGetsASecondConnection() async throws {
        var desk = try await Desk([dark(), omarchy()], usesWindows: false)
        let model = try await desk.throughATunnel()
        defer { model.disconnect() }
        try await waitUntil { model.phase == .connected }
        #expect(desk.fixture.backend.attempts == 2 && desk.commands.wakes == 1 && desk.connector.logins.count == 1)
    }

    @Test func aServerInFrontOfTheComputerIsAskedNothing() async throws {
        var desk = try await Desk([omarchy()], usesWindows: false)
        let model = try await desk.throughATunnel(host: "gateway.local")
        defer { model.disconnect() }
        try await waitUntil { model.phase == .connected }
        #expect(desk.commands.wakes == 0)
    }

    // MARK: Afterwards

    /// Before Omarchy 4.6, and with other lock screens, only a key starts the wait for the display to
    /// turn off again.
    @Test(arguments: [("turnedOn", 1), ("wasOn", 0)]) func aDisplayTurnedOnIsTouched(answer: String, presses: Int) async throws {
        var bright = omarchy()
        bright.showsPracticeDesktop = true
        let desk = try await Desk([dark(), bright], answer: answer)
        let model = try await desk.fixture.connectedModel()
        defer { model.disconnect() }
        let session = try #require(desk.fixture.backend.sessions.last)
        func shifts() -> Int { session.receivedInput.compactMap(\.key).count { $0.phase == .down && $0.key == .leftShift } }
        if presses > 0 { try await waitUntil { shifts() == presses } }
        try await Task.sleep(for: .milliseconds(600))
        #expect(shifts() == presses)
        #expect(session.receivedInput.compactMap(\.key).allSatisfy { $0.key == .leftShift })
    }

    @Test func theMessageSaysMayAndOffersToTryAgain() {
        let failure = ConnectionFailure.closedUnanswered(host: "desk.local")
        #expect(failure.message.contains("desk.local") && failure.message.contains("may be off"))
        #expect(failure.recoveryActions.first == .retry)
    }

    // MARK: The command

    #if os(macOS)
    private struct Computer {
        /// What `hyprctl monitors` says of each display.
        var displays = ["false"]
        /// The tools that turn a display on here: `lock`, `omarchy`, `lua` or `words`.
        var working: Set<String> = ["lua"]
        var hasHyprland = true
    }

    /// The whole command line, run by the shells an account may have, against tools that note what
    /// they were asked.
    @Test(arguments: [
        ("/bin/zsh", Computer(), "turnedOn", ["monitors", "lua"]),
        ("/bin/sh", Computer(displays: ["true"]), "wasOn", ["monitors"]),
        ("/bin/sh", Computer(displays: ["true", "false"]), "turnedOn", ["monitors", "lua"]),
        ("/bin/sh", Computer(working: ["words"]), "turnedOn", ["monitors", "lua", "words"]),
        ("/bin/sh", Computer(working: ["omarchy", "lua"]), "turnedOn", ["monitors", "omarchy"]),
        ("/bin/sh", Computer(working: ["lock", "omarchy", "lua"]), "turnedOn", ["monitors", "lock"]),
        ("/bin/sh", Computer(working: []), "", ["monitors", "lua", "words"]),
        ("/bin/sh", Computer(hasHyprland: false), "", []),
    ] as [(String, Computer, String, [String])])
    private func theCommandWorksInARealShell(shell: String, computer: Computer, answer: String, asked: [String]) throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "display-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let tools = home.appending(path: "tools"), omarchy = home.appending(path: "omarchy/bin")
        for folder in [tools, omarchy] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        func install(_ name: String, in folder: URL, _ script: String) throws {
            let file = folder.appending(path: name)
            try Data("#!/bin/sh\n\(script)\n".utf8).write(to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
        func light(_ tool: String) -> String {
            "echo \(tool) >> $HOME/asked; " + (computer.working.contains(tool) ? #"sed "s/false/true/g" "$HOME/monitors" > "$HOME/new"; mv "$HOME/new" "$HOME/monitors""# : ":")
        }
        let monitors = computer.displays.map { #"{"name":"DP-1","dpmsStatus": \#($0),"vrr":false}"# }.joined(separator: ",").replacing(#","vrr":false"#, with: "")
        try Data("[\(monitors)]".utf8).write(to: home.appending(path: "monitors"))
        try Data().write(to: home.appending(path: "asked"))
        try install("timeout", in: tools, #"shift; exec "$@""#)
        try install("systemctl", in: tools, "echo OTHER=1; echo HYPRLAND_INSTANCE_SIGNATURE=abc_1; echo OMARCHY_PATH=\(home.path)/omarchy")
        if computer.hasHyprland {
            try install("hyprctl", in: tools, """
            [ "$HYPRLAND_INSTANCE_SIGNATURE" = abc_1 ] || exit 1
            case "$*" in
            "monitors -j") grep -q monitors "$HOME/asked" || echo monitors >> "$HOME/asked"; cat "$HOME/monitors" ;;
            'dispatch hl.dsp.dpms({ action = "enable" })') \(light("lua")); echo ok ;;
            "dispatch dpms on") \(light("words")); echo ok ;;
            *) echo unexpected >> "$HOME/asked" ;;
            esac
            """)
        }
        if computer.working.contains("lock") {
            try install("omarchy-shell", in: omarchy, #"[ "$*" = "lock wake" ] || exit 1; \#(light("lock")); echo ok"#)
        }
        if computer.working.contains("omarchy") {
            try install("omarchy-brightness-display", in: omarchy, #"[ "$*" = on ] || exit 1; \#(light("omarchy")); echo lit"#)
        }

        let process = Process(), pipe = Pipe()
        process.executableURL = URL(filePath: shell)
        process.arguments = ["-c", DisplayWake.commandLine]
        process.environment = ["HOME": home.path, "PATH": "\(tools.path):/usr/bin:/bin"]
        process.standardOutput = pipe
        try process.run()
        let output = try pipe.fileHandleForReading.readToEnd() ?? Data()
        process.waitUntilExit()
        #expect(String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) == answer)
        let commands = try String(contentsOf: home.appending(path: "asked"), encoding: .utf8).split(separator: "\n").map(String.init)
        #expect(commands == asked)
    }
    #endif
}
