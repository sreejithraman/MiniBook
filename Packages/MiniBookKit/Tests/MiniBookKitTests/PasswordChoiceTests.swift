// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopInteraction
import RemoteDesktopSimulated
import Synchronization
import Testing
@testable import MiniBookKit

/// Another password than the computer's own, entered for a password field of the remote machine: it is typed there
/// or nowhere, and Return is never pressed.
@MainActor
@Suite(.timeLimit(.minutes(10))) struct PasswordChoiceTests {
    private final class Line: Sendable {
        let isSilent = Mutex(false), onAsk = Mutex<(@Sendable (String) -> Void)?>(nil)
        /// What of the last answer before typing is lost instead, and how often.
        let cut = Mutex((part: "", times: 0))
        /// The next answer to this is lost.
        let dropped = Mutex<String?>(nil)

        func cut(_ answer: Data, to command: String) -> Data {
            guard command == MacCommand.consoleAndLook.commandLine else { return answer }
            let part = cut.withLock { cut in
                defer { cut.times = max(0, cut.times - 1) }
                return cut.times > 0 ? cut.part : ""
            }
            let text = String(decoding: answer, as: UTF8.self)
            return switch part {
            case "all": Data()
            case "the console": Data(text.replacing("</plist>", with: "").utf8)
            case "the app": Data(text.replacing("(in front)", with: "").utf8)
            default: answer
            }
        }

        func loses(_ command: String) -> Bool {
            if isSilent.withLock({ $0 }) { return true }
            onAsk.withLock { $0 }?(command)
            return dropped.withLock { next in
                defer { if next == command { next = nil } }
                return next == command
            }
        }
    }

    /// Answers when the test says.
    private final class HeldOwner: Sendable {
        let isAsked = Mutex(false), agrees = Mutex(true)
        var authentication: OwnerAuthentication {
            OwnerAuthentication(check: { .faceID }, makeAccess: { SecretAccess { _ in
                self.isAsked.withLock { $0 = true }
                while !self.agrees.withLock({ $0 }) { try? await Task.sleep(for: .milliseconds(5)) }
                return true
            } })
        }
    }

    private struct Rig {
        let line: Line
        let mac: ScriptedMac?
        let connector: ScriptedSSHConnector?
        let fixture: Fixture
        let model: SessionModel
        @MainActor var session: SimulatedSession { fixture.backend.sessions[0] }
        @MainActor var typed: String { session.receivedInput.map { if case .text(let text) = $0 { text } else { "" } }.joined() }
        @MainActor var returns: Int { session.receivedInput.compactMap(\.key).count { $0.key == .returnOrEnter } }
    }

    /// A Mac on which an app's password field has focus, and that can be asked over SSH or not.
    private func rig(ssh: Bool, owner: HeldOwner? = nil, asks: SessionNotice? = .remoteSecureInput(true)) async throws -> Rig {
        var scenario = fastScenario()
        scenario.fileTransferCanBrowse = false
        var fixture = try Fixture([scenario, scenario])
        if let owner {
            fixture.computer.passwordProtection.requiresUserPresence = true
            fixture.repository.save(fixture.computer, now: Date())
            fixture.owner = owner.authentication
        }
        fixture.repository.setKind(.macStudio, id: fixture.computer.id)
        let mac = ScriptedMac(), line = Line()
        var connector: ScriptedSSHConnector?
        if ssh {
            var server = ScriptedSSHConnector.Server()
            server.shell = { line.loses($0) ? Data() : line.cut(mac.run($0), to: $0) }
            let scripted = ScriptedSSHConnector(server)
            connector = scripted
            fixture.ssh = SSHServices(connector: scripted, hostKeys: InMemoryKnownHostsStore(), keys: SSHKeyStore(secrets: fixture.secrets))
        }
        let model = try await fixture.connectedModel()
        if ssh {
            model.setDeckPage(.apps)
            model.setShowsWindows(true)
            try await waitUntil { model.prompts.pending != nil }
            model.prompts.reply(.trustHostKey(remember: true))
            try await waitUntil { model.macDesk.state != nil && !model.isOpeningWindows }
        }
        if let asks {
            let isLock = asks == .remoteScreenLocked(true)
            mac.change { ($0.asksForPassword, $0.isLocked) = (isLock ? nil : true, isLock) }
            fixture.backend.sessions[0].simulateNotice(asks)
            try await waitUntil { model.unlockOffer?.reason == (isLock ? .lockScreen : .passwordField) }
        }
        return Rig(line: line, mac: ssh ? mac : nil, connector: connector, fixture: fixture, model: model)
    }

    /// Long enough for the app in front to have been told.
    private func open(_ rig: Rig) async throws {
        rig.model.setPasswordEntryPresented(true)
        #expect(rig.model.unlockOffer == nil)
        if let mac = rig.mac {
            let look = MacCommand.consoleAndLook.commandLine
            try await waitUntil { mac.current.asked.contains(look) }
            try await Task.sleep(for: .milliseconds(200))
        }
    }

    private func submitted(_ rig: Rig) async throws {
        rig.model.submitPasswordEntry("another")
        try await waitUntil { !rig.model.isAnsweringUnlockOffer && !rig.model.isWaitingToTypePassword }
    }

    @Test(arguments: [false, true]) func anotherPasswordIsTypedWithoutReturn(ssh: Bool) async throws {
        let rig = try await rig(ssh: ssh)
        defer { rig.model.disconnect() }
        try await open(rig)
        try await submitted(rig)
        #expect(rig.typed == "another" && rig.returns == 0 && rig.model.isReturnAwaited && rig.model.banner == nil)
        #expect(rig.model.unlockOffer == nil, "answered")
        try await Task.sleep(for: .milliseconds(300))
        #expect(rig.returns == 0)
        rig.session.simulateNotice(.remoteSecureInput(false))
        try await waitUntil { !rig.model.isReturnAwaited }
    }

    /// Return pressed twice in quick succession.
    @Test func keysAreHeldBackForAMomentAfterAnEntryIsSent() async throws {
        let rig = try await rig(ssh: false), model = rig.model
        defer { model.disconnect() }
        try await open(rig)
        model.submitPasswordEntry("another")
        #expect(rig.typed == "another" && model.holdsKeysBack)
        try await waitUntil { !model.holdsKeysBack }
    }

    /// Every on-screen key goes the same way, wherever it is.
    @Test(arguments: ["sent", "cancelled", "answered yes", "answered no", "answered by the Mac"])
    func onScreenKeysGoTheSameWay(_ end: String) async throws {
        let isQuestion = end.hasPrefix("answered")
        let rig = try await rig(ssh: false, asks: isQuestion ? nil : .remoteSecureInput(true)), model = rig.model
        defer { model.disconnect() }
        let letter = MacKeyboardLayout.Key(id: "a", key: .a, role: .character, label: "a", accessibilityName: "A")
        let command = MacKeyboardLayout.Key(id: "command", key: .leftCommand, role: .modifier(.command), label: "command", accessibilityName: "Command")
        let suggestion = try #require(ModifierSuggestion.suggestions(for: .leftCommand, on: .mac).first)
        let action = try #require(model.features.remoteActions.first)
        let presses: [(String, () -> Void)] = [
            ("deck", { model.pressDeckKey(letter); model.keyUp(.a) }),
            ("deck modifier", { model.pressDeckKey(command) }),
            ("bar", { model.touchAccessoryKey(.tab, .began); model.touchAccessoryKey(.tab, .ended) }),
            ("bar modifier", { model.touchAccessoryKey(.leftShift, .began); model.touchAccessoryKey(.leftShift, .ended) }),
            ("toolbar modifier", { model.tapModifier(.option) }),
            ("toolbar key", { model.run(.key(.escape)) }),
            ("shortcut", { model.run(.shortcut(Shortcut(id: "test", title: "", category: .editing, modifiers: .leftCommand, key: .z))) }),
            ("Mac shortcut", { model.perform(MacShortcut.spotlight) }),
            ("suggestion", { model.perform(suggestion) }),
            ("text", { model.insertText("x") }),
            ("delete", { model.deleteBackward() }),
            ("key down", { model.keyDown(.b); model.keyUp(.b) }),
        ]
        func expectNothing(_ moment: String) {
            for (name, press) in presses {
                let count = rig.session.receivedInput.count
                press()
                #expect(rig.session.receivedInput.count == count, "\(name), \(moment)")
                #expect(model.uiState.modifiers.isEmpty && !model.hasHeldKeys, "\(name), \(moment)")
            }
            #expect(!model.perform(action), "\(moment)")
        }
        // A key that is down comes up.
        model.pressDeckKey(letter)
        if isQuestion { try await asked(rig) } else { try await open(rig) }
        #expect(!model.hasHeldKeys)
        expectNothing("first")
        switch end {
        case "sent": model.submitPasswordEntry("another")
        case "cancelled": model.setPasswordEntryPresented(false)
        case "answered by the Mac":
            rig.session.simulateNotice(.remoteSecureInput(true))
            try await waitUntil { !model.uiState.asksBeforeLoginPassword }
        default: model.answerLoginPasswordQuestion(types: end == "answered yes")
        }
        expectNothing("second")
        #expect(model.isReturnAwaited == (end == "sent") && model.holdsKeysBack)
        try await waitUntil { !model.holdsKeysBack && !model.isAnsweringUnlockOffer }
        #expect(rig.typed == ["sent": "another", "answered yes": "demo"][end, default: ""])
        for (name, press) in presses {
            let count = rig.session.receivedInput.count
            press()
            #expect(rig.session.receivedInput.count > count, "\(name), third")
        }
        #expect(model.perform(action))
    }

    @Test(arguments: [false, true]) func cancellingOffersBothAgain(ssh: Bool) async throws {
        let rig = try await rig(ssh: ssh)
        defer { rig.model.disconnect() }
        let offer = rig.model.unlockOffer
        try await open(rig)
        rig.model.setPasswordEntryPresented(false)
        #expect(rig.model.unlockOffer == offer && rig.typed.isEmpty && rig.model.banner == nil)
    }

    /// Whoever types on types nothing at the desktop.
    private func expectNoKeys(_ model: SessionModel, _ session: SimulatedSession) async throws {
        let count = session.receivedInput.count
        model.insertText("ter2")
        model.deleteBackward()
        model.pressKey(.returnOrEnter)
        model.keyDown(.a, source: .hardware)
        model.keyUp(.a, source: .hardware)
        model.submitPasswordEntry("another")
        try await Task.sleep(for: .milliseconds(200))
        #expect(session.receivedInput.count == count && model.holdsKeysBack && model.uiState.isPasswordEntryPresented)
    }

    /// The Mac says so by itself, so this holds without SSH too. Focus that comes back may be another field's.
    @Test(arguments: ["closes", "moves on", "is locked over"], [false, true])
    func theEntryStopsWithItsFieldAndKeepsTheKeyboard(then: String, ssh: Bool) async throws {
        let rig = try await rig(ssh: ssh), model = rig.model
        defer { model.disconnect() }
        try await open(rig)
        if then == "is locked over" {
            rig.session.simulateNotice(.remoteScreenLocked(true))
        } else {
            rig.session.simulateNotice(.remoteSecureInput(false))
            if then == "moves on" { rig.session.simulateNotice(.remoteSecureInput(true)) }
        }
        try await waitUntil { model.uiState.passwordEntryStop != nil }
        #expect(model.uiState.passwordEntryStop == (then == "is locked over" ? .locked : .fieldClosed) && model.unlockOffer == nil)
        try await expectNoKeys(model, rig.session)
        #expect(rig.typed.isEmpty && rig.returns == 0)
        model.setPasswordEntryPresented(false)
        // Some may still be on their way.
        #expect(model.holdsKeysBack && model.uiState.passwordEntryStop == nil)
        try await waitUntil { !model.holdsKeysBack }
        model.insertText("x")
        #expect(rig.typed == "x")
    }

    /// The next connection may be there at once.
    @Test(arguments: ["drops", "is suspended"]) func theEntryStopsWithTheConnectionAndKeepsTheKeyboard(then: String) async throws {
        let rig = try await rig(ssh: false), model = rig.model
        defer { model.disconnect() }
        try await open(rig)
        if then == "drops" {
            rig.session.simulateDisconnect(.connectionLost(detail: ""))
        } else {
            model.sceneDidEnterBackground()
            await model.backgroundTimeExpired()
            model.sceneWillEnterForeground()
        }
        try await waitUntil { rig.fixture.backend.sessions.count == 2 && model.acceptsInput }
        #expect(model.uiState.passwordEntryStop == .disconnected)
        try await expectNoKeys(model, rig.fixture.backend.sessions[1])
        model.disconnect()
        #expect(!model.uiState.isPasswordEntryPresented && model.uiState.passwordEntryStop == nil)
    }

    /// The button acts on what it was shown for.
    @Test(arguments: [false, true]) func aChoiceForAFieldThatHasGoneDoesNothing(comesBack: Bool) async throws {
        let rig = try await rig(ssh: false), model = rig.model
        defer { model.disconnect() }
        let shown = try #require(model.unlockOffer)
        rig.session.simulateNotice(.remoteSecureInput(false))
        try await waitUntil { model.unlockOffer == nil }
        if comesBack {
            rig.session.simulateNotice(.remoteSecureInput(true))
            try await waitUntil { model.unlockOffer != nil }
        }
        model.enterPassword(for: shown)
        #expect(!model.uiState.isPasswordEntryPresented)
        model.submitPasswordEntry("another")
        model.answerUnlockOffer(shown)
        try await Task.sleep(for: .milliseconds(300))
        #expect(rig.typed.isEmpty)
        guard comesBack else { return }
        model.enterPassword(for: try #require(model.unlockOffer))
        #expect(model.uiState.isPasswordEntryPresented)
        model.submitPasswordEntry("another")
        #expect(rig.typed == "another")
    }

    @Test func anEntrySentDuringAPasteIsToldToWait() async throws {
        let rig = try await rig(ssh: true), model = rig.model
        defer { model.disconnect() }
        let sync = HeldClipboard(succeeds: true)
        model.clipboard.connected(sync, isEncrypted: true)
        model.paste("first", changeCount: nil)
        try await waitUntil { sync.isHoldingASend }
        try await open(rig)
        model.submitPasswordEntry("another")
        try await waitUntil { model.banner != nil }
        #expect(model.banner?.title == "Waiting for Text" && rig.typed.isEmpty)
        sync.finishSend()
        try await Task.sleep(for: .milliseconds(300))
        #expect(rig.typed.isEmpty)
    }

    // MARK: The computer's own password

    // Only SSH tells us which app is in front.
    private nonisolated static func changes(_ kinds: String...) -> [(kind: String, ssh: Bool)] {
        kinds.flatMap { [($0, false), ($0, true)] } + [("another app", true)]
    }

    /// Checks that the Mac still asks for the same thing before typing a saved password.
    @Test(arguments: changes("nothing", "another field", "no field", "lock"), [false, true])
    func aSavedPasswordIsTypedOnlyWhileTheMacAsksForTheSame(_ change: (kind: String, ssh: Bool), fromMenu: Bool) async throws {
        let owner = HeldOwner(), rig = try await rig(ssh: change.ssh, owner: owner), model = rig.model
        defer { model.disconnect() }
        try await choose(rig, owner, fromMenu: fromMenu) {
            switch change.kind {
            case "another field":
                rig.session.simulateNotice(.remoteSecureInput(false))
                rig.session.simulateNotice(.remoteSecureInput(true))
            case "another app": rig.mac?.change { $0.front = "com.apple.mail" }
            case "no field":
                rig.mac?.change { $0.asksForPassword = false }
                rig.session.simulateNotice(.remoteSecureInput(false))
            case "lock":
                rig.mac?.change { $0.isLocked = true }
                rig.session.simulateNotice(.remoteScreenLocked(true))
            default: break
            }
        }
        #expect(rig.typed == (change.kind == "nothing" ? "demo" : "") && rig.returns == 0)
        #expect(model.banner?.title == (change.kind == "nothing" ? nil : "Password Not Typed"))
    }

    @Test(arguments: [false, true], [false, true]) func aSavedPasswordForTheLockScreenIsCheckedBeforeTyping(ssh: Bool, fromMenu: Bool) async throws {
        let owner = HeldOwner(), rig = try await rig(ssh: ssh, owner: owner, asks: .remoteScreenLocked(true)), model = rig.model
        defer { model.disconnect() }
        try await choose(rig, owner, fromMenu: fromMenu) {
            rig.mac?.change { ($0.isLocked, $0.asksForPassword) = (false, true) }
            rig.session.simulateNotice(.remoteScreenLocked(false))
            rig.session.simulateNotice(.remoteSecureInput(true))
        }
        #expect(rig.typed.isEmpty && rig.returns == 0 && model.banner?.title == "Password Not Typed")
    }

    /// The Mac can't be asked any more by the time its displays are awake. What it says by itself counts then.
    @Test(arguments: ["apps are turned off", "the connection drops"], [false, true])
    func aSavedPasswordIsCheckedWithoutSSHToo(then: String, fromMenu: Bool) async throws {
        let rig = try await rig(ssh: true, asks: nil), model = rig.model
        defer { model.disconnect() }
        rig.mac?.change { $0.isLocked = true }
        rig.session.simulateNotice(.remoteSecureInput(true))
        try await waitUntil { model.unlockOffer?.reason == .lockScreen }
        rig.session.simulateTakingInput(false)
        if fromMenu { model.pasteLoginPassword() } else { model.answerUnlockOffer() }
        try await waitUntil { model.isWaitingToTypePassword }
        if then == "apps are turned off" { model.setShowsWindows(false) } else { await rig.connector?.handles[0].close() }
        rig.mac?.change { ($0.isLocked, $0.asksForPassword) = (false, false) }
        rig.session.simulateNotice(.remoteSecureInput(false))
        try await Task.sleep(for: .milliseconds(100))
        rig.session.simulateTakingInput(true)
        try await waitUntil { !model.isAnsweringUnlockOffer }
        try await Task.sleep(for: .milliseconds(300))
        #expect(rig.typed.isEmpty && rig.returns == 0 && model.banner?.title == "Password Not Typed")
    }

    /// Where the Mac tells of no password field, the person chose the place.
    @Test(arguments: changes("nothing", "a field", "lock"))
    func theMenusPasswordIsCheckedBeforeTyping(changed: String, ssh: Bool) async throws {
        let owner = HeldOwner(), rig = try await rig(ssh: ssh, owner: owner, asks: nil), model = rig.model
        defer { model.disconnect() }
        try await choose(rig, owner, fromMenu: true) {
            switch changed {
            case "another app": rig.mac?.change { $0.front = "com.apple.mail" }
            case "a field": rig.session.simulateNotice(.remoteSecureInput(true))
            case "lock": rig.session.simulateNotice(.remoteScreenLocked(true))
            default: break
            }
        }
        #expect(rig.typed == (changed == "nothing" ? "demo" : ""))
        #expect(model.banner?.title == (changed == "nothing" ? nil : "Password Not Typed"))
    }

    /// Yes if it is asked first.
    private func chooseFromMenu(_ model: SessionModel) async throws {
        let isAsked = model.unlockOffer == nil
        model.pasteLoginPassword()
        guard isAsked else { return }
        try await waitUntil { model.uiState.asksBeforeLoginPassword }
        try await Task.sleep(for: .seconds(SessionModel.questionPatience))
        model.answerLoginPasswordQuestion(types: true)
    }

    /// Chooses the password, and makes `change` before the check.
    private func choose(_ rig: Rig, _ owner: HeldOwner, fromMenu: Bool, change: () -> Void) async throws {
        let model = rig.model
        // As when MiniBook has been in the background since.
        model.prompts.lockProtectedSecrets()
        owner.agrees.withLock { $0 = false }
        owner.isAsked.withLock { $0 = false }
        if fromMenu { try await chooseFromMenu(model) } else { model.answerUnlockOffer() }
        try await waitUntil { owner.isAsked.withLock { $0 } }
        // Time for the Mac's own answers.
        try await Task.sleep(for: .milliseconds(400))
        change()
        try await Task.sleep(for: .milliseconds(200))
        owner.agrees.withLock { $0 = true }
        try await waitUntil { !model.isAnsweringUnlockOffer }
        try await Task.sleep(for: .milliseconds(200))
    }

    /// Heard before the password is sent, or only as it is.
    @Test(arguments: [false, true]) func anotherUsersScreenIsReported(isHeardFirst: Bool) async throws {
        let owner = HeldOwner(), rig = try await rig(ssh: true, owner: owner, asks: .remoteScreenLocked(true)), model = rig.model, mac = try #require(rig.mac)
        defer { model.disconnect() }
        try await waitUntil { model.isLockedAtItsScreen }
        model.prompts.lockProtectedSecrets()
        owner.agrees.withLock { $0 = false }
        owner.isAsked.withLock { $0 = false }
        model.answerUnlockOffer()
        try await waitUntil { owner.isAsked.withLock { $0 } }
        mac.change { $0.user = "someone" }
        if isHeardFirst { try await waitUntil { !model.isLockedAtItsScreen } }
        owner.agrees.withLock { $0 = true }
        try await waitUntil { !model.isAnsweringUnlockOffer }
        #expect(rig.typed.isEmpty && rig.returns == 0)
        #expect(model.unlockOffer == nil && model.banner?.title == "Password Not Typed")
    }

    /// What the Mac hasn't said yet as the password is sent.
    @Test(arguments: ["closed", "locked", "another app", "another user", "silent"]) func theMacIsAskedRightBeforeTyping(state: String) async throws {
        let rig = try await rig(ssh: true), model = rig.model
        defer { model.disconnect() }
        try await open(rig)
        rig.mac?.change {
            switch state {
            case "closed": $0.asksForPassword = false
            case "locked": $0.isLocked = true
            case "another app": $0.front = "com.apple.mail"
            case "another user": $0.user = "someone"
            default: break
            }
        }
        rig.line.isSilent.withLock { $0 = state == "silent" }
        try await submitted(rig)
        #expect(rig.typed.isEmpty && rig.returns == 0 && model.banner?.title == "Password Not Typed")
        #expect(model.unlockOffer != nil, "offered again while the Mac reports a field")
    }

    /// From Paste, with no field that the Mac tells of: where it goes is the person's choice, as before.
    @Test func withoutARequestItIsTypedAsBefore() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        model.setPasswordEntryPresented(true)
        model.submitPasswordEntry("another")
        let session = fixture.backend.sessions[0]
        #expect(session.receivedInput.contains(.text("another")) && !model.isReturnAwaited)
    }

    @Test(arguments: changes("nothing", "a field", "lock"))
    func anEntryWithoutARequestIsCheckedBeforeTyping(changed: String, ssh: Bool) async throws {
        let rig = try await rig(ssh: ssh, asks: nil), model = rig.model
        defer { model.disconnect() }
        try await open(rig)
        switch changed {
        case "another app": rig.mac?.change { $0.front = "com.apple.mail" }
        case "a field":
            let before = model.secureInputNotices
            rig.session.simulateNotice(.remoteSecureInput(true))
            try await waitUntil { model.secureInputNotices > before }
        case "lock":
            rig.mac?.change { $0.isLocked = true }
            rig.session.simulateNotice(.remoteScreenLocked(true))
            try await waitUntil { model.isRemoteScreenLocked }
        default: break
        }
        try await submitted(rig)
        #expect(rig.typed == (changed == "nothing" ? "another" : "") && rig.returns == 0)
        #expect(model.banner?.title == (changed == "nothing" ? nil : "Password Not Typed"))
    }

    // MARK: Events in order

    /// Returns once the notice has arrived, without giving up the thread it is called on.
    nonisolated private static func send(_ notice: SessionNotice, from session: SimulatedSession, to arrived: ArrivedEvents) {
        session.simulateNotice(notice)
        let start = ContinuousClock.now
        while arrived.count == 0, ContinuousClock.now - start < .seconds(5) {}
    }

    /// The app in front as the password was typed is the one that counts.
    @Test func returnFollowsTheMacsLastAnswer() async throws {
        let rig = try await rig(ssh: true), model = rig.model, mac = try #require(rig.mac)
        defer { model.disconnect() }
        model.setInputPanel(.trackpad)
        model.setReturnAccessibility(voiceOver: true, switchControl: false)
        model.macDesk.beginWatching()
        try await waitUntil { model.macDesk.state?.frontApp == "com.apple.Safari" }
        model.macDesk.endWatching()
        mac.change { $0.front = "com.apple.mail" }
        try await open(rig)
        try await submitted(rig)
        let button = try #require(model.passwordReturn)
        model.macDesk.beginWatching()
        defer { model.macDesk.endWatching() }
        try await waitUntil { model.macDesk.state?.frontApp == "com.apple.mail" }
        #expect(model.passwordReturn == button)
        mac.change { $0.front = "com.apple.Safari" }
        _ = await model.macDesk.look()
        try await waitUntil { model.uiState.passwordReturn == nil }
        #expect(rig.typed == "another" && rig.returns == 0)
    }

    /// The event is collected but not handled yet.
    @Test(arguments: [SessionNotice.remoteScreenLocked(true), .remoteSecureInput(true)], [false, true])
    func anEntryUsesCurrentState(notice: SessionNotice, ssh: Bool) async throws {
        let rig = try await rig(ssh: ssh, asks: nil), model = rig.model
        defer { model.disconnect() }
        try await open(rig)
        let arrived = try #require(model.arrivedEvents)
        try await waitUntil { arrived.count == 0 }
        Self.send(notice, from: rig.session, to: arrived)
        #expect(arrived.count > 0 && !model.isRemoteScreenLocked)
        model.submitPasswordEntry("another")
        #expect(arrived.count == 0 && model.banner?.title == "Password Not Typed")
        try await Task.sleep(for: .milliseconds(300))
        #expect(rig.typed.isEmpty && rig.returns == 0)
    }

    /// Each way to enter a password, with an event collected during the last look.
    @Test(arguments: [
        ("entry", nil, .remoteSecureInput(true)), ("entry", nil, .remoteScreenLocked(true)),
        ("entry", .remoteSecureInput(true), .remoteSecureInput(false)),
        ("offer", .remoteSecureInput(true), .remoteSecureInput(false)), ("offer", .remoteSecureInput(true), .remoteScreenLocked(true)),
        ("menu", nil, .remoteSecureInput(true)), ("menu", nil, .remoteScreenLocked(true)),
        ("menu", .remoteSecureInput(true), .remoteSecureInput(false)),
    ] as [(String, SessionNotice?, SessionNotice)], [false, true])
    func passwordStepsUseCurrentState(_ way: (from: String, asks: SessionNotice?, notice: SessionNotice), ssh: Bool) async throws {
        let rig = try await rig(ssh: ssh, asks: way.asks), model = rig.model, session = rig.session
        defer { model.disconnect() }
        if way.asks == nil { rig.mac?.change { $0.asksForPassword = false } }
        switch way.from {
        case "entry": try await open(rig)
        case "menu" where way.asks == nil: try await asked(rig)
        default: break
        }
        let arrived = try #require(model.arrivedEvents)
        try await waitUntil { arrived.count == 0 }
        model.leavesEventsWaiting = true
        let isSent = Mutex(false), looks = Mutex(0), last = way.from == "entry" ? 1 : 2
        if ssh {
            // With the Mac's last answer, which is from before. Without the entry, where it goes is asked first.
            rig.line.onAsk.withLock {
                $0 = { command in
                    guard command == MacCommand.consoleAndLook.commandLine, looks.withLock({ $0 += 1; return $0 }) == last else { return }
                    isSent.withLock { $0 = true }
                    Self.send(way.notice, from: session, to: arrived)
                }
            }
        } else {
            isSent.withLock { $0 = true }
            Self.send(way.notice, from: session, to: arrived)
        }
        switch way.from {
        case "entry": model.submitPasswordEntry("another")
        case "offer": model.answerUnlockOffer()
        default: if way.asks == nil { model.answerLoginPasswordQuestion(types: true) } else { model.pasteLoginPassword() }
        }
        try await waitUntil { isSent.withLock { $0 } && !model.isAnsweringUnlockOffer && !model.isWaitingToTypePassword }
        #expect(arrived.count == 0 && rig.typed.isEmpty && rig.returns == 0)
        #expect(model.banner?.title == "Password Not Typed" || model.uiState.passwordEntryStop == .fieldClosed)
    }

    /// Without SSH, a lock screen that has gone, or whose field has.
    @Test(arguments: [SessionNotice.remoteScreenLocked(false), .remoteSecureInput(false)])
    func unlockUsesCurrentState(notice: SessionNotice) async throws {
        let rig = try await rig(ssh: false, asks: .remoteScreenLocked(true)), model = rig.model
        defer { model.disconnect() }
        let arrived = try #require(model.arrivedEvents)
        model.leavesEventsWaiting = true
        Self.send(notice, from: rig.session, to: arrived)
        model.answerUnlockOffer()
        try await waitUntil { !model.isAnsweringUnlockOffer }
        #expect(arrived.count == 0 && rig.typed.isEmpty && model.banner?.title == "Password Not Typed")
    }

    /// A field that the Mac says closed must be found open as often as before, from then on.
    @Test func looksAtALockScreenStartAgainAfterANotice() async throws {
        let rig = try await rig(ssh: true, asks: .remoteScreenLocked(true)), model = rig.model, session = rig.session
        defer { model.disconnect() }
        let arrived = try #require(model.arrivedEvents)
        try await waitUntil { arrived.count == 0 }
        model.leavesEventsWaiting = true
        let looks = Mutex(0), isTapped = Mutex(false), last = SessionModel.looksAtOpenField + 1
        rig.line.onAsk.withLock {
            $0 = { command in
                guard command == MacCommand.console.commandLine, isTapped.withLock({ $0 }),
                      !session.receivedInput.contains(where: { if case .text = $0 { true } else { false } }) else { return }
                let look = looks.withLock { $0 += 1; return $0 }
                if look == last { Self.send(.remoteSecureInput(false), from: session, to: arrived) }
            }
        }
        isTapped.withLock { $0 = true }
        model.answerUnlockOffer()
        try await waitUntil { !rig.typed.isEmpty }
        #expect(rig.typed == "demo" && looks.withLock { $0 } >= last + SessionModel.looksAtOpenField)
    }

    @Test func eventsAreHandledInOrderAndOnce() async throws {
        let rig = try await rig(ssh: false, asks: nil), model = rig.model
        defer { model.disconnect() }
        try await open(rig)
        let arrived = try #require(model.arrivedEvents), before = model.secureInputNotices
        try await waitUntil { arrived.count == 0 }
        model.leavesEventsWaiting = true
        for isOn in [true, false, true] {
            rig.session.simulateNotice(.remoteScreenLocked(isOn))
            rig.session.simulateNotice(.remoteSecureInput(isOn))
        }
        try await waitUntil { arrived.count == 6 }
        #expect(model.secureInputNotices == before && !model.isRemoteScreenLocked)
        model.submitPasswordEntry("another")
        #expect(model.isRemoteScreenLocked && model.secureInputNotices == before + 3 && arrived.count == 0)
        model.leavesEventsWaiting = false
        rig.session.simulateNotice(.remoteScreenLocked(false))
        try await waitUntil { !model.isRemoteScreenLocked }
        #expect(model.secureInputNotices == before + 3 && rig.typed.isEmpty)
    }

    /// The end of the connection is among what has arrived, and more after it.
    @Test func whatIsLeftOfAConnectionNeverReachesTheNext() async throws {
        let rig = try await rig(ssh: false, asks: nil), model = rig.model
        defer { model.disconnect() }
        try await open(rig)
        let arrived = try #require(model.arrivedEvents)
        try await waitUntil { arrived.count == 0 }
        model.leavesEventsWaiting = true
        rig.session.simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { arrived.count > 0 }
        arrived.append(.notice(.remoteScreenLocked(true)))
        model.submitPasswordEntry("another")
        #expect(model.phase != .connected && model.arrivedEvents == nil && arrived.count > 0)
        model.leavesEventsWaiting = false
        try await waitUntil { rig.fixture.backend.sessions.count == 2 && model.acceptsInput }
        try await settle()
        #expect(!model.isRemoteScreenLocked && model.arrivedEvents !== arrived)
        #expect(rig.typed.isEmpty && !rig.fixture.backend.sessions[1].receivedInput.contains(.text("another")))
    }

    // MARK: Asking first

    /// Login Password from the menu, up to the question.
    private func asked(_ rig: Rig) async throws {
        rig.model.pasteLoginPassword()
        try await waitUntil { rig.model.uiState.asksBeforeLoginPassword }
        #expect(!rig.model.isAnsweringUnlockOffer && !rig.model.isWaitingToTypePassword)
        try await Task.sleep(for: .seconds(SessionModel.questionPatience))
    }

    /// Whether the Mac can't be asked, says that no password field is open, or doesn't answer.
    @Test(arguments: ["without SSH", "no field", "silent", "silent throughout", "another user"], [false, true])
    func whereNoPasswordFieldIsKnownThePersonIsAskedFirst(what: String, types: Bool) async throws {
        let rig = try await rig(ssh: what != "without SSH", asks: nil), model = rig.model
        defer { model.disconnect() }
        rig.mac?.change {
            $0.asksForPassword = false
            if what == "another user" { $0.user = "someone" }
        }
        rig.line.isSilent.withLock { $0 = what.hasPrefix("silent") }
        try await asked(rig)
        if what == "silent" { rig.line.isSilent.withLock { $0 = false } }
        let count = rig.session.receivedInput.count
        model.pressKey(.returnOrEnter)
        model.insertText("\n")
        model.keyDown(.returnOrEnter, source: .hardware)
        model.keyUp(.returnOrEnter, source: .hardware)
        #expect(!model.perform(ShortcutCatalog.spotlight))
        model.pasteLoginPassword()
        try await Task.sleep(for: .milliseconds(200))
        #expect(model.uiState.asksBeforeLoginPassword && model.holdsKeysBack && rig.session.receivedInput.count == count)
        // Without a first answer there is nothing to compare with.
        let isTyped = types && what != "silent"
        model.answerLoginPasswordQuestion(types: types)
        #expect(!model.uiState.asksBeforeLoginPassword && model.holdsKeysBack)
        try await waitUntil { isTyped ? !rig.typed.isEmpty : types ? model.banner != nil : !model.holdsKeysBack }
        try await Task.sleep(for: .milliseconds(300))
        #expect(rig.typed == (isTyped ? "demo" : "") && rig.returns == 0 && model.banner?.title == (types && !isTyped ? "Password Not Typed" : nil))
        model.answerLoginPasswordQuestion(types: true)
        try await Task.sleep(for: .milliseconds(200))
        #expect(rig.typed == (isTyped ? "demo" : ""), "answered once")
    }

    /// Whichever way the Mac says it.
    @Test(arguments: ["its field", "its field over SSH", "its lock over SSH"]) func aKnownPlaceIsNotAskedAbout(what: String) async throws {
        let rig = try await rig(ssh: what != "its field", asks: what == "its field" ? .remoteSecureInput(true) : nil), model = rig.model
        defer { model.disconnect() }
        rig.mac?.change { if what == "its lock over SSH" { $0.isLocked = true } else { $0.asksForPassword = true } }
        model.pasteLoginPassword()
        try await waitUntil { !model.isAnsweringUnlockOffer }
        try await Task.sleep(for: .milliseconds(200))
        #expect(rig.typed == "demo" && rig.returns == 0 && !model.uiState.asksBeforeLoginPassword)
    }

    @Test(arguments: [SessionNotice.remoteSecureInput(true), .remoteScreenLocked(true)], [false, true])
    func aQuestionGoesWhenTheMacReportsSomethingElse(notice: SessionNotice, ssh: Bool) async throws {
        let rig = try await rig(ssh: ssh, asks: nil), model = rig.model
        defer { model.disconnect() }
        try await asked(rig)
        rig.session.simulateNotice(notice)
        try await waitUntil { !model.uiState.asksBeforeLoginPassword }
        #expect(model.banner?.title == "Password Not Typed" && model.holdsKeysBack)
        model.answerLoginPasswordQuestion(types: true)
        try await Task.sleep(for: .milliseconds(300))
        #expect(rig.typed.isEmpty)
    }

    @Test(arguments: ["the field", "the app in front"]) func anAnswerIsOnlyForWhatWasAsked(changed: String) async throws {
        let rig = try await rig(ssh: true, asks: nil), model = rig.model
        defer { model.disconnect() }
        rig.mac?.change { $0.asksForPassword = false }
        try await asked(rig)
        rig.mac?.change { if changed == "the field" { $0.asksForPassword = true } else { $0.front = "com.apple.mail" } }
        model.answerLoginPasswordQuestion(types: true)
        try await waitUntil { model.banner != nil }
        #expect(rig.typed.isEmpty && model.banner?.title == "Password Not Typed")
    }

    @Test func aQuestionGoesWithTheConnection() async throws {
        let rig = try await rig(ssh: false, asks: nil), model = rig.model
        defer { model.disconnect() }
        try await asked(rig)
        rig.session.simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { !model.uiState.asksBeforeLoginPassword }
        try await waitUntil { rig.fixture.backend.sessions.count == 2 && model.acceptsInput }
        model.answerLoginPasswordQuestion(types: true)
        try await Task.sleep(for: .milliseconds(300))
        #expect(rig.fixture.backend.sessions[1].receivedInput.isEmpty)
    }

    @Test func aQuestionTakesAYesAfterAMoment() async throws {
        let rig = try await rig(ssh: false, asks: nil), model = rig.model
        defer { model.disconnect() }
        model.pasteLoginPassword()
        model.answerLoginPasswordQuestion(types: true)
        #expect(model.uiState.asksBeforeLoginPassword)
        model.answerLoginPasswordQuestion(types: false)
        #expect(!model.uiState.asksBeforeLoginPassword, "no is taken at once")
        try await asked(rig)
        model.answerLoginPasswordQuestion(types: true)
        try await waitUntil { rig.typed == "demo" }
    }

    @Test(arguments: ["touch", "trackpad", "mouse", "pencil"])
    func theDesktopTakesClicksAMomentAfterAQuestionEndsByItself(with input: String) async throws {
        let rig = try await rig(ssh: false, asks: nil), model = rig.model
        defer { model.disconnect() }
        model.stageLayoutChanged(size: CGSize(width: 800, height: 600), safeArea: .zero, deviceScale: 2)
        let place = ViewPoint(x: 400, y: 300)
        var presses: Int { rig.session.receivedInput.count { if case .pointer(let event) = $0 { !event.buttons.isEmpty } else { false } } }
        func send(_ phase: TouchSample.Phase, _ time: Double) {
            let sample = TouchSample(id: 7, phase: phase, location: place, timestamp: time)
            switch input {
            case "mouse": model.pointerButtons(phase == .ended ? [] : .primary, at: place)
            case "pencil": model.pencil(sample)
            default: model.handleTouches([sample], on: input == "touch" ? .stage : .deck, hitTested: input == "trackpad")
            }
        }
        func tap(_ time: Double) { send(.began, time); send(.ended, time + 0.05) }
        try await asked(rig)
        model.answerLoginPasswordQuestion(types: false)
        tap(1)
        try await waitUntil { presses > 0 }
        try await Task.sleep(for: .milliseconds(600))

        try await asked(rig)
        rig.session.simulateNotice(.remoteSecureInput(true))
        try await waitUntil { !model.uiState.asksBeforeLoginPassword }
        let before = presses
        tap(10)
        send(.began, 10.2)
        #expect(model.holdsKeysBack, "still that moment")
        try await waitUntil { !model.holdsKeysBack }
        // Down since then, it is left out until it is lifted.
        send(.moved, 10.9)
        send(.ended, 11)
        try await Task.sleep(for: .milliseconds(500))
        #expect(presses == before)
        tap(20)
        try await waitUntil { presses > before }
        try await waitUntil { if case .pointer(let last) = rig.session.receivedInput.last(where: { if case .pointer = $0 { true } else { false } }) { last.buttons.isEmpty } else { false } }
    }

    @Test func appsStayAsTheyAreDuringAQuestion() async throws {
        let rig = try await rig(ssh: true, asks: nil), model = rig.model, mac = try #require(rig.mac)
        defer { model.disconnect() }
        mac.change { $0.asksForPassword = false }
        model.macDesk.beginWatching()
        defer { model.macDesk.endWatching() }
        try await waitUntil { model.frontApp != nil }
        let front = try #require(model.frontApp?.id), hide = MacCommand.hide(front).commandLine
        try await asked(rig)
        #expect(model.run(.remoteAction(.missionControl)) == .disabled)
        model.hideApp(front)
        try await Task.sleep(for: .milliseconds(200))
        #expect(!mac.current.asked.contains(hide) && model.uiState.asksBeforeLoginPassword)
        model.answerLoginPasswordQuestion(types: false)
        try await waitUntil { !model.holdsKeysBack }
        #expect(model.run(.remoteAction(.missionControl)) == .done)
    }

    /// Without SSH the Mac's report counts.
    @Test(arguments: [false, true]) func aReportedFieldIsLookedForOverSSH(ssh: Bool) async throws {
        let rig = try await rig(ssh: ssh), model = rig.model
        defer { model.disconnect() }
        rig.mac?.change { $0.asksForPassword = false }
        model.pasteLoginPassword()
        try await waitUntil { ssh ? model.uiState.asksBeforeLoginPassword : rig.typed == "demo" }
        try await Task.sleep(for: .milliseconds(300))
        #expect(rig.typed == (ssh ? "" : "demo") && model.uiState.asksBeforeLoginPassword == ssh)
    }

    @Test func aFieldInASecondSessionIsAskedAbout() async throws {
        let rig = try await rig(ssh: true, asks: nil), model = rig.model
        defer { model.disconnect() }
        rig.mac?.change { ($0.user, $0.asksForPassword, $0.behind) = ("someone", false, ("demo", 501)) }
        try await asked(rig)
        #expect(rig.typed.isEmpty)
        model.answerLoginPasswordQuestion(types: true)
        try await waitUntil { rig.typed == "demo" }
    }

    /// Any computer but Omarchy.
    @Test(arguments: [false, true]) func plainVNCIsAskedAbout(types: Bool) async throws {
        var fixture = try Fixture([fastScenario(.genericVNC)])
        fixture.computer.backendID = BackendID.vnc
        fixture.repository.save(fixture.computer, now: Date())
        fixture.vnc = RecordingBackend([fastScenario(.genericVNC)], id: BackendID.vnc)
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        #expect(model.commandContext.desktop == .other && model.hasLoginPassword)
        model.pasteLoginPassword()
        try await settle()
        #expect(model.uiState.asksBeforeLoginPassword && model.loginPasswordsTyped == 0)
        try await Task.sleep(for: .seconds(SessionModel.questionPatience))
        model.answerLoginPasswordQuestion(types: types)
        try await waitUntil { !model.isAnsweringUnlockOffer }
        try await settle()
        #expect(!model.uiState.asksBeforeLoginPassword && model.loginPasswordsTyped == (types ? 1 : 0))
        #expect(model.banner?.title != "Password Not Typed")
    }

    // MARK: Whose field it is

    @Test func theFieldIsReadLast() async throws {
        let rig = try await rig(ssh: true), mac = try #require(rig.mac)
        defer { rig.model.disconnect() }
        try await open(rig)
        let look = MacCommand.consoleAndLook.commandLine
        rig.line.onAsk.withLock { $0 = { if $0 == look { mac.change { $0.fieldOwner = 502 } } } }
        rig.line.dropped.withLock { $0 = look }
        try await submitted(rig)
        #expect(rig.typed.isEmpty && rig.model.banner?.title == "Password Not Typed")
    }

    /// The app changes just before it is asked for last.
    @Test(arguments: [false, true]) func theAppInFrontIsReadLast(changes: Bool) async throws {
        let rig = try await rig(ssh: true, asks: nil), model = rig.model, mac = try #require(rig.mac)
        defer { model.disconnect() }
        mac.change { $0.asksForPassword = false }
        try await asked(rig)
        // After the yes: where it goes, then the check.
        let look = MacCommand.consoleAndLook.commandLine, looks = Mutex(0)
        rig.line.onAsk.withLock { $0 = { command in
            guard command == look, looks.withLock({ $0 += 1; return $0 }) == 2, changes else { return }
            mac.change { $0.front = "com.apple.MobileSMS" }
        } }
        model.answerLoginPasswordQuestion(types: true)
        try await waitUntil { !model.isAnsweringUnlockOffer }
        #expect(looks.withLock { $0 } == 2 && (mac.current.front == "com.apple.MobileSMS") == changes)
        #expect(rig.typed == (changes ? "" : "demo") && model.banner?.title == (changes ? "Password Not Typed" : nil))
    }

    /// The first answer about the app in front is missing or late.
    @Test(arguments: ["entry", "menu"], [false, true])
    func theFrontAppIsComparedWithTheFirstAnswer(way: String, isLate: Bool) async throws {
        let rig = try await rig(ssh: true, asks: nil), model = rig.model, mac = try #require(rig.mac), look = MacCommand.consoleAndLook.commandLine
        defer { model.disconnect() }
        mac.change { $0.asksForPassword = false }
        if way == "entry", isLate {
            // What is shown then is what was chosen for.
            model.macDesk.beginWatching()
            try await waitUntil { model.macDesk.shownFront != nil }
        } else {
            rig.line.dropped.withLock { $0 = look }
        }
        defer { if way == "entry", isLate { model.macDesk.endWatching() } }
        func change() {
            guard isLate else { return mac.change { $0.front = "com.apple.mail" } }
            rig.line.onAsk.withLock { $0 = { if $0 == look { mac.change { $0.front = "com.apple.mail" } } } }
        }
        if way == "entry" {
            if isLate { change() }
            model.setPasswordEntryPresented(true)
            try await waitUntil { isLate ? mac.current.front == "com.apple.mail" : rig.line.dropped.withLock { $0 } == nil }
            if !isLate { change() }
            try await submitted(rig)
        } else {
            try await asked(rig)
            #expect(rig.line.dropped.withLock { $0 } == nil)
            change()
            model.answerLoginPasswordQuestion(types: true)
            try await waitUntil { !model.isAnsweringUnlockOffer && !model.isWaitingToTypePassword && model.banner != nil || !rig.typed.isEmpty }
        }
        #expect(mac.current.front == "com.apple.mail" && rig.typed.isEmpty && model.banner?.title == "Password Not Typed")
    }

    /// One part of both answers is missing.
    @Test(arguments: ["entry", "menu"], [("the app", false), ("the app", true), ("the console", false), ("the console", true)])
    func partialAnswersAreCompared(way: String, _ state: (part: String, changes: Bool)) async throws {
        let rig = try await rig(ssh: true, asks: nil), model = rig.model, mac = try #require(rig.mac)
        defer { model.disconnect() }
        mac.change { $0.asksForPassword = false }
        rig.line.cut.withLock { $0 = (state.part, .max) }
        if way == "entry" { try await open(rig) } else { try await asked(rig) }
        if state.changes { mac.change { $0.front = "com.apple.mail" } }
        if way == "entry" { try await submitted(rig) } else {
            model.answerLoginPasswordQuestion(types: true)
            try await waitUntil { !model.isAnsweringUnlockOffer && !model.isWaitingToTypePassword }
        }
        let isTyped = state.part == "the app" || !state.changes
        if state.part == "the app" {
            // An answer without the app is one all the same.
            #expect(mac.current.asked.count { $0 == MacCommand.consoleAndLook.commandLine } == (way == "entry" ? 2 : 3))
        }
        #expect(rig.typed == (isTyped ? way == "entry" ? "another" : "demo" : "") && model.banner?.title == (isTyped ? nil : "Password Not Typed"))
    }

    /// The first answer and the next are both lost.
    @Test func aLostLastAnswerIsAskedForOnceMore() async throws {
        let rig = try await rig(ssh: true, asks: nil), model = rig.model, mac = try #require(rig.mac), look = MacCommand.consoleAndLook.commandLine
        defer { model.disconnect() }
        mac.change { $0.asksForPassword = false }
        rig.line.dropped.withLock { $0 = look }
        model.setPasswordEntryPresented(true)
        try await waitUntil { rig.line.dropped.withLock { $0 } == nil }
        mac.change { $0.front = "com.apple.mail" }
        rig.line.dropped.withLock { $0 = look }
        try await submitted(rig)
        #expect(rig.line.dropped.withLock { $0 } == nil)
        #expect(rig.typed.isEmpty && model.banner?.title == "Password Not Typed")
    }

    /// There was nobody to ask as the entry opened.
    @Test func anEntryOpenedBeforeSSHIsThereHasNoFirstAnswer() async throws {
        let rig = try await rig(ssh: true, asks: nil), model = rig.model, mac = try #require(rig.mac)
        defer { model.disconnect() }
        mac.change { $0.asksForPassword = false }
        model.setShowsWindows(false)
        let count = mac.current.asked.count
        try await open(Rig(line: rig.line, mac: nil, connector: nil, fixture: rig.fixture, model: model))
        #expect(mac.current.asked.count == count)
        model.setShowsWindows(true)
        try await waitUntil { model.macDesk.state != nil && !model.isOpeningWindows }
        #expect(model.uiState.isPasswordEntryPresented)
        mac.change { $0.front = "com.apple.mail" }
        try await submitted(rig)
        #expect(rig.typed.isEmpty && model.banner?.title == "Password Not Typed")
    }

    /// After a click the app shown before isn't used.
    @Test func inputMakesTheShownAppOutdated() async throws {
        let rig = try await rig(ssh: true, asks: nil), model = rig.model, mac = try #require(rig.mac)
        defer { model.disconnect() }
        mac.change { $0.asksForPassword = false }
        model.macDesk.beginWatching()
        defer { model.macDesk.endWatching() }
        try await waitUntil { model.macDesk.shownFront != nil }
        model.macDesk.personActed()
        mac.change { $0.front = "com.apple.mail" }
        try await open(rig)
        try await submitted(rig)
        #expect(rig.typed == "another" && model.banner == nil)
    }

    /// Without an answer over SSH at first.
    @Test func aReportedFieldIsLookedForAgainBeforeTyping() async throws {
        let owner = HeldOwner(), rig = try await rig(ssh: true, owner: owner), model = rig.model
        defer { model.disconnect() }
        rig.mac?.change { $0.asksForPassword = false }
        rig.line.isSilent.withLock { $0 = true }
        model.prompts.lockProtectedSecrets()
        owner.agrees.withLock { $0 = false }
        owner.isAsked.withLock { $0 = false }
        model.pasteLoginPassword()
        try await waitUntil { owner.isAsked.withLock { $0 } }
        rig.line.isSilent.withLock { $0 = false }
        owner.agrees.withLock { $0 = true }
        try await waitUntil { !model.isAnsweringUnlockOffer }
        #expect(rig.typed.isEmpty && model.banner?.title == "Password Not Typed")
    }

    /// The Mac tells which process has the password field.
    @Test(arguments: ["entry", "offer", "menu"], [("same", false), ("changed", false), ("same", true), ("changed", true)])
    func theFieldIsCheckedAgainBeforeTyping(way: String, _ field: (state: String, inSecondSession: Bool)) async throws {
        let isBehind = field.inSecondSession, changes = field.state == "changed"
        let owner = HeldOwner(), rig = try await rig(ssh: true, owner: owner), model = rig.model, mac = try #require(rig.mac)
        defer { model.disconnect() }
        if isBehind {
            mac.change { ($0.user, $0.behind) = ("someone", ("demo", 501)) }
        } else {
            mac.change { ($0.front, $0.fieldOwner) = (nil, 501) }
        }
        func change() {
            guard changes else { return }
            mac.change { if isBehind { $0.behind?.fieldOwner = 502 } else { $0.fieldOwner = 502 } }
        }
        if way == "entry" {
            model.setPasswordEntryPresented(true)
            try await Task.sleep(for: .milliseconds(400))
            change()
            try await submitted(rig)
        } else {
            try await choose(rig, owner, fromMenu: way == "menu", change: change)
        }
        #expect(rig.typed == (changes ? "" : way == "entry" ? "another" : "demo") && rig.returns == 0)
        #expect(model.banner?.title == (changes ? "Password Not Typed" : nil))
    }

    @Test(arguments: ["all", "the console", "the app"], [1, 2])
    func theAppInFrontIsAskedForOnceMore(without part: String, lost: Int) async throws {
        let rig = try await rig(ssh: true), model = rig.model
        defer { model.disconnect() }
        try await open(rig)
        rig.line.cut.withLock { $0 = (part, lost) }
        try await submitted(rig)
        #expect(rig.line.cut.withLock { $0.times } == 0)
        #expect(rig.typed == (lost == 1 ? "another" : "") && model.banner?.title == (lost == 1 ? nil : "Password Not Typed"))
    }

    @Test(arguments: [SessionNotice?.none, .remoteSecureInput(true), .remoteScreenLocked(true)])
    func anEntryIsRefusedDuringAPaste(asks: SessionNotice?) async throws {
        let rig = try await rig(ssh: false, asks: asks), model = rig.model
        defer { model.disconnect() }
        let sync = HeldClipboard(succeeds: true)
        model.clipboard.connected(sync, isEncrypted: true)
        model.paste("first", changeCount: nil)
        try await waitUntil { sync.isHoldingASend }
        try await open(rig)
        model.submitPasswordEntry("another")
        #expect(model.banner?.title == "Waiting for Text")
        sync.finishSend()
        try await Task.sleep(for: .milliseconds(300))
        #expect(rig.typed.isEmpty)
    }

    /// Unlocked by somebody else while the entry is open.
    @Test func oneOpenedAtTheLockScreenIsNotTypedOnceThatIsGone() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        session.simulateNotice(.remoteScreenLocked(true))
        try await waitUntil { model.isRemoteScreenLocked }
        model.setPasswordEntryPresented(true)
        session.simulateNotice(.remoteScreenLocked(false))
        try await waitUntil { !model.isRemoteScreenLocked }
        model.submitPasswordEntry("another")
        #expect(!session.receivedInput.contains(.text("another")) && model.banner?.title == "Password Not Typed")
    }
}
