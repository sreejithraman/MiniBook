// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopSimulated
import Synchronization
import Testing
@testable import MiniBookKit

/// What a session does with the desktop it sees over SSH, whichever kind it is.
@MainActor
@Suite(.timeLimit(.minutes(10))) struct DeskTests {
    enum Kind: CaseIterable {
        case workspaces, apps
    }

    /// A computer that would answer as either desktop, so that asking for the wrong one shows.
    private final class Computer: Sendable {
        let hyprland = ScriptedHyprland(ScriptedHyprland.Desk(accent: "#7daea3")), mac = ScriptedMac()
        private let commands = Mutex<[String]>([])
        private let isQuiet = Mutex(false)

        var asked: [String] { commands.withLock { $0 } }
        var hangs: Bool {
            get { isQuiet.withLock { $0 } }
            set { isQuiet.withLock { $0 = newValue } }
        }

        func run(_ command: String) async throws -> Data {
            commands.withLock { $0.append(command) }
            while hangs { try await Task.sleep(for: .milliseconds(5)) }
            return command.contains("hyprctl") ? hyprland.run(command) : mac.run(command)
        }
    }

    /// Looks often, and gives up on an answer only where none comes.
    private struct HurriedClock: AppClock {
        let computer: Computer
        var now: Date { Date() }
        var uptime: Double { ProcessInfo.processInfo.systemUptime }

        func sleep(for duration: Duration) async throws {
            if await [HyprlandDesk.patience, MacDesk.patience].contains(duration) {
                while !computer.hangs { try await Task.sleep(for: .milliseconds(5)) }
                return try await Task.sleep(for: .milliseconds(30))
            }
            let isNextLook = await [HyprlandDesk.interval, MacDesk.interval].contains(duration)
            try await Task.sleep(for: isNextLook ? .milliseconds(10) : duration)
        }
    }

    private struct Shown {
        let kind: Kind
        let computer: Computer
        let connector: ScriptedSSHConnector
        let backend: RecordingBackend
        let model: SessionModel
        let fixture: Fixture

        @MainActor var isSeen: Bool { kind == .apps ? model.macDesk.state != nil : model.desk.state != nil }

        /// As its page does while it is on screen.
        @MainActor func beginWatching() { kind == .apps ? model.macDesk.beginWatching() : model.desk.beginWatching() }
        @MainActor func endWatching() { kind == .apps ? model.macDesk.endWatching() : model.desk.endWatching() }
    }

    /// A session with the desktop's page open, signed in over SSH to see it.
    private func shown(_ kind: Kind) async throws -> Shown {
        var scenario = fastScenario()
        scenario.fileTransferCanBrowse = false
        if kind == .workspaces { scenario.desktopEnvironment = .hyprland }
        let computer = Computer()
        var server = ScriptedSSHConnector.Server()
        server.shell = { try await computer.run($0) }
        let connector = ScriptedSSHConnector(server)
        var fixture = try Fixture([scenario, scenario])
        if kind == .apps { fixture.repository.setKind(.macStudio, id: fixture.computer.id) }
        fixture.ssh = SSHServices(connector: connector, hostKeys: InMemoryKnownHostsStore(), keys: SSHKeyStore(secrets: fixture.secrets))
        fixture.clock = HurriedClock(computer: computer)
        let model = try await fixture.connectedModel()
        let shown = Shown(kind: kind, computer: computer, connector: connector, backend: fixture.backend, model: model, fixture: fixture)
        model.setDeckPage(kind == .apps ? .apps : .workspaces)
        model.setShowsWindows(true)
        try await waitUntil { model.prompts.pending != nil }
        model.prompts.reply(.trustHostKey(remember: true))
        try await waitUntil { shown.isSeen && !model.isOpeningWindows }
        return shown
    }

    /// Gives the app many turns, in which a desk that looks by itself would.
    private func letTimePass() async throws {
        for _ in 0..<60 { try await Task.sleep(for: .milliseconds(5)) }
    }

    /// Waits until all that was asked for has come, icons included, and nothing more is asked.
    private func quiet(_ computer: Computer) async throws {
        for _ in 0..<20 {
            let before = computer.asked.count
            try await letTimePass()
            if computer.asked.count == before { return }
        }
        Issue.record("it goes on being asked")
        throw TimedOut()
    }

    private func leave(_ model: SessionModel) {
        // Which keeps the session while the app is away.
        model.pictureInPictureChanged(isActive: true)
        model.sceneDidResignActive()
        model.sceneDidEnterBackground()
    }

    private func comeBack(_ model: SessionModel) {
        model.sceneWillEnterForeground()
        model.sceneDidBecomeActive()
    }

    @Test(arguments: Kind.allCases) func onlyTheDesktopTheComputerHasIsAskedAbout(_ kind: Kind) async throws {
        let shown = try await shown(kind), model = shown.model
        defer { model.disconnect() }
        #expect(await model.desk.look() == (kind == .workspaces))
        #expect(await model.macDesk.look() == (kind == .apps))
        #expect(shown.computer.asked.contains { $0.contains("hyprctl") } == (kind == .workspaces))
        #expect(shown.computer.asked.contains(MacCommand.look.commandLine) == (kind == .apps))

        model.setShowsWindows(false)
        #expect(await !model.desk.look())
        #expect(await !model.macDesk.look())
    }

    @Test(arguments: Kind.allCases) func theThemesColorOutlivesTheConnection(_ kind: Kind) async throws {
        let shown = try await shown(kind), model = shown.model
        defer { model.disconnect() }
        #expect(model.desktopAccent?.hex == (kind == .workspaces ? "#7daea3" : nil))
        if kind == .apps {
            shown.computer.mac.change { $0.accent = 1 }
            #expect(await model.macDesk.look())
            #expect(model.desktopAccent?.hex == "#ff9f0a")
        }
        let accent = model.desktopAccent
        model.desk.connect(nil)
        model.macDesk.connect(nil)
        #expect(!shown.isSeen && accent != nil && model.desktopAccent == accent)
        let fixture = shown.fixture, key = SessionModel.desktopAccentKey(of: model.computer.id)
        #expect(fixture.defaults.string(forKey: key) == accent?.hex && fixture.makeModel().desktopAccent == accent)
        var changes = 0
        fixture.repository.onChange { changes += 1 }
        model.setShowsWindows(false)
        #expect(model.desktopAccent == nil && fixture.defaults.string(forKey: key) == nil)
        #expect(changes == 1, "the widget hears of it")
    }

    @Test func aThemesColorIsNotKeptForAComputerThatMoved() async throws {
        let shown = try await shown(.apps), model = shown.model, fixture = shown.fixture
        defer { model.disconnect() }
        var computer = try #require(fixture.repository.record(id: model.computer.id)).configuration
        computer.host = "elsewhere.local"
        fixture.repository.save(computer, now: Date())
        shown.computer.mac.change { $0.accent = 1 }
        #expect(await model.macDesk.look())
        #expect(model.desktopAccent?.hex == "#ff9f0a")
        #expect(fixture.defaults.string(forKey: SessionModel.desktopAccentKey(of: computer.id)) == nil)
    }

    /// The toolbar's Desktop zone watches the workspaces on every computer. App Review was told that a Mac
    /// is asked about its Spaces only while the Apps page is open.
    @Test func theToolbarAsksAMacNothing() async throws {
        let shown = try await shown(.apps), model = shown.model
        defer { model.disconnect() }
        try await quiet(shown.computer)
        let asked = shown.computer.asked.count
        model.desk.beginWatching()
        defer { model.desk.endWatching() }
        try await letTimePass()
        leave(model)
        comeBack(model)
        try await letTimePass()
        #expect(shown.computer.asked.count == asked)
        #expect(!shown.computer.asked.contains { $0.contains("CGWindowListCopyWindowInfo") })
    }

    @Test(arguments: Kind.allCases) func nothingIsAskedWhileTheAppIsAway(_ kind: Kind) async throws {
        let shown = try await shown(kind), model = shown.model
        defer { model.disconnect() }
        shown.beginWatching()
        defer { shown.endWatching() }
        let first = shown.computer.asked.count
        try await waitUntil { shown.computer.asked.count > first + 2 }

        leave(model)
        try await quiet(shown.computer)
        let asked = shown.computer.asked.count
        try await letTimePass()
        #expect(shown.computer.asked.count == asked)

        comeBack(model)
        try await waitUntil { shown.computer.asked.count > asked + 2 }
        #expect(shown.isSeen && shown.connector.logins.count == 1)
    }

    @Test(arguments: Kind.allCases) func aConnectionThatEndsIsMadeAgain(_ kind: Kind) async throws {
        let shown = try await shown(kind), model = shown.model
        defer { model.disconnect() }
        shown.beginWatching()
        defer { shown.endWatching() }
        await shown.connector.handles[0].close()
        try await waitUntil { shown.connector.logins.count == 2 && shown.isSeen }
        #expect(model.showsWindows && model.banner == nil)
    }

    enum Doubt: CaseIterable {
        case appWasAway, sessionReconnected
    }

    /// A desktop that does not answer may only be slow. Its connection is replaced once it may have ended
    /// without a word.
    @Test(arguments: Kind.allCases, Doubt.allCases) func aQuietConnectionIsReplacedOnlyWhenInDoubt(_ kind: Kind, after doubt: Doubt) async throws {
        let shown = try await shown(kind), model = shown.model
        defer { model.disconnect() }
        shown.beginWatching()
        defer { shown.endWatching() }
        shown.computer.hangs = true
        try await waitUntil { !shown.isSeen }
        try await letTimePass()
        #expect(model.files.isSignedIn && shown.connector.logins.count == 1)

        switch doubt {
        case .appWasAway:
            leave(model)
            comeBack(model)
        case .sessionReconnected:
            shown.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
            try await waitUntil { shown.backend.attempts == 2 && model.phase == .connected }
        }
        try await waitUntil { shown.connector.handles[0].isClosed }
        shown.computer.hangs = false
        try await waitUntil { shown.connector.logins.count == 2 && shown.isSeen }
    }
}
