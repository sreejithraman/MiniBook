// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopInteraction
import RemoteDesktopSimulated
import Testing
@testable import MiniBookKit

@MainActor
@Suite(.timeLimit(.minutes(2))) struct PasswordReturnTests {
    private let clock = StillClock { $0 >= .seconds(5) ? .held : .usual }

    private func connected(omarchy: Bool = false) async throws -> (SessionModel, SimulatedSession) {
        var scenario = fastScenario()
        if omarchy { scenario.desktopEnvironment = .hyprland }
        var fixture = try Fixture([scenario, scenario])
        fixture.clock = clock
        let model = try await fixture.connectedModel()
        let session = fixture.backend.sessions[0]
        session.simulateNotice(.remoteSecureInput(true))
        try await waitUntil { model.isRemoteSecureInputActive }
        return (model, session)
    }

    @Test func theTrackpadLeavesRoomForReturn() async throws {
        let (model, session) = try await connected()
        defer { model.disconnect() }
        model.setInputPanel(.trackpad)
        #expect(model.passwordReturn == nil)
        model.setPasswordEntryPresented(true)
        model.submitPasswordEntry("example")
        let button = try #require(model.passwordReturn)
        let start = clock.uptime
        model.pressPasswordReturn(button, beganAt: start)
        clock.advance(by: .seconds(1))
        model.pressPasswordReturn(button, beganAt: start)
        #expect(model.passwordReturn == button && session.receivedInput.last == .text("example"))
        model.show(SessionBanner(kind: .information, title: "Connected", message: ""))
        let count = session.receivedInput.count
        model.pressPasswordReturn(button, beganAt: clock.uptime)
        model.dismissBanner()
        model.pressPasswordReturn(button, beganAt: clock.uptime)
        #expect(model.passwordReturn == nil && !model.isReturnAwaited)
        let sent = session.receivedInput.dropFirst(count)
        #expect(sent.count == 2 && sent.allSatisfy { $0.key?.key == .returnOrEnter })
        #expect(sent.first?.key?.phase == .down && sent.last?.key?.phase == .up)
    }

    @Test func returnIsOfferedForSixSeconds() async throws {
        let (model, session) = try await connected()
        defer { model.disconnect() }
        let start = clock.uptime
        clock.advance(by: .seconds(1))
        model.typePassword("example")
        let button = try #require(model.passwordReturn)
        model.pressPasswordReturn(button, beganAt: start)
        try await waitUntil { self.clock.waits(for: .seconds(6)) == 1 }
        clock.advance(by: .seconds(5))
        #expect(model.passwordReturn == button)
        clock.advance(by: .seconds(1))
        try await waitUntil { model.uiState.passwordReturn == nil }
        model.pressPasswordReturn(button, beganAt: start + 5)
        #expect(model.passwordReturn == nil && model.isReturnAwaited && session.receivedInput.last == .text("example"))
    }

    @Test(arguments: KeyboardChoice.allCases, [false, true])
    func returnStaysWithTheKeyboard(_ choice: KeyboardChoice, alreadyOpen: Bool) async throws {
        let (model, _) = try await connected()
        defer { model.disconnect() }
        model.setLargeScreen(.pad)
        if alreadyOpen { model.setKeyboardChoice(choice) }
        model.typePassword("example")
        #expect((model.passwordReturn == nil) == alreadyOpen)
        if !alreadyOpen { model.setKeyboardChoice(choice) }
        #expect(model.uiState.showsKeyboard && model.passwordReturn == nil)
        model.setInputPanel(.trackpad)
        #expect(!model.uiState.showsKeyboard && model.passwordReturn == nil && model.isReturnAwaited)
    }

    @Test(arguments: [false, true])
    func returnFromThePasswordButtonOrAccessibility(accessibility: Bool) async throws {
        let (model, session) = try await connected()
        defer { model.disconnect() }
        if accessibility {
            model.setPasswordEntryPresented(true)
            model.submitPasswordEntry("example")
        } else {
            model.typePassword("example")
        }
        let button = try #require(model.passwordReturn)
        clock.advance(by: .milliseconds(499))
        let began = clock.uptime
        model.pressPasswordReturn(button, beganAt: accessibility ? nil : began)
        clock.advance(by: .milliseconds(2))
        model.pressPasswordReturn(button, beganAt: began)
        #expect(session.receivedInput.last == .text("example") && model.passwordReturn == button)
        model.pressPasswordReturn(button, beganAt: accessibility ? nil : clock.uptime)
        #expect(session.receivedInput.last?.key?.key == .returnOrEnter && model.passwordReturn == nil)
    }

    @Test func returnAppearsWhenMiniBookIsActive() async throws {
        let (model, _) = try await connected()
        defer { model.disconnect() }
        model.sceneDidResignActive()
        model.typePassword("example")
        clock.advance(by: .seconds(10))
        #expect(model.passwordReturn == nil)
        model.sceneDidBecomeActive()
        #expect(model.passwordReturn != nil)
        try await clock.runOut(.seconds(6))
        try await waitUntil { model.uiState.passwordReturn == nil }
    }

    @Test(arguments: ["entry", "visible", "activation", "new entry"], [false, true])
    func returnNeedsAComputerTakingInput(_ when: String, control: Bool) async throws {
        let (model, session) = try await connected()
        defer { model.disconnect() }
        if when == "entry" { session.simulateTakingInput(false, byChangingControl: control) }
        model.typePassword("example")
        let button = model.passwordReturn
        #expect((button == nil) == (when == "entry"))
        clock.advance(by: .seconds(1))
        session.simulateTakingInput(false, byChangingControl: control)
        #expect(model.passwordReturn == nil && session.isTakingInput == control)
        session.simulateTakingInput(true, byChangingControl: control)
        if when == "new entry" {
            model.typePassword("next")
            let next = try #require(model.passwordReturn)
            session.simulateNotice(.message("Connected"))
            try await waitUntil { model.banner?.title == "Connected" }
            #expect(model.passwordReturn == next)
        } else {
            if when == "activation", let button { model.pressPasswordReturn(button) }
            try await waitUntil { model.uiState.passwordReturn == nil }
            if let button { model.pressPasswordReturn(button) }
            #expect(session.receivedInput.last == .text("example"))
        }
    }

    @Test(arguments: [(.remoteSecureInput(false), 0), (.remoteScreenLocked(true), 0), (.message("Connected"), 1)] as [(SessionNotice, Int)])
    func returnUsesTheCurrentState(_ notice: SessionNotice, returns: Int) async throws {
        let (model, session) = try await connected()
        defer { model.disconnect() }
        let arrived = try #require(model.arrivedEvents)
        model.typePassword("example")
        let button = try #require(model.passwordReturn)
        clock.advance(by: .seconds(1))
        try await waitUntil { arrived.count == 0 }
        model.leavesEventsWaiting = true
        session.simulateNotice(notice)
        try await waitUntil { arrived.count == 1 }
        #expect(model.passwordReturn == button)
        model.pressPasswordReturn(button)
        model.pressPasswordReturn(button)
        #expect(arrived.count == 0 && model.passwordReturn == nil)
        #expect(session.receivedInput.count { $0.key?.key == .returnOrEnter && $0.key?.phase == .down } == returns)
    }

    @Test(arguments: [false, true])
    func thePointerAndTheReturnButton(omarchy: Bool) async throws {
        let (model, _) = try await connected(omarchy: omarchy)
        defer { model.disconnect() }
        model.typePassword("example")
        let button = try #require(model.passwordReturn)
        model.pointerMoved(to: ViewPoint(x: 100, y: 100))
        #expect(omarchy ? model.passwordReturn == nil : model.passwordReturn == button)
    }

    @Test(arguments: ["VoiceOver", "Switch Control"])
    func returnWithAssistiveTechnology(_ name: String) async throws {
        let (model, session) = try await connected()
        defer { model.disconnect() }
        model.typePassword("example")
        let button = try #require(model.passwordReturn)
        model.setReturnAccessibility(voiceOver: name == "VoiceOver", switchControl: name == "Switch Control")
        try await clock.runOut(.seconds(6))
        clock.advance(by: .seconds(30))
        #expect(model.passwordReturn == button && session.receivedInput.last == .text("example"))
        model.setReturnAccessibility(voiceOver: false, switchControl: false)
        #expect(model.passwordReturn == nil)
        model.setReturnAccessibility(voiceOver: true, switchControl: true)
        #expect(model.passwordReturn == nil)
        model.typePassword("another")
        let next = try #require(model.passwordReturn)
        clock.advance(by: .seconds(10))
        model.pressPasswordReturn(next)
        model.pressPasswordReturn(next)
        #expect(model.passwordReturn == nil && session.receivedInput.last?.key?.key == .returnOrEnter)
    }

    @Test func accessibilityKeepsOnlyACurrentButton() async throws {
        let (model, _) = try await connected()
        defer { model.disconnect() }
        model.typePassword("example")
        clock.advance(by: .seconds(6))
        model.setReturnAccessibility(voiceOver: true, switchControl: false)
        #expect(model.passwordReturn == nil)
    }

    @Test(arguments: ["field", "lock", "key", "click", "window", "incoming", "outgoing", "scroll", "panel", "scene", "connection", "keyboard", "entry", "password", "system"], [false, true])
    func returnBelongsToTheCurrentEntry(_ change: String, extended: Bool) async throws {
        let (model, session) = try await connected()
        defer { model.disconnect() }
        model.typePassword("example")
        let button = try #require(model.passwordReturn)
        if extended {
            model.setReturnAccessibility(voiceOver: false, switchControl: true)
            clock.advance(by: .seconds(10))
        } else {
            clock.advance(by: .seconds(1))
        }
        let start = clock.uptime
        #expect(model.passwordReturn == button)
        switch change {
        case "field":
            session.simulateNotice(.remoteSecureInput(false))
            try await waitUntil { !model.isRemoteSecureInputActive }
        case "lock":
            session.simulateNotice(.remoteScreenLocked(true))
            try await waitUntil { model.isRemoteScreenLocked }
        case "key": model.pressKey(.tab)
        case "click": model.pointerButtons(.primary, at: ViewPoint(x: 100, y: 100))
        case "window": #expect(model.perform(.missionControl))
        case "incoming":
            session.simulateRemoteDrag(paths: ["/Users/demo/Documents/Readme.txt"])
            try await waitUntil { model.fileDrags.remoteDrag != nil }
            session.simulateRemoteDragEnd()
            try await waitUntil { model.fileDrags.remoteDrag == nil }
        case "outgoing":
            #expect(model.fileDrags.dragMoved(names: ["note.txt"], to: ViewPoint(x: 100, y: 100)) == .copy)
            model.fileDrags.dragExited()
        case "system": model.setInputPanel(.systemKeyboard); model.setInputPanel(.trackpad)
        case "scroll": model.pointerScrolled(by: ViewVector(dx: 0, dy: -10), at: ViewPoint(x: 100, y: 100), phase: .none)
        case "panel": model.openMore(); model.controls.closeMore()
        case "scene": model.sceneDidResignActive(); model.sceneDidBecomeActive()
        case "connection":
            session.simulateDisconnect(.connectionLost(detail: ""))
            try await waitUntil { !model.isReturnAwaited }
        case "keyboard": model.setDeckDocked(true); model.setDeckDocked(false)
        case "entry": model.setPasswordEntryPresented(true); model.setPasswordEntryPresented(false)
        default: model.typePassword("another")
        }
        clock.advance(by: .seconds(1))
        let count = session.receivedInput.count
        model.pressPasswordReturn(button, beganAt: start)
        #expect(session.receivedInput.count == count)
        #expect(change == "password" ? model.passwordReturn != nil && model.passwordReturn != button : model.passwordReturn == nil)
    }
}
