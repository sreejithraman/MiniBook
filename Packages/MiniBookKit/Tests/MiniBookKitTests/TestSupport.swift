// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0
// Modified 2026-12-12 for MiniBook.

import Foundation
import RemoteDesktopCore
import RemoteDesktopInteraction
import RemoteDesktopRender
import RemoteDesktopSimulated
import Synchronization
import Testing
@testable import MiniBookKit

/// A simulated back end that keeps the sessions it hands out, so tests can see what arrived.
final class RecordingBackend: RemoteDesktopBackend {
    let id: String
    let scenarios: [SimulationScenario]
    let claimedModes: [SessionMode]
    /// What answers at one host, in place of `scenarios`.
    let scenariosByHost: [String: SimulationScenario]
    private let state = Mutex<(hosts: [String], sessions: [SimulatedSession], options: [SessionOptions])>(([], [], []))
    /// The attempt, counted from 1, that gets no answer until ``answerHeldAttempt()``.
    private let heldAttempt: Int?
    private let hold = AsyncStream.makeStream(of: Void.self)

    /// `id` lets it stand in for another back end, such as the VNC rung under a Mac's.
    init(_ scenarios: [SimulationScenario], claimedModes: [SessionMode]? = nil, id: String = SimulatedBackend.backendID, byHost: [String: SimulationScenario] = [:], holdingAttempt heldAttempt: Int? = nil) {
        self.id = id
        self.heldAttempt = heldAttempt
        self.scenarios = scenarios
        scenariosByHost = byHost
        self.claimedModes = claimedModes ?? scenarios[0].offeredModes
    }

    var descriptor: BackendDescriptor {
        BackendDescriptor(id: id, displayName: "Test", defaultPort: 5900, bonjourServiceType: nil, supportedModes: claimedModes)
    }

    var sessions: [SimulatedSession] { state.withLock { $0.sessions } }
    var attempts: Int { hosts.count }
    /// The host of every attempt, in order.
    var hosts: [String] { state.withLock { $0.hosts } }

    var requestedOptions: [SessionOptions] { state.withLock { $0.options } }

    func answerHeldAttempt() { hold.continuation.finish() }

    func connect(_ request: ConnectionRequest) async throws(ConnectionFailure) -> any RemoteSession {
        let attempt = state.withLock { state in
            state.hosts.append(request.transport.peer.host)
            state.options.append(request.options)
            return state.hosts.count
        }
        // Ends when answered, or when the attempt is cancelled.
        if attempt == heldAttempt { for await _ in hold.stream {} }
        let index = min(attempt, scenarios.count) - 1
        let session = try await SimulatedBackend(scenario: scenariosByHost[request.transport.peer.host] ?? scenarios[index]).connectSimulated(request)
        state.withLock { $0.sessions.append(session) }
        return session
    }
}

func fastScenario(_ base: SimulationScenario = .highPerformance) -> SimulationScenario {
    var scenario = base
    scenario.phaseDelay = .milliseconds(1)
    scenario.reconfigurationDelay = .milliseconds(5)
    // The simulator publishes a frame on every layout change. Only animate when a test needs it.
    scenario.frameRate = 0
    scenario.playsTone = false
    scenario.fileDrags?.refusalDelay = .milliseconds(20)
    scenario.displays = scenario.displays.map {
        SimulationScenario.Display(name: $0.name, pixelSize: PixelSize(width: $0.pixelSize.width / 4, height: $0.pixelSize.height / 4), scale: $0.scale)
    }
    return scenario
}

/// A session model wired to a recording back end, with everything else in memory.
@MainActor
struct Fixture {
    var backend: RecordingBackend
    let secrets = InMemorySecretStore()
    let pasteboard = InMemoryPasteboard()
    /// The clipboard the model uses in place of `pasteboard`.
    var localPasteboard: (any LocalPasteboard)?
    let repository: ComputerRepository
    var defaults: UserDefaults
    var computer: ComputerConfiguration
    /// What the computer was seen to be nearby, for one that is not saved.
    var kind: ComputerKind?
    var advertisedName: String?
    /// A plain VNC back end, registered as the last rung under the Mac's.
    var vnc: RecordingBackend?
    var reconnection = ReconnectionPolicy(attempts: 2, initialDelay: .milliseconds(5), maximumDelay: .milliseconds(5), jitter: 0)
    var clipboardPollInterval: Duration = .seconds(1)
    var clock: any AppClock = TurnClock()
    /// Where received files go; the temporary directory when `nil`.
    var downloadsDirectory: URL?
    var owner: OwnerAuthentication = .simulated
    var audioPlayer: AudioPlayer?
    var network = NetworkSurroundings.quiet
    let recentStreams = RecentStreams()
    let recentDepartures = RecentDepartures()
    let recentSleeps = RecentSleeps()
    var appIcons: AppIconStore?
    /// Where the computer seems to be on this network.
    var nearby: Endpoint?
    /// What signing in for files connects with.
    var ssh: SSHServices?
    /// What live dictation hears.
    var dictation: (any DictationEngine)?
    /// Shared with another fixture's sessions, as an app's windows share it.
    var dictationMicrophone = DictationMicrophone()
    var secureInputSettleDelay: Duration = .milliseconds(20)
    var panelClosingTime: Duration?

    init(_ scenarios: [SimulationScenario] = [fastScenario()], claimedModes: [SessionMode]? = nil, savePassword: Bool = true, byHost: [String: SimulationScenario] = [:], holdingAttempt: Int? = nil) throws {
        backend = RecordingBackend(scenarios, claimedModes: claimedModes, byHost: byHost, holdingAttempt: holdingAttempt)
        repository = ComputerRepository(container: try ComputerRepository.makeContainer(inMemory: true))
        let suite = "MiniBookKitTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        computer = ComputerConfiguration(name: "Test Mac", host: "test.local", username: "demo", display: .remoteDisplays)
        repository.save(computer, now: Date(timeIntervalSince1970: 0))
        if savePassword {
            try secrets.setSecret("demo", for: .remoteDesktopPassword(for: computer))
        }
    }

    var ladder: ConnectionLadder {
        var registry = BackendRegistry()
        registry.register(backend)
        if let vnc { registry.register(vnc) }
        registry.fallbackBackendID = SimulatedBackend.backendID
        return ConnectionLadder(registry: registry, transports: SimulatedTransportFactory(ssh: ssh))
    }

    /// A model for this fixture. Its window's screen has said it shows SDR, as the session screen
    /// does while connecting, unless `screenReported` is false.
    func makeModel(screenReported: Bool = true) -> SessionModel {
        var dependencies = SessionModel.Dependencies(
            ladder: ladder, secrets: secrets, pasteboard: localPasteboard ?? pasteboard, clock: clock, repository: repository, defaults: defaults
        )
        dependencies.talliesText = true
        dependencies.mutesAudio = true
        if let audioPlayer { dependencies.makeAudioPlayer = { audioPlayer } }
        dependencies.bannerDuration = nil
        dependencies.reconnection = reconnection
        dependencies.clipboardPollInterval = clipboardPollInterval
        dependencies.owner = owner
        dependencies.network = network
        dependencies.secureInputSettleDelay = secureInputSettleDelay
        dependencies.panelClosingTime = panelClosingTime
        dependencies.recentStreams = recentStreams
        dependencies.recentDepartures = recentDepartures
        dependencies.recentSleeps = recentSleeps
        dependencies.appIcons = appIcons
        dependencies.nearbyEndpoint = { [nearby] _ in nearby }
        if let downloadsDirectory { dependencies.downloadsDirectory = { downloadsDirectory } }
        dependencies.dictation = dictation
        dependencies.dictationMicrophone = dictationMicrophone
        let model = SessionModel(computer: computer, kind: kind, advertisedName: advertisedName, dependencies: dependencies)
        if screenReported { model.windowScreenChanged(showsHDR: false) }
        return model
    }

    /// A started model, laid out in a 400×300 pt view once `condition` holds. For sessions that end
    /// by themselves soon after connecting, where waiting for `.connected` can miss it on a loaded machine.
    func startedModel(until condition: @escaping @MainActor (SessionModel) -> Bool) async throws -> SessionModel {
        let model = makeModel()
        model.start()
        try await waitUntil { condition(model) }
        model.stageLayoutChanged(size: CGSize(width: 400, height: 300), safeArea: .zero, deviceScale: 2)
        return model
    }

    /// A model that is connected and laid out in a 400×300 pt view.
    func connectedModel() async throws -> SessionModel {
        let model = makeModel()
        model.start()
        try await waitUntil { model.phase == .connected }
        model.stageLayoutChanged(size: CGSize(width: 400, height: 300), safeArea: .zero, deviceScale: 2)
        return model
    }
}

struct TimedOut: Error {}

/// Counts how often the device owner is asked, and answers for them.
final class CountingOwner: Sendable {
    private let state: Mutex<(check: OwnerCheck, reasons: [String], agrees: Bool)>

    init(check: OwnerCheck = .faceID) { state = Mutex((check, [], true)) }

    var check: OwnerCheck {
        get { state.withLock { $0.check } }
        set { state.withLock { $0.check = newValue } }
    }
    var asked: Int { reasons.count }
    var reasons: [String] { state.withLock { $0.reasons } }
    var agrees: Bool {
        get { state.withLock { $0.agrees } }
        set { state.withLock { $0.agrees = newValue } }
    }
    var authentication: OwnerAuthentication {
        OwnerAuthentication(check: { self.check }, makeAccess: {
            SecretAccess { reason in
                self.state.withLock { state in
                    state.reasons.append(reason)
                    return state.agrees
                }
            }
        })
    }
}

private let pollInterval: Duration = .milliseconds(2)

/// Polls a main-actor condition until it holds. The limit is the number of tries that fit in `timeout`,
/// not the time: on a busy Mac the app gets fewer turns in a second, and so does this.
@MainActor
func waitUntil(timeout: Duration = .seconds(5), _ condition: @MainActor () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
    for _ in 0..<Int(timeout / pollInterval) {
        if condition() { return }
        try await Task.sleep(for: pollInterval)
    }
    guard condition() else {
        Issue.record("condition not met in the turns of \(timeout)", sourceLocation: sourceLocation)
        throw TimedOut()
    }
}

/// Polls an asynchronous main-actor condition until it holds, with the same limit.
@MainActor
func waitUntil(timeout: Duration = .seconds(5), _ condition: @MainActor () async -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
    for _ in 0..<Int(timeout / pollInterval) {
        if await condition() { return }
        try await Task.sleep(for: pollInterval)
    }
    guard await condition() else {
        Issue.record("condition not met in the turns of \(timeout)", sourceLocation: sourceLocation)
        throw TimedOut()
    }
}

extension InputEvent {
    var pointer: PointerEvent? {
        if case .pointer(let event) = self { event } else { nil }
    }

    var key: KeyEvent? {
        if case .key(let event) = self { event } else { nil }
    }

    var touch: TouchEvent? {
        if case .touch(let event) = self { event } else { nil }
    }
}

func tap(at point: ViewPoint, time: Double = 1) -> [[TouchSample]] {
    [
        [TouchSample(id: 1, phase: .began, location: point, timestamp: time)],
        [TouchSample(id: 1, phase: .ended, location: point, timestamp: time + 0.05)],
    ]
}

/// Real time, but a wait ends after so many turns on the main actor, not at a time. What the app allows
/// something, such as an answer from the Mac, then holds as much of the app's own work on a busy Mac as on
/// an idle one, and still runs out where nothing comes.
struct TurnClock: AppClock {
    var now: Date { Date() }
    var uptime: Double { ProcessInfo.processInfo.systemUptime }

    func sleep(for duration: Duration) async throws {
        guard duration > .zero else { return }
        let turns = min(max(Int(duration / .milliseconds(5)), 10), 400)
        for _ in 0..<turns {
            try await Task.sleep(for: duration / turns)
            await MainActor.run {}
        }
    }
}

/// Stands still, but for what the test lets pass, and for the waits it lets the app get through by itself.
/// One that `runs` also goes by real time, as touches do.
final class StillClock: AppClock {
    enum Wait: Sendable {
        /// Ends once the test has moved the time on far enough.
        case held
        /// Ends after a few turns, and the time is then what it would have been.
        case passes
        /// Never ends, such as the wait for the next of the looks a page takes by itself.
        case endless
        /// Ends as on a ``TurnClock``, and moves nothing on.
        case usual
    }

    private struct State {
        var seconds: Double
        /// The device's own uptime when the clock was stopped.
        var stoppedAt: Double?
        /// Every wait asked for so far, in seconds.
        var asked: [Double] = []
        /// The held waits under way. One without a continuation was cancelled before it began.
        var held: [Int: (seconds: Double, end: Double, continuation: CheckedContinuation<Void, any Error>?)] = [:]
    }

    private let state: Mutex<State>
    private let runs: Bool
    private let kind: @Sendable (Duration) -> Wait

    init(runs: Bool = false, _ kind: @escaping @Sendable (Duration) -> Wait = { _ in .held }) {
        self.runs = runs
        self.kind = kind
        state = Mutex(State(seconds: runs ? 0 : 100))
    }

    var now: Date { Date() }
    var uptime: Double {
        state.withLock { $0.seconds + (runs ? $0.stoppedAt ?? ProcessInfo.processInfo.systemUptime : 0) }
    }

    /// From now on only the test moves the time on.
    func stop() {
        state.withLock { $0.stoppedAt = ProcessInfo.processInfo.systemUptime }
    }

    func hasBegun(_ duration: Duration) -> Bool {
        state.withLock { $0.asked.contains { abs($0 - duration / .seconds(1)) < 0.001 } }
    }

    func advance(by duration: Duration) {
        let over = state.withLock { state in
            state.seconds += duration / .seconds(1)
            let over = state.held.filter { $0.value.end <= state.seconds }
            for id in over.keys { state.held[id] = nil }
            return over.values.map(\.continuation)
        }
        for continuation in over { continuation?.resume() }
    }

    /// How many held waits of that length are under way.
    func waits(for duration: Duration) -> Int {
        state.withLock { $0.held.values.count { $0.continuation != nil && $0.seconds == duration / .seconds(1) } }
    }

    /// Moves the time on by the length of the one held wait of that length, once there is just one.
    @MainActor func runOut(_ duration: Duration, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        try await waitUntil({ waits(for: duration) == 1 }, sourceLocation: sourceLocation)
        advance(by: duration)
    }

    func sleep(for duration: Duration) async throws {
        let seconds = duration / .seconds(1)
        let (id, end) = state.withLock { state in
            state.asked.append(seconds)
            return (state.asked.count, state.seconds + seconds)
        }
        switch kind(duration) {
        case .held: try await hold(id, seconds: seconds, until: end)
        case .passes:
            try await TurnClock().sleep(for: .milliseconds(10))
            let left = end - state.withLock { $0.seconds }
            if left > 0 { advance(by: .seconds(left)) }
        case .endless: try await hold(id, seconds: seconds, until: .infinity)
        case .usual: try await TurnClock().sleep(for: duration)
        }
    }

    private func hold(_ id: Int, seconds: Double, until end: Double) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let result: Result<Void, any Error>? = state.withLock { state in
                    if state.held.removeValue(forKey: id) != nil { return .failure(CancellationError()) }
                    if state.seconds >= end { return .success(()) }
                    state.held[id] = (seconds, end, continuation)
                    return nil
                }
                if let result { continuation.resume(with: result) }
            }
        } onCancel: {
            let waiting = state.withLock { state in
                let waiting = state.held.removeValue(forKey: id)
                if waiting == nil { state.held[id] = (seconds, .infinity, nil) }
                return waiting
            }
            waiting?.continuation?.resume(throwing: CancellationError())
        }
    }
}

extension SessionModel {
    /// A tap on the offer as it is now. The app passes on what its button said.
    func answerUnlockOffer() {
        if let unlockOffer { answerUnlockOffer(unlockOffer) }
    }
}

extension SessionModel {
    /// Login Password from the Paste menu, and yes if it is asked first.
    func pasteLoginPasswordKnowingly() async throws {
        pasteLoginPassword()
        guard uiState.asksBeforeLoginPassword else { return }
        try await Task.sleep(for: .seconds(Self.questionPatience))
        answerLoginPasswordQuestion(types: true)
    }
}

/// Lets what the app has under way get done, before a test looks for what should not have come of it.
func settle() async throws { try await TurnClock().sleep(for: .milliseconds(100)) }

/// As a computer that never answers. The app cancels this once it gives up on the answer. An app that does not
/// would wait on past the end of its test, and hold up the suite, so after far longer the test fails.
func neverAnswer(sourceLocation: SourceLocation = #_sourceLocation) async throws -> Data {
    try await TurnClock().sleep(for: .seconds(20))
    Issue.record("the app never gave up on the answer", sourceLocation: sourceLocation)
    throw TimedOut()
}

/// Real time, counting the sleeps begun on it, so a test can tell that something is waiting.
final class CountingClock: AppClock {
    private let count = Mutex(0)
    var sleeps: Int { count.withLock { $0 } }
    var now: Date { Date() }
    var uptime: Double { ProcessInfo.processInfo.systemUptime }

    func sleep(for duration: Duration) async throws {
        count.withLock { $0 += 1 }
        try await TurnClock().sleep(for: duration)
    }
}

/// Sleeps until cancelled.
struct StuckClock: AppClock {
    var now: Date { Date() }
    var uptime: Double { ProcessInfo.processInfo.systemUptime }
    func sleep(for duration: Duration) async throws { try await Task.sleep(for: .seconds(600)) }
}

/// Sleeps for no time at all.
struct InstantClock: AppClock {
    var now: Date { Date() }
    var uptime: Double { ProcessInfo.processInfo.systemUptime }
    func sleep(for duration: Duration) async throws { await Task.yield() }
}

/// A flick that ends now: the pointer goes on from here by the session's own timer.
@MainActor
func flick(_ model: SessionModel, on surface: SessionModel.TouchSurface = .stage, towards direction: Double = 1) {
    let now = ProcessInfo.processInfo.systemUptime
    func finger(_ phase: TouchSample.Phase, _ step: Int) {
        model.handleTouches([TouchSample(id: 1, phase: phase, location: ViewPoint(x: 150 + direction * 8 * Double(step), y: 100),
                                         timestamp: now + Double(step - 5) * 0.01)], on: surface)
    }
    finger(.began, 0)
    for step in 1...5 { finger(.moved, step) }
    finger(.ended, 5)
}
