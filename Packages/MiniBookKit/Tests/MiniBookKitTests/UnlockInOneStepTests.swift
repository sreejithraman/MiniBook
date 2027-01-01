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

/// Unlock types the password at a lock screen and presses Return, but only where the computer says over SSH,
/// before and after typing, that this user's own lock screen asks for it.
@MainActor
@Suite(.timeLimit(.minutes(10))) struct UnlockInOneStepTests {
    /// Waits between looks take less time than in the app. Those for an answer don't. How long an answer took
    /// is for the test to say, on a busy Mac too.
    private final class HurriedClock: AppClock {
        private let seconds = Mutex(100.0)
        /// Omarchy gets its five seconds for an answer.
        let isPatient = Mutex(false)
        var now: Date { Date() }
        var uptime: Double { seconds.withLock { $0 } }
        func advance(by duration: Duration) { seconds.withLock { $0 += duration / .seconds(1) } }
        func sleep(for duration: Duration) async throws { try await Task.sleep(for: (isPatient.withLock { $0 } ? [1] : [1, 5]).contains(duration / .seconds(1)) ? duration / 40 : duration) }
    }

    /// A Mac or an Omarchy desktop, with what happens as it is asked about its lock screen.
    private final class Computer: Sendable {
        /// In a struct, since a closure is wrapped anew each time it goes in and out of a `Mutex`.
        struct Change { var run: @Sendable () async throws -> Void }

        let mac = ScriptedMac()
        let desktop = ScriptedHyprland(.init(password: "demo"))
        let isOmarchy: Bool
        /// Runs before each answer given once the password was typed.
        let afterTyping = Mutex<Change?>(nil)
        /// Runs once, before the first answer after typing arrives. What this says is from before.
        let whileAnswerIsOnItsWay = Mutex<Change?>(nil)
        /// Runs once, before the next answer arrives.
        let whileNextAnswerIsOnItsWay = Mutex<Change?>(nil)
        let session = Mutex<SimulatedSession?>(nil)
        /// How many answers about its lock screen have been given, the short ones too.
        let answers = Mutex(0)

        private var hasTyped: Bool {
            session.withLock { $0 }?.receivedInput.contains { if case .text = $0 { true } else { false } } == true
        }

        init(isOmarchy: Bool) { self.isOmarchy = isOmarchy }

        func run(_ command: String, input: Data? = nil) async throws -> Data {
            if let input { return desktop.run(command, input: input) }
            let asks = isOmarchy ? command.contains("omarchy-shell lock") : command == MacCommand.console.commandLine
            if asks, hasTyped, let change = afterTyping.withLock({ $0?.run }) { try await change() }
            let answer = isOmarchy ? desktop.run(command) : mac.run(command)
            if asks, let change = whileNextAnswerIsOnItsWay.withLock({ change in defer { change = nil }; return change?.run }) { try await change() }
            if asks, hasTyped, let change = whileAnswerIsOnItsWay.withLock({ change in defer { change = nil }; return change?.run }) { try await change() }
            if asks || command.contains("hyprctl locked") { answers.withLock { $0 += 1 } }
            return answer
        }

        func set(isLocked: Bool) {
            if isOmarchy { desktop.change { $0.isLocked = isLocked } } else { mac.change { $0.isLocked = isLocked } }
        }
    }

    private struct Rig {
        let computer: Computer
        let clock: HurriedClock
        let fixture: Fixture
        let model: SessionModel

        @MainActor func session(_ index: Int = 0) -> SimulatedSession { fixture.backend.sessions[index] }
        @MainActor func typed(in index: Int = 0) -> String {
            session(index).receivedInput.map { if case .text(let text) = $0 { text } else { "" } }.joined()
        }
        @MainActor func returns(in index: Int = 0) -> Int {
            session(index).receivedInput.compactMap(\.key).count { $0.phase == .down && $0.key == .returnOrEnter }
        }
        @MainActor var saved: ComputerConfiguration? { fixture.repository.record(id: fixture.computer.id)?.configuration }
    }

    private func rig(omarchy: Bool = false, tailRemote: Bool = false, displays: SimulationScenario = .highPerformance, protection: SecretProtection = .standard, owner: CountingOwner = CountingOwner(), beforeItIsAsked: (SessionModel, HurriedClock) -> Void = { _, _ in }) async throws -> Rig {
        var scenario = fastScenario(displays)
        scenario.fileTransferCanBrowse = false
        if omarchy { scenario.desktopEnvironment = .hyprland }
        if tailRemote { scenario.account = nil }
        let computer = Computer(isOmarchy: omarchy)
        computer.set(isLocked: true)
        var server = ScriptedSSHConnector.Server()
        server.shell = { try await computer.run($0) }
        server.shellWithInput = { try await computer.run($0, input: $1) }
        var fixture = try Fixture([scenario, scenario], savePassword: false)
        if tailRemote {
            fixture.backend = RecordingBackend([scenario, scenario], id: BackendID.tailRemote)
            fixture.computer = fixture.computer.usingTailRemote(on: "desk.example.ts.net")
        }
        fixture.computer.passwordProtection = protection
        fixture.repository.save(fixture.computer, now: Date())
        if !omarchy { fixture.repository.setKind(.macStudio, id: fixture.computer.id) }
        for key in [SecretKey.remoteDesktopPassword(for: fixture.computer), .lockScreenPassword(for: fixture.computer)] {
            try fixture.secrets.setSecret("demo", for: key, protection: protection)
        }
        fixture.owner = owner.authentication
        fixture.ssh = SSHServices(connector: ScriptedSSHConnector(server), hostKeys: InMemoryKnownHostsStore(), keys: SSHKeyStore(secrets: fixture.secrets))
        let clock = HurriedClock()
        fixture.clock = clock
        let model = try await fixture.connectedModel()
        computer.session.withLock { $0 = fixture.backend.sessions[0] }
        let rig = Rig(computer: computer, clock: clock, fixture: fixture, model: model)
        model.setDeckPage(omarchy ? .workspaces : .apps)
        model.setShowsWindows(true)
        try await waitUntil { model.prompts.pending != nil }
        beforeItIsAsked(model, clock)
        model.prompts.reply(.trustHostKey(remember: true))
        try await waitUntil { (tailRemote || model.unlockOffer?.reason == .lockScreen) && !model.isOpeningWindows }
        return rig
    }

    private func answer(_ rig: Rig) async throws {
        rig.model.answerUnlockOffer()
        try await waitUntil { rig.model.loginPasswordsTyped == 1 && !rig.model.isAnsweringUnlockOffer }
    }

    /// Long enough for the computer to be asked many times.
    private func wait() async throws { try await Task.sleep(for: .milliseconds(500)) }

    @Test(arguments: [false, true]) func returnFollowsOnceAtTheLockScreen(omarchy: Bool) async throws {
        let rig = try await rig(omarchy: omarchy)
        defer { rig.model.disconnect() }
        try await answer(rig)
        #expect(rig.typed() == "demo" && rig.returns() == 1)
        #expect(!rig.model.isReturnAwaited && rig.model.passwordReturn == nil)
        #expect(rig.session().receivedInput.last?.key?.key == .returnOrEnter)
        rig.computer.set(isLocked: false)
        try await waitUntil { !rig.model.isLockedAtItsScreen }
        try await wait()
        #expect(rig.typed() == "demo" && rig.returns() == 1 && rig.model.banner == nil)
    }

    /// Control-Command-Q is reported only as a password field, until the Mac is asked.
    @Test func anOrdinaryLockDuringTheSessionIsTold() async throws {
        let rig = try await rig()
        defer { rig.model.disconnect() }
        rig.computer.set(isLocked: false)
        try await waitUntil { rig.model.unlockOffer == nil }
        rig.computer.set(isLocked: true)
        rig.session().simulateNotice(.remoteSecureInput(true))
        try await waitUntil { rig.model.unlockOffer?.reason == .lockScreen }
        try await answer(rig)
        #expect(rig.typed() == "demo" && rig.returns() == 1)
    }

    @Test func anAppsFieldGetsNoReturn() async throws {
        let rig = try await rig()
        defer { rig.model.disconnect() }
        rig.computer.mac.change { ($0.isLocked, $0.asksForPassword) = (false, true) }
        try await waitUntil { rig.model.unlockOffer == nil }
        rig.session().simulateNotice(.remoteSecureInput(true))
        try await waitUntil { rig.model.unlockOffer?.reason == .passwordField }
        try await answer(rig)
        try await wait()
        #expect(rig.typed() == "demo" && rig.returns() == 0)
        #expect(rig.model.isReturnAwaited && rig.model.ownerCheckOffer == nil)
    }

    /// The Mac is asked when its field gets focus, and that answer may come last.
    @Test func aLateAnswerLeavesTheRequestForReturn() async throws {
        let rig = try await rig(), computer = rig.computer
        defer { rig.model.disconnect() }
        computer.mac.change { ($0.isLocked, $0.asksForPassword) = (false, true) }
        try await waitUntil { rig.model.unlockOffer == nil }
        let isHeld = Mutex(false)
        computer.whileNextAnswerIsOnItsWay.withLock {
            $0 = .init {
                isHeld.withLock { $0 = true }
                while computer.session.withLock({ $0 })?.receivedInput.contains(.text("demo")) != true { try await Task.sleep(for: .milliseconds(5)) }
                try await Task.sleep(for: .milliseconds(50))
                isHeld.withLock { $0 = false }
            }
        }
        rig.session().simulateNotice(.remoteSecureInput(true))
        try await waitUntil { rig.model.unlockOffer?.reason == .passwordField && isHeld.withLock { $0 } }
        try await answer(rig)
        try await waitUntil { !isHeld.withLock { $0 } }
        try await wait()
        #expect(rig.typed() == "demo" && rig.model.isReturnAwaited)
    }

    /// The Mac locks just as the password goes to an app's field: it isn't in the lock screen's.
    @Test func aFieldThatTheMacLocksOverGetsNoReturn() async throws {
        let rig = try await rig()
        defer { rig.model.disconnect() }
        let mac = rig.computer.mac
        mac.change { ($0.isLocked, $0.asksForPassword) = (false, true) }
        try await waitUntil { rig.model.unlockOffer == nil }
        rig.session().simulateNotice(.remoteSecureInput(true))
        try await waitUntil { rig.model.unlockOffer?.reason == .passwordField }
        rig.computer.afterTyping.withLock { $0 = .init { mac.change { $0.isLocked = true } } }
        try await answer(rig)
        try await wait()
        #expect(rig.typed() == "demo" && rig.returns() == 0)
    }

    /// What it answers between typing and Return.
    @Test(arguments: ["unlocked", "another user", "garbled", "failed", "silent"].flatMap { [($0, false), ($0, true)] }
        + [("field", false), ("field closed", false), ("checking", true), ("another desktop", true)])
    func aChangeAfterTypingLeavesReturnToThePerson(_ then: String, omarchy: Bool) async throws {
        let rig = try await rig(omarchy: omarchy), computer = rig.computer
        defer { rig.model.disconnect() }
        computer.afterTyping.withLock {
            $0 = .init {
                switch then {
                case "unlocked": computer.set(isLocked: false)
                case "field": computer.mac.change { ($0.isLocked, $0.asksForPassword) = (false, true) }
                case "field closed": computer.mac.change { $0.asksForPassword = false }
                case "another user":
                    computer.mac.change { $0.user = "someone" }
                    computer.desktop.change { $0.user = "someone" }
                case "garbled": computer.mac.change { $0.user = "" }; computer.desktop.change { $0.user = "" }
                case "checking": computer.desktop.change { $0.isChecking = true }
                case "another desktop": computer.desktop.change { $0.viewers = 0 }
                case "silent": try await Task.sleep(for: .seconds(600))
                default: throw TransportError.unsupported(detail: "")
                }
            }
        }
        try await answer(rig)
        #expect(rig.typed() == "demo" && rig.returns() == 0)
        // Return would go to something else.
        if ["unlocked", "field"].contains(then) { #expect(!rig.model.isReturnAwaited) }
        if ["field closed", "checking", "another user"].contains(then) { #expect(rig.model.passwordReturn == nil) }
        if ["failed", "silent", "field closed", "checking"].contains(then) { #expect(rig.model.isReturnAwaited) }
        try await wait()
        #expect(rig.typed() == "demo" && rig.returns() == 0, "nor later")
    }

    /// What it says by itself while it is asked is newer than its answer.
    @Test(arguments: [false, true]) func aNoticeAfterTypingLeavesReturnToThePerson(waits: Bool) async throws {
        let rig = try await rig(), session = rig.session()
        defer { rig.model.disconnect() }
        let model = rig.model, arrived = try #require(model.arrivedEvents), before = model.secureInputNotices
        try await waitUntil { arrived.count == 0 }
        model.leavesEventsWaiting = waits
        rig.computer.afterTyping.withLock {
            $0 = .init {
                session.simulateNotice(.remoteSecureInput(false))
                // Collected, and handled unless it is to wait.
                while await waits ? arrived.count == 0 : model.secureInputNotices == before { try await Task.sleep(for: .milliseconds(5)) }
            }
        }
        try await answer(rig)
        #expect(rig.typed() == "demo" && rig.returns() == 0)
    }

    @Test(arguments: ["keyboard", "scroll", "display", "control", "none"])
    func returnAfterAnAnswerFromTheMac(_ change: String) async throws {
        let rig = try await rig(), clock = rig.clock, model = rig.model
        defer { model.disconnect() }
        let session = rig.session()
        rig.computer.whileAnswerIsOnItsWay.withLock {
            $0 = .init {
                await MainActor.run {
                    clock.advance(by: .seconds(1))
                    switch change {
                    case "display", "control":
                        session.simulateTakingInput(false, byChangingControl: change == "control")
                        session.simulateTakingInput(true, byChangingControl: change == "control")
                    case "keyboard": model.setInputPanel(.systemKeyboard); model.setInputPanel(.trackpad)
                    case "scroll": model.pointerScrolled(by: ViewVector(dx: 0, dy: -10), at: ViewPoint(x: 100, y: 100), phase: .none)
                    default: break
                    }
                }
            }
        }
        try await answer(rig)
        #expect(rig.returns() == 0 && (model.passwordReturn != nil) == (change == "none"))
    }

    @Test(arguments: ["app", "field"])
    func returnBelongsToTheMacsField(_ change: String) async throws {
        let rig = try await rig(), model = rig.model, mac = rig.computer.mac
        defer { model.disconnect() }
        mac.change { ($0.isLocked, $0.asksForPassword) = (false, true) }
        try await waitUntil { model.unlockOffer == nil }
        rig.session().simulateNotice(.remoteSecureInput(true))
        try await waitUntil { model.unlockOffer?.reason == .passwordField }
        model.macDesk.beginWatching()
        defer { model.macDesk.endWatching() }
        try await waitUntil { model.macDesk.state?.frontApp == "com.apple.Safari" }
        _ = await model.macDesk.console(for: "demo")
        model.typePassword("example")
        let button = try #require(model.passwordReturn)
        if change == "app" {
            mac.change { $0.front = "com.apple.mail" }
            _ = await model.macDesk.look()
            try await waitUntil { model.macDesk.state?.frontApp == "com.apple.mail" }
        } else {
            mac.change { $0.fieldOwner += 1 }
            _ = await model.macDesk.console(for: "demo")
        }
        #expect(model.uiState.passwordReturn == nil)
        rig.clock.advance(by: .seconds(1))
        model.pressPasswordReturn(button)
        #expect(model.passwordReturn == nil && rig.returns() == 0)
    }

    /// Somebody at the computer may have unlocked it since.
    @Test(arguments: [(400, 1), (600, 0)], [false, true]) func anAnswerThatTookLongLeavesReturnToThePerson(_ answer: (milliseconds: Int, returns: Int), omarchy: Bool) async throws {
        let rig = try await rig(omarchy: omarchy), clock = rig.clock
        defer { rig.model.disconnect() }
        rig.computer.whileAnswerIsOnItsWay.withLock { $0 = .init { clock.advance(by: .milliseconds(answer.milliseconds)) } }
        try await self.answer(rig)
        #expect(rig.typed() == "demo" && rig.returns() == answer.returns && rig.model.isReturnAwaited == (answer.returns == 0))
        try await wait()
        #expect(rig.returns() == answer.returns, "nor later")
    }

    /// It is asked all the time, and one answer may overtake another.
    @Test(arguments: ["unlocked", "another user", "garbled"], [false, true]) func aNewerAnswerLeavesReturnToThePerson(_ then: String, omarchy: Bool) async throws {
        let rig = try await rig(omarchy: omarchy), computer = rig.computer
        defer { rig.model.disconnect() }
        let isAsked = Mutex(false), goesOn = Mutex(false)
        rig.clock.isPatient.withLock { $0 = true }
        computer.whileAnswerIsOnItsWay.withLock {
            $0 = .init {
                isAsked.withLock { $0 = true }
                while !goesOn.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }
            }
        }
        rig.model.answerUnlockOffer()
        try await waitUntil { isAsked.withLock { $0 } }
        let polls = computer.answers.withLock { $0 }
        switch then {
        case "unlocked": computer.set(isLocked: false)
        case "another user": computer.mac.change { $0.user = "someone" }; computer.desktop.change { $0.user = "someone" }
        default: computer.mac.change { $0.user = "" }; computer.desktop.change { $0.user = "" }
        }
        try await waitUntil { computer.answers.withLock { $0 } > polls }
        try await settle()
        goesOn.withLock { $0 = true }
        try await waitUntil { rig.model.loginPasswordsTyped == 1 && !rig.model.isAnsweringUnlockOffer }
        #expect(rig.typed() == "demo" && rig.returns() == 0)
        // Return would go to something else.
        if then == "unlocked" { #expect(!rig.model.isReturnAwaited) }
    }

    /// Mac Password isn't Unlock. That is offered next.
    @Test func aMacFoundLockedWhenMacPasswordIsTappedOffersUnlock() async throws {
        let rig = try await rig()
        defer { rig.model.disconnect() }
        let mac = rig.computer.mac
        mac.change { ($0.isLocked, $0.asksForPassword) = (false, true) }
        try await waitUntil { rig.model.unlockOffer == nil }
        rig.session().simulateNotice(.remoteSecureInput(true))
        try await waitUntil { rig.model.unlockOffer?.reason == .passwordField }
        mac.change { $0.isLocked = true }
        #expect(rig.model.unlockOffer?.reason == .passwordField, "it hasn't said so yet")
        rig.model.answerUnlockOffer()
        try await waitUntil { rig.model.unlockOffer?.reason == .lockScreen }
        #expect(rig.typed().isEmpty && rig.returns() == 0 && rig.model.banner?.title == "Password Not Typed")
        try await answer(rig)
        #expect(rig.typed() == "demo" && rig.returns() == 1)
    }

    /// Nobody means it for the lock screen, where it would make the password another one.
    @Test(arguments: [false, true]) func anUnfinishedWordIsNotSentWithThePassword(omarchy: Bool) async throws {
        let rig = try await rig(omarchy: omarchy)
        defer { rig.model.disconnect() }
        var marked = "x"
        rig.model.takeMarkedText = { defer { marked = "" }; return marked }
        try await answer(rig)
        #expect(rig.typed() == "demo" && rig.returns() == 1 && marked.isEmpty)
    }

    /// A copy from another device, which can take seconds. Ends when it is told to, or when it is cancelled.
    private func slowCopy() -> (read: DeviceClipboardRead, arrive: () -> Void) {
        let (answers, answer) = AsyncStream<DeviceClipboardRead>.makeStream()
        return (.waiting(Task {
            for await answer in answers { return answer }
            return .failed
        }), { answer.yield(.text("slow", changeCount: nil)) })
    }

    private func hasPasted(_ rig: Rig) -> Bool {
        rig.typed().contains("slow") || rig.typed().contains("after") || rig.session().receivedInput.contains { $0.key?.key == .v }
    }

    /// It would make the password another one, or arrive after it.
    @Test(arguments: ["at once", "once it is unlocked"], [false, true]) func aPasteStillOnItsWayAtTheTapNeverArrives(_ when: String, omarchy: Bool) async throws {
        let rig = try await rig(omarchy: omarchy), copy = slowCopy()
        defer { rig.model.disconnect() }
        rig.model.paste { copy.read }
        rig.model.insertText("after")
        try await settle()
        #expect(rig.session().receivedInput.isEmpty)
        rig.model.answerUnlockOffer()
        #expect(rig.model.banner?.title == "Input Interrupted")
        if when == "at once" { copy.arrive() }
        try await waitUntil { rig.model.loginPasswordsTyped == 1 && !rig.model.isAnsweringUnlockOffer }
        #expect(rig.typed() == "demo" && rig.returns() == 1 && !hasPasted(rig))
        rig.computer.set(isLocked: false)
        try await waitUntil { !rig.model.isLockedAtItsScreen }
        copy.arrive()
        try await wait()
        #expect(rig.typed() == "demo" && rig.returns() == 1 && !hasPasted(rig))
    }

    /// The person does something else, and Unlock is called off.
    @Test(arguments: [false, true]) func aPasteBegunAfterTheTapCallsItOff(omarchy: Bool) async throws {
        let rig = try await rig(omarchy: omarchy), copy = slowCopy()
        defer { rig.model.disconnect() }
        rig.model.answerUnlockOffer()
        rig.model.paste { copy.read }
        try await waitUntil { !rig.model.isAnsweringUnlockOffer }
        try await wait()
        #expect(rig.typed().isEmpty && rig.returns() == 0)
        copy.arrive()
        try await waitUntil { hasPasted(rig) }
        try await wait()
        #expect(!rig.typed().contains("demo") && rig.returns() == 0)
    }

    /// Meant for what was in front before.
    @Test(arguments: [false, true]) func aPasteOnItsWayAsTheComputerLocksIsNotForTheLockScreen(omarchy: Bool) async throws {
        let rig = try await rig(omarchy: omarchy), copy = slowCopy()
        defer { rig.model.disconnect() }
        rig.computer.set(isLocked: false)
        try await waitUntil { !rig.model.isLockedAtItsScreen && rig.model.unlockOffer == nil }
        rig.model.paste { copy.read }
        rig.computer.set(isLocked: true)
        if !omarchy { rig.session().simulateNotice(.remoteScreenLocked(true)) }
        try await waitUntil { rig.model.unlockOffer?.reason == .lockScreen }
        copy.arrive()
        try await wait()
        #expect(rig.typed().isEmpty && !hasPasted(rig))
        try await answer(rig)
        #expect(rig.typed() == "demo" && rig.returns() == 1 && !hasPasted(rig))
    }

    /// A word begun after the tap is something typed in between.
    @Test func aWordBegunAfterTheTapLeavesReturnToThePerson() async throws {
        let rig = try await rig()
        defer { rig.model.disconnect() }
        var marked = ""
        rig.model.takeMarkedText = { defer { marked = "" }; return marked }
        rig.model.answerUnlockOffer()
        marked = "x"
        try await waitUntil { rig.model.loginPasswordsTyped == 1 && !rig.model.isAnsweringUnlockOffer }
        #expect(rig.typed() == "demo" && rig.returns() == 0 && rig.model.isReturnAwaited)
    }

    /// Another account can have this user's short name for its full name.
    @Test func anAccountKnownOnlyByItsFullNameGetsNoReturn() async throws {
        let rig = try await rig()
        defer { rig.model.disconnect() }
        rig.computer.mac.change { ($0.user, $0.fullName) = ("someone", "Demo") }
        try await answer(rig)
        try await wait()
        #expect(rig.typed() == "demo" && rig.returns() == 0 && rig.model.isReturnAwaited)
    }

    /// Neither tells whether another password is being checked.
    @Test(arguments: ["fingerprint reader", "finger and password", "no shell"]) func anOmarchyThatCannotTellOfAnotherPasswordGetsNoReturn(_ why: String) async throws {
        let rig = try await rig(omarchy: true)
        defer { rig.model.disconnect() }
        rig.computer.desktop.change {
            $0.hasFingerprintReader = why != "no shell"
            $0.isChecking = why == "finger and password"
            $0.hasShell = why != "no shell"
        }
        try await answer(rig)
        try await wait()
        #expect(rig.typed() == "demo" && rig.returns() == 0 && rig.model.isReturnAwaited)
    }

    @Test(arguments: [false, true]) func anotherDisplayAfterTypingLeavesReturnToThePerson(omarchy: Bool) async throws {
        let rig = try await rig(omarchy: omarchy, displays: .twoDisplays), model = rig.model
        defer { model.disconnect() }
        let isAsked = Mutex(false), goesOn = Mutex(false)
        rig.computer.afterTyping.withLock {
            $0 = .init {
                isAsked.withLock { $0 = true }
                while !goesOn.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }
            }
        }
        model.answerUnlockOffer()
        try await waitUntil { isAsked.withLock { $0 } }
        let other = try #require(model.layout.displays.first { $0.id != model.selectedDisplay?.id })
        model.selectDisplay(other.id)
        goesOn.withLock { $0 = true }
        try await waitUntil { model.loginPasswordsTyped == 1 && !model.isAnsweringUnlockOffer }
        try await waitUntil { model.acceptsInput }
        try await wait()
        #expect(rig.typed() == "demo" && rig.returns() == 0)
    }

    /// TailRemote has no login of its own, and what is asked over SSH is about another viewer's connection. Not
    /// with a password left at its address either.
    @Test(arguments: [false, true]) func tailRemoteNeverOffersOrTypesAPassword(omarchy: Bool) async throws {
        let rig = try await rig(omarchy: omarchy, tailRemote: true), model = rig.model
        defer { model.disconnect() }
        #expect(model.computer.backendID == BackendID.tailRemote && model.showsWindows && model.acceptsInput)
        for notice in [nil, SessionNotice.remoteScreenLocked(true), .remoteSecureInput(true)] {
            if let notice { rig.session().simulateNotice(notice) }
            try await wait()
            #expect(model.unlockOffer == nil && !model.hasLoginPassword)
            model.answerUnlockOffer()
            model.pasteLoginPassword()
            try await wait()
            #expect(rig.typed().isEmpty && rig.returns() == 0 && model.prompts.pending == nil && !model.isReturnAwaited)
        }
    }

    /// Two windows, each with its own computer. A tap in one is none in the other.
    @Test(arguments: [false, true]) func twoSessionsEachNeedTheirOwnTap(omarchy: Bool) async throws {
        let first = try await rig(), second = try await rig(omarchy: omarchy)
        defer { first.model.disconnect(); second.model.disconnect() }
        try await answer(first)
        try await wait()
        #expect(first.typed() == "demo" && first.returns() == 1)
        #expect(second.typed().isEmpty && second.returns() == 0 && second.model.unlockOffer?.reason == .lockScreen)
        try await answer(second)
        try await wait()
        #expect(first.typed() == "demo" && first.returns() == 1 && second.typed() == "demo" && second.returns() == 1)
    }

    /// Both at once, and one of them is unlocked by somebody else.
    @Test func twoSessionsAtOnceDoNotAnswerForEachOther() async throws {
        let first = try await rig(), second = try await rig()
        defer { first.model.disconnect(); second.model.disconnect() }
        let computer = second.computer
        computer.afterTyping.withLock { $0 = .init { computer.set(isLocked: false) } }
        first.model.answerUnlockOffer()
        second.model.answerUnlockOffer()
        for rig in [first, second] { try await waitUntil { rig.model.loginPasswordsTyped == 1 && !rig.model.isAnsweringUnlockOffer } }
        #expect(first.typed() == "demo" && first.returns() == 1)
        #expect(second.typed() == "demo" && second.returns() == 0)
    }

    /// Screen Sharing says that it is locked, but not for whom.
    @Test(arguments: [SessionNotice.remoteScreenLocked(true), .remoteSecureInput(true)])
    func withoutSSHReturnIsLeftToThePerson(notice: SessionNotice) async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        session.simulateNotice(notice)
        try await waitUntil { model.unlockOffer != nil }
        model.answerUnlockOffer()
        try await waitUntil { model.loginPasswordsTyped == 1 }
        try await settle()
        #expect(!session.receivedInput.compactMap(\.key).contains { $0.key == .returnOrEnter })
        #expect(model.isReturnAwaited)
    }

    @Test(arguments: ["types", "presses a key", "holds a modifier", "clicks", "leaves", "pastes", "pastes slowly"], [false, true])
    func whatThePersonDoesAfterTypingLeavesReturnToThem(_ what: String, omarchy: Bool) async throws {
        let rig = try await rig(omarchy: omarchy), model = rig.model
        defer { model.disconnect() }
        let isAsked = Mutex(false), goesOn = Mutex(false)
        rig.computer.afterTyping.withLock {
            $0 = .init {
                isAsked.withLock { $0 = true }
                while !goesOn.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }
            }
        }
        model.answerUnlockOffer()
        try await waitUntil { isAsked.withLock { $0 } }
        #expect(rig.typed() == "demo" && model.unlockOffer == nil && !model.isReturnAwaited)
        switch what {
        case "types": model.insertText("x")
        case "presses a key": model.pressKey(.a)
        case "holds a modifier": model.keyDown(.leftShift, source: .hardware)
        case "clicks": for samples in tap(at: ViewPoint(x: 300, y: 200)) { model.handleTouches(samples, on: .stage) }
        case "leaves": model.sceneDidEnterBackground()
        case "pastes slowly": model.paste { slowCopy().read }
        default: model.paste("x", changeCount: nil)
        }
        goesOn.withLock { $0 = true }
        try await waitUntil { model.loginPasswordsTyped == 1 && !model.isAnsweringUnlockOffer }
        try await wait()
        #expect(rig.returns() == 0 && rig.typed().components(separatedBy: "demo").count == 2)
    }

    /// The field has "x" in it, and the password would go behind that.
    @Test func whatWasTypedAtAMacBeforeTheTapLeavesReturnToThePerson() async throws {
        let rig = try await rig()
        defer { rig.model.disconnect() }
        rig.model.insertText("x")
        try await answer(rig)
        #expect(rig.typed() == "xdemo" && rig.returns() == 0 && rig.model.isReturnAwaited)
    }

    /// A Mac that was locked already doesn't say so by itself, and the question may take long.
    @Test(arguments: ["types", "pastes", "types and presses Return", "presses an arrow"]) func whatWasSentBeforeTheMacWasAskedMayBeInItsField(_ what: String) async throws {
        let rig = try await rig { model, clock in
            switch what {
            case "types": model.insertText("x")
            case "pastes": model.pressKey(.v)
            case "types and presses Return": model.insertText("x"); model.pressKey(.returnOrEnter)
            default: model.pressKey(.leftArrow)
            }
            clock.advance(by: .seconds(60))
        }
        defer { rig.model.disconnect() }
        let before = rig.returns(), isEmpty = !["types", "pastes"].contains(what)
        try await answer(rig)
        #expect(rig.typed().hasSuffix("demo") && rig.returns() == before + (isEmpty ? 1 : 0) && rig.model.isReturnAwaited == !isEmpty)
    }

    /// Its word comes some tenths of a second after it has locked. What went to an app long before is not in its field.
    @Test(arguments: [(500, 0), (1500, 1)], [SessionNotice.remoteScreenLocked(true), .remoteSecureInput(true)])
    func whatWasTypedAsTheMacLockedMayBeInItsField(_ typed: (milliseconds: Int, returns: Int), notice: SessionNotice) async throws {
        let rig = try await rig()
        defer { rig.model.disconnect() }
        rig.computer.set(isLocked: false)
        try await waitUntil { rig.model.unlockOffer == nil && !rig.model.isLockedAtItsScreen }
        rig.model.insertText("x")
        rig.clock.advance(by: .milliseconds(typed.milliseconds))
        rig.computer.set(isLocked: true)
        rig.session().simulateNotice(notice)
        try await waitUntil { rig.model.unlockOffer != nil }
        // The answer may take longer.
        rig.clock.advance(by: .seconds(2))
        try await waitUntil { rig.model.unlockOffer?.reason == .lockScreen }
        // As a Mac locks, its field loses focus for a moment.
        if notice == .remoteScreenLocked(true) {
            rig.session().simulateNotice(.remoteSecureInput(true))
            try await settle()
        }
        try await answer(rig)
        #expect(rig.typed() == "xdemo" && rig.returns() == typed.returns && rig.model.isReturnAwaited == (typed.returns == 0))
    }

    /// The button changes under the finger. What it said when it was touched is what the person meant.
    @Test func aTapOnAnOfferThatHasChangedDoesNothing() async throws {
        let rig = try await rig(), model = rig.model
        defer { model.disconnect() }
        var shown = try #require(model.unlockOffer)
        shown.reason = .passwordField
        model.answerUnlockOffer(shown)
        try await wait()
        #expect(rig.typed().isEmpty && rig.returns() == 0 && model.unlockOffer?.reason == .lockScreen, "Mac Password is not Unlock")
        rig.computer.mac.change { ($0.isLocked, $0.asksForPassword) = (false, true) }
        try await waitUntil { model.unlockOffer == nil }
        rig.session().simulateNotice(.remoteSecureInput(true))
        try await waitUntil { model.unlockOffer?.reason == .passwordField }
        shown = try #require(model.unlockOffer)
        shown.reason = .lockScreen
        model.answerUnlockOffer(shown)
        try await wait()
        #expect(rig.typed().isEmpty && rig.returns() == 0 && model.unlockOffer?.reason == .passwordField, "Unlock is not for an app")
    }

    /// The computer was asked before the wait for the copy, and may be unlocked by the time it is there.
    @Test(arguments: [false, true]) func theMenusLoginPasswordNeverWaitsBehindAPaste(omarchy: Bool) async throws {
        let rig = try await rig(omarchy: omarchy), copy = slowCopy(), computer = rig.computer
        defer { rig.model.disconnect() }
        rig.model.paste { copy.read }
        rig.model.pasteLoginPassword()
        try await waitUntil { !rig.model.isAnsweringUnlockOffer }
        try await wait()
        // At the lock screen the paste goes, as with Unlock.
        #expect(rig.typed() == "demo" && rig.returns() == 0 && !hasPasted(rig))
        computer.set(isLocked: false)
        copy.arrive()
        try await wait()
        #expect(rig.typed() == "demo" && !hasPasted(rig))
    }

    /// In an app both may be wanted. The paste goes on, and the password is asked for again.
    @Test(arguments: [false, true]) func aPasswordForAnAppIsRefusedWhileAPasteIsOnItsWay(fromTheMenu: Bool) async throws {
        let rig = try await rig(), copy = slowCopy(), model = rig.model
        defer { model.disconnect() }
        rig.computer.mac.change { ($0.isLocked, $0.asksForPassword) = (false, true) }
        try await waitUntil { model.unlockOffer == nil }
        rig.session().simulateNotice(.remoteSecureInput(true))
        try await waitUntil { model.unlockOffer?.reason == .passwordField }
        model.paste { copy.read }
        if fromTheMenu { model.pasteLoginPassword() } else { model.answerUnlockOffer() }
        #expect(model.banner?.title == "Waiting for Text" && !model.isAnsweringUnlockOffer)
        copy.arrive()
        try await waitUntil { hasPasted(rig) }
        try await wait()
        #expect(!rig.typed().contains("demo") && rig.returns() == 0 && model.unlockOffer?.reason == .passwordField)
    }

    @Test(arguments: [false, true]) func theMenusLoginPasswordGetsNoReturn(omarchy: Bool) async throws {
        let rig = try await rig(omarchy: omarchy)
        defer { rig.model.disconnect() }
        rig.model.pasteLoginPassword()
        try await waitUntil { rig.model.loginPasswordsTyped == 1 }
        try await wait()
        #expect(rig.returns() == 0 && rig.model.isReturnAwaited)
    }

    /// It stays locked: said once, and nothing is typed again, on this connection or the next.
    @Test(arguments: [false, true]) func aWrongPasswordIsSentOnce(omarchy: Bool) async throws {
        let rig = try await rig(omarchy: omarchy), model = rig.model
        defer { model.disconnect() }
        try await answer(rig)
        try await waitUntil { model.banner?.title == "Still Locked" }
        try await wait()
        #expect(rig.typed() == "demo" && rig.returns() == 1 && model.ownerCheckOffer == nil)
        rig.session().simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { rig.fixture.backend.sessions.count == 2 && model.unlockOffer?.reason == .lockScreen }
        try await wait()
        #expect(rig.typed(in: 1).isEmpty && rig.returns(in: 1) == 0, "offered, not typed")
    }

    @Test func theNoticeGoesOnceItIsUnlocked() async throws {
        let rig = try await rig()
        defer { rig.model.disconnect() }
        try await answer(rig)
        try await waitUntil { rig.model.banner != nil }
        rig.computer.set(isLocked: false)
        try await waitUntil { rig.model.banner == nil }
        #expect(rig.model.ownerCheckOffer == nil, "it wasn't this password")
    }

    @Test func aConnectionLostBeforeReturnSendsNoneAfterIt() async throws {
        let rig = try await rig(), session = rig.session()
        defer { rig.model.disconnect() }
        rig.computer.afterTyping.withLock {
            $0 = .init {
                session.simulateDisconnect(.connectionLost(detail: ""))
                try await Task.sleep(for: .milliseconds(100))
            }
        }
        rig.model.answerUnlockOffer()
        try await waitUntil { rig.fixture.backend.sessions.count == 2 && rig.model.unlockOffer != nil }
        try await wait()
        #expect(rig.returns() == 0 && rig.returns(in: 1) == 0 && rig.typed(in: 1).isEmpty)
        // The first password is still in the field.
        rig.model.answerUnlockOffer()
        try await waitUntil { rig.typed(in: 1) == "demo" && !rig.model.isAnsweringUnlockOffer }
        #expect(rig.returns(in: 1) == 0 && rig.model.isReturnAwaited)
    }

    // MARK: Require Face ID

    private func unlock(_ rig: Rig) async throws {
        rig.model.answerUnlockOffer()
        try await waitUntil { rig.returns() == 1 && !rig.model.isAnsweringUnlockOffer }
        rig.computer.set(isLocked: false)
        try await waitUntil { rig.model.unlockOffer == nil && !rig.model.isLockedAtItsScreen }
    }

    @Test(arguments: [false, true], [false, true]) func theOwnerCheckIsOfferedOnceItWorked(isAccepted: Bool, omarchy: Bool) async throws {
        let owner = CountingOwner(check: .touchID), rig = try await rig(omarchy: omarchy, owner: owner), model = rig.model
        defer { model.disconnect() }
        #expect(model.ownerCheckOffer == nil)
        try await unlock(rig)
        try await waitUntil { model.ownerCheckOffer == .touchID }
        #expect(model.acceptsInput && rig.saved?.passwordProtection.requiresUserPresence == false)
        model.answerOwnerCheckOffer(isAccepted: isAccepted)
        #expect(model.ownerCheckOffer == nil)
        if isAccepted { try await waitUntil { model.banner?.title == "Require Touch ID Is On" } }
        #expect(rig.saved?.passwordProtection.requiresUserPresence == isAccepted)
        let key = omarchy ? SecretKey.lockScreenPassword(for: rig.fixture.computer) : .remoteDesktopPassword(for: rig.fixture.computer)
        #expect(rig.fixture.secrets.requiresOwner(for: key) == isAccepted)
        // Not another time.
        rig.computer.set(isLocked: true)
        if !omarchy { rig.session().simulateNotice(.remoteSecureInput(true)) }
        try await waitUntil { model.unlockOffer?.reason == .lockScreen }
        #expect(model.unlockOffer?.ownerCheck == (isAccepted ? .touchID : nil))
        model.answerUnlockOffer()
        try await waitUntil { rig.returns() == 2 }
        rig.computer.set(isLocked: false)
        try await waitUntil { !model.isLockedAtItsScreen }
        try await wait()
        #expect(model.ownerCheckOffer == nil)
    }

    /// Another window deletes the computer while it is asked.
    @Test func aComputerDeletedMeanwhileIsNotSavedAgain() async throws {
        let rig = try await rig()
        defer { rig.model.disconnect() }
        try await unlock(rig)
        try await waitUntil { rig.model.ownerCheckOffer != nil }
        rig.fixture.repository.delete(id: rig.fixture.computer.id)
        rig.model.answerOwnerCheckOffer(isAccepted: true)
        try await wait()
        #expect(rig.saved == nil && rig.model.ownerCheckOffer == nil && rig.model.banner == nil)
    }

    @Test(arguments: ["required already", "no passcode", "deleted"]) func itIsNotOfferedWhereItMakesNoSense(_ why: String) async throws {
        let owner = CountingOwner(check: why == "no passcode" ? .unavailable : .faceID)
        let rig = try await rig(protection: SecretProtection(requiresUserPresence: why == "required already"), owner: owner)
        defer { rig.model.disconnect() }
        if why == "deleted" { rig.fixture.repository.delete(id: rig.fixture.computer.id) }
        try await unlock(rig)
        try await wait()
        #expect(rig.model.ownerCheckOffer == nil)
    }

    /// Without SSH the person presses Return, and Screen Sharing says that it is unlocked.
    @Test func itIsOfferedAfterAReturnByHandToo() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        session.simulateNotice(.remoteScreenLocked(true))
        try await waitUntil { model.unlockOffer != nil }
        model.answerUnlockOffer()
        try await waitUntil { model.isReturnAwaited }
        model.pressKey(.returnOrEnter)
        session.simulateNotice(.remoteScreenLocked(false))
        try await waitUntil { model.ownerCheckOffer == .faceID }
    }
}
