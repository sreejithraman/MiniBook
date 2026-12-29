// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import AVFAudio
import Foundation
import RemoteDesktopCore
import RemoteDesktopInteraction
import Synchronization
import Testing
@testable import MiniBookKit

/// An engine the test speaks into, one event at a time.
final class ManualDictation: DictationEngine {
    private struct State {
        var runs: [AsyncThrowingStream<DictationEvent, any Error>.Continuation] = []
        var finishes = 0
    }

    private let state = Mutex(State())

    var runs: Int { state.withLock { $0.runs.count } }
    var finishes: Int { state.withLock { $0.finishes } }

    func start() -> DictationRun {
        let (events, continuation) = AsyncThrowingStream<DictationEvent, any Error>.makeStream()
        state.withLock { $0.runs.append(continuation) }
        return DictationRun(events: events) { [weak self] in
            self?.state.withLock { $0.finishes += 1 }
        }
    }

    /// Speaks into the latest run, or the run `index`.
    func send(_ event: DictationEvent, run index: Int? = nil) {
        state.withLock { state in
            _ = state.runs[index ?? state.runs.count - 1].yield(event)
        }
    }

    func end(throwing failure: DictationFailure? = nil, run index: Int? = nil) {
        state.withLock { state in
            let run = state.runs[index ?? state.runs.count - 1]
            if let failure { run.finish(throwing: failure) } else { run.finish() }
        }
    }
}

private func heard(_ text: String, final isFinal: Bool = true, _ start: Double, _ end: Double) -> DictationEvent {
    .segment(DictationSegment(text, isFinal: isFinal, start: start, end: end))
}

@Suite struct DictationTranscriptTests {
    @Test func eachFinalPhraseIsTypedOnceAndGuessesAreOnlyShown() {
        var transcript = DictationTranscript()
        #expect(transcript.receive(DictationSegment("Meet me", isFinal: false, start: 0, end: 0.6)) == nil)
        #expect(transcript.pending == "Meet me")
        #expect(transcript.receive(DictationSegment("Meet me at the café", isFinal: true, start: 0, end: 1.4)) == "Meet me at the café")
        #expect(transcript.pending.isEmpty)
        // The recogniser repeats a settled result, or settles audio already typed.
        #expect(transcript.receive(DictationSegment("Meet me at the café", isFinal: true, start: 0, end: 1.4)) == nil)
        #expect(transcript.receive(DictationSegment("café", isFinal: true, start: 1, end: 1.2)) == nil)
        // A late guess about settled audio is not shown as still to come.
        #expect(transcript.receive(DictationSegment("the cafe", isFinal: false, start: 1, end: 1.3)) == nil)
        #expect(transcript.pending.isEmpty)
        #expect(transcript.receive(DictationSegment("at noon", isFinal: true, start: 1.4, end: 2.2)) == " at noon")
        #expect(transcript.receive(DictationSegment(".", isFinal: true, start: 2.2, end: 2.3)) == ".")
        #expect(transcript.typed == "Meet me at the café at noon.")
        // Punctuation settled on its own, with no length, at the end of the last phrase.
        #expect(transcript.receive(DictationSegment("!", isFinal: true, start: 2.3, end: 2.3)) == "!")
        #expect(transcript.typed == "Meet me at the café at noon.!")
    }

    /// What dictation asks of the microphone: the remote computer's sound from the speaker is taken
    /// out of what it hears, and turned down as little as voice processing allows. Whether iOS
    /// honours it on a route is a device check.
    @Test func dictationAsksForEchoCancellationWithTheLeastDucking() {
        #expect(DictationInput.dictation.cancelsEcho)
        #expect(DictationInput.dictation.otherAudioDucking == .min)
    }

    @Test func lineBreaksAndTabsBecomeSpacesSoNothingIsSubmitted() {
        var transcript = DictationTranscript()
        #expect(transcript.receive(DictationSegment("  first line\nsecond\r\nline\tend  ", isFinal: true, start: 0, end: 1)) == "first line second line end")
        #expect(transcript.receive(DictationSegment("\n", isFinal: true, start: 1, end: 2)) == nil)
        #expect(transcript.receive(DictationSegment("  ", isFinal: true, start: 2, end: 3)) == nil)
        let hasLineBreak = transcript.typed.contains(where: \.isNewline)
        #expect(!hasLineBreak)
    }
}

@MainActor
@Suite struct SessionDictationTests {
    @Test func finalPhrasesAreTypedAtTheCursorOnce() async throws {
        let engine = ManualDictation()
        var fixture = try Fixture()
        fixture.dictation = engine
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        #expect(model.offersDictation && model.canStartDictation)
        model.startDictation()
        #expect(model.dictation?.phase == .starting)
        #expect(session.receivedInput.last == .releaseAll)
        engine.send(.listening)
        try await waitUntil { model.dictation?.phase == .listening }
        engine.send(heard("Meet me", final: false, 0, 0.6))
        try await waitUntil { model.dictation?.heard == "Meet me" }
        #expect(model.inputTally.typed.isEmpty)
        engine.send(heard("Meet me at the café", 0, 1.4))
        engine.send(heard("Meet me at the café", 0, 1.4))
        engine.send(heard("at noon.", 1.4, 2.6))
        try await waitUntil { model.dictation?.transcript.typed == "Meet me at the café at noon." }
        #expect(model.inputTally.typed == "Meet me at the café at noon.")
        #expect(session.receivedInput.filter { if case .text = $0 { true } else { false } } == [.text("Meet me at the café"), .text(" at noon.")])
    }

    /// ⌘ comes up for the words, so the switch is over. The Mac still switches if its switcher wasn't up yet.
    @Test func aPhraseDuringAnAppSwitchEndsItWithoutSwitching() async throws {
        let engine = ManualDictation()
        var fixture = try Fixture()
        fixture.dictation = engine
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        model.startDictation()
        engine.send(.listening)
        try await waitUntil { model.dictation?.phase == .listening }
        model.beginAppSwitch()
        engine.send(heard("Hello", 0, 0.6))
        try await waitUntil { model.inputTally.typed == "Hello" }
        #expect(model.appSwitchOffset == nil && !model.hasHeldKeys)
        model.moveAppSwitch(to: 2)
        model.finishAppSwitch()
        let input = fixture.backend.sessions[0].receivedInput
        #expect(input.last == .text("Hello"))
        let tabs = input.compactMap(\.key).filter { $0.key == .tab && $0.phase == .down }
        #expect(tabs.count == 1 && tabs.allSatisfy { $0.modifiers.hasCommand })
    }

    @Test func dictationNeverPressesReturnOrTab() async throws {
        let engine = ManualDictation()
        var fixture = try Fixture()
        fixture.dictation = engine
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        model.startDictation()
        engine.send(.listening)
        engine.send(heard("ls -la\n", 0, 1))
        engine.send(heard("\tnew paragraph\r\n", 1, 2))
        try await waitUntil { model.inputTally.typed == "ls -la new paragraph" }
        let keys = session.receivedInput.compactMap(\.key).map(\.key)
        #expect(!keys.contains(.returnOrEnter) && !keys.contains(.tab))
    }

    @Test func nothingIsTypedAfterTheSessionDrops() async throws {
        let engine = ManualDictation()
        var fixture = try Fixture()
        fixture.dictation = engine
        let model = try await fixture.connectedModel()
        model.startDictation()
        engine.send(.listening)
        engine.send(heard("before", 0, 1))
        try await waitUntil { model.inputTally.typed == "before" }
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { model.dictation == nil }
        // Late words from the old run reach neither the reconnection nor the old session.
        try await waitUntil { model.phase == .connected }
        engine.send(heard("after", 1, 2), run: 0)
        engine.end(run: 0)
        try await Task.sleep(for: .milliseconds(50))
        #expect(model.inputTally.typed == "before")
        #expect(fixture.backend.sessions.dropFirst().allSatisfy { !$0.receivedInput.contains(.text("after")) })
        #expect(model.dictation == nil)
        // A new run types into the new connection.
        model.startDictation()
        engine.send(.listening)
        engine.send(heard("again", 0, 1))
        try await waitUntil { model.inputTally.typed.hasSuffix("again") }
        model.disconnect()
        engine.send(heard("closed", 1, 2), run: 1)
        try await Task.sleep(for: .milliseconds(50))
        #expect(!model.inputTally.typed.contains("closed"))
    }

    @Test func stoppingTypesTheLastWordsOnceTheySettle() async throws {
        let engine = ManualDictation()
        var fixture = try Fixture()
        fixture.dictation = engine
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        model.startDictation()
        engine.send(.listening)
        engine.send(heard("last words", final: false, 0, 1))
        try await waitUntil { model.dictation?.heard == "last words" }
        model.stopDictation()
        #expect(model.dictation?.phase == .finishing)
        #expect(engine.finishes == 1)
        engine.send(heard("last words", 0, 1))
        engine.end()
        try await waitUntil { model.dictation == nil }
        #expect(model.inputTally.typed == "last words")
    }

    @Test func aRecogniserThatNeverSettlesIsCutOff() async throws {
        let engine = ManualDictation()
        var fixture = try Fixture()
        fixture.dictation = engine
        fixture.clock = InstantClock()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        model.startDictation()
        engine.send(.listening)
        try await waitUntil { model.dictation?.phase == .listening }
        model.stopDictation()
        try await waitUntil { model.dictation == nil }
        engine.send(heard("too late", 0, 1))
        try await Task.sleep(for: .milliseconds(50))
        #expect(model.inputTally.typed.isEmpty)
    }

    @Test func latchedModifiersAreLetGoSoWordsAreNotShortcuts() async throws {
        let engine = ManualDictation()
        var fixture = try Fixture()
        fixture.dictation = engine
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        model.setInputPanel(.trackpad)
        model.startDictation()
        engine.send(.listening)
        try await waitUntil { model.dictation?.phase == .listening }
        model.tapModifier(.command)
        #expect(!model.uiState.modifiers.isEmpty)
        engine.send(heard("quit", 0, 1))
        try await waitUntil { model.inputTally.typed == "quit" }
        #expect(model.uiState.modifiers.isEmpty)
        #expect(session.receivedInput.last == .text("quit"))
    }

    /// Whether it has gone down yet or not.
    @Test(arguments: [true, false])
    func aModifierUnderAFingerIsLetGoSoWordsAreNotShortcuts(isHeld: Bool) async throws {
        let engine = ManualDictation()
        var fixture = try Fixture()
        fixture.dictation = engine
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        model.startDictation()
        engine.send(.listening)
        try await waitUntil { model.dictation?.phase == .listening }
        model.touchAccessoryKey(.leftCommand, .began)
        if isHeld { try await waitUntil { model.hasHeldKeys } }
        engine.send(heard("quit", 0, 1))
        try await waitUntil { model.inputTally.typed == "quit" }
        model.touchAccessoryKey(.leftCommand, .ended)
        #expect(session.receivedInput.contains(.text("quit")) && !session.receivedInput.contains { $0.key?.key == .q })
        #expect(!model.hasHeldKeys && model.uiState.modifiers.isEmpty)
    }

    @Test func aMicrophoneThatClosesByItselfSettlesThenSaysWhy() async throws {
        let engine = ManualDictation()
        var fixture = try Fixture()
        fixture.dictation = engine
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        model.startDictation()
        engine.send(.listening)
        engine.send(heard("cut off by a", final: false, 0, 1))
        engine.send(.finishing)
        try await waitUntil { model.dictation?.phase == .finishing }
        engine.send(heard("cut off by a call", 0, 1.2))
        engine.end()
        try await waitUntil { model.dictation?.phase == .failed(.interrupted) }
        #expect(model.inputTally.typed == "cut off by a call")
        model.stopDictation()
        #expect(model.dictation == nil)
    }

    /// Stop waits while the toolbar's grid of keys closes, and dictation can end by itself meanwhile.
    @Test func stoppingWhatHasEndedDoesNotOpenTheMicrophoneAgain() async throws {
        let engine = ManualDictation()
        var fixture = try Fixture()
        fixture.dictation = engine
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        #expect(model.run(.dictate, shownOn: false) == .done)
        engine.send(.listening)
        try await waitUntil { model.dictation?.phase == .listening }
        let isShownOn = model.isOn(.dictate)
        engine.end()
        try await waitUntil { !model.isDictating }
        #expect(isShownOn && model.canStartDictation)
        #expect(model.run(.dictate, shownOn: isShownOn) == .done)
        #expect(!model.isDictating && engine.runs == 1)
    }

    @Test func anInterruptionThatNeverSettlesStillSaysWhy() async throws {
        let engine = ManualDictation()
        var fixture = try Fixture()
        fixture.dictation = engine
        fixture.clock = InstantClock()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        model.startDictation()
        engine.send(.listening)
        engine.send(.finishing)
        try await waitUntil { model.dictation?.phase == .failed(.interrupted) }
        engine.send(heard("too late", 0, 1))
        try await Task.sleep(for: .milliseconds(50))
        #expect(model.inputTally.typed.isEmpty)
        model.stopDictation()
        #expect(model.dictation == nil)
    }

    @Test func aHardwareModifierHeldDownIsLetGoBeforeWords() async throws {
        let engine = ManualDictation()
        var fixture = try Fixture()
        fixture.dictation = engine
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        model.startDictation()
        engine.send(.listening)
        try await waitUntil { model.dictation?.phase == .listening }
        model.keyDown(.leftCommand, source: .hardware)
        engine.send(heard("quit", 0, 1))
        try await waitUntil { model.inputTally.typed == "quit" }
        let commandUp = session.receivedInput.lastIndex { $0.key?.key == .leftCommand && $0.key?.phase == .up }
        let text = session.receivedInput.lastIndex(of: .text("quit"))
        #expect(commandUp != nil && text != nil && commandUp! < text!)
    }

    @Test func aFailureIsShownUntilDismissed() async throws {
        let engine = ManualDictation()
        var fixture = try Fixture()
        fixture.dictation = engine
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        model.startDictation()
        engine.end(throwing: .microphoneDenied)
        try await waitUntil { model.dictation?.phase == .failed(.microphoneDenied) }
        #expect(model.canStartDictation)
        model.stopDictation()
        #expect(model.dictation == nil)
    }

    @Test(arguments: [false, true])
    func aFoldedDictatePinRunsOnlyAfterShortcutsLetsGo(shared: Bool) async throws {
        let engine = ManualDictation()
        var fixture = try Fixture()
        fixture.dictation = engine
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        model.setPinnedCommands([.key(.f1), .key(.f2), .dictate])
        model.setShortcutsOpen(true)
        var grid = model.shortcutsContext
        if shared { grid.commandsBelow.formUnion(SessionCommandCatalog.sharedKeys(withTrackpad: false)) }
        let contents = ToolbarContents(desktopLength: 118, pinnedCount: 3)
        let plan = shared ? SharedToolbarLayout(width: 296, contents: contents, trackpadPins: 3).plan
            : ToolbarPlan.fitting(296, contents: contents)
        #expect(plan.showsKeys && SessionCommandCatalog.foldedCommands(plan, in: grid).contains(.dictate))
        #expect(SessionCommandCatalog.isEnabled(.dictate, in: grid))
        #expect(model.run(.dictate) == .disabled && engine.runs == 0)
        model.setLocalPanelOpen(true)
        #expect(!SessionCommandCatalog.isEnabled(.dictate, in: model.shortcutsContext))
        model.setShortcutsOpen(false)
        #expect(model.run(.dictate, shownOn: false) == .disabled && engine.runs == 0)
        model.setLocalPanelOpen(false)
        model.setShortcutsOpen(true)
        model.setPasswordEntryPresented(true)
        #expect(!SessionCommandCatalog.isEnabled(.dictate, in: model.shortcutsContext))
        model.setPasswordEntryPresented(false)
        #expect(SessionCommandCatalog.isEnabled(.dictate, in: model.shortcutsContext))
        model.setShortcutsOpen(false)
        #expect(model.run(.dictate, shownOn: false) == .done && engine.runs == 1)
        engine.send(.listening)
        try await waitUntil { model.dictation?.phase == .listening }
        #expect(model.run(.dictate, shownOn: true) == .done && engine.finishes == 1)
        #expect(!SessionCommandCatalog.isEnabled(.dictate, in: model.shortcutsContext))
    }

    @Test func localFocusStopsSpeechThroughThePickerAndDismissal() async throws {
        let engine = ManualDictation()
        var fixture = try Fixture()
        fixture.dictation = engine
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        model.startDictation()
        engine.send(.listening)
        try await waitUntil { model.dictation?.phase == .listening }
        model.tapModifier(.option)
        let before = session.receivedInput
        engine.send(heard("pending", 0, 1))
        model.setLocalPanelOpen(true)
        #expect(model.dictation == nil && !model.canStartDictation)
        // The title panel hands focus directly to the file picker.
        model.setLocalPanelOpen(true)
        model.startDictation()
        engine.send(heard("late", 1, 2))
        try await settle()
        #expect(engine.runs == 1 && session.receivedInput == before)
        #expect(model.uiState.modifiers.state(of: .option) == .oneShot)
        model.setLocalPanelOpen(false)
        engine.send(heard("later", 2, 3))
        try await settle()
        #expect(model.canStartDictation && !model.isDictating && session.receivedInput == before)
        model.pressKey(.tab)
        model.insertText("ok")
        #expect(session.receivedInput.last == .text("ok"))
    }

    @Test func otherToolsAndReadOnlyScreensEndOrPreventDictation() async throws {
        let engine = ManualDictation()
        var fixture = try Fixture()
        fixture.dictation = engine
        let model = try await fixture.connectedModel()
        model.startDictation()
        engine.send(.listening)
        try await waitUntil { model.dictation?.phase == .listening }
        model.setPresentedTool(.composeText)
        #expect(model.dictation == nil)
        #expect(!model.canStartDictation)
        model.startDictation()
        #expect(model.dictation == nil)
        model.setPresentedTool(nil)
        model.startDictation()
        #expect(model.dictation != nil)
        model.setPasswordEntryPresented(true)
        #expect(model.dictation == nil)
        model.setPasswordEntryPresented(false)
        model.startDictation()
        model.setFilesPresented(true)
        #expect(model.dictation == nil)
        model.setFilesPresented(false)
        model.startDictation()
        model.sceneDidEnterBackground()
        #expect(model.dictation == nil)
        model.sceneWillEnterForeground()
        model.disconnect()

        fixture.computer.observeOnly = true
        let observer = try await fixture.connectedModel()
        defer { observer.disconnect() }
        #expect(!observer.offersDictation)
        observer.startDictation()
        #expect(observer.dictation == nil)

        fixture.computer.observeOnly = false
        fixture.dictation = nil
        let without = try await fixture.connectedModel()
        defer { without.disconnect() }
        #expect(!without.offersDictation)
    }

    @Test func wordsAreNotTypedIntoAPasswordFieldOrTheLockScreen() async throws {
        let engine = ManualDictation()
        var fixture = try Fixture()
        fixture.dictation = engine
        let delay = fixture.secureInputSettleDelay
        let clock = StillClock(runs: true) { $0 == delay ? .held : .usual }
        fixture.clock = clock
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        model.startDictation()
        engine.send(.listening)
        try await waitUntil { model.dictation?.phase == .listening }
        // While a password field has only just taken focus, words go nowhere.
        session.simulateNotice(.remoteSecureInput(true))
        try await waitUntil { clock.waits(for: delay) == 1 }
        engine.send(heard("my secret", 0, 1))
        try await settle()
        #expect(model.inputTally.typed.isEmpty && model.dictation != nil)
        // Once it keeps focus, dictation ends and cannot start again.
        clock.advance(by: delay)
        try await waitUntil { model.dictation == nil }
        #expect(model.inputTally.typed.isEmpty)
        #expect(!model.canStartDictation)
        session.simulateNotice(.remoteSecureInput(false))
        try await waitUntil { model.canStartDictation }

        model.startDictation()
        engine.send(.listening)
        try await waitUntil { model.dictation?.phase == .listening }
        session.simulateNotice(.remoteScreenLocked(true))
        try await waitUntil { model.dictation == nil }
        #expect(!model.canStartDictation)
        engine.send(heard("unlock please", 0, 1))
        try await Task.sleep(for: .milliseconds(50))
        #expect(model.inputTally.typed.isEmpty)
    }

    @Test func aPasswordFieldThatOnlyFlickersLeavesDictationRunning() async throws {
        let engine = ManualDictation()
        var fixture = try Fixture()
        fixture.dictation = engine
        let delay = fixture.secureInputSettleDelay
        let clock = StillClock(runs: true) { $0 == delay ? .held : .usual }
        fixture.clock = clock
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        session.simulateNotice(.remoteSecureInput(true))
        try await waitUntil { !model.canStartDictation }
        session.simulateNotice(.remoteSecureInput(false))
        try await waitUntil { model.canStartDictation }

        model.startDictation()
        engine.send(.listening)
        try await waitUntil { model.dictation?.phase == .listening }
        session.simulateNotice(.remoteSecureInput(true))
        try await waitUntil { clock.waits(for: delay) == 1 }
        engine.send(heard("my secret", final: false, 0, 1))
        try await settle()
        #expect(model.dictation?.heard.isEmpty == true)
        session.simulateNotice(.remoteSecureInput(false))
        try await waitUntil { clock.waits(for: delay) == 0 }
        engine.send(heard("hello", 1, 2))
        try await waitUntil { model.inputTally.typed == "hello" }
        #expect(model.dictation?.phase == .listening)
    }

    @Test func oneSessionDictatesAtATime() async throws {
        let engine = ManualDictation()
        var first = try Fixture()
        first.dictation = engine
        var second = try Fixture()
        second.dictation = engine
        second.dictationMicrophone = first.dictationMicrophone
        let one = try await first.connectedModel()
        let other = try await second.connectedModel()
        defer {
            one.disconnect()
            other.disconnect()
        }
        one.startDictation()
        engine.send(.listening, run: 0)
        try await waitUntil { one.dictation?.phase == .listening }
        other.startDictation()
        #expect(one.dictation == nil)
        engine.send(heard("for the other window", 0, 1), run: 0)
        engine.send(.listening, run: 1)
        engine.send(heard("for the other window", 0, 1), run: 1)
        try await waitUntil { other.inputTally.typed == "for the other window" }
        #expect(one.inputTally.typed.isEmpty)
    }

    @Test func theScriptedEngineTypesItsSentence() async throws {
        var fixture = try Fixture()
        fixture.dictation = ScriptedDictation.demo
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        model.startDictation()
        try await waitUntil(timeout: .seconds(10)) { model.dictation == nil }
        #expect(model.inputTally.typed == "Meet me at the café at noon tomorrow.")
    }

    @Test func theLongScriptIsTheSameSentenceWithItsLastWordLater() {
        let (demo, long) = (ScriptedDictation.demo.steps, ScriptedDictation.longDemo.steps)
        #expect(demo.reduce(.zero) { $0 + $1.delay } == .milliseconds(3_900))
        #expect(long.reduce(.zero) { $0 + $1.delay } == .milliseconds(20_700))
        #expect(long.prefix(demo.count - 1).map(\.event) == demo.dropLast().map(\.event))
        #expect(long.last?.event == demo.last?.event)
        // Stop takes effect at the next step.
        #expect(long.allSatisfy { $0.delay <= .milliseconds(600) })
        #expect(!long.dropLast().contains { "\($0.event)".contains("tomorrow") })
    }

    @Test func onlyAUITestCanAskForTheLongScript() {
        func steps(_ arguments: String...) -> Int {
            AppEnvironment.scriptedDictation(for: LaunchOptions(arguments: arguments)).steps.count
        }
        let (demo, long) = (ScriptedDictation.demo.steps.count, ScriptedDictation.longDemo.steps.count)
        #expect(steps("-MiniBookUITestMode", "-MiniBookLongDictation") == long)
        #expect(steps("-MiniBookUITestMode") == demo)
        #expect(steps("-MiniBookScenario", "hp", "-MiniBookLongDictation") == demo)
        #expect(!LaunchOptions(arguments: ["-MiniBookLongDictation"]).isSimulated)
    }
}
