// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Observation
import RemoteDesktopCore
import RemoteDesktopInteraction
import RemoteDesktopSimulated
import Synchronization
import Testing
@testable import MiniBookKit

/// The session's offer to type the computer's password while the remote Mac asks for one.
@MainActor
@Suite struct UnlockOfferTests {
    private func text(sentTo session: SimulatedSession) -> String {
        session.receivedInput.map { if case .text(let text) = $0 { text } else { "" } }.joined()
    }

    @Test(arguments: [false, true]) func secureFocusChangesForgetThePreviousField(locked: Bool) async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        var mark: String?
        model.takeMarkedText = {
            defer { mark = nil }
            return mark
        }
        for active in [true, false] {
            mark = "か"
            let revision = model.inputRevision
            session.simulateNotice(locked ? .remoteScreenLocked(active) : .remoteSecureInput(active))
            try await waitUntil { (locked ? model.isRemoteScreenLocked : model.isRemoteSecureInputActive) == active }
            #expect(mark == nil && model.inputRevision > revision)
            model.pressKey(.tab)
            #expect(text(sentTo: session).isEmpty)
            mark = "な"
            let fresh = model.inputRevision
            session.simulateNotice(locked ? .remoteScreenLocked(active) : .remoteSecureInput(active))
            try await settle()
            #expect(mark == "な" && model.inputRevision == fresh)
        }
        model.pressKey(.tab)
        #expect(text(sentTo: session) == "な")
    }

    @Test func theFirstSecureNoticeEndsCompositionEvenIfTheOfferHasYetToSettle() async throws {
        var fixture = try Fixture()
        let delay = fixture.secureInputSettleDelay
        let clock = StillClock(runs: true) { $0 == delay ? .held : .usual }
        fixture.clock = clock
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        var document = PlaceholderText()
        document.synchronize(at: model.inputRevision)
        _ = document.insert("word")
        document.select(document.count - 4..<document.count)
        document.mark("か")
        model.takeMarkedText = { document.unmark().text }
        let id = document.id
        session.simulateNotice(.remoteSecureInput(true))
        try await waitUntil { clock.waits(for: delay) == 1 }
        #expect(!model.isRemoteSecureInputActive)
        #expect(document.markedRange == nil)
        document.synchronize(at: model.inputRevision)
        #expect(document.id != id && document.selection.isEmpty)
        let late = document.unmark()
        #expect(late.text.isEmpty && late.deletions == 0)
        document.mark("な")
        let fresh = document.id
        try await clock.runOut(delay)
        try await waitUntil { model.isRemoteSecureInputActive }
        document.synchronize(at: model.inputRevision)
        #expect(document.id == fresh && document.markedRange != nil)
        model.pressKey(.tab)
        #expect(text(sentTo: session) == "な")
        #expect(document.unmark().text.isEmpty)
    }

    @Test func theLockScreenIsOfferedTheSavedPasswordUntilItGoes() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        let session = fixture.backend.sessions[0]
        #expect(model.unlockOffer == nil)
        session.simulateNotice(.remoteScreenLocked(true))
        try await waitUntil { model.unlockOffer != nil }
        #expect(model.unlockOffer == UnlockOffer(reason: .lockScreen, ownerCheck: nil))
        #expect(model.unlockOffer?.title == "Unlock")
        session.simulateNotice(.remoteScreenLocked(false))
        try await waitUntil { model.unlockOffer == nil }
        model.disconnect()
    }

    /// Nobody was listening yet when the Mac said so.
    @Test func aMacAlreadyLockedOnConnectingIsOfferedThePassword() async throws {
        var scenario = fastScenario()
        scenario.isScreenLocked = true
        let fixture = try Fixture([scenario])
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        #expect(model.unlockOffer == UnlockOffer(reason: .lockScreen, ownerCheck: nil))
        #expect(text(sentTo: session).isEmpty)
        session.simulateNotice(.remoteScreenLocked(false))
        try await waitUntil { model.unlockOffer == nil }
    }

    @Test func aPasswordFieldIsOfferedOnceItKeepsFocusAndUntilItLosesIt() async throws {
        var fixture = try Fixture()
        let delay = fixture.secureInputSettleDelay
        let clock = StillClock(runs: true) { $0 == delay ? .held : .usual }
        fixture.clock = clock
        let model = try await fixture.connectedModel()
        let session = fixture.backend.sessions[0]
        // A Mac reports secure input for a moment right after a viewer connects.
        session.simulateNotice(.remoteSecureInput(true))
        try await waitUntil { clock.waits(for: delay) == 1 }
        session.simulateNotice(.remoteSecureInput(false))
        try await waitUntil { clock.waits(for: delay) == 0 }
        clock.advance(by: delay)
        try await settle()
        #expect(model.unlockOffer == nil, "a moment's focus is not offered")

        session.simulateNotice(.remoteSecureInput(true))
        try await waitUntil { clock.waits(for: delay) == 1 }
        try await settle()
        #expect(model.unlockOffer == nil, "not straight away")
        clock.advance(by: delay)
        try await waitUntil { model.unlockOffer != nil }
        #expect(model.unlockOffer?.reason == .passwordField && model.unlockOffer?.ownerCheck == nil)
        #expect(model.unlockOffer?.title == "Mac Password")
        session.simulateNotice(.remoteSecureInput(false))
        try await waitUntil { model.unlockOffer == nil }
        model.disconnect()
    }

    /// A lock screen left alone puts its password field away or rests, and Shift wakes it. The Mac says when the
    /// field goes and comes back, but not that it was there already when the session connected.
    @Test(arguments: ["stays", "comes back", "goes", "is unlocked"], [false, true])
    func theLockScreenIsWokenBeforeTyping(then: String, isByHand: Bool) async throws {
        var fixture = try Fixture()
        let clock = StillClock(runs: true) { $0 == SessionModel.fieldInterval ? .held : .usual }
        fixture.clock = clock
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        session.simulateNotice(.remoteScreenLocked(true))
        try await waitUntil { model.unlockOffer != nil }
        clock.stop()
        if isByHand { model.pasteLoginPassword() } else { model.answerUnlockOffer() }
        var looks = 0
        func look(until count: Int) async throws {
            while looks < count, model.isAnsweringUnlockOffer {
                try await waitUntil { clock.waits(for: SessionModel.fieldInterval) == 1 || !model.isAnsweringUnlockOffer }
                #expect(text(sentTo: session).isEmpty, "after \(looks) looks")
                clock.advance(by: SessionModel.fieldInterval)
                looks += 1
                try await settle()
            }
        }
        try await look(until: 3)
        #expect(session.receivedInput.compactMap(\.key).map(\.key) == [.leftShift, .leftShift])
        switch then {
        case "comes back":
            session.simulateNotice(.remoteSecureInput(false))
            try await settle()
            try await look(until: 6)
            session.simulateNotice(.remoteSecureInput(true))
        case "goes": session.simulateNotice(.remoteSecureInput(false))
        case "is unlocked": session.simulateNotice(.remoteScreenLocked(false))
        default: break
        }
        try await settle()
        try await look(until: 60)
        #expect(!model.isAnsweringUnlockOffer)
        if then == "comes back" { #expect(looks >= 6 + SessionModel.looksWithoutAWord) }
        #expect(text(sentTo: session) == (then == "is unlocked" || then == "goes" && !isByHand ? "" : "demo"))
    }

    /// A Mac whose displays sleep wakes them for the first key, and throws the next ones away until it is done.
    @Test(arguments: [SessionNotice.remoteScreenLocked(true), .remoteSecureInput(true)], [false, true])
    func theMacIsAwakeBeforeAPasswordIsTyped(notice: SessionNotice, isByHand: Bool) async throws {
        var fixture = try Fixture()
        let clock = StillClock(runs: true) { $0 == SessionModel.fieldInterval ? .held : .usual }
        fixture.clock = clock
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        session.simulateNotice(notice)
        try await waitUntil { model.unlockOffer != nil }
        clock.stop()
        session.simulateTakingInput(false)
        if isByHand { model.pasteLoginPassword() } else { model.answerUnlockOffer() }
        func look() async throws {
            try await waitUntil { clock.waits(for: SessionModel.fieldInterval) == 1 || !model.isAnsweringUnlockOffer }
            clock.advance(by: SessionModel.fieldInterval)
            try await settle()
        }
        for _ in 0..<30 { try await look() }
        #expect(session.receivedInput.compactMap(\.key).map(\.key) == [.leftShift, .leftShift])
        #expect(text(sentTo: session).isEmpty)
        session.simulateTakingInput(true)
        while model.isAnsweringUnlockOffer { try await look() }
        #expect(text(sentTo: session) == "demo")
    }

    /// Whatever the person does at the Mac while it wakes calls the password off, and it is offered again.
    @Test(arguments: ["types", "types a key", "taps", "points", "lets go", "acts", "pastes", "opens the password field", "switches displays", "leaves", "disconnects", "taps the offer again"])
    func whatThePersonDoesMeanwhileCallsThePasswordOff(then: String) async throws {
        var fixture = try Fixture([fastScenario(.twoDisplays)])
        let clock = StillClock(runs: true) { $0 == SessionModel.fieldInterval ? .held : .usual }
        fixture.clock = clock
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        session.simulateNotice(.remoteScreenLocked(true))
        try await waitUntil { model.unlockOffer != nil }
        clock.stop()
        session.simulateTakingInput(false)
        model.answerUnlockOffer()
        try await waitUntil { clock.waits(for: SessionModel.fieldInterval) == 1 }
        #expect(model.isWaitingToTypePassword && model.unlockOffer == nil)
        let goesOn = ["points", "lets go", "taps the offer again"].contains(then)
        switch then {
        case "types": model.insertText("x")
        case "types a key": model.keyDown(.a); model.keyUp(.a)
        case "taps": for samples in tap(at: ViewPoint(x: 300, y: 200)) { model.handleTouches(samples, on: .stage) }
        case "points": model.pointerMoved(to: ViewPoint(x: 300, y: 200))
        case "lets go": model.sceneDidResignActive(); model.sceneDidBecomeActive()
        case "acts": model.perform(RemoteAction.missionControl)
        case "pastes": model.paste("x", changeCount: nil)
        case "opens the password field": model.setPasswordEntryPresented(true)
        case "switches displays": model.selectDisplay(try #require(model.layout.displays.first { $0.id != model.selectedDisplay?.id }).id)
        case "leaves": model.sceneDidEnterBackground()
        case "disconnects": model.disconnect()
        default: model.answerUnlockOffer(); model.pasteLoginPassword()
        }
        #expect(model.isWaitingToTypePassword == goesOn && model.isAnsweringUnlockOffer == goesOn)
        if then == "switches displays" {
            // Offered again with the chosen display's picture.
            #expect(!model.acceptsInput && model.unlockOffer == nil)
            try await waitUntil { model.acceptsInput }
        }
        #expect((model.unlockOffer != nil) == !(goesOn || ["opens the password field", "disconnects"].contains(then)))
        session.simulateTakingInput(true)
        for _ in 0..<40 {
            clock.advance(by: SessionModel.fieldInterval)
            try await settle()
        }
        #expect(model.loginPasswordsTyped == (goesOn ? 1 : 0))
        #expect(text(sentTo: session).components(separatedBy: "demo").count == (goesOn ? 2 : 1))
    }

    /// One that never wakes gets no password. The offer comes back, and the person who chose Login Password is
    /// told.
    @Test(arguments: [false, true]) func aMacThatNeverWakesGetsNoPassword(isByHand: Bool) async throws {
        var fixture = try Fixture()
        let clock = StillClock(runs: true) { $0 == SessionModel.fieldInterval ? .held : .usual }
        fixture.clock = clock
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        session.simulateNotice(.remoteSecureInput(true))
        try await waitUntil { model.unlockOffer != nil }
        session.simulateTakingInput(false)
        if isByHand {
            model.pasteLoginPassword()
            #expect(model.run(.remoteAction(.launchpad)) == .disabled)
            #expect(model.banner?.title == "Waiting for Text")
        } else {
            model.answerUnlockOffer()
        }
        for _ in 0..<SessionModel.mostLooksAtWaking {
            try await waitUntil { clock.waits(for: SessionModel.fieldInterval) == 1 }
            #expect(model.isWaitingToTypePassword)
            clock.advance(by: SessionModel.fieldInterval)
            await Task.yield()
        }
        try await waitUntil { !model.isAnsweringUnlockOffer }
        #expect(text(sentTo: session).isEmpty)
        #expect(model.unlockOffer != nil && !model.isWaitingToTypePassword)
        #expect((model.banner != nil) == isByHand)
        if isByHand {
            #expect(model.banner?.title == "Password Not Typed" && session.performedActions.isEmpty)
            session.simulateTakingInput(true)
            #expect(model.run(.remoteAction(.launchpad)) == .done)
            try await waitUntil { !session.performedActions.isEmpty }
            #expect(session.performedActions == [.launchpad])
        }
    }

    /// As a Mac locks, its password field can lose focus and get it back within a millisecond.
    @Test(arguments: [false, true]) func aFieldThatLosesFocusForAnInstantKeepsItsOffer(isLonger: Bool) async throws {
        var fixture = try Fixture()
        let delay = fixture.secureInputSettleDelay
        let clock = StillClock(runs: true) { $0 == delay ? .held : .usual }
        fixture.clock = clock
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        clock.stop()
        session.simulateNotice(.remoteSecureInput(true))
        try await clock.runOut(delay)
        try await waitUntil { model.unlockOffer != nil }
        session.simulateNotice(.remoteSecureInput(false))
        try await waitUntil { model.unlockOffer == nil }
        if isLonger { clock.advance(by: .milliseconds(200)) }
        session.simulateNotice(.remoteSecureInput(true))
        if isLonger {
            try await waitUntil { clock.waits(for: delay) == 1 }
            #expect(model.unlockOffer == nil)
        } else {
            try await waitUntil { model.unlockOffer != nil }
            #expect(clock.waits(for: delay) == 0)
        }
    }

    /// Its offer was gone, and comes back only as for any field.
    @Test func anAnsweredFieldThatLosesFocusForAnInstantIsNotOfferedAgainAtOnce() async throws {
        var fixture = try Fixture()
        let delay = fixture.secureInputSettleDelay
        let clock = StillClock(runs: true) { $0 == delay ? .held : .usual }
        fixture.clock = clock
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        clock.stop()
        session.simulateNotice(.remoteSecureInput(true))
        try await clock.runOut(delay)
        try await waitUntil { model.unlockOffer != nil }
        model.typePassword("typed by hand")
        #expect(model.unlockOffer == nil)
        session.simulateNotice(.remoteSecureInput(false))
        session.simulateNotice(.remoteSecureInput(true))
        try await waitUntil { clock.waits(for: delay) == 1 || model.unlockOffer != nil }
        #expect(model.unlockOffer == nil)
    }

    @Test func aLockedScreensFieldIsOfferedAsTheLockScreen() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        let session = fixture.backend.sessions[0]
        session.simulateNotice(.remoteScreenLocked(true))
        session.simulateNotice(.remoteSecureInput(true))
        try await waitUntil { model.isRemoteSecureInputActive }
        #expect(model.unlockOffer?.reason == .lockScreen)
        session.simulateNotice(.remoteScreenLocked(false))
        try await waitUntil { model.unlockOffer?.reason == .passwordField }
        model.disconnect()
    }

    /// Another window may change the computer's Password Security, or delete it, while the session is open.
    @Test(arguments: [false, true]) func itSaysHowTheOwnerIsAskedOnceTheComputerRequiresThem(isDeleted: Bool) async throws {
        let owner = CountingOwner(check: .unavailable)
        var fixture = try Fixture()
        fixture.owner = owner.authentication
        let model = try await fixture.connectedModel()
        fixture.backend.sessions[0].simulateNotice(.remoteScreenLocked(true))
        try await waitUntil { model.unlockOffer == UnlockOffer(reason: .lockScreen, ownerCheck: nil) }
        if isDeleted {
            fixture.repository.delete(id: fixture.computer.id)
        } else {
            var edited = fixture.computer
            edited.passwordProtection.requiresUserPresence = true
            fixture.repository.save(edited, now: Date())
        }

        // A passcode is set in Settings meanwhile, and the button on screen says so.
        let changed = Mutex(false)
        withObservationTracking { _ = model.unlockOffer } onChange: { changed.withLock { $0 = true } }
        owner.check = .passcode
        model.sceneWillEnterForeground()
        #expect(changed.withLock { $0 })
        #expect(model.unlockOffer == UnlockOffer(reason: .lockScreen, ownerCheck: .passcode))
        model.disconnect()
    }

    @Test func usingItTypesThePasswordWithoutReturnAndItWaitsForTheNextRequest() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        let session = fixture.backend.sessions[0]
        let remoteClipboard = session.remoteClipboard
        session.simulateNotice(.remoteScreenLocked(true))
        session.simulateNotice(.remoteSecureInput(true))
        try await waitUntil { model.unlockOffer != nil }
        model.answerUnlockOffer()
        #expect(model.unlockOffer == nil, "not offered twice while the password is on its way")
        try await waitUntil { text(sentTo: session) == "demo" }
        #expect(session.receivedInput.compactMap(\.key).allSatisfy { $0.key == .leftShift }, "no Return, and no keys at all")
        #expect(model.clipboard.sendCount == 0)
        #expect(session.remoteClipboard == remoteClipboard)
        #expect(model.inputTally.typed.isEmpty)
        #expect(model.inputTally.passwords == 1)
        #expect(model.unlockOffer == nil, "answered: the field still has focus until Return")

        // The Mac unlocks, and later locks again.
        session.simulateNotice(.remoteScreenLocked(false))
        session.simulateNotice(.remoteSecureInput(false))
        try await waitUntil { !model.isRemoteSecureInputActive && !model.isRemoteScreenLocked }
        session.simulateNotice(.remoteScreenLocked(true))
        try await waitUntil { model.unlockOffer?.reason == .lockScreen }
        model.disconnect()
    }

    /// Secure input stays on when a Mac locks with a password field focused: the lock is asked anew.
    @Test func aFilledFieldThatTheMacLocksOverIsOfferedTheLockScreen() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        let session = fixture.backend.sessions[0]
        session.simulateNotice(.remoteSecureInput(true))
        try await waitUntil { model.unlockOffer?.reason == .passwordField }
        model.answerUnlockOffer()
        try await waitUntil { text(sentTo: session) == "demo" }
        #expect(model.unlockOffer == nil)
        session.simulateNotice(.remoteScreenLocked(true))
        try await waitUntil { model.unlockOffer?.reason == .lockScreen }
        model.disconnect()
    }

    @Test func aPasswordFromTheFieldAnswersTheRequestToo() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        let session = fixture.backend.sessions[0]
        session.simulateNotice(.remoteSecureInput(true))
        try await waitUntil { model.unlockOffer != nil }
        model.setPasswordEntryPresented(true)
        #expect(model.unlockOffer == nil, "the field stands in its place")
        model.submitPasswordEntry("from a manager")
        #expect(text(sentTo: session) == "from a manager")
        #expect(model.unlockOffer == nil)
        model.disconnect()
    }

    @Test func itGoesWithTheConnectionAndDoesNotComeBackWithIt() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        fixture.backend.sessions[0].simulateNotice(.remoteScreenLocked(true))
        fixture.backend.sessions[0].simulateNotice(.remoteSecureInput(true))
        try await waitUntil { model.unlockOffer != nil }
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { model.unlockOffer == nil }
        #expect(!model.isRemoteScreenLocked)
        #expect(!model.isRemoteSecureInputActive)
        try await waitUntil { model.phase == .connected }
        #expect(model.unlockOffer == nil, "the new connection reports the Mac's state afresh")
        model.disconnect()
    }

    @Test func aComputerWithoutAPasswordIsOfferedNothing() async throws {
        var open = fastScenario()
        open.account = nil
        let fixture = try Fixture([open], savePassword: false)
        let model = try await fixture.connectedModel()
        let session = fixture.backend.sessions[0]
        session.simulateNotice(.remoteScreenLocked(true))
        session.simulateNotice(.remoteSecureInput(true))
        try await waitUntil { model.isRemoteSecureInputActive }
        #expect(!model.hasLoginPassword)
        #expect(model.unlockOffer == nil)
        // In an app's field another can be entered.
        session.simulateNotice(.remoteScreenLocked(false))
        try await waitUntil { model.unlockOffer?.title == "Enter Password…" }
        model.answerUnlockOffer()
        #expect(!model.isAnsweringUnlockOffer, "there is none of its own to type")
        model.setPasswordEntryPresented(true)
        model.submitPasswordEntry("another")
        #expect(text(sentTo: session) == "another" && model.isReturnAwaited)
        model.disconnect()
    }

    /// Plain VNC for a Mac gets nothing from the Mac's saved password.
    @Test func nothingIsOfferedOverARungThatSpeaksAnotherProtocol() async throws {
        var notAMac = fastScenario()
        notAMac.failure = (.negotiating, .unsupportedServer(detail: "The server speaks RFB 3.8."))
        var fixture = try Fixture([notAMac], claimedModes: [.highPerformance, .standard])
        fixture.vnc = RecordingBackend([fastScenario(.genericVNC)], id: BackendID.vnc)
        let model = fixture.makeModel()
        model.start()
        try await waitUntil { model.prompts.pending != nil }
        model.prompts.reply(.credentials(username: "demo", password: "demo"), remember: false)
        try await waitUntil { model.phase == .connected }
        let session = try #require(fixture.vnc?.sessions.first)
        session.simulateNotice(.remoteScreenLocked(true))
        session.simulateNotice(.remoteSecureInput(true))
        try await waitUntil { model.isRemoteSecureInputActive }
        #expect(model.prompts.hasLoginPassword, "the Mac's own is saved")
        #expect(model.unlockOffer == nil)
        model.disconnect()
    }

    @Test func aProtectedPasswordIsOfferedWithTheOwnerCheckAndComesBackWhenTheOwnerDeclines() async throws {
        var fixture = try Fixture(savePassword: false)
        fixture.computer.passwordProtection.requiresUserPresence = true
        fixture.repository.save(fixture.computer, now: Date())
        try fixture.secrets.setSecret("demo", for: .remoteDesktopPassword(for: fixture.computer), protection: fixture.computer.passwordProtection)
        let owner = CountingOwner()
        fixture.owner = owner.authentication
        let model = try await fixture.connectedModel()
        let session = fixture.backend.sessions[0]
        session.simulateNotice(.remoteScreenLocked(true))
        try await waitUntil { model.unlockOffer != nil }
        #expect(model.unlockOffer == UnlockOffer(reason: .lockScreen, ownerCheck: .faceID))
        #expect(model.unlockOffer?.title == "Unlock with Face ID")

        // Leaving the app forgets the owner's agreement; this time they decline.
        var states = session.events().compactMap { if case .stateChanged(let state) = $0 { state } else { nil } }.makeAsyncIterator()
        model.sceneDidEnterBackground()
        model.sceneWillEnterForeground()
        #expect(await states.next() == .suspended)
        #expect(await states.next() == .connected)
        let asked = owner.asked
        owner.agrees = false
        model.answerUnlockOffer()
        try await waitUntil { owner.asked == asked + 1 }
        try await waitUntil { model.unlockOffer != nil }
        #expect(text(sentTo: session).isEmpty)
        model.disconnect()
    }

    @Test func titlesNameTheOwnerCheck() {
        #expect(UnlockOffer(reason: .lockScreen, ownerCheck: .touchID).title == "Unlock with Touch ID")
        let field = UnlockOffer(reason: .passwordField, ownerCheck: .faceID)
        #expect(field.title == "Mac Password" && field.spokenTitle == "Mac Password with Face ID")
        #expect(UnlockOffer(reason: .passwordField, ownerCheck: nil, desktop: .omarchy).spokenTitle == "Omarchy Password")
        #expect(UnlockOffer(reason: .passwordField, ownerCheck: nil, desktop: .other).title == "Login Password")
        #expect(UnlockOffer(reason: .passwordField, ownerCheck: nil, hasLoginPassword: false).title == "Enter Password…")
    }
}
