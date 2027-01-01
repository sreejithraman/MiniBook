// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0
// Changes © 2026 MiniBook contributors. Adapted clock and lifecycle helpers from HyprlandUnlockTests and SessionResilienceTests.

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

/// By default every session after the first has late pictures.
private final class LateBackend: RemoteDesktopBackend {
    let base: RecordingBackend
    private let isLate: @Sendable (DisplayID) -> Bool
    private let state = Mutex<[LateSession]>([])
    private let includingFirst: Bool

    init(_ base: RecordingBackend, includingFirst: Bool = false, isLate: @escaping @Sendable (DisplayID) -> Bool = { _ in true }) {
        self.base = base
        self.includingFirst = includingFirst
        self.isLate = isLate
    }

    var descriptor: BackendDescriptor { base.descriptor }
    var late: [LateSession] { state.withLock { $0 } }

    func connect(_ request: ConnectionRequest) async throws(ConnectionFailure) -> any RemoteSession {
        let session = try await base.connect(request)
        guard includingFirst || base.sessions.count > 1, let simulated = session as? SimulatedSession else { return session }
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

private extension SimulatedSession {
    func drop() { simulateDisconnect(.connectionLost(detail: "")) }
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

    /// With its first picture, whose feedback has been played.
    private func started(_ fixture: Fixture, _ backend: any RemoteDesktopBackend) async throws -> SessionModel {
        let model = model(fixture, backend: backend)
        model.start()
        try await waitUntil { model.hasFirstFrame }
        #expect(model.takeConnectionFeedback() == .ready)
        return model
    }

    private func end(_ session: SimulatedSession, of model: SessionModel) async throws {
        session.simulateDisconnect(.remoteClosed(detail: nil))
        try await waitUntil { if case .ended = model.phase { true } else { false } }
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

    /// The first attempt fails, and the user agrees to one without the tunnel.
    private func withoutTunnel(_ fixture: Fixture) async throws -> (SessionModel, DialRecorder) {
        let dials = DialRecorder()
        let model = model(fixture, transports: dials)
        model.start()
        try await waitUntil { isFailed(model) }
        model.perform(.connectWithoutTunnel)
        try await waitUntil { fixture.backend.attempts == 2 && (isFailed(model) || model.acceptsInput) }
        #expect(dials.tunnelled == [true, false])
        return (model, dials)
    }

    /// Whatever is chosen after the one attempt the user agreed to, the next goes through the tunnel.
    @Test(arguments: [RecoveryAction.retry, .editCredentials, .connectWithStandardMode, .connectWithoutVerifying])
    func onlyTheAttemptAgreedToGoesWithoutTheTunnel(next action: RecoveryAction) async throws {
        let fixture = try tunnelled([failing(), failing(.authenticationFailed(detail: nil), at: .authenticating), fastScenario()])
        let (model, dials) = try await withoutTunnel(fixture)
        defer { model.disconnect() }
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
        let (model, dials) = try await withoutTunnel(fixture)
        defer { model.disconnect() }
        #expect(model.info?.isTunnelled == false && isTunnelSaved(fixture))
        fixture.backend.sessions[0].drop()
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
        let (model, dials) = try await withoutTunnel(fixture)
        defer { model.disconnect() }
        change.yield()
        try await waitUntil { model.phase == .connected }
        #expect(dials.tunnelled == [true, false, true])
    }

    /// The tunnel may need its owner, whom iOS asks only in the foreground.
    @Test func aSessionWithoutTheTunnelWaitsForTheForegroundToGoBackThroughIt() async throws {
        let fixture = try tunnelled([failing(), fastScenario(), fastScenario()])
        let (model, dials) = try await withoutTunnel(fixture)
        defer { model.disconnect() }
        model.pictureInPictureChanged(isActive: true)
        toBackground(model)
        fixture.backend.sessions[0].drop()
        try await waitUntil { model.phase == .reconnecting(attempt: 1) }
        try await settle()
        #expect(dials.tunnelled == [true, false])
        toForeground(model)
        try await waitUntil { model.phase == .connected }
        #expect(dials.tunnelled == [true, false, true])
    }

    // MARK: Until the picture is new

    @Test(arguments: [false, true]) func thePanelMakesWayUntilThereIsANewPicture(docked: Bool) async throws {
        let fixture = try Fixture()
        let backend = LateBackend(fixture.backend)
        let model = try await started(fixture, backend)
        defer { model.disconnect() }
        model.setDeckDocked(docked)
        model.setInputPanel(.trackpad)
        let panel = try #require(model.shownDeckSurface)
        fixture.backend.sessions[0].drop()
        try await waitUntil { backend.late.count == 1 && model.phase == .connected }
        #expect(model.isRecovering && model.shownDeckSurface == nil, "the card's Disconnect is not under it")
        #expect(model.uiState.deckSurface == panel, "folded, the lower pane keeps its panel")
        backend.late[0].sendPictures()
        try await waitUntil { model.acceptsInput }
        #expect(!model.isRecovering && model.shownDeckSurface == panel)
    }

    @Test func aFrameStoredBeforeItsObserverRunsStillShieldsTheNextSession() async throws {
        var fixture = try Fixture()
        let quiet = SessionModel.quietResumeTime
        let clock = StillClock(runs: true) { $0 == quiet ? .held : .usual }
        fixture.clock = clock
        let backend = LateBackend(fixture.backend, includingFirst: true)
        let model = model(fixture, backend: backend)
        defer { model.disconnect() }
        model.start()
        try await waitUntil { model.phase == .connected }
        let display = try #require(model.selectedDisplay)
        let frames = fixture.backend.sessions[0].frames(for: display.id)
        let first = await frames.next()
        let frame = try #require(first)
        toBackground(model)
        model.renderer.submit(frame)
        #expect(model.renderer.hasFrame && !model.hasFirstFrame)
        // The main actor tears down the observer before it gets a turn.
        await model.backgroundTimeExpired()
        #expect(!model.hasFirstFrame)
        toForeground(model)
        try await waitUntil { backend.late.count == 2 && model.phase == .connected }
        try await clock.runOut(quiet)
        try await waitUntil { model.isRecovering }
        #expect(model.isShowingEarlierPicture && !model.acceptsInput)
        let session = fixture.backend.sessions[1]
        let before = session.receivedInput
        model.insertText("stale")
        model.pressKey(.tab)
        for samples in tap(at: ViewPoint(x: 200, y: 150)) { model.handleTouches(samples, on: .stage) }
        try await settle()
        #expect(session.receivedInput == before)
        backend.late[1].sendPictures()
        try await waitUntil { model.acceptsInput }
        model.insertText("fresh")
        #expect(session.receivedInput.last == .text("fresh"))
    }

    @Test(arguments: [false, true])
    func aManualReconnectKeepsTheExitClearUntilVideoOrDisconnect(disconnect: Bool) async throws {
        let fixture = try Fixture()
        let backend = LateBackend(fixture.backend)
        let model = try await started(fixture, backend)
        defer { if !disconnect { model.disconnect() } }
        model.setInputPanel(.trackpad)
        let panel = try #require(model.shownDeckSurface)
        try await end(fixture.backend.sessions[0], of: model)
        model.reconnect()
        try await waitUntil { backend.late.count == 1 && model.phase == .connected }
        #expect(model.isRecovering && !model.acceptsInput && model.shownDeckSurface == nil)
        #expect(model.uiState.deckSurface == panel)
        if disconnect {
            model.disconnect()
            #expect(model.phase == .closed)
            #expect(fixture.backend.sessions[1].receivedInput.allSatisfy { $0 == .releaseAll })
        } else {
            backend.late[0].sendPictures()
            try await waitUntil { model.acceptsInput }
            #expect(model.shownDeckSurface == panel && model.takeConnectionFeedback() == .ready)
        }
    }

    @Test func aSlowReturnSaysConnectedOnceThePictureIsNew() async throws {
        var fixture = try Fixture()
        let quiet = SessionModel.quietResumeTime
        let clock = StillClock(runs: true) { $0 == quiet ? .held : .usual }
        fixture.clock = clock
        let backend = LateBackend(fixture.backend)
        let model = try await started(fixture, backend)
        defer { model.disconnect() }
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
        var fixture = try Fixture()
        if !byItself { fixture.reconnection = ReconnectionPolicy(attempts: 0) }
        let backend = LateBackend(fixture.backend)
        let model = try await started(fixture, backend)
        defer { model.disconnect() }
        fixture.backend.sessions[0].drop()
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

    // MARK: A monitor

    /// Shows the desktop on a monitor alone.
    private func startedOnMonitor(_ fixture: Fixture, _ backend: any RemoteDesktopBackend) async throws -> SessionModel {
        let model = try await started(fixture, backend)
        model.externalScreenChanged(ExternalScreen(size: ViewSize(width: 1920, height: 1080), scale: 1), preferredMode: .externalOnly)
        try await waitUntil { model.externalRenderer.hasFrame }
        return model
    }

    /// The second renderer to ask after the first session is the monitor's: the device's own asks as the
    /// connection is back.
    private func lateMonitor(_ fixture: Fixture) -> LateBackend {
        let asked = Mutex(0)
        return LateBackend(fixture.backend) { _ in asked.withLock { $0 += 1; return $0 } == 2 }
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
        let fixture = try Fixture([fastScenario(.twoDisplays)])
        let late = Mutex<DisplayID?>(nil)
        let backend = LateBackend(fixture.backend) { display in late.withLock { $0 == display } }
        let model = try await startedOnMonitor(fixture, backend)
        defer { model.disconnect() }
        model.setExternalDisplayMode(.dual)
        let displays = model.layout.displays
        late.withLock { $0 = displays[1].id }
        push(model, right: 600)
        #expect(model.pointerDisplay?.id == displays[0].id, "the monitor still shows the other display")
        try await waitUntil {
            push(model, right: 600)
            return model.pointerDisplay?.id == displays[1].id
        }
        fixture.backend.sessions[0].drop()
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
        let fixture = try Fixture()
        let backend = lateMonitor(fixture)
        let model = try await startedOnMonitor(fixture, backend)
        defer { model.disconnect() }
        fixture.backend.sessions[0].drop()
        try await waitUntil { backend.late.count == 1 && model.hasFirstFrame && model.phase == .connected }
        try await settle()
        #expect(!model.acceptsInput && model.isRecovering && model.spokenStatus == "Reconnecting…")
        model.insertText("secret")
        #expect(fixture.backend.sessions[1].receivedInput.isEmpty)
        backend.late[0].sendPictures()
        try await waitUntil { model.acceptsInput }
        #expect(!model.isRecovering)
    }

    @Test func changingDisplaysWaitsForTheSelectedSourceEvenWhenReturningToTheFirst() async throws {
        let fixture = try Fixture([fastScenario(.twoDisplays)])
        let backend = LateBackend(fixture.backend, includingFirst: true)
        let model = model(fixture, backend: backend)
        defer { model.disconnect() }
        model.start()
        try await waitUntil { model.phase == .connected && model.layout.displays.count == 2 }
        let session = fixture.backend.sessions[0]
        let first = model.layout.displays[0], second = model.layout.displays[1]
        let frame = await session.frames(for: first.id).next()
        model.renderer.submit(try #require(frame))
        try await waitUntil { model.hasFirstFrame }
        #expect(model.takeConnectionFeedback() == .ready)
        let spoken = SpokenRecorder(model)
        model.selectDisplay(second.id)
        let before = session.receivedInput
        model.insertText("early")
        model.pointerButtons(.primary, at: ViewPoint(x: 200, y: 150))
        #expect(!model.acceptsInput && session.receivedInput == before)
        let next = await session.frames(for: second.id).next()
        // B wakes its observer. A is selected again before the main actor runs that observer.
        model.renderer.submit(try #require(next))
        model.selectDisplay(first.id)
        try await settle()
        #expect(!model.acceptsInput && !model.isRecovering && model.isShowingEarlierPicture)
        model.renderer.submit(try #require(frame))
        try await waitUntil { model.acceptsInput }
        model.insertText("current")
        #expect(session.receivedInput.last == .text("current"))
        #expect(spoken.said == ["Connected"] && model.connectionFeedback == nil)
    }

    @Test func systemMirroringKeepsTheSameMonitorSourceCurrent() async throws {
        let fixture = try Fixture()
        let model = try await startedOnMonitor(fixture, fixture.backend)
        defer { model.disconnect() }
        model.setExternalDisplayMode(.mirror)
        model.keyDown(.leftShift, source: .hardware)
        model.setExternalDisplayMode(.externalOnly)
        #expect(model.acceptsInput && model.hasHeldKeys)
        model.keyUp(.leftShift, source: .hardware)
        #expect(fixture.backend.sessions[0].receivedInput.compactMap(\.key).map(\.phase) == [.down, .up])
    }

    @Test(arguments: ["monitor", "via mirror", "layout"])
    func replacingAReadySourceRetiresInputBeforeItsNextPicture(route: String) async throws {
        let fixture = try Fixture([fastScenario(.twoDisplays)])
        let late = Mutex<DisplayID?>(nil)
        let backend = LateBackend(fixture.backend, includingFirst: true) { id in late.withLock { $0 == id } }
        let model = try await started(fixture, backend)
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        let first = model.layout.displays[0], second = model.layout.displays[1]
        if route != "layout" {
            model.externalScreenChanged(ExternalScreen(size: ViewSize(width: 1920, height: 1080), scale: 1), preferredMode: .dual)
            try await waitUntil { model.externalRenderer.lastFramePixelSize == second.pixelSize }
            if route == "via mirror" { model.setExternalDisplayMode(.mirror) }
        } else {
            model.selectDisplay(second.id)
            try await waitUntil { model.hasFirstFrame && model.acceptsInput }
        }
        late.withLock { $0 = first.id }
        let sync = HeldClipboard(succeeds: true)
        model.clipboard.connected(sync, isEncrypted: true)
        model.keyDown(.leftShift, source: .hardware)
        let before = session.receivedInput
        model.paste("first", changeCount: nil)
        try await waitUntil { sync.isHoldingASend }
        defer { sync.finishSend() }
        model.typePassword("obsolete")
        model.keyUp(.leftShift, source: .hardware)
        if route != "layout" {
            model.setExternalDisplayMode(.externalOnly)
        } else {
            let configuration = try #require(session.capabilities.displayConfiguration.value)
            try await configuration.selectPhysicalDisplays(.single(first.id))
            try await waitUntil { model.selectedDisplay?.id == first.id }
        }
        #expect(!model.acceptsInput && !model.hasHeldKeys && model.isShowingEarlierPicture)
        #expect(session.receivedInput == before + [.releaseAll])
        let point = ViewPoint(x: 200, y: 150)
        model.pointerButtons(.primary, at: point)
        model.pointerButtons([], at: point)
        model.insertText("early")
        sync.finishSend()
        try await waitUntil { model.clipboard.sendCount == 1 }
        #expect(session.receivedInput == before + [.releaseAll])
        #expect(model.inputTally.passwords == 0 && model.loginPasswordsTyped == 0 && !model.isReturnAwaited)
        backend.late[0].sendPictures()
        try await waitUntil { model.acceptsInput }
        model.pointerButtons(.primary, at: point)
        let click = try #require(session.receivedInput.last?.pointer)
        #expect(click.display == first.id && click.buttons == .primary)
        model.pointerButtons([], at: point)
        #expect(model.connectionFeedback == nil && !model.isRecovering)
    }

    @Test func selectingAWaitingMonitorReleasesKeysBeforeTheClipboardReplies() async throws {
        let fixture = try Fixture()
        let backend = lateMonitor(fixture)
        let model = try await startedOnMonitor(fixture, backend)
        defer { model.disconnect() }
        model.setExternalDisplayMode(.mirror)
        fixture.backend.sessions[0].drop()
        try await waitUntil { fixture.backend.sessions.count == 2 && model.hasFirstFrame && model.acceptsInput }
        let session = fixture.backend.sessions[1]
        let sync = HeldClipboard(succeeds: true)
        model.clipboard.connected(sync, isEncrypted: true)
        model.keyDown(.leftShift, source: .hardware)
        model.tapModifier(.option)
        let before = session.receivedInput
        model.paste("first", changeCount: nil)
        try await waitUntil { sync.isHoldingASend }
        defer { sync.finishSend() }
        model.keyUp(.leftShift, source: .hardware)
        model.setExternalDisplayMode(.externalOnly)
        #expect(!model.acceptsInput && !model.hasHeldKeys && model.uiState.modifiers.isEmpty)
        #expect(session.receivedInput == before + [.releaseAll])
        sync.finishSend()
        try await waitUntil { model.clipboard.sendCount == 1 }
        backend.late[0].sendPictures()
        try await waitUntil { model.acceptsInput }
        model.insertText("fresh")
        #expect(session.receivedInput == before + [.releaseAll, .text("fresh")])
    }

    /// The monitor still has its picture from before the connection was lost, and nothing is wrong now.
    @Test func goingBackToTheMonitorLaterIsNoLostConnection() async throws {
        let fixture = try Fixture()
        let backend = lateMonitor(fixture)
        let model = try await startedOnMonitor(fixture, backend)
        defer { model.disconnect() }
        model.setExternalDisplayMode(.mirror)
        fixture.backend.sessions[0].drop()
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
        #expect(model.connectionFeedback == nil)
    }

    @Test(arguments: ["unplugged", "mirrored"]) func leavingALateMonitorSettlesTheConnectionOnce(_ how: String) async throws {
        let fixture = try Fixture()
        let backend = lateMonitor(fixture)
        let model = try await startedOnMonitor(fixture, backend)
        defer { model.disconnect() }
        try await end(fixture.backend.sessions[0], of: model)
        model.reconnect()
        try await waitUntil { model.phase == .connected && model.hasFirstFrame }
        #expect(!model.acceptsInput && model.connectionFeedback == nil, "the picture is the monitor's")
        if how == "unplugged" { model.externalScreenDisconnected() } else { model.setExternalDisplayMode(.mirror) }
        #expect(model.acceptsInput && model.takeConnectionFeedback() == .ready)
        fixture.backend.sessions[1].drop()
        try await waitUntil { fixture.backend.sessions.count == 3 && model.hasFirstFrame && model.acceptsInput }
        #expect(model.connectionFeedback == nil)
    }

    @Test func anAutomaticAttemptOwesNothingForTheOneBeforeIt() async throws {
        let isLate = Mutex(true)
        let fixture = try Fixture()
        let backend = LateBackend(fixture.backend) { _ in isLate.withLock { $0 } }
        let model = try await started(fixture, backend)
        defer { model.disconnect() }
        try await end(fixture.backend.sessions[0], of: model)
        model.reconnect()
        try await waitUntil { backend.late.count == 1 && model.phase == .connected }
        isLate.withLock { $0 = false }
        fixture.backend.sessions[1].drop()
        try await waitUntil { fixture.backend.sessions.count == 3 && model.hasFirstFrame && model.acceptsInput }
        #expect(model.connectionFeedback == nil)
    }

    // MARK: A locked computer

    private func lockedComputer(omarchy: Bool) throws -> Fixture {
        var server = ScriptedSSHConnector.Server()
        var scenario = fastScenario()
        scenario.fileTransferCanBrowse = false
        if omarchy {
            let desktop = ScriptedHyprland(.init(password: "tux"))
            desktop.change { $0.isLocked = true }
            server.shell = { desktop.run($0) }
            server.shellWithInput = { desktop.run($0, input: $1) }
            scenario.desktopEnvironment = .hyprland
        } else {
            let mac = ScriptedMac()
            mac.change { $0.isLocked = true }
            server.shell = { mac.run($0) }
        }
        var fixture = try Fixture([scenario])
        fixture.ssh = SSHServices(connector: ScriptedSSHConnector(server), hostKeys: InMemoryKnownHostsStore(), keys: SSHKeyStore(secrets: fixture.secrets))
        if omarchy {
            fixture.clock = HurriedClock()
            try fixture.secrets.setSecret("tux", for: .lockScreenPassword(for: fixture.computer))
        } else {
            fixture.repository.setKind(.macStudio, id: fixture.computer.id)
        }
        return fixture
    }

    private func showWindows(in model: SessionModel, omarchy: Bool) async throws {
        model.setDeckPage(omarchy ? .workspaces : .apps)
        model.setShowsWindows(true)
        try await waitUntil { model.prompts.pending != nil }
        model.prompts.reply(.trustHostKey(remember: true))
        try await waitUntil { model.unlockOffer?.reason == .lockScreen }
    }

    /// It is asked as the connection is back, before there is a picture.
    @Test(arguments: [false, true]) func aLockedComputerTakesNothingUntilThePictureIsNew(omarchy: Bool) async throws {
        let fixture = try lockedComputer(omarchy: omarchy)
        let backend = LateBackend(fixture.backend)
        let model = try await started(fixture, backend)
        defer { model.disconnect() }
        try await showWindows(in: model, omarchy: omarchy)
        fixture.backend.sessions[0].drop()
        try await waitUntil { backend.late.count == 1 && model.phase == .connected && model.isLockedAtItsScreen }
        #expect(model.unlockOffer == nil && !model.acceptsInput)
        model.answerUnlockOffer()
        model.pasteLoginPassword()
        try await Task.sleep(for: .milliseconds(400))
        #expect(model.isLockedAtItsScreen, "it is still asked")
        #expect(fixture.backend.sessions[1].receivedInput.isEmpty)
        #expect(model.loginPasswordsTyped == 0 && !model.isReturnAwaited && !model.isWaitingToTypePassword)

        backend.late[0].sendPictures()
        try await waitUntil { model.unlockOffer?.reason == .lockScreen }
        try await settle()
        #expect(fixture.backend.sessions[1].receivedInput.isEmpty, "offered, not typed")
        model.answerUnlockOffer()
        try await waitUntil { model.loginPasswordsTyped == 1 }
        let typed = typed(in: fixture.backend.sessions[1])
        let sent = [omarchy ? "tux" : "demo", "\(KeyCode.returnOrEnter)"]
        #expect(omarchy ? typed == ["\(KeyCode.escape)"] + sent : typed.suffix(2) == sent)
        #expect(!model.isReturnAwaited)
    }

    /// The picture goes to a monitor that has yet to get its new one while the password is on its way.
    @Test(arguments: [false, true]) func aPasswordOnItsWayIsNotTypedOnceThePictureIsAnEarlierOne(omarchy: Bool) async throws {
        let fixture = omarchy ? try lockedComputer(omarchy: true) : try Fixture()
        let backend = lateMonitor(fixture)
        let model = try await startedOnMonitor(fixture, backend)
        defer { model.disconnect() }
        if omarchy { try await showWindows(in: model, omarchy: true) }
        model.setExternalDisplayMode(.mirror)
        fixture.backend.sessions[0].drop()
        try await waitUntil {
            fixture.backend.sessions.count == 2 && model.hasFirstFrame && model.acceptsInput && (!omarchy || model.unlockOffer != nil)
        }
        func typeIt() async throws { if omarchy { model.answerUnlockOffer() } else { try await model.pasteLoginPasswordKnowingly() } }
        try await typeIt()
        model.setExternalDisplayMode(.externalOnly)
        #expect(!model.acceptsInput)
        try await Task.sleep(for: .milliseconds(600))
        #expect(typed(in: fixture.backend.sessions[1]).isEmpty)
        #expect(model.loginPasswordsTyped == 0 && !model.isReturnAwaited && !model.isWaitingToTypePassword)
        backend.late[0].sendPictures()
        try await waitUntil { model.acceptsInput && (!omarchy || model.unlockOffer != nil) }
        #expect(typed(in: fixture.backend.sessions[1]).isEmpty)
        try await typeIt()
        try await waitUntil { model.loginPasswordsTyped == 1 }
        #expect(typed(in: fixture.backend.sessions[1]).suffix(omarchy ? 2 : 1) == (omarchy ? ["tux", "\(KeyCode.returnOrEnter)"] : ["demo"]), "only the Omarchy fixture is locked")
        #expect(!model.isReturnAwaited)
    }

    // MARK: Notices

    private let short: Duration = .seconds(77)

    /// Time runs out for a notice only when the test says so.
    private func withStillNotices() async throws -> (SessionModel, StillClock) {
        var fixture = try Fixture()
        let clock = StillClock(runs: true) { [short] in $0 == short ? .held : .usual }
        fixture.clock = clock
        let model = model(fixture, bannerDuration: short)
        model.start()
        try await waitUntil { model.phase == .connected }
        return (model, clock)
    }

    /// The view goes on under the finger or the focus, and doesn't tell again that it is held.
    @Test(arguments: [false, true]) func aNoticeThatTakesTheHeldOnesPlaceStaysToo(waited: Bool) async throws {
        let (model, clock) = try await withStillNotices()
        defer { model.disconnect() }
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
        let (model, clock) = try await withStillNotices()
        defer { model.disconnect() }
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

    @Test func aPasswordBarEntryOnlyAsksForReturnAtTheLockScreen() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        try await model.pasteLoginPasswordKnowingly()
        try await waitUntil { model.loginPasswordsTyped == 1 }
        #expect(!model.isReturnAwaited)
        model.setPasswordEntryPresented(true)
        model.submitPasswordEntry("ordinary")
        #expect(!model.isReturnAwaited)
        let session = fixture.backend.sessions[0]
        session.simulateNotice(.remoteScreenLocked(true))
        try await waitUntil { model.isRemoteScreenLocked }
        model.setPasswordEntryPresented(true)
        model.setPasswordEntryPresented(false)
        #expect(!model.isReturnAwaited)
        model.setPasswordEntryPresented(true)
        model.submitPasswordEntry("chosen")
        #expect(model.isReturnAwaited && model.loginPasswordsTyped == 2)
        #expect(session.receivedInput.last == .text("chosen"))
        session.simulateNotice(.remoteScreenLocked(false))
        try await waitUntil { !model.isReturnAwaited }
        session.simulateNotice(.remoteScreenLocked(true))
        try await waitUntil { model.isRemoteScreenLocked }
        #expect(!model.isReturnAwaited)
    }

    @Test(arguments: ["none", "More", "hover", "Return", "click"])
    func aQueuedPasswordWaitsForDeliveryBeforeAskingForReturn(then: String) async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        fixture.backend.sessions[0].simulateNotice(.remoteScreenLocked(true))
        try await waitUntil { model.isRemoteScreenLocked }
        let sync = HeldClipboard(succeeds: true)
        model.clipboard.connected(sync, isEncrypted: true)
        model.paste("first", changeCount: nil)
        try await waitUntil { sync.isHoldingASend }
        model.typePassword("chosen")
        #expect(!model.isReturnAwaited && model.loginPasswordsTyped == 0)
        let point = ViewPoint(x: 200, y: 150)
        switch then {
        case "More":
            model.openMore()
            #expect(model.controls.isMoreOpen)
            model.controls.closeMore()
        case "hover": model.pointerMoved(to: point)
        case "Return":
            try await waitUntil { !model.holdsKeysBack }
            model.pressKey(.returnOrEnter)
        case "click": model.pointerButtons(.primary, at: point)
        default: break
        }
        sync.finishSend()
        try await waitUntil { model.inputTally.passwords == 1 }
        let input = fixture.backend.sessions[0].receivedInput
        if then == "hover" { #expect(input.last?.pointer?.buttons.isEmpty == true) }
        if then == "click" { #expect(input.last?.pointer?.buttons == .primary) }
        if then == "Return" { #expect(input.last?.key?.key == .returnOrEnter) }
        let current = then != "Return" && then != "click"
        #expect(model.isReturnAwaited == current)
        #expect(model.loginPasswordsTyped == (current ? 1 : 0))
    }

    @Test func aDroppedConnectionAsksForNoReturn() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        fixture.backend.sessions[0].simulateNotice(.remoteScreenLocked(true))
        try await waitUntil { model.isRemoteScreenLocked }
        model.setPasswordEntryPresented(true)
        model.submitPasswordEntry("chosen")
        #expect(model.isReturnAwaited)
        fixture.backend.sessions[0].drop()
        try await waitUntil { fixture.backend.attempts == 2 && model.acceptsInput }
        #expect(!model.isReturnAwaited)
    }

    // MARK: What SSH is for

    /// An Omarchy desktop where SSH is still off.
    private func omarchyWithoutSSH(holdingAttempt: Int? = nil, _ change: (inout ScriptedSSHConnector.Server) -> Void) throws -> (Fixture, ScriptedSSHConnector) {
        var omarchy = fastScenario()
        omarchy.desktopEnvironment = .hyprland
        omarchy.fileTransferCanBrowse = false
        var server = ScriptedSSHConnector.Server()
        let scripted = ScriptedHyprland()
        server.shell = { scripted.run($0) }
        server.failure = .unreachable(.refused)
        change(&server)
        let connector = ScriptedSSHConnector(server)
        var fixture = try Fixture([omarchy], holdingAttempt: holdingAttempt)
        fixture.ssh = SSHServices(connector: connector, hostKeys: InMemoryKnownHostsStore(), keys: SSHKeyStore(secrets: fixture.secrets))
        return (fixture, connector)
    }

    private func turnOnSSH(in model: SessionModel, _ connector: ScriptedSSHConnector, forFiles: Bool) async throws {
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
    }

    private func startDrop(in model: SessionModel) throws -> (StagedUpload, AsyncStream<Void>.Continuation) {
        let source = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).txt")
        try Data("contents".utf8).write(to: source)
        defer { try? FileManager.default.removeItem(at: source) }
        let copy = try StagedUpload(copying: source)
        let (copying, gate) = AsyncStream<Void>.makeStream()
        model.fileDrags.connected(nil)
        try #require(model.fileDrags.drop(names: ["a.txt"], at: ViewPoint(x: 200, y: 150)) {
            for await _ in copying {}
            return [copy]
        })
        return (copy, gate)
    }

    private func expectLostDrop(_ model: SessionModel) {
        #expect(model.takeBannerAnnouncement() == "Not Copied. “a.txt” wasn’t sent because the connection closed. Drop it again.")
        #expect(model.takeBannerAnnouncement() == nil)
        model.dismissBanner()
        #expect(model.banner == nil && model.transfers.items.isEmpty)
    }

    private func showWindowsWithLostDrop(_ fixture: Fixture, _ connector: ScriptedSSHConnector, withGuest: Bool) async throws -> SessionModel {
        if withGuest {
            var guest = ComputerConfiguration(name: "Guest", host: fixture.computer.host, username: "guest")
            guest.tunnel.isEnabled = true
            fixture.repository.save(guest, now: Date())
        }
        await fixture.ssh?.hostKeys.remember(connector.server.hostKey, for: fixture.computer.tunnelServer)
        let model = try await fixture.connectedModel()
        let (copy, gate) = try startDrop(in: model)
        defer { gate.finish() }
        fixture.backend.sessions[0].drop()
        try await waitUntil { fixture.backend.sessions.count == 2 && model.acceptsInput }
        model.setFilesPresented(true)
        model.files.signIn()
        try await waitUntil { model.canTurnOnSSH }
        model.turnOnSSHForFiles()
        model.copyWindowSetupCommand()
        gate.finish()
        try await waitUntil { !FileManager.default.fileExists(atPath: copy.file.path) }
        connector.server.failure = nil
        model.setShowsWindows(true)
        return model
    }

    @Test(arguments: ["failure", "warning", "cancel", "timeout"])
    func fileNoticesWaitForTheFirstWindowList(_ outcome: String) async throws {
        let looking = Mutex(false)
        let (waiting, answer) = AsyncStream<Void>.makeStream()
        defer { answer.finish() }
        let reply = Task { for await _ in waiting {} }
        var (fixture, connector) = try omarchyWithoutSSH { server in
            let run = server.shell
            server.shell = { command in
                if command.contains("PasswordAuthentication") {
                    if outcome == "timeout" { await reply.value }
                    return Data(WindowSetup.onlyKeys.utf8)
                }
                if command == HyprlandCommand.look.commandLine, !looking.withLock({ $0 }) {
                    looking.withLock { $0 = true }
                    await reply.value
                    return Data()
                }
                return try await run?(command) ?? Data()
            }
        }
        let patience = HyprlandDesk.patience
        let clock = StillClock(runs: true) { $0 == patience ? .held : .usual }
        fixture.clock = clock
        let model = try await showWindowsWithLostDrop(fixture, connector, withGuest: outcome == "warning")
        defer { model.disconnect() }
        try await waitUntil { looking.withLock { $0 } }
        if outcome == "timeout" {
            try await waitUntil { clock.waits(for: patience) == 2 }
        } else {
            try await waitUntil { fixture.defaults.string(forKey: SessionModel.keyOnItsWayKey(of: fixture.computer.id)) == nil }
        }
        try await settle()
        try #require(model.isOpeningWindows && model.files.isSignedIn)
        #expect(model.banner == nil)
        #expect(model.takeBannerAnnouncement() == nil)
        if outcome == "cancel" {
            model.setShowsWindows(false)
        } else {
            if outcome == "timeout" { clock.advance(by: patience) } else { answer.finish() }
            try await waitUntil { !model.isOpeningWindows }
            #expect(model.banner?.title == "Windows Aren’t Available")
            #expect(model.takeBannerAnnouncement()?.hasPrefix("Windows Aren’t Available.") == true)
            #expect(model.takeBannerAnnouncement() == nil)
            model.dismissBanner()
            if outcome == "warning" {
                #expect(model.takeBannerAnnouncement()?.contains("Guest") == true)
                #expect(model.takeBannerAnnouncement() == nil)
                model.dismissBanner()
            }
        }
        expectLostDrop(model)
        answer.finish()
        model.setShowsWindows(true)
        try await waitUntil { !model.isOpeningWindows }
        #expect(model.showsWindows && model.banner == nil && model.takeBannerAnnouncement() == nil)
    }

    @Test(arguments: ["warning", "no warning", "failed", "cancelled", "replaced", "late", "late drag", "late prompt"])
    func showWindowsChecksTheKeyBeforeReportingADrop(_ outcome: String) async throws {
        let checking = Mutex(false)
        let (waiting, answer) = AsyncStream<Void>.makeStream()
        // The server can still reply after the task asking it was cancelled.
        let reply = Task { for await _ in waiting {} }
        defer { answer.finish() }
        var (fixture, connector) = try omarchyWithoutSSH { server in
            let run = server.shell
            server.shell = { command in
                guard command.contains("PasswordAuthentication") else { return try await run?(command) ?? Data() }
                if checking.withLock({ let started = $0; $0 = true; return started }) { return Data() }
                await reply.value
                if outcome == "failed" { throw TimedOut() }
                return outcome == "no warning" ? Data() : Data(WindowSetup.onlyKeys.utf8)
            }
        }
        let clock = StillClock(runs: true) { [patience = HyprlandDesk.patience] in $0 == patience ? .held : .usual }
        fixture.clock = clock
        let model = try await showWindowsWithLostDrop(fixture, connector, withGuest: true)
        defer { model.disconnect() }
        try await waitUntil { checking.withLock { $0 } && !model.isOpeningWindows }
        #expect(model.banner == nil && model.takeBannerAnnouncement() == nil)
        if outcome.hasPrefix("late") {
            let screen = fixture.backend.sessions[1]
            if outcome == "late drag" {
                screen.simulateRemoteDrag(paths: ["/Users/demo/Readme.txt"])
                try await waitUntil { model.fileDrags.remoteDrag != nil }
            } else if outcome == "late prompt" {
                let request = CredentialRequest(context: .fileAccess(host: fixture.computer.host), attempt: 2)
                Task { await model.prompts.resolve(.credentials(request)) }
                try await waitUntil { model.prompts.pending != nil }
            }
            try await settle()
            clock.advance(by: HyprlandDesk.patience * 2)
            try await settle()
            if outcome != "late" {
                #expect(model.banner == nil && model.takeBannerAnnouncement() == nil)
                if outcome == "late drag" { screen.simulateRemoteDragEnd() } else { model.prompts.cancelPending() }
            }
            try await waitUntil { model.banner != nil }
            #expect(model.takeBannerAnnouncement() == "Not Copied. “a.txt” wasn’t sent because the connection closed. Drop it again.")
            #expect(model.takeBannerAnnouncement() == nil)
            if outcome == "late" { model.dismissBanner() }
            answer.finish()
            try await waitUntil { fixture.defaults.string(forKey: SessionModel.keyOnItsWayKey(of: fixture.computer.id)) == nil }
            if outcome != "late" {
                #expect(model.takeBannerAnnouncement() == nil)
                model.dismissBanner()
            }
            #expect(model.takeBannerAnnouncement()?.contains("Guest") == true)
            #expect(model.takeBannerAnnouncement() == nil)
            model.dismissBanner()
            #expect(model.banner == nil)
            return
        }
        if outcome == "cancelled" || outcome == "replaced" {
            model.files.signOut()
            if outcome == "replaced" {
                model.files.signIn()
                await model.files.waitUntilSettled()
                try #require(model.files.isSignedIn)
            }
        } else {
            answer.finish()
        }
        try await waitUntil { model.banner != nil }
        if outcome == "warning" {
            #expect(model.takeBannerAnnouncement()?.contains("Guest") == true)
            #expect(model.takeBannerAnnouncement() == nil)
            model.dismissBanner()
        }
        expectLostDrop(model)
        answer.finish()
        try await settle()
        #expect(model.banner == nil && model.takeBannerAnnouncement() == nil)
        if outcome == "cancelled" || outcome == "replaced" {
            #expect(fixture.defaults.string(forKey: SessionModel.keyOnItsWayKey(of: fixture.computer.id)) != nil)
        }
    }

    @Test(arguments: ["reply", "cancel", "drag ends", "drag cancelled", "drags disabled", "send files", "login password"])
    func aCoveredDropKeepsItsNotice(_ outcome: String) async throws {
        var (fixture, connector) = try omarchyWithoutSSH { server in
            server.failure = nil
            server.password = "linux"
        }
        await fixture.ssh?.hostKeys.remember(connector.server.hostKey, for: fixture.computer.tunnelServer)
        if outcome == "login password" { fixture = try Fixture() }
        let clock = StillClock(runs: true) { [short] in $0 == short ? .held : .usual }
        fixture.clock = clock
        let model = model(fixture, bannerDuration: short)
        defer { model.disconnect() }
        model.start()
        try await waitUntil { model.acceptsInput }
        let (copy, gate) = try startDrop(in: model)
        defer { gate.finish() }
        fixture.backend.sessions[0].drop()
        try await waitUntil { fixture.backend.sessions.count == 2 && model.acceptsInput }
        let screen = fixture.backend.sessions[1]
        if outcome == "reply" || outcome == "cancel" {
            model.setFilesPresented(true)
            model.files.signIn()
            model.setFilesPresented(false)
            try await waitUntil { if case .credentials = model.prompts.pending?.prompt { true } else { false } }
        } else if outcome == "send files" {
            model.setLocalPanelOpen(true)
            try #require(model.controls.isLocalPanelOpen && !model.uiState.isFilesPresented)
        } else if outcome == "login password" {
            model.pasteLoginPassword()
            try await waitUntil { model.uiState.asksBeforeLoginPassword }
        } else {
            screen.simulateRemoteDrag(paths: ["/Users/demo/Readme.txt"])
            try await waitUntil { model.fileDrags.remoteDrag != nil }
        }
        gate.finish()
        try await waitUntil { !FileManager.default.fileExists(atPath: copy.file.path) }
        try await settle()
        #expect(model.banner == nil && model.takeBannerAnnouncement() == nil)
        #expect(clock.waits(for: short) == 0)
        clock.advance(by: short * 3)
        try await settle()
        switch outcome {
        case "send files": model.setLocalPanelOpen(false)
        case "login password": model.answerLoginPasswordQuestion(types: false)
        case "reply": model.prompts.reply(.credentials(username: "demo", password: "linux"))
        case "cancel": model.prompts.cancelPending()
        case "drag ends": screen.simulateRemoteDragEnd()
        case "drag cancelled": model.releaseAllInput()
        default: screen.simulateCapabilities { $0.fileDrag = .unavailable(.notPermitted) }
        }
        try await waitUntil { model.prompts.pending == nil && !model.files.isSigningIn && model.fileDrags.remoteDrag == nil }
        try await settle()
        #expect(model.banner?.title == "Not Copied")
        expectLostDrop(model)
    }

    @Test(arguments: [false, true])
    func aLostDropWaitsForFilesToClose(heldNotice: Bool) async throws {
        let (fixture, connector) = try omarchyWithoutSSH(holdingAttempt: 2) { $0.failure = nil }
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        model.files.signIn()
        try await waitUntil { model.prompts.pending != nil }
        model.prompts.reply(.trustHostKey(remember: true))
        try await waitUntil { model.files.isSignedIn }
        let logins = connector.logins.count
        let (copy, gate) = try startDrop(in: model)
        defer { gate.finish() }
        model.setFilesPresented(true)
        fixture.backend.sessions[0].drop()
        try await waitUntil { fixture.backend.attempts == 2 }
        if !heldNotice {
            gate.finish()
            try await waitUntil { !FileManager.default.fileExists(atPath: copy.file.path) }
        }
        fixture.backend.answerHeldAttempt()
        try await waitUntil { fixture.backend.sessions.count == 2 && model.phase == .connected }
        try #require(model.uiState.isFilesPresented && model.files.isSignedIn && connector.logins.count == logins)
        if heldNotice {
            gate.finish()
            try await waitUntil { !FileManager.default.fileExists(atPath: copy.file.path) }
        }
        #expect(model.banner == nil)
        #expect(model.takeBannerAnnouncement() == nil)
        if heldNotice {
            model.show(notice("Problem", needsAttention: true))
            model.setBannerHeld(true)
        }
        model.setFilesPresented(false)
        if heldNotice {
            #expect(model.takeBannerAnnouncement() == "Problem")
            model.setBannerHeld(false)
            model.dismissBanner()
        }
        expectLostDrop(model)
    }

    @Test(arguments: ["cancel setup", "cancel sign-in", "return", "show windows"])
    func aLostDropWaitsWhileFilesMakeWayForSetup(_ outcome: String) async throws {
        let (fixture, connector) = try omarchyWithoutSSH { _ in }
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let (copy, gate) = try startDrop(in: model)
        defer { gate.finish() }
        fixture.backend.sessions[0].drop()
        try await waitUntil { fixture.backend.sessions.count == 2 && model.phase == .connected }
        model.setFilesPresented(true)
        model.files.signIn()
        try await waitUntil { model.canTurnOnSSH }
        if outcome == "cancel setup" {
            gate.finish()
            try await waitUntil { !FileManager.default.fileExists(atPath: copy.file.path) }
            model.turnOnSSHForFiles()
            try #require(model.windowSetup?.isForFiles == true)
            #expect(model.banner == nil && model.takeBannerAnnouncement() == nil)
            model.cancelWindowSetup()
        } else {
            model.turnOnSSHForFiles()
            model.copyWindowSetupCommand()
            connector.server.failure = nil
            if outcome == "show windows" {
                model.setShowsWindows(true)
            } else {
                model.connectAfterSSHStartup()
            }
            try await waitUntil { model.prompts.pending != nil }
            gate.finish()
            try await waitUntil { !FileManager.default.fileExists(atPath: copy.file.path) }
            #expect(model.banner == nil && model.takeBannerAnnouncement() == nil)
            if outcome == "cancel sign-in" {
                model.cancelSSHStartup()
            } else {
                model.prompts.reply(.trustHostKey(remember: true))
                if outcome == "return" {
                    try await waitUntil { model.uiState.isFilesPresented }
                    #expect(model.banner == nil && model.takeBannerAnnouncement() == nil)
                    model.setFilesPresented(false)
                } else {
                    try await waitUntil { model.files.isSignedIn && model.sshStartup == nil }
                    #expect(!model.uiState.isFilesPresented)
                }
            }
        }
        try await waitUntil { model.prompts.pending == nil && model.banner != nil }
        expectLostDrop(model)
    }

    @Test(arguments: ["dismiss", "submit", "late drop", "key notice"])
    func composeKeepsFileNoticesUntilItCloses(_ outcome: String) async throws {
        let (fixture, connector) = try omarchyWithoutSSH { server in
            let run = server.shell
            server.shell = { $0.contains("PasswordAuthentication") ? Data(WindowSetup.onlyKeys.utf8) : try await run?($0) ?? Data() }
        }
        if outcome == "key notice" {
            var guest = ComputerConfiguration(name: "Guest", host: fixture.computer.host, username: "guest")
            guest.tunnel.isEnabled = true
            fixture.repository.save(guest, now: Date())
        }
        await fixture.ssh?.hostKeys.remember(connector.server.hostKey, for: fixture.computer.tunnelServer)
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let (copy, gate) = try startDrop(in: model)
        defer { gate.finish() }
        fixture.backend.sessions[0].drop()
        try await waitUntil { fixture.backend.sessions.count == 2 && model.acceptsInput }
        model.setFilesPresented(true)
        model.files.signIn()
        try await waitUntil { model.canTurnOnSSH }
        if outcome != "late drop" {
            gate.finish()
            try await waitUntil { !FileManager.default.fileExists(atPath: copy.file.path) }
        }
        model.turnOnSSHForFiles()
        model.copyWindowSetupCommand()
        connector.server.failure = nil
        model.connectAfterSSHStartup()
        model.setPresentedTool(.composeText)
        try #require(model.uiState.isComposingText && model.files.isSigningIn)
        try await waitUntil { model.files.isSignedIn && fixture.defaults.string(forKey: SessionModel.keyOnItsWayKey(of: fixture.computer.id)) == nil }
        try await settle()
        if outcome == "late drop" {
            gate.finish()
            try await waitUntil { !FileManager.default.fileExists(atPath: copy.file.path) }
        }
        #expect(!model.uiState.isFilesPresented && model.uiState.isComposingText)
        #expect(model.banner == nil && model.takeBannerAnnouncement() == nil)
        if outcome == "submit" { model.submitComposedText("Hello") } else { model.setPresentedTool(nil) }
        #expect(model.uiState.presentedTool == nil)
        if outcome == "key notice" {
            #expect(model.takeBannerAnnouncement()?.contains("Guest") == true)
            model.dismissBanner()
        }
        expectLostDrop(model)
    }

    @Test(arguments: ["finish", "cancel", "late drop", "unreachable", "retry"])
    func aLostDropWaitsForWindowsSetupAfterFiles(_ outcome: String) async throws {
        let (fixture, connector) = try omarchyWithoutSSH { _ in }
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let (copy, gate) = try startDrop(in: model)
        defer { gate.finish() }
        fixture.backend.sessions[0].drop()
        try await waitUntil { fixture.backend.sessions.count == 2 && model.acceptsInput }
        model.setFilesPresented(true)
        model.files.signIn()
        try await waitUntil { model.canTurnOnSSH }
        model.turnOnSSHForFiles()
        model.copyWindowSetupCommand()
        if outcome != "late drop" && outcome != "retry" {
            gate.finish()
            try await waitUntil { !FileManager.default.fileExists(atPath: copy.file.path) }
        }
        let refused = outcome != "unreachable" && outcome != "retry"
        if refused { connector.server.failure = .authenticationFailed }
        model.setShowsWindows(true)
        try await waitUntil { !model.isOpeningWindows }
        if refused {
            try #require(model.windowSetup?.need == .key && model.windowSetup?.isForFiles == false)
        } else {
            try #require(model.sshStartup?.isForFiles == false && model.sshStartup?.problem != nil)
        }
        if outcome == "late drop" || outcome == "retry" {
            gate.finish()
            try await waitUntil { !FileManager.default.fileExists(atPath: copy.file.path) }
        }
        #expect(model.banner == nil && model.takeBannerAnnouncement() == nil)
        if outcome == "finish" || outcome == "retry" {
            connector.server.failure = nil
            if refused {
                model.beginWindowSetup()
                try await waitUntil { model.windowSetup?.isTerminalOpening == false }
                model.finishWindowSetup()
            } else {
                model.connectAfterSSHStartup()
            }
            try await waitUntil { model.prompts.pending != nil }
            #expect(model.banner == nil)
            model.prompts.reply(.trustHostKey(remember: true))
            try await waitUntil { model.files.isSignedIn && !model.isOpeningWindows }
        } else if refused {
            model.cancelWindowSetup()
        } else {
            model.cancelSSHStartup()
        }
        expectLostDrop(model)
    }

    /// SSH was just turned on for Files, whose sheet made way, at a desktop that asks for a password.
    @Test(arguments: [false, true]) func theQuestionSaysWhetherItIsForFilesOrWindows(forFiles: Bool) async throws {
        let (fixture, connector) = try omarchyWithoutSSH { $0.password = "linux" }
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        try await turnOnSSH(in: model, connector, forFiles: forFiles)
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

    /// Told of once, when Files no longer cover it and there is a session to tell it over: the connection drops
    /// while it waits.
    @Test(arguments: ["back", "back with a problem", "ended, then asked for again", "disconnected"])
    func theNoticeAboutOtherComputersWaitsForTheConnection(_ outcome: String) async throws {
        let (fixture, connector) = try omarchyWithoutSSH(holdingAttempt: 2) { server in
            let run = server.shell
            server.shell = { $0.contains("PasswordAuthentication") ? Data("\(WindowSetup.onlyKeys)\n".utf8) : try await run?($0) ?? Data() }
            server.acceptsOnlyKeys = true
        }
        var guest = ComputerConfiguration(name: "Guest", host: fixture.computer.host, username: "guest")
        guest.tunnel.isEnabled = true
        fixture.repository.save(guest, now: Date())
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        try await turnOnSSH(in: model, connector, forFiles: true)
        try await waitUntil { model.prompts.pending != nil }
        model.prompts.reply(.trustHostKey(remember: true))
        try await waitUntil { model.uiState.isFilesPresented }
        try await waitUntil { fixture.defaults.string(forKey: SessionModel.keyOnItsWayKey(of: fixture.computer.id)) == nil }
        let (isProblem, isOver) = (outcome.hasSuffix("problem"), outcome.hasPrefix("ended"))
        func showAProblem() {
            model.show(notice("Problem", needsAttention: true))
            model.setFilesPresented(false)
            #expect(model.banner?.title == "Problem")
        }
        if isOver {
            // The problem goes with the session, which must not let the notice behind it through.
            showAProblem()
            try await end(fixture.backend.sessions[0], of: model)
        } else {
            fixture.backend.sessions[0].drop()
            try await waitUntil { fixture.backend.attempts == 2 }
            if outcome == "disconnected" { model.disconnect() }
            #expect(model.uiState.isFilesPresented)
            if !isProblem { model.setFilesPresented(false) }
        }
        try await settle()
        #expect(model.banner == nil && model.takeBannerAnnouncement() == nil)
        if isOver {
            model.reconnect()
            try await waitUntil { fixture.backend.attempts == 2 }
        }
        fixture.backend.answerHeldAttempt()
        if outcome == "disconnected" {
            try await settle()
            model.dismissBanner()
            #expect(model.phase == .closed && model.banner == nil && model.takeBannerAnnouncement() == nil)
            return
        }
        try await waitUntil { model.phase == .connected && model.hasFirstFrame }
        if isProblem {
            showAProblem()
            model.dismissBanner()
        }
        try await waitUntil { model.banner != nil }
        #expect(model.banner?.message.contains("Guest") == true)
        #expect(model.takeBannerAnnouncement() != nil && model.takeBannerAnnouncement() == nil)
        model.dismissBanner()
        fixture.backend.sessions[1].drop()
        try await waitUntil { fixture.backend.sessions.count == 3 && model.hasFirstFrame && model.phase == .connected }
        try await settle()
        #expect(model.banner == nil, "told once")
    }
}
