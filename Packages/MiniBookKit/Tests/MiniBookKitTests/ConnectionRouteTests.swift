// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopInteraction
import RemoteDesktopSimulated
import RemoteDesktopTransport
import Synchronization
import Testing
@testable import MiniBookKit

private let home = "test.local"
private let away = "test.tail1234.ts.net"

/// A network on which some hosts accept connections, some refuse, some are down, and the rest
/// never answer.
private final class StubNetwork: Sendable {
    private let state: Mutex<(answering: Set<String>, refusing: Set<String>, asked: [String])>
    let (changes, change) = AsyncStream<Void>.makeStream()
    private let tailscale = Mutex(false)
    private let down: Set<String>

    init(answering: Set<String> = [], refusing: Set<String> = [], down: Set<String> = []) {
        self.down = down
        state = Mutex((answering, refusing, []))
    }

    func moveAway() {
        state.withLock { $0.answering = [away]; $0.refusing = [home] }
    }

    var asked: [String] { state.withLock { $0.asked } }
    var isTailscaleUp: Bool {
        get { tailscale.withLock { $0 } }
        set { tailscale.withLock { $0 = newValue } }
    }

    var surroundings: NetworkSurroundings {
        NetworkSurroundings(
            hasTailscaleAddress: { self.isTailscaleUp },
            changes: { self.changes },
            reach: { endpoint in
                let (answers, refuses) = self.state.withLock { state in
                    state.asked.append(endpoint.host)
                    return (state.answering.contains(endpoint.host), state.refusing.contains(endpoint.host))
                }
                if answers { return }
                if refuses { throw TransportError.refused }
                if self.down.contains(endpoint.host) { throw TransportError.unreachable(detail: "down") }
                // Silent for good. On a busy Mac the app's own waits can outlast any set time.
                while true { try await Task.sleep(for: .seconds(60)) }
            }
        )
    }
}

private func proving() -> SimulationScenario {
    var scenario = fastScenario()
    scenario.provesServerIdentity = true
    return scenario
}

private func unreachable() -> SimulationScenario {
    var scenario = fastScenario()
    scenario.failure = (.reachingHost, .unreachable(host: home, detail: ""))
    return scenario
}

@Suite struct ConnectionRouteTests {
    @Test func aComputerWithOneAddressHasOneRoute() {
        let computer = ComputerConfiguration(host: home)
        #expect(computer.routes(nearby: nil).map(\.kind) == [.saved])
        #expect(computer.routes(nearby: Endpoint(host: "TEST.local", port: 5900)).map(\.kind) == [.saved], "the same address again")
    }

    @Test func theNearAddressGoesFirstAndTheAwayOneLast() {
        var computer = ComputerConfiguration(name: "Test", host: "100.101.102.103", port: 5901)
        computer.awayHost = away
        let routes = computer.routes(nearby: Endpoint(host: home, port: 5901))
        #expect(routes.map(\.configuration.host) == [home, "100.101.102.103", away])
        #expect(routes.map(\.configuration.endpoint.port) == [5901, 5901, 5901])
    }

    /// Named in the tunnel's settings or not, an SSH server that is the computer moves with it.
    @Test(arguments: ["", home, away])
    func theComputersOwnSSHServerIsAtItsAwayAddressToo(tunnelHost: String) throws {
        var computer = ComputerConfiguration(host: home, username: "demo")
        computer.awayHost = away
        computer.tunnel.host = tunnelHost
        computer.tunnel.port = 2222
        computer.tunnel.username = "admin"
        let route = try #require(computer.routes(nearby: nil).last)
        #expect(route.kind == .away)
        #expect(route.configuration.fileAccessTarget == SSHTarget(server: Endpoint(host: away, port: 2222), username: "admin"))
        #expect(computer.fileAccessServer(at: away) == route.configuration.fileAccessTarget.server, "filed where it is used")
        #expect(computer.sshTargets.map(\.server).contains(route.configuration.fileAccessTarget.server))
    }

    /// The SSH server finds the computer, so this device's addresses for it mean nothing.
    @Test func aTunnelUsesTheSavedAddressOnly() {
        var computer = ComputerConfiguration(host: home)
        computer.awayHost = away
        computer.tunnel.isEnabled = true
        #expect(computer.routes(nearby: Endpoint(host: "other.local", port: 5900)).map(\.kind) == [.saved])
    }

    @Test func everyAddressButTheSavedOneMustProveTheIdentity() {
        var computer = ComputerConfiguration(host: home)
        computer.awayHost = away
        for route in computer.routes(nearby: Endpoint(host: "other.local", port: 5900)) {
            let options = route.options(SessionOptions(), allowsUnverifiedIdentity: false)
            #expect(options.requiresServerAuthentication == (route.kind != .saved))
            #expect(options.requiresEncryption == (route.kind != .saved))
        }
    }

    @Test func cancellingStartsNoFurtherAddress() async throws {
        let network = StubNetwork()
        var computer = ComputerConfiguration(host: home)
        computer.awayHost = away
        let connector = RouteConnector(
            ladder: ConnectionLadder(registry: BackendRegistry(), transports: SimulatedTransportFactory()),
            network: network.surroundings, clock: StuckClock()
        )
        let routes = computer.routes(nearby: nil)
        let race = Task { await connector.firstReachable(of: routes) }
        while network.asked.isEmpty { try await Task.sleep(for: .milliseconds(1)) }
        race.cancel()
        #expect(await race.value.reached == nil)
        #expect(network.asked == [home])
    }

    /// A race between two addresses that never moves on by the clock alone.
    private func race(
        _ routes: [ConnectionRoute], clock: any AppClock = StuckClock(), isOnTailscale: Bool = true, reach: @escaping @Sendable (Endpoint) async throws -> Void
    ) async -> RouteConnector.Race {
        await RouteConnector(
            ladder: ConnectionLadder(registry: BackendRegistry(), transports: SimulatedTransportFactory()),
            network: NetworkSurroundings(hasTailscaleAddress: { isOnTailscale }, reach: reach), clock: clock
        ).firstReachable(of: routes)
    }

    private func routes(_ host: String, _ awayHost: String) -> [ConnectionRoute] {
        var computer = ComputerConfiguration(host: host)
        computer.awayHost = awayHost
        return computer.routes(nearby: nil)
    }

    /// The computer itself refused, so what doesn't answer elsewhere is no use waiting for.
    @Test(.timeLimit(.minutes(10)), arguments: [(home, away), (away, home), (home, "100.101.102.103")])
    func aRefusalOverTailscaleEndsTheWaitForASilentAddress(saved: String, other: String) async {
        let tailscale = TailscaleAddress.matches(saved) ? saved : other
        let race = await race(routes(saved, other), clock: BriefHeadStart()) { endpoint in
            if endpoint.host == tailscale { throw TransportError.refused }
            try await Task.sleep(for: .seconds(600))
        }
        #expect(race.reached == nil)
        #expect(race.failures.map(\.failure) == [.refused(host: tailscale)])
    }

    /// Slower than the refusal, but there: the other address still gets its moment.
    @Test func anAddressThatAnswersJustAfterARefusalIsUsed() async {
        let race = await race(routes(away, home)) { endpoint in
            if endpoint.host == away { throw TransportError.refused }
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(race.reached?.configuration.host == home)
    }

    /// Another machine can have the saved address here, and a router refuse at a public one: neither
    /// is the computer's word, and the address that is slow to answer may be the way to it.
    /// Nor is one at an address like Tailscale's while this device isn't on it: a carrier may use the same.
    @Test(arguments: [(home, away, home), (home, "home.example.com", "home.example.com"), (home, "100.101.102.103", "100.101.102.103")])
    func aRefusalThatMayBeAnothersWaitsForTheOtherAddress(saved: String, other: String, refusing: String) async {
        let race = await race(routes(saved, other), clock: BriefHeadStart(), isOnTailscale: !refusing.hasPrefix("100.")) { endpoint in
            if endpoint.host == refusing { throw TransportError.refused }
            try await Task.sleep(for: .milliseconds(300))
        }
        #expect(race.reached != nil && race.reached?.configuration.host != refusing)
    }

    /// Any head start is over long before the slower address answers.
    private struct BriefHeadStart: AppClock {
        var now: Date { Date() }
        var uptime: Double { ProcessInfo.processInfo.systemUptime }
        func sleep(for duration: Duration) async throws { try await Task.sleep(for: .milliseconds(5)) }
    }

    @Test func aComputerSavedBeforeAwayAddressesStillDecodes() throws {
        var computer = ComputerConfiguration(host: home)
        let before = try JSONEncoder().encode(computer)
        #expect(!String(decoding: before, as: UTF8.self).contains("away"), "none is stored as none")
        #expect(try JSONDecoder().decode(ComputerConfiguration.self, from: before).awayHost == "")
        computer.awayHost = away
        #expect(try JSONDecoder().decode(ComputerConfiguration.self, from: JSONEncoder().encode(computer)).awayHost == away)
    }
}

@MainActor
@Suite struct SessionRouteTests {
    private func fixture(
        _ network: StubNetwork, host: String = home, awayHost: String = away, proven: Bool = true,
        byHost: [String: SimulationScenario] = [:]
    ) throws -> Fixture {
        var fixture = try Fixture([proving()], byHost: byHost)
        fixture.computer.host = host
        fixture.computer.awayHost = awayHost
        fixture.repository.save(fixture.computer, now: Date(timeIntervalSince1970: 0))
        try fixture.secrets.setSecret("demo", for: .remoteDesktopPassword(for: fixture.computer))
        if proven { try fixture.secrets.setSecret("1", for: .provenIdentity(for: fixture.computer)) }
        fixture.network = network.surroundings
        fixture.reconnection = ReconnectionPolicy(attempts: 0)
        return fixture
    }

    /// The hosts tried, in order; the ladder may try more than one mode at each.
    private func hosts(_ fixture: Fixture) -> [String] {
        fixture.backend.hosts.reduce(into: []) { if $0.last != $1 { $0.append($1) } }
    }

    private func failure(of model: SessionModel) async throws -> ConnectionFailure? {
        try await waitUntil { if case .failed = model.phase { true } else { false } }
        if case .failed(let failure) = model.phase { return failure }
        return nil
    }

    @Test func atHomeTheSavedAddressIsUsedAndTheAwayOneLeftAlone() async throws {
        let network = StubNetwork(answering: [home, away])
        let fixture = try fixture(network)
        let model = try await fixture.connectedModel()
        #expect(fixture.backend.hosts == [home])
        #expect(network.asked == [home], "the away address gets no connection while the first is quick")
        model.disconnect()
    }

    @Test(arguments: [Set<String>(), [home]])
    func awayFromHomeTheAwayAddressIsUsedWithTheSamePassword(refusing: Set<String>) async throws {
        let network = StubNetwork(answering: [away], refusing: refusing)
        let fixture = try fixture(network)
        let model = try await fixture.connectedModel()
        #expect(fixture.backend.hosts == [away])
        #expect(model.route?.kind == .away)
        #expect(model.prompts.pending == nil)
        #expect(model.computer.host == home, "the computer is still the one that was saved")
        model.disconnect()
    }

    @Test func oneAddressIsConnectedToWithoutAskingFirst() async throws {
        let network = StubNetwork()
        let fixture = try fixture(network, awayHost: "")
        let model = try await fixture.connectedModel()
        #expect(network.asked.isEmpty)
        model.disconnect()
    }

    /// Even on a first connection, when the saved address would be trusted.
    @Test func whatCannotProveItselfAtTheAwayAddressGetsNothing() async throws {
        let network = StubNetwork(answering: [away], refusing: [home])
        let fixture = try fixture(network, proven: false, byHost: [away: fastScenario()])
        let model = fixture.makeModel()
        model.start()
        guard case .identityUnverifiable(let detail) = try await failure(of: model) else {
            Issue.record("expected the identity failure, got \(model.phase)")
            return
        }
        #expect(detail.contains(away))
        #expect(detail.contains("Test Mac"))
        #expect(hosts(fixture) == [away], "an address that just refused is not dialled again")
        #expect(fixture.backend.sessions.isEmpty)
        #expect(model.prompts.knownCredentials(for: .remoteDesktop(host: "")) == nil, "the password was not used")
        model.perform(.connectWithoutVerifying)
        try await waitUntil { model.phase == .connected }
        model.disconnect()
    }

    /// Another network can have another machine at the address the computer has at home.
    @Test func anotherMachineAtTheSavedAddressGivesWayToTheAwayOne() async throws {
        let network = StubNetwork(answering: [home, away])
        let fixture = try fixture(network, byHost: [home: fastScenario()])
        let model = try await fixture.connectedModel()
        #expect(hosts(fixture) == [home, away])
        model.disconnect()
    }

    /// A captive portal or another machine may take any connection.
    @Test func aSavedAddressThatTakesTheConnectionAndSaysNothingGivesWay() async throws {
        var silent = proving()
        silent.failure = (.negotiating, .timedOut(phase: .negotiating))
        let fixture = try fixture(StubNetwork(answering: [home, away]), byHost: [home: silent])
        let model = try await fixture.connectedModel()
        #expect(hosts(fixture) == [home, away])
        model.disconnect()
    }

    @Test func aRefusedPasswordAsksTheUserRatherThanTryingElsewhere() async throws {
        let network = StubNetwork(answering: [home, away])
        let fixture = try fixture(network)
        try fixture.secrets.setSecret("wrong", for: .remoteDesktopPassword(for: fixture.computer))
        let model = fixture.makeModel()
        model.start()
        try await waitUntil { model.prompts.pending != nil }
        #expect(fixture.backend.hosts == [home])
        model.prompts.cancelPending()
        try await waitUntil { model.phase == .closed }
        #expect(fixture.backend.hosts == [home])
    }

    /// Away from home with Screen Sharing off, the computer was reached, and it is what to put right.
    @Test func aRefusalIsSaidRatherThanAnotherAddressBeingSilent() async throws {
        let fixture = try fixture(StubNetwork(refusing: [away], down: [home]))
        let model = fixture.makeModel()
        model.start()
        #expect(try await failure(of: model) == .refused(host: away))
    }

    /// The same, where the saved address says nothing at all: that isn't waited out.
    @Test func aRefusalIsSaidWithoutWaitingForASilentAddress() async throws {
        let network = StubNetwork(refusing: [away])
        network.isTailscaleUp = true
        let fixture = try fixture(network)
        let model = fixture.makeModel()
        model.start()
        #expect(try await failure(of: model) == .refused(host: away))
    }

    /// At home, the router may be what refuses at a public address.
    @Test func aRefusalAtAPublicAddressDoesNotSpeakForTheComputer() async throws {
        let publicName = "home.example.com"
        let fixture = try fixture(StubNetwork(refusing: [publicName], down: [home]), awayHost: publicName)
        let model = fixture.makeModel()
        model.start()
        #expect(try await failure(of: model) == .unreachable(host: home, detail: "down"))
    }

    @Test func whenNothingAnswersTheSavedAddressIsNamed() async throws {
        let fixture = try fixture(StubNetwork(refusing: [home, away]))
        let model = fixture.makeModel()
        model.start()
        let failure = try await failure(of: model)
        #expect(failure == .refused(host: home))
        #expect(fixture.backend.attempts == 0)
    }

    // MARK: Nearby

    @Test func aMacSavedUnderItsTailscaleNameIsReachedNearbyWhenItIsThere() async throws {
        let network = StubNetwork(answering: [home])
        var fixture = try fixture(network, host: away, awayHost: "")
        fixture.nearby = Endpoint(host: home, port: 5900)
        let model = try await fixture.connectedModel()
        #expect(fixture.backend.hosts == [home])
        #expect(model.prompts.pending == nil)
        #expect(try fixture.secrets.secret(for: .remoteDesktopPassword(for: fixture.computer)) == "demo", "filed where it was")
        model.disconnect()
    }

    /// Files follow the session to the address it found, unless that is the saved one.
    @Test(arguments: [home, away])
    func filesAreSignedInToWhereTheSessionIs(answering host: String) async throws {
        var server = ScriptedSSHConnector.Server()
        server.password = "demo"
        let connector = ScriptedSSHConnector(server)
        let hostKeys = InMemoryKnownHostsStore()
        let saved = Endpoint(host: away, port: 22)
        await hostKeys.remember(server.hostKey, for: saved)
        var fixture = try fixture(StubNetwork(answering: [host]), host: away, awayHost: "")
        fixture.ssh = SSHServices(connector: connector, hostKeys: hostKeys, keys: SSHKeyStore(secrets: InMemorySecretStore()))
        fixture.nearby = Endpoint(host: home, port: 5900)
        let model = try await fixture.connectedModel()
        #expect(fixture.backend.hosts == [host])
        model.files.setBuiltIn(nil)
        model.files.signIn()
        await model.files.waitUntilSettled()
        #expect(model.files.isSignedIn)
        #expect(model.prompts.pending == nil)
        #expect(connector.logins.map(\.server) == [saved])
        #expect(connector.logins.map(\.address) == [Endpoint(host: host, port: 22)])
        model.disconnect()
    }

    @Test(arguments: ["before teardown", "same address", "another address", "second return", "held terminal"])
    func aDropNeedsItsOriginalConnection(_ timing: String) async throws {
        let network = StubNetwork(answering: [home])
        var mac = proving()
        mac.fileTransferCanBrowse = false
        var fixture = try fixture(network, host: away, awayHost: "", byHost: [home: mac, away: mac])
        fixture.nearby = Endpoint(host: home, port: 5900)
        let storage = try await SimulatedBackend(scenario: fastScenario()).connect(
            ConnectionRequest(transport: SimulatedTransport(), prompts: StaticPromptHandler(username: "demo", password: "demo"))
        )
        defer { Task { await storage.disconnect() } }
        let files = try #require(storage.capabilities.fileTransfer.value)
        var server = ScriptedSSHConnector.Server()
        server.files = files
        server.password = "demo"
        let connector = ScriptedSSHConnector(server)
        let hostKeys = InMemoryKnownHostsStore()
        await hostKeys.remember(server.hostKey, for: Endpoint(host: away, port: 22))
        fixture.ssh = SSHServices(connector: connector, hostKeys: hostKeys, keys: SSHKeyStore(secrets: fixture.secrets))
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        model.files.signIn()
        await model.files.waitUntilSettled()
        try #require(model.files.isSignedIn)
        let screen = fixture.backend.sessions[0]
        let display = try #require(screen.layout.displays.first)
        let folder = try #require(screen.desktopFolderFrame(on: display.id))
        let point = model.uiState.viewport.viewPoint(for: PixelPoint(x: Double(folder.x + 2), y: Double(folder.y + 2)))
        let original = try #require(model.transfers.transfer as? SSHFileTransfer)
        let handle = try #require(connector.handles.first)
        func checkSSH() throws {
            try #require(connector.logins.count == 1 && !handle.isClosed)
            try #require((model.files.transfer as? SSHFileTransfer) === original)
            try #require((model.transfers.transfer as? SSHFileTransfer) === original)
        }
        let before = timing == "before teardown"
        let repeated = timing == "second return" || timing == "held terminal"
        if !before {
            screen.simulateDisconnect(.remoteClosed(detail: nil))
            try await waitUntil { if case .ended = model.phase { true } else { false } }
            try #require(model.files.isSignedIn && model.fileDragSessionState == nil)
            try checkSSH()
        }
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        func stage(_ name: String) throws -> StagedUpload {
            let url = directory.appending(path: name)
            try Data("contents".utf8).write(to: url)
            return try StagedUpload(copying: url)
        }
        let copy = try stage("a.txt")
        let (copying, gate) = AsyncStream<Void>.makeStream()
        defer { gate.finish() }
        try #require(model.fileDrags.drop(names: ["a.txt"], at: point) {
            for await _ in copying {}
            return [copy]
        })
        if before {
            try await waitUntil { screen.fileDragEvents.last == .dropped(folder: "/Users/demo/Documents") }
            let events = try #require(model.arrivedEvents)
            model.leavesEventsWaiting = true
            screen.simulateDisconnect(.remoteClosed(detail: nil))
            try await waitUntil { events.count > 0 }
            gate.finish()
            try await waitUntil { !FileManager.default.fileExists(atPath: copy.file.path) }
            #expect(model.phase == .connected && model.banner == nil)
            model.leavesEventsWaiting = false
            model.handleArrivedEvents()
        }
        if timing == "another address" { network.moveAway() }
        model.reconnect()
        try await waitUntil { fixture.backend.sessions.count == 2 && model.phase == .connected }
        if timing == "another address" {
            try #require(!model.files.isSignedIn)
            model.files.signIn()
            await model.files.waitUntilSettled()
            try #require(connector.logins.map(\.address?.host) == [home, away])
        } else {
            #expect(connector.logins.count == 1)
        }
        try #require(model.files.isSignedIn)
        if repeated {
            try checkSSH()
            let second = fixture.backend.sessions[1]
            let events = try #require(model.arrivedEvents)
            model.leavesEventsWaiting = timing == "held terminal"
            second.simulateDisconnect(.remoteClosed(detail: nil))
            if model.leavesEventsWaiting {
                try await waitUntil { events.count > 0 }
                try #require(second.state.isDisconnected && model.phase == .connected)
                try checkSSH()
                gate.finish()
                try await waitUntil { !FileManager.default.fileExists(atPath: copy.file.path) && !model.transfers.hasActiveTransfers }
                try #require(model.phase == .connected && model.banner == nil)
                model.leavesEventsWaiting = false
                model.handleArrivedEvents()
            }
            try await waitUntil { if case .ended = model.phase { true } else { false } }
            try checkSSH()
            model.reconnect()
            try await waitUntil { fixture.backend.sessions.count == 3 && model.phase == .connected }
            try #require(fixture.backend.hosts == [home, home, home])
            try checkSSH()
        }
        gate.finish()
        try await waitUntil { !FileManager.default.fileExists(atPath: copy.file.path) && !model.transfers.hasActiveTransfers }
        let continues = timing == "same address" || repeated
        if continues { try checkSSH() }
        #expect(model.transfers.items.map(\.state) == (continues ? [.finished] : []))
        #expect(try await files.list(directory: "/Users/demo/Documents").allSatisfy { $0.name != "a.txt" })
        let downloads = try await files.defaultUploadDirectory()
        #expect(try await files.list(directory: downloads).map(\.name) == (continues ? ["a.txt"] : []))
        #expect(model.takeBannerAnnouncement() == (continues ? nil : "Not Copied. “a.txt” wasn’t sent because the connection closed. Drop it again."))
        #expect(model.takeBannerAnnouncement() == nil)

        let fresh = try stage("fresh.txt")
        try #require(model.fileDrags.drop(names: ["fresh.txt"], at: point) { [fresh] })
        try await waitUntil { !FileManager.default.fileExists(atPath: fresh.file.path) }
        #expect(try await files.list(directory: "/Users/demo/Documents").contains { $0.name == "fresh.txt" })
    }

    @Test func theNearbyAddressIsNotTriedBeforeTheMacHasProvedItself() async throws {
        let network = StubNetwork(answering: [home, away])
        var fixture = try fixture(network, host: away, awayHost: "", proven: false)
        fixture.nearby = Endpoint(host: home, port: 5900)
        let model = try await fixture.connectedModel()
        #expect(fixture.backend.hosts == [away])
        model.disconnect()
    }

    /// Something using the Mac's name on this network, which may know another password or offer a
    /// login that proves nothing.
    @Test(arguments: [true, false])
    func anImpostorNearbyIsPassedOverWithoutAQuestion(provesIdentity: Bool) async throws {
        var impostor = provesIdentity ? proving() : fastScenario()
        if provesIdentity { impostor.account = .init(username: "demo", password: "another") }
        let network = StubNetwork(answering: [home, away])
        var fixture = try fixture(network, host: away, awayHost: "", byHost: [home: impostor])
        fixture.nearby = Endpoint(host: home, port: 5900)
        let model = try await fixture.connectedModel()
        #expect(hosts(fixture) == [home, away])
        #expect(model.prompts.pending == nil)
        #expect(try fixture.secrets.secret(for: .remoteDesktopPassword(for: fixture.computer)) == "demo")
        model.disconnect()
    }

    /// It proved that it is the Mac before it said so: another address leads to the same answer,
    /// or to none, which would hide it.
    @Test(arguments: [ConnectionFailure.busy(detail: "taken"), .modeUnavailable(mode: .highPerformance, reason: .notSupportedByServer)])
    func whatTheMacSaysNearbyIsWhatTheUserSees(answer: ConnectionFailure) async throws {
        var refusing = proving()
        refusing.failure = (.startingMedia, answer)
        let network = StubNetwork(answering: [home, away])
        var fixture = try fixture(network, host: away, awayHost: "", byHost: [home: refusing])
        fixture.computer.mode = .highPerformance
        fixture.nearby = Endpoint(host: home, port: 5900)
        let model = fixture.makeModel()
        model.start()
        #expect(try await failure(of: model) == answer)
        #expect(hosts(fixture) == [home])
    }

    /// With Tailscale off, the only Mac that answers is the one at home, whose password changed.
    @Test func aPasswordRefusedNearbyIsSaidWhenNothingElseAnswers() async throws {
        var changed = proving()
        changed.account = .init(username: "demo", password: "changed")
        let network = StubNetwork(answering: [home], refusing: [away])
        var fixture = try fixture(network, host: away, awayHost: "", byHost: [home: changed, away: unreachable()])
        fixture.nearby = Endpoint(host: home, port: 5900)
        let model = fixture.makeModel()
        model.start()
        #expect(try await failure(of: model) == .authenticationFailed(detail: nil))
        model.perform(.editCredentials)
        try await waitUntil { model.prompts.pending != nil }
        #expect(hosts(fixture) == [home, away, home], "the new password is asked for where the Mac is")
        model.disconnect()
    }

    // MARK: Trying again

    /// The permission is turned on in Settings, and an address out of its reach may answer too.
    @Test func returningToTheAppTriesAgainAfterLocalNetworkAccessWasOff() async throws {
        var denied = fastScenario()
        denied.failure = (.reachingHost, .localNetworkDenied)
        let fixture = try Fixture([denied, fastScenario()])
        let model = fixture.makeModel()
        model.start()
        #expect(try await failure(of: model) == .localNetworkDenied)
        model.sceneDidEnterBackground()
        model.sceneWillEnterForeground()
        try await waitUntil { model.phase == .connected }
        model.disconnect()
    }

    @Test func anSSHServerOutOfReachIsWorthAnotherReconnect() {
        #expect(ConnectionFailure.tunnelServerUnreachable(detail: "").isWorthRetrying)
        #expect(!ConnectionFailure.tunnelFailed(detail: "").isWorthRetrying)
    }

    @Test func returningToTheAppTriesAgainAfterNothingAnswered() async throws {
        var fixture = try Fixture([unreachable(), fastScenario()])
        fixture.reconnection = ReconnectionPolicy(attempts: 0)
        let model = fixture.makeModel()
        model.start()
        _ = try await failure(of: model)
        model.sceneDidResignActive()
        model.sceneDidEnterBackground()
        model.sceneWillEnterForeground()
        try await waitUntil { model.phase == .connected }
        model.disconnect()
    }

    @Test func returningToTheAppLeavesOtherFailuresOnScreen() async throws {
        var refusing = fastScenario()
        refusing.failure = (.negotiating, .permissionDenied(detail: nil))
        let fixture = try Fixture([refusing, fastScenario()])
        let model = fixture.makeModel()
        model.start()
        _ = try await failure(of: model)
        model.sceneDidEnterBackground()
        model.sceneWillEnterForeground()
        #expect(model.phase == .failed(.permissionDenied(detail: nil)))
        #expect(fixture.backend.attempts == 1)
    }

    @Test func aChangeOfNetworkTriesAgain() async throws {
        let network = StubNetwork()
        var fixture = try Fixture([unreachable(), fastScenario()])
        fixture.network = network.surroundings
        let model = fixture.makeModel()
        model.start()
        _ = try await failure(of: model)
        network.change.yield()
        try await waitUntil { model.phase == .connected }
        model.disconnect()
    }

    /// Tailscale turned on while the attempt was already waiting for an answer.
    @Test func aChangeOfNetworkDuringTheAttemptTriesAgainOnceItFails() async throws {
        let (gate, open) = AsyncStream<Void>.makeStream()
        let (changes, change) = AsyncStream<Void>.makeStream()
        let watches = Mutex(0)
        var fixture = try fixture(StubNetwork())
        fixture.clock = InstantClock()
        fixture.network = NetworkSurroundings(
            changes: {
                // Like the system's, each watch tells only of changes after it began.
                watches.withLock { $0 += 1; return $0 } == 1 ? changes : AsyncStream { $0.finish() }
            },
            reach: { endpoint in
                if watches.withLock({ $0 }) > 1 { return }
                for await _ in gate { break }
                throw TransportError.refused
            }
        )
        let model = fixture.makeModel()
        model.start()
        try await waitUntil { watches.withLock { $0 } == 1 }
        change.yield()
        open.finish()
        try await waitUntil { model.phase == .connected }
        #expect(watches.withLock { $0 } == 2)
        model.disconnect()
    }

    @Test func aNetworkThatKeepsChangingStopsTryingAgain() async throws {
        var fixture = try Fixture([unreachable()])
        fixture.clock = InstantClock()
        fixture.network = NetworkSurroundings(changes: {
            AsyncStream { continuation in
                continuation.yield()
                continuation.finish()
            }
        })
        let model = fixture.makeModel()
        model.start()
        let expected = 1 + SessionModel.maximumNetworkRetries
        try await waitUntil { fixture.backend.attempts == expected }
        try await Task.sleep(for: .milliseconds(100))
        #expect(fixture.backend.attempts == expected)
        _ = try await failure(of: model)
    }

    @Test func tailscaleTurnedOnFromControlCenterTriesAgain() async throws {
        let network = StubNetwork()
        var fixture = try Fixture([unreachable(), fastScenario()])
        fixture.network = network.surroundings
        let model = fixture.makeModel()
        model.start()
        _ = try await failure(of: model)
        model.sceneDidResignActive()
        model.sceneDidBecomeActive()
        #expect(fixture.backend.attempts == 1, "nothing changed")
        network.isTailscaleUp = true
        model.sceneDidResignActive()
        model.sceneDidBecomeActive()
        try await waitUntil { model.phase == .connected }
        model.disconnect()
    }
}
