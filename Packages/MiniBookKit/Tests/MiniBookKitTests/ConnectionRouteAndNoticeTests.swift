// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Observation
import RemoteDesktopCore
import RemoteDesktopInteraction
import RemoteDesktopSimulated
import Synchronization
import Testing
@testable import MiniBookKit

/// Writes down what each dial was given.
private final class DialRecorder: TransportFactory {
    private let base: SimulatedTransportFactory
    private let state = Mutex<[Bool]>([])

    init(ssh: SSHServices? = nil) { base = SimulatedTransportFactory(ssh: ssh) }

    var ssh: SSHServices? { base.ssh }
    /// Whether each dial so far was to go through the tunnel.
    var tunnelled: [Bool] { state.withLock { $0 } }

    func makeTransport(for computer: ComputerConfiguration, prompts: any PromptHandler) async throws(ConnectionFailure) -> PreparedTransport {
        state.withLock { $0.append(computer.tunnel.isEnabled) }
        return try await base.makeTransport(for: computer, prompts: prompts)
    }
}

/// A session whose pictures of some displays arrive when the test says so.
private final class LateSession: RemoteSession {
    let base: SimulatedSession
    private let isLate: @Sendable (DisplayID) -> Bool
    private let held = Mutex<[(from: FrameMailbox, to: FrameMailbox)]>([])

    init(_ base: SimulatedSession, isLate: @escaping @Sendable (DisplayID) -> Bool) {
        self.base = base
        self.isLate = isLate
    }

    func sendPictures() {
        let mailboxes = held.withLock { held in
            defer { held = [] }
            return held
        }
        for (from, to) in mailboxes {
            Task {
                while let frame = await from.next() { to.publish(frame) }
                to.finish()
            }
        }
    }

    func frames(for display: DisplayID) -> FrameMailbox {
        let frames = base.frames(for: display)
        guard isLate(display) else { return frames }
        let late = FrameMailbox()
        held.withLock { $0.append((frames, late)) }
        return late
    }

    var info: SessionInfo { base.info }
    var state: SessionState { base.state }
    var layout: DesktopLayout { base.layout }
    var capabilities: SessionCapabilities { base.capabilities }
    var isRemoteScreenLocked: Bool { base.isRemoteScreenLocked }
    var isTakingInput: Bool { base.isTakingInput }
    var input: any InputSink { base.input }
    func events() -> AsyncStream<SessionEvent> { base.events() }
    func cursor() -> AsyncStream<CursorState> { base.cursor() }
    func suspend() async { await base.suspend() }
    func resume() async { await base.resume() }
    func disconnect() async { await base.disconnect() }
}

/// Every session after the first has late pictures.
private final class LateBackend: RemoteDesktopBackend {
    let base: RecordingBackend
    private let isLate: @Sendable (DisplayID) -> Bool
    private let state = Mutex<[LateSession]>([])

    init(_ base: RecordingBackend, isLate: @escaping @Sendable (DisplayID) -> Bool = { _ in true }) {
        self.base = base
        self.isLate = isLate
    }

    var descriptor: BackendDescriptor { base.descriptor }
    var late: [LateSession] { state.withLock { $0 } }

    func connect(_ request: ConnectionRequest) async throws(ConnectionFailure) -> any RemoteSession {
        let session = try await base.connect(request)
        guard base.sessions.count > 1, let simulated = session as? SimulatedSession else { return session }
        let late = LateSession(simulated, isLate: isLate)
        state.withLock { $0.append(late) }
        return late
    }
}

/// What VoiceOver would be given: each value of ``SessionModel/spokenStatus`` once it changes.
@MainActor
private final class SpokenRecorder {
    private(set) var said: [String] = []
    private let model: SessionModel

    init(_ model: SessionModel) {
        self.model = model
        listen()
    }

    private func listen() {
        let words = withObservationTracking { model.spokenStatus } onChange: { [weak self] in
            Task { @MainActor in self?.listen() }
        }
        if let words, words != said.last { said.append(words) }
    }
}

/// Asks an Omarchy desktop as often as in the app, but in less time.
private struct HurriedClock: AppClock {
    var now: Date { Date() }
    var uptime: Double { ProcessInfo.processInfo.systemUptime }
    func sleep(for duration: Duration) async throws {
        try await Task.sleep(for: [2, 5, 8].contains(duration / .seconds(1)) ? duration / 40 : duration)
    }
}

/// The way each attempt goes, and what is shown and said until a session is there to use. One at a time: each
/// draws several sessions, two of them on two screens.
@MainActor
@Suite(.serialized) struct ConnectionRouteAndNoticeTests {
    private static let unreachable = ConnectionFailure.unreachable(host: "test.local", detail: "")

    private func failing(_ failure: ConnectionFailure = unreachable, at phase: ConnectionPhase = .reachingHost) -> SimulationScenario {
        var scenario = fastScenario()
        scenario.failure = (phase, failure)
        return scenario
    }

    private func isFailed(_ model: SessionModel) -> Bool {
        if case .failed = model.phase { true } else { false }
    }

    private func model(
        _ fixture: Fixture, transports: (any TransportFactory)? = nil, backend: (any RemoteDesktopBackend)? = nil, bannerDuration: Duration? = nil
    ) -> SessionModel {
        var ladder = fixture.ladder
        if let backend {
            var registry = BackendRegistry()
            registry.register(backend)
            registry.fallbackBackendID = SimulatedBackend.backendID
            ladder = ConnectionLadder(registry: registry, transports: SimulatedTransportFactory(ssh: fixture.ssh))
        }
        if let transports { ladder.transports = transports }
        var dependencies = SessionModel.Dependencies(
            ladder: ladder, secrets: fixture.secrets, pasteboard: fixture.pasteboard, clock: fixture.clock,
            repository: fixture.repository, defaults: fixture.defaults
        )
        dependencies.mutesAudio = true
        dependencies.bannerDuration = bannerDuration
        dependencies.reconnection = fixture.reconnection
        dependencies.network = fixture.network
        dependencies.secureInputSettleDelay = fixture.secureInputSettleDelay
        let model = SessionModel(computer: fixture.computer, dependencies: dependencies)
        model.windowScreenChanged(showsHDR: false)
        model.stageLayoutChanged(size: CGSize(width: 400, height: 300), safeArea: .zero, deviceScale: 2)
        return model
    }

    private func tunnelled(_ scenarios: [SimulationScenario]) throws -> Fixture {
        var fixture = try Fixture(scenarios)
        fixture.computer.tunnel.isEnabled = true
        fixture.repository.save(fixture.computer, now: Date())
        try fixture.secrets.setSecret("demo", for: .remoteDesktopPassword(for: fixture.computer))
        return fixture
    }

    private func isTunnelSaved(_ fixture: Fixture) -> Bool {
        fixture.repository.record(id: fixture.computer.id)?.configuration.tunnel.isEnabled == true
    }

    private func toBackground(_ model: SessionModel) {
        model.sceneDidResignActive()
        model.sceneDidEnterBackground()
    }

    private func toForeground(_ model: SessionModel) {
        model.sceneWillEnterForeground()
        model.sceneDidBecomeActive()
    }

    private func notice(_ title: String, needsAttention: Bool = false) -> SessionBanner {
        SessionBanner(kind: .information, title: title, message: "", needsAttention: needsAttention)
    }

    // MARK: The tunnel

    /// Whatever is chosen after the one attempt the user agreed to, the next goes through the tunnel.
    @Test(arguments: [RecoveryAction.retry, .editCredentials, .connectWithStandardMode, .connectWithoutVerifying])
    func onlyTheAttemptAgreedToGoesWithoutTheTunnel(next action: RecoveryAction) async throws {
        let fixture = try tunnelled([failing(), failing(.authenticationFailed(detail: nil), at: .authenticating), fastScenario()])
        let dials = DialRecorder()
        let model = model(fixture, transports: dials)
        defer { model.disconnect() }
        model.start()
        try await waitUntil { isFailed(model) }
        #expect(dials.tunnelled == [true])
        model.perform(.connectWithoutTunnel)
        try await waitUntil { fixture.backend.attempts == 2 && isFailed(model) }
        #expect(dials.tunnelled == [true, false])
        #expect(model.phase == .failed(.authenticationFailed(detail: nil)))
        model.perform(action)
        try await waitUntil { model.phase == .connected || model.prompts.pending != nil }
        if model.prompts.pending != nil {
            model.prompts.reply(.credentials(username: "demo", password: "demo"), remember: false)
        }
        try await waitUntil { model.phase == .connected }
        #expect(dials.tunnelled == [true, false, true], "the third dial")
        #expect(fixture.backend.attempts == 3 && fixture.backend.sessions.last?.info.isTunnelled == true)
        #expect(model.computer.tunnel.isEnabled && isTunnelSaved(fixture))
    }

    @Test func aSessionWithoutTheTunnelWorksAndIsDialledAgainThroughIt() async throws {
        let fixture = try tunnelled([failing(), fastScenario(), fastScenario()])
        let dials = DialRecorder()
        let model = model(fixture, transports: dials)
        defer { model.disconnect() }
        model.start()
        try await waitUntil { isFailed(model) }
        model.perform(.connectWithoutTunnel)
        try await waitUntil { model.acceptsInput }
        #expect(model.info?.isTunnelled == false && isTunnelSaved(fixture))
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { fixture.backend.attempts == 3 && model.acceptsInput }
        #expect(dials.tunnelled == [true, false, true])
        #expect(model.info?.isTunnelled == true)
    }

    @Test func aChangeOfNetworkDialsThroughTheTunnel() async throws {
        let (changes, change) = AsyncStream<Void>.makeStream()
        let watches = Mutex(0)
        var fixture = try tunnelled([failing(), failing(), fastScenario()])
        fixture.network = NetworkSurroundings(changes: {
            // The first attempt's watch hears nothing.
            watches.withLock { $0 += 1; return $0 } == 2 ? changes : AsyncStream { _ in }
        })
        let dials = DialRecorder()
        let model = model(fixture, transports: dials)
        defer { model.disconnect() }
        model.start()
        try await waitUntil { isFailed(model) }
        model.perform(.connectWithoutTunnel)
        try await waitUntil { fixture.backend.attempts == 2 && isFailed(model) }
        change.yield()
        try await waitUntil { model.phase == .connected }
        #expect(dials.tunnelled == [true, false, true])
    }

    /// The tunnel may need its owner, whom iOS asks only in the foreground.
    @Test func aSessionWithoutTheTunnelWaitsForTheForegroundToGoBackThroughIt() async throws {
        let fixture = try tunnelled([failing(), fastScenario(), fastScenario()])
        let dials = DialRecorder()
        let model = model(fixture, transports: dials)
        defer { model.disconnect() }
        model.start()
        try await waitUntil { isFailed(model) }
        model.perform(.connectWithoutTunnel)
        try await waitUntil { model.acceptsInput }
        model.pictureInPictureChanged(isActive: true)
        toBackground(model)
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { model.phase == .reconnecting(attempt: 1) }
        try await settle()
        #expect(dials.tunnelled == [true, false])
        toForeground(model)
        try await waitUntil { model.phase == .connected }
        #expect(dials.tunnelled == [true, false, true])
    }

    // MARK: Until the picture is new

    @Test(arguments: [false, true]) func thePanelMakesWayUntilThereIsANewPicture(docked: Bool) async throws {
        let fixture = try Fixture([fastScenario(), fastScenario()])
        let backend = LateBackend(fixture.backend)
        let model = model(fixture, backend: backend)
        defer { model.disconnect() }
        model.start()
        try await waitUntil { model.hasFirstFrame }
        model.setDeckDocked(docked)
        model.setInputPanel(.trackpad)
        let panel = try #require(model.shownDeckSurface)
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { backend.late.count == 1 && model.phase == .connected }
        #expect(model.isRecovering && model.shownDeckSurface == nil, "the card's Disconnect is not under it")
        #expect(model.uiState.deckSurface == panel, "folded, the lower pane keeps its panel")
        backend.late[0].sendPictures()
        try await waitUntil { model.acceptsInput }
        #expect(!model.isRecovering && model.shownDeckSurface == panel)
    }

    @Test func aSlowReturnSaysConnectedOnceThePictureIsNew() async throws {
        var fixture = try Fixture([fastScenario(), fastScenario()])
        let quiet = SessionModel.quietResumeTime
        let clock = StillClock(runs: true) { $0 == quiet ? .held : .usual }
        fixture.clock = clock
        let backend = LateBackend(fixture.backend)
        let model = model(fixture, backend: backend)
        defer { model.disconnect() }
        model.start()
        try await waitUntil { model.hasFirstFrame }
        let spoken = SpokenRecorder(model)
        toBackground(model)
        await model.backgroundTimeExpired()
        toForeground(model)
        try await waitUntil { backend.late.count == 1 && model.phase == .connected }
        try await settle()
        #expect(model.isResuming && spoken.said == ["Connected", "Resuming…"])
        try await clock.runOut(quiet)
        try await waitUntil { model.isRecovering }
        try await settle()
        backend.late[0].sendPictures()
        try await waitUntil { model.acceptsInput }
        try await waitUntil { spoken.said.last == "Connected" }
        #expect(spoken.said == ["Connected", "Resuming…", "Reconnecting…", "Connected"])
    }

    @Test(arguments: [false, true]) func connectingAgainSaysConnectedOnceThePictureIsNew(byItself: Bool) async throws {
        var fixture = try Fixture([fastScenario(), fastScenario()])
        if !byItself { fixture.reconnection = ReconnectionPolicy(attempts: 0) }
        let backend = LateBackend(fixture.backend)
        let model = model(fixture, backend: backend)
        defer { model.disconnect() }
        model.start()
        try await waitUntil { model.hasFirstFrame }
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        if !byItself {
            try await waitUntil { if case .ended = model.phase { true } else { false } }
            model.reconnect()
        }
        try await waitUntil { model.phase != .connected }
        let spoken = SpokenRecorder(model)
        try await waitUntil { backend.late.count == 1 && model.phase == .connected }
        try await settle()
        #expect(model.isShowingEarlierPicture && !spoken.said.contains("Connected"))
        backend.late[0].sendPictures()
        try await waitUntil { spoken.said.last == "Connected" }
        #expect(spoken.said.count { $0 == "Connected" } == 1 && model.acceptsInput)
    }

    /// It is asked as the connection is back, before there is a picture.
    @Test func aMacStillLockedOffersItsPasswordOnceThePictureIsNew() async throws {
        let scripted = ScriptedMac()
        scripted.change { $0.isLocked = true }
        var server = ScriptedSSHConnector.Server()
        server.shell = { scripted.run($0) }
        var mac = fastScenario()
        mac.fileTransferCanBrowse = false
        var fixture = try Fixture([mac, mac])
        fixture.ssh = SSHServices(connector: ScriptedSSHConnector(server), hostKeys: InMemoryKnownHostsStore(), keys: SSHKeyStore(secrets: fixture.secrets))
        fixture.repository.setKind(.macStudio, id: fixture.computer.id)
        let backend = LateBackend(fixture.backend)
        let model = model(fixture, backend: backend)
        defer { model.disconnect() }
        model.start()
        try await waitUntil { model.hasFirstFrame }
        model.setDeckPage(.apps)
        model.setShowsWindows(true)
        try await waitUntil { model.prompts.pending != nil }
        model.prompts.reply(.trustHostKey(remember: true))
        try await waitUntil { model.unlockOffer?.reason == .lockScreen }
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { backend.late.count == 1 && model.phase == .connected }
        try await settle()
        #expect(model.unlockOffer == nil && !model.acceptsInput)
        backend.late[0].sendPictures()
        try await waitUntil { model.unlockOffer?.reason == .lockScreen }
        try await settle()
        #expect(fixture.backend.sessions[1].receivedInput.isEmpty, "offered, not typed")
    }

    // MARK: A monitor

    private func withMonitor(_ mode: ExternalDisplayMode, lateDisplay: Int) async throws -> (SessionModel, LateBackend, Fixture) {
        var scenario = fastScenario(.twoDisplays)
        scenario.playsTone = false
        let fixture = try Fixture([scenario, scenario])
        let late = Mutex<DisplayID?>(nil)
        let backend = LateBackend(fixture.backend) { display in late.withLock { $0 == display } }
        let model = model(fixture, backend: backend)
        model.start()
        try await waitUntil { model.hasFirstFrame }
        model.externalScreenChanged(ExternalScreen(size: ViewSize(width: 1920, height: 1080), scale: 1))
        model.setExternalDisplayMode(mode)
        try await waitUntil { model.externalRenderer.hasFrame }
        let id = model.layout.displays[lateDisplay].id
        late.withLock { $0 = id }
        return (model, backend, fixture)
    }

    private func push(_ model: SessionModel, right: Double) {
        var location = ViewPoint(x: 200, y: 150)
        var time = ProcessInfo.processInfo.systemUptime
        model.handleTouches([TouchSample(id: 1, phase: .began, location: location, timestamp: time)], on: .deck)
        for _ in 0..<120 {
            time += 0.01
            location.x += right / 120
            model.handleTouches([TouchSample(id: 1, phase: .moved, location: location, timestamp: time)], on: .deck)
        }
        model.handleTouches([TouchSample(id: 1, phase: .ended, location: location, timestamp: time + 0.01)], on: .deck)
    }

    @Test func nothingIsPointedAtOnAMonitorThatShowsTheEarlierPicture() async throws {
        let (model, backend, fixture) = try await withMonitor(.dual, lateDisplay: 1)
        defer { model.disconnect() }
        let displays = model.layout.displays
        push(model, right: 600)
        #expect(model.pointerDisplay?.id == displays[1].id)
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { backend.late.count == 1 && model.acceptsInput }
        #expect(model.pointerDisplay?.id == displays[0].id, "back on the display with a new picture")
        push(model, right: 1200)
        #expect(model.selectedDisplay?.id == displays[0].id && model.pointerDisplay?.id == displays[0].id)
        #expect(fixture.backend.sessions[1].receivedInput.compactMap(\.pointer).allSatisfy { $0.display == displays[0].id })
        backend.late[0].sendPictures()
        try await waitUntil {
            push(model, right: 1200)
            return model.pointerDisplay?.id == displays[1].id
        }
        #expect(model.selectedDisplay?.id == displays[0].id)
    }

    @Test func aMonitorWithTheOnlyPictureHasToHaveANewOne() async throws {
        let fixture = try Fixture([fastScenario(), fastScenario()])
        let asked = Mutex(0)
        // The device's own renderer asks first, the monitor's next.
        let backend = LateBackend(fixture.backend) { _ in asked.withLock { $0 += 1; return $0 } > 1 }
        let model = model(fixture, backend: backend)
        defer { model.disconnect() }
        model.start()
        try await waitUntil { model.hasFirstFrame }
        model.externalScreenChanged(ExternalScreen(size: ViewSize(width: 1920, height: 1080), scale: 1), preferredMode: .externalOnly)
        try await waitUntil { model.externalRenderer.hasFrame }
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { backend.late.count == 1 && model.hasFirstFrame && model.phase == .connected }
        try await settle()
        #expect(!model.acceptsInput && model.isRecovering && model.spokenStatus == "Reconnecting…")
        model.insertText("secret")
        #expect(fixture.backend.sessions[1].receivedInput.isEmpty)
        backend.late[0].sendPictures()
        try await waitUntil { model.acceptsInput }
        #expect(!model.isRecovering)
    }

    /// The second renderer to ask after the first session is the monitor's: the device's own asks as the
    /// connection is back.
    private func lateMonitor(_ fixture: Fixture) -> LateBackend {
        let asked = Mutex(0)
        return LateBackend(fixture.backend) { _ in asked.withLock { $0 += 1; return $0 } == 2 }
    }

    private func attachMonitor(to model: SessionModel) async throws {
        try await waitUntil { model.hasFirstFrame }
        model.externalScreenChanged(ExternalScreen(size: ViewSize(width: 1920, height: 1080), scale: 1), preferredMode: .externalOnly)
        try await waitUntil { model.externalRenderer.hasFrame }
    }

    private func typed(in session: SimulatedSession) -> [String] {
        session.receivedInput.compactMap { event in
            switch event {
            case .text(let text): text
            case .key(let key) where key.phase == .down: key.key.map { "\($0)" } ?? ""
            default: nil
            }
        }
    }

    /// The monitor still has its picture from before the connection was lost, and nothing is wrong now.
    @Test func goingBackToTheMonitorLaterIsNoLostConnection() async throws {
        let fixture = try Fixture([fastScenario(), fastScenario()])
        let backend = lateMonitor(fixture)
        let model = model(fixture, backend: backend)
        defer { model.disconnect() }
        model.start()
        try await attachMonitor(to: model)
        model.setExternalDisplayMode(.mirror)
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { fixture.backend.sessions.count == 2 && model.hasFirstFrame && model.acceptsInput }
        let spoken = SpokenRecorder(model)
        model.setExternalDisplayMode(.externalOnly)
        #expect(!model.isRecovering && !model.acceptsInput)
        model.insertText("secret")
        try await settle()
        #expect(typed(in: fixture.backend.sessions[1]).isEmpty)
        backend.late[0].sendPictures()
        try await waitUntil { model.acceptsInput }
        try await settle()
        #expect(spoken.said == ["Connected"])
        #expect(model.connectionFeedback == nil || model.takeConnectionFeedback() == .ready)
    }

    @Test(arguments: ["unplugged", "mirrored"]) func leavingALateMonitorSettlesTheConnectionOnce(_ how: String) async throws {
        let fixture = try Fixture()
        let backend = lateMonitor(fixture)
        let model = model(fixture, backend: backend)
        defer { model.disconnect() }
        model.start()
        try await attachMonitor(to: model)
        #expect(model.takeConnectionFeedback() == .ready)
        fixture.backend.sessions[0].simulateDisconnect(.remoteClosed(detail: nil))
        try await waitUntil { if case .ended = model.phase { true } else { false } }
        model.reconnect()
        try await waitUntil { model.phase == .connected && model.hasFirstFrame }
        #expect(!model.acceptsInput && model.connectionFeedback == nil, "the picture is the monitor's")
        if how == "unplugged" { model.externalScreenDisconnected() } else { model.setExternalDisplayMode(.mirror) }
        #expect(model.acceptsInput && model.takeConnectionFeedback() == .ready)
        fixture.backend.sessions[1].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { fixture.backend.sessions.count == 3 && model.hasFirstFrame && model.acceptsInput }
        #expect(model.connectionFeedback == nil)
    }

    @Test func anAutomaticAttemptOwesNothingForTheOneBeforeIt() async throws {
        let isLate = Mutex(true)
        let fixture = try Fixture()
        let backend = LateBackend(fixture.backend) { _ in isLate.withLock { $0 } }
        let model = model(fixture, backend: backend)
        defer { model.disconnect() }
        model.start()
        try await waitUntil { model.hasFirstFrame }
        #expect(model.takeConnectionFeedback() == .ready)
        fixture.backend.sessions[0].simulateDisconnect(.remoteClosed(detail: nil))
        try await waitUntil { if case .ended = model.phase { true } else { false } }
        model.reconnect()
        try await waitUntil { backend.late.count == 1 && model.phase == .connected }
        isLate.withLock { $0 = false }
        fixture.backend.sessions[1].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { fixture.backend.sessions.count == 3 && model.hasFirstFrame && model.acceptsInput }
        #expect(model.connectionFeedback == nil)
    }

    // MARK: A locked Omarchy desktop

    private func lockedOmarchy() throws -> Fixture {
        let desktop = ScriptedHyprland(.init(password: "tux"))
        desktop.change { $0.isLocked = true }
        var server = ScriptedSSHConnector.Server()
        server.shell = { command in desktop.run(command) }
        server.shellWithInput = { desktop.run($0, input: $1) }
        var scenario = fastScenario()
        scenario.desktopEnvironment = .hyprland
        scenario.fileTransferCanBrowse = false
        var fixture = try Fixture([scenario])
        fixture.ssh = SSHServices(connector: ScriptedSSHConnector(server), hostKeys: InMemoryKnownHostsStore(), keys: SSHKeyStore(secrets: fixture.secrets))
        fixture.clock = HurriedClock()
        try fixture.secrets.setSecret("tux", for: .lockScreenPassword(for: fixture.computer))
        return fixture
    }

    private func showWindows(in model: SessionModel) async throws {
        model.setDeckPage(.workspaces)
        model.setShowsWindows(true)
        try await waitUntil { model.prompts.pending != nil }
        model.prompts.reply(.trustHostKey(remember: true))
        try await waitUntil { model.unlockOffer?.reason == .lockScreen }
    }

    @Test func aLockedOmarchyDesktopTakesNothingUntilThePictureIsNew() async throws {
        let fixture = try lockedOmarchy()
        let backend = LateBackend(fixture.backend)
        let model = model(fixture, backend: backend)
        defer { model.disconnect() }
        model.start()
        try await waitUntil { model.hasFirstFrame }
        try await showWindows(in: model)
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { backend.late.count == 1 && model.phase == .connected }
        // Asked every 50 ms here, so it is known to be locked by now.
        try await Task.sleep(for: .milliseconds(400))
        #expect(model.isLockedAtItsScreen, "it is still asked")
        #expect(model.unlockOffer == nil)
        model.answerUnlockOffer()
        model.pasteLoginPassword()
        try await Task.sleep(for: .milliseconds(400))
        #expect(fixture.backend.sessions[1].receivedInput.isEmpty)
        #expect(model.loginPasswordsTyped == 0 && !model.isReturnAwaited && !model.isWaitingToTypePassword)

        backend.late[0].sendPictures()
        try await waitUntil { model.unlockOffer?.reason == .lockScreen }
        try await settle()
        #expect(fixture.backend.sessions[1].receivedInput.isEmpty, "offered, not typed")
        model.answerUnlockOffer()
        try await waitUntil { model.loginPasswordsTyped == 1 }
        #expect(typed(in: fixture.backend.sessions[1]) == ["\(KeyCode.escape)", "tux"] && model.isReturnAwaited)
    }

    /// The picture goes to a monitor that has yet to get its new one while the password is on its way.
    @Test(arguments: [false, true]) func aPasswordOnItsWayIsNotTypedOnceThePictureIsAnEarlierOne(omarchy: Bool) async throws {
        let fixture = omarchy ? try lockedOmarchy() : try Fixture()
        let backend = lateMonitor(fixture)
        let model = model(fixture, backend: backend)
        defer { model.disconnect() }
        model.start()
        try await attachMonitor(to: model)
        if omarchy { try await showWindows(in: model) }
        model.setExternalDisplayMode(.mirror)
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil {
            fixture.backend.sessions.count == 2 && model.hasFirstFrame && model.acceptsInput && (!omarchy || model.unlockOffer != nil)
        }
        func typeIt() { if omarchy { model.answerUnlockOffer() } else { model.pasteLoginPassword() } }
        typeIt()
        model.setExternalDisplayMode(.externalOnly)
        #expect(!model.acceptsInput)
        try await Task.sleep(for: .milliseconds(600))
        #expect(typed(in: fixture.backend.sessions[1]).isEmpty)
        #expect(model.loginPasswordsTyped == 0 && !model.isReturnAwaited && !model.isWaitingToTypePassword)
        backend.late[0].sendPictures()
        try await waitUntil { model.acceptsInput && (!omarchy || model.unlockOffer != nil) }
        #expect(typed(in: fixture.backend.sessions[1]).isEmpty)
        typeIt()
        try await waitUntil { model.loginPasswordsTyped == 1 }
        #expect(typed(in: fixture.backend.sessions[1]).last == (omarchy ? "tux" : "demo") && model.isReturnAwaited)
    }

    // MARK: Notices

    /// The view goes on under the finger or the focus, and doesn't tell again that it is held.
    @Test(arguments: [false, true]) func aNoticeThatTakesTheHeldOnesPlaceStaysToo(waited: Bool) async throws {
        let short: Duration = .seconds(77)
        var fixture = try Fixture()
        let clock = StillClock(runs: true) { $0 == short ? .held : .usual }
        fixture.clock = clock
        let model = model(fixture, bannerDuration: short)
        defer { model.disconnect() }
        model.start()
        try await waitUntil { model.phase == .connected }
        model.show(notice("First", needsAttention: true))
        #expect(model.takeBannerAnnouncement() == "First")
        try await waitUntil { clock.waits(for: short) == 1 }
        model.setBannerHeld(true)
        if waited {
            model.show(notice("Second"))
            #expect(model.banner?.title == "First")
            model.dismissBanner()
        } else {
            model.show(notice("Second", needsAttention: true))
        }
        #expect(model.banner?.title == "Second")
        #expect(model.takeBannerAnnouncement() == "Second")
        #expect(model.takeBannerAnnouncement() == nil)
        try await settle()
        #expect(clock.waits(for: short) == 0, "held, it isn't timed")
        clock.advance(by: short * 3)
        try await settle()
        #expect(model.banner?.title == "Second")
        model.setBannerHeld(false)
        try await clock.runOut(short)
        try await waitUntil { model.banner == nil }
        // The next one has nobody's finger on it.
        model.show(notice("Third"))
        try await waitUntil { clock.waits(for: short) == 1 }
    }

    @Test func aViewOnItsWayOutDoesNotLetGoOfTheNextNotice() async throws {
        let short: Duration = .seconds(77)
        var fixture = try Fixture()
        let clock = StillClock(runs: true) { $0 == short ? .held : .usual }
        fixture.clock = clock
        let model = model(fixture, bannerDuration: short)
        defer { model.disconnect() }
        model.start()
        try await waitUntil { model.phase == .connected }
        let (first, second) = (notice("First"), notice("Second"))
        model.show(first)
        model.dismissBanner()
        model.show(second)
        model.setBannerHeld(true, for: second.id)
        model.setBannerHeld(false, for: first.id)
        try await settle()
        #expect(clock.waits(for: short) == 0)
        model.setBannerHeld(false, for: second.id)
        try await waitUntil { clock.waits(for: short) == 1 }
    }

    @Test func standardModeIsNotExplainedOverASessionInHighPerformance() async throws {
        var stalling = fastScenario()
        stalling.disconnect = (.milliseconds(120), .mediaStalled(.lossy))
        let fixture = try Fixture([stalling, failing(), failing(), fastScenario()], claimedModes: [.highPerformance, .standard])
        let model = model(fixture)
        defer { model.disconnect() }
        model.start()
        try await waitUntil { isFailed(model) }
        model.reconnect()
        try await waitUntil { model.phase == .connected }
        #expect(model.info?.mode == .highPerformance)
        #expect(model.banner == nil)
    }

    // MARK: Return

    @Test(arguments: ["software Return", "hardware Return", "another key", "unlocked"], [false, true])
    func returnIsAskedForUntilItIsPressedOrNotNeeded(_ what: String, byHand: Bool) async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        session.simulateNotice(.remoteScreenLocked(true))
        try await waitUntil { model.unlockOffer != nil }
        #expect(!model.isReturnAwaited)
        if byHand { model.pasteLoginPassword() } else { model.answerUnlockOffer() }
        try await waitUntil { model.loginPasswordsTyped == 1 }
        #expect(model.isReturnAwaited)
        let changed = Mutex(false)
        withObservationTracking { _ = model.isReturnAwaited } onChange: { changed.withLock { $0 = true } }
        switch what {
        case "software Return": model.insertText("\n")
        case "hardware Return": model.keyDown(.returnOrEnter, source: .hardware)
        case "another key": model.pressKey(.tab)
        default:
            session.simulateNotice(.remoteScreenLocked(false))
            try await waitUntil { !model.isRemoteScreenLocked }
        }
        #expect(!model.isReturnAwaited)
        #expect(changed.withLock { $0 }, "the stage is told")
    }

    @Test func aDroppedConnectionAsksForNoReturn() async throws {
        let fixture = try Fixture([fastScenario(), fastScenario()])
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        model.pasteLoginPassword()
        try await waitUntil { model.isReturnAwaited }
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { fixture.backend.attempts == 2 && model.acceptsInput }
        #expect(!model.isReturnAwaited)
    }

    // MARK: What SSH is for

    /// SSH was just turned on for Files, whose sheet made way, at a desktop that asks for a password.
    @Test(arguments: [false, true]) func theQuestionSaysWhetherItIsForFilesOrWindows(forFiles: Bool) async throws {
        var omarchy = fastScenario()
        omarchy.desktopEnvironment = .hyprland
        omarchy.fileTransferCanBrowse = false
        var server = ScriptedSSHConnector.Server()
        let scripted = ScriptedHyprland()
        server.shell = { scripted.run($0) }
        server.failure = .unreachable(.refused)
        server.password = "linux"
        let connector = ScriptedSSHConnector(server)
        var fixture = try Fixture([omarchy])
        fixture.ssh = SSHServices(connector: connector, hostKeys: InMemoryKnownHostsStore(), keys: SSHKeyStore(secrets: fixture.secrets))
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        if forFiles {
            model.setFilesPresented(true)
            model.files.signIn()
            try await waitUntil { model.canTurnOnSSH }
            model.turnOnSSHForFiles()
        } else {
            model.setShowsWindows(true)
        }
        try await waitUntil { model.windowSetup?.command != nil }
        model.copyWindowSetupCommand()
        connector.server.failure = nil
        model.connectAfterSSHStartup()
        var purposes: [PromptContext] = []
        for _ in 0..<2 {
            try await waitUntil { model.prompts.pending != nil }
            if case .credentials(let request)? = model.prompts.pending?.prompt { purposes.append(request.context); break }
            model.prompts.reply(.trustHostKey(remember: true))
            try await waitUntil { if case .hostKey? = model.prompts.pending?.prompt { false } else { true } }
        }
        #expect(purposes == [.fileAccess(host: "test.local")], "a password is asked for on this path")
        #expect(!model.uiState.isFilesPresented)
        #expect(model.isSigningInForWindows == !forFiles)
        model.prompts.reply(.credentials(username: "demo", password: "linux"), remember: false)
        try await waitUntil { forFiles ? model.uiState.isFilesPresented : model.showsWindows && model.files.isSignedIn }
    }

    /// Told of once Files no longer cover it, though the connection is on its way back just then.
    @Test(arguments: [false, true]) func theNoticeAboutOtherComputersOutlastsADroppedConnection(afterAProblem: Bool) async throws {
        var omarchy = fastScenario()
        omarchy.desktopEnvironment = .hyprland
        omarchy.fileTransferCanBrowse = false
        var server = ScriptedSSHConnector.Server()
        let scripted = ScriptedHyprland()
        server.shell = { $0.contains("PasswordAuthentication") ? Data("\(WindowSetup.onlyKeys)\n".utf8) : scripted.run($0) }
        server.failure = .unreachable(.refused)
        server.acceptsOnlyKeys = true
        let connector = ScriptedSSHConnector(server)
        var fixture = try Fixture([omarchy], holdingAttempt: 2)
        fixture.ssh = SSHServices(connector: connector, hostKeys: InMemoryKnownHostsStore(), keys: SSHKeyStore(secrets: fixture.secrets))
        var guest = ComputerConfiguration(name: "Guest", host: fixture.computer.host, username: "guest")
        guest.tunnel.isEnabled = true
        fixture.repository.save(guest, now: Date())
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        model.setFilesPresented(true)
        model.files.signIn()
        try await waitUntil { model.canTurnOnSSH }
        model.turnOnSSHForFiles()
        try await waitUntil { model.windowSetup?.command != nil }
        model.copyWindowSetupCommand()
        connector.server.failure = nil
        model.connectAfterSSHStartup()
        try await waitUntil { model.prompts.pending != nil }
        model.prompts.reply(.trustHostKey(remember: true))
        try await waitUntil { model.uiState.isFilesPresented }
        try await waitUntil { fixture.defaults.string(forKey: SessionModel.keyOnItsWayKey(of: fixture.computer.id)) == nil }
        #expect(model.banner == nil)

        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { fixture.backend.attempts == 2 }
        #expect(model.uiState.isFilesPresented)
        if !afterAProblem { model.setFilesPresented(false) }
        #expect(model.banner == nil)
        fixture.backend.answerHeldAttempt()
        try await waitUntil { model.phase == .connected && model.hasFirstFrame }
        if afterAProblem {
            model.show(notice("Problem", needsAttention: true))
            model.setFilesPresented(false)
            #expect(model.banner?.title == "Problem")
            model.dismissBanner()
        }
        try await waitUntil { model.banner != nil }
        #expect(model.banner?.message.contains("Guest") == true)
        #expect(model.takeBannerAnnouncement() != nil && model.takeBannerAnnouncement() == nil)
        model.dismissBanner()
        fixture.backend.sessions[1].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { fixture.backend.sessions.count == 3 && model.hasFirstFrame && model.phase == .connected }
        try await settle()
        #expect(model.banner == nil, "told once")
    }
}
