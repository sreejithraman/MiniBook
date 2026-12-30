// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0
// Modified 2026-12-12 for MiniBook.

import Foundation
import RemoteDesktopCore
import RemoteDesktopInteraction
import RemoteDesktopSimulated
import Testing
@testable import MiniBookKit

@MainActor
@Suite struct SessionInputTests {

    @Test func aLocalDraftReleasesModifiersAndSendsOnlyOnConfirmation() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        let session = fixture.backend.sessions[0]
        model.setInputPanel(.trackpad)
        model.tapModifier(.command)
        model.setPresentedTool(.composeText)
        #expect(model.uiState.isComposingText)
        #expect(model.uiState.modifiers.isEmpty)
        #expect(session.receivedInput.last == .releaseAll)
        model.submitComposedText("")
        #expect(model.uiState.isComposingText)
        model.setPresentedTool(nil)
        model.submitComposedText("cancelled")
        #expect(model.inputTally.typed.isEmpty)
        model.setPresentedTool(.composeText)
        model.submitComposedText("an edited draft")
        model.submitComposedText("again")
        #expect(!model.uiState.isComposingText)
        #expect(model.inputTally.typed == "an edited draft")
        #expect(session.receivedInput.last == .text("an edited draft"))
        #expect(model.uiState.inputPanel == .trackpad)
        model.disconnect()
    }

    @Test func toolsWaitForThePasswordFieldAndFileBrowserToClose() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        model.setPasswordEntryPresented(true)
        #expect(!model.canPresent(.composeText) && !model.canPresent(.gestureGuide))
        model.setPresentedTool(.gestureGuide)
        #expect(model.uiState.presentedTool == nil)
        model.setPasswordEntryPresented(false)
        model.setFilesPresented(true)
        #expect(!model.canPresent(.composeText) && !model.canPresent(.gestureGuide))
        model.setFilesPresented(false)
        #expect(model.canPresent(.composeText) && model.canPresent(.gestureGuide))
    }

    @Test func aLocalDraftCannotGoToANewConnectionOrAReadOnlyScreen() async throws {
        var fixture = try Fixture()
        let model = try await fixture.connectedModel()
        model.setPresentedTool(.composeText)
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { !model.uiState.isComposingText }
        try await waitUntil { model.phase == .connected }
        model.submitComposedText("expired")
        #expect(model.inputTally.typed.isEmpty)
        model.disconnect()
        fixture.computer.observeOnly = true
        let observer = try await fixture.connectedModel()
        #expect(!observer.canPresent(.composeText) && observer.canPresent(.gestureGuide))
        observer.setPresentedTool(.composeText)
        #expect(!observer.uiState.isComposingText)
        observer.disconnect()
    }

    @Test(arguments: [true, false]) func applicationsCannotOvertakeAPaste(succeeds: Bool) async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        let sync = HeldClipboard(succeeds: succeeds)
        model.clipboard.connected(sync, isEncrypted: true)
        model.paste("first", changeCount: nil)
        try await waitUntil { sync.isHoldingASend }
        model.insertText("rest")
        #expect(model.run(.remoteAction(.launchpad)) == .disabled)
        sync.finishSend()
        try await waitUntil { session.receivedInput.last == .text("rest") }
        #expect(session.performedActions.isEmpty)
        var marked = "か"
        model.takeMarkedText = {
            defer { marked = "" }
            return marked
        }
        #expect(model.run(.remoteAction(.launchpad)) == .disabled)
        #expect(session.receivedInput.last == .text("か"))
        #expect(model.run(.remoteAction(.launchpad)) == .done)
        try await waitUntil { !session.performedActions.isEmpty }
        #expect(session.performedActions == [.launchpad])
    }

    @Test func reconnectionCancelsCompositionBeforeAnyMoreInput() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        var marked = "かな"
        model.takeMarkedText = {
            defer { marked = "" }
            return marked
        }
        let revision = model.inputRevision
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { fixture.backend.attempts == 2 && model.acceptsInput }
        #expect(marked.isEmpty && model.inputRevision > revision)
        model.insertText("new")
        #expect(model.inputTally.typed == "new")
    }

    @Test func trackpadZoomFollowsThePointerWithoutSendingInput() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        let session = fixture.backend.sessions[0]
        model.pointerMoved(to: ViewPoint(x: 130, y: 112))
        let fitted = model.uiState.viewport
        let pointer = model.uiState.pointer
        let anchor = fitted.viewPoint(for: pointer)
        let count = session.receivedInput.count
        model.zoomFromTrackpad(to: .nan)
        #expect(model.uiState.viewport == fitted)
        model.zoomFromTrackpad(to: fitted.fitScale * 2)
        let zoomed = model.uiState.viewport
        #expect(zoomed.mode == .free)
        #expect(zoomed.scale == fitted.fitScale * 2)
        #expect(abs(zoomed.viewPoint(for: pointer).x - anchor.x) < 0.01)
        #expect(abs(zoomed.viewPoint(for: pointer).y - anchor.y) < 0.01)
        model.zoomFromTrackpad(to: fitted.maximumScale * 2)
        #expect(model.uiState.viewport.scale == fitted.maximumScale)
        model.zoomFromTrackpad(to: 0)
        #expect(model.uiState.viewport == fitted)
        #expect(session.receivedInput.count == count)
        model.disconnect()
    }

    /// Shows the way to `goal` as an animation does. `until`: cut short there.
    private func glide(_ model: SessionModel, to goal: ViewInsets, until end: Double = 1) {
        let start = model.uiState.viewport.safeAreaInsets, size = CGSize(width: 402, height: 874)
        for step in 0...10 {
            let part = end * Double(step) / 10
            func at(_ side: KeyPath<ViewInsets, Double>) -> Double { start[keyPath: side] + (goal[keyPath: side] - start[keyPath: side]) * part }
            let insets = part == 1 ? goal : ViewInsets(top: at(\.top), left: at(\.left), bottom: at(\.bottom), right: at(\.right))
            model.stageLayoutChanged(size: size, safeArea: insets, goal: goal, deviceScale: 3)
            #expect(model.uiState.viewport.safeAreaInsets.distance(to: insets) < 0.01)
        }
    }

    /// The desktop glides with the toolbar and the panels, and ends where it would have without the way there.
    @Test func aZoomedDesktopEndsAtTheSamePlaceHoweverItGetsThere() async throws {
        let model = try await Fixture().connectedModel()
        defer { model.disconnect() }
        model.setInputMode(.trackpad)
        let size = CGSize(width: 402, height: 874)
        let places: [ViewInsets] = [
            .init(top: 60, bottom: 70), .init(top: 60, bottom: 400), .init(top: 110, bottom: 20),
            .init(top: 60, left: 50, bottom: 350), .init(top: 60, bottom: 20, right: 50),
        ]
        for start in places {
            for goal in places where goal != start {
                for (zoom, shift, spot) in [(1.6, 0.0, 0.5), (2.9, -300, 0.95), (4, -900, 0.05), (4, 900, 0.95), (1, 0, 0.5)] {
                    model.stageLayoutChanged(size: size, safeArea: start, deviceScale: 3)
                    let content = model.uiState.viewport.contentSize
                    model.uiState.pointer = PixelPoint(x: Double(content.width) * spot, y: Double(content.height) * spot)
                    model.uiState.viewport.setMode(.fit)
                    if zoom > 1 {
                        model.uiState.viewport.setScale(model.uiState.viewport.fitScale * zoom, around: ViewPoint(x: 200, y: 400))
                        model.uiState.viewport.pan(by: ViewVector(dx: shift, dy: shift))
                    }
                    let before = model.uiState.viewport
                    model.stageLayoutChanged(size: size, safeArea: goal, deviceScale: 3)
                    let atOnce = model.uiState.viewport

                    model.uiState.viewport = before
                    glide(model, to: goal)
                    #expect(model.uiState.viewport == atOnce)

                    // Another change on the way ends where the two would have, one after the other.
                    model.stageLayoutChanged(size: size, safeArea: start, deviceScale: 3)
                    let back = model.uiState.viewport
                    model.uiState.viewport = before
                    glide(model, to: goal, until: 0.6)
                    glide(model, to: start)
                    #expect(model.uiState.viewport == back)
                }
            }
        }
    }

    @Test func aTapOnAMovingDesktopLandsWhereItIsSeen() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        model.stageLayoutChanged(size: CGSize(width: 402, height: 874), safeArea: .init(top: 60, bottom: 20), deviceScale: 3)
        glide(model, to: .init(top: 60, bottom: 400), until: 0.5)
        let shown = model.uiState.viewport
        let spot = ViewPoint(x: 130, y: shown.contentFrame.y + shown.contentFrame.height / 3)
        for samples in tap(at: spot, time: 3) { model.handleTouches(samples, on: .stage) }
        glide(model, to: .init(top: 60, bottom: 400))
        let down = try #require(fixture.backend.sessions[0].receivedInput.compactMap(\.pointer).first { $0.buttons == .primary })
        let expected = shown.remotePoint(for: spot)
        #expect(abs(down.position.x - expected.x) < 1 && abs(down.position.y - expected.y) < 1)
    }

    /// What moves the desktop meanwhile keeps its say, and the pointer stays in sight of where the desktop ends.
    @Test func theDesktopCanBeZoomedAndThePointerMovedOnTheWay() async throws {
        let model = try await Fixture().connectedModel()
        defer { model.disconnect() }
        model.setInputMode(.trackpad)
        model.stageLayoutChanged(size: CGSize(width: 402, height: 874), safeArea: .init(top: 60, bottom: 20), deviceScale: 3)
        model.zoomFromTrackpad(to: model.uiState.viewport.fitScale * 2.5)
        let goal = ViewInsets(top: 60, bottom: 400)
        glide(model, to: goal, until: 0.5)
        let scale = model.uiState.viewport.scale * 1.2
        model.zoomFromTrackpad(to: scale)
        glide(model, to: goal, until: 0.5)
        let low = model.uiState.viewport.availableRect
        model.uiState.pointer = model.uiState.viewport.remotePoint(for: ViewPoint(x: low.midX, y: low.maxY - 1))
        glide(model, to: goal)
        let end = model.uiState.viewport, pointer = end.viewPoint(for: model.uiState.pointer)
        #expect(abs(end.scale - scale) < 0.0001)
        #expect(end.safeAreaInsets == goal && pointer.y <= end.availableRect.maxY && pointer.y >= end.availableRect.minY)
    }

    @Test func theZoomSliderHoldsOnToFitAndActualSize() async throws {
        let model = try await Fixture().connectedModel()
        defer { model.disconnect() }
        model.stageLayoutChanged(size: CGSize(width: 390, height: 700), safeArea: .zero, deviceScale: 1)
        let actual = try #require(model.uiState.viewport.actualSizeFraction)
        #expect(model.zoomFraction == 0)
        #expect(!model.slideZoom(to: 0.02), "it was fitted already")
        #expect(model.uiState.zoomMode == .fit)
        let stopped = model.slideZoom(to: actual + 0.02)
        #expect(stopped && model.uiState.zoomMode == .actualSize)
        let stillThere = model.slideZoom(to: actual - 0.02)
        #expect(!stillThere && model.uiState.zoomMode == .actualSize)
        model.slideZoom(to: 1)
        #expect(model.uiState.zoomMode == .free)
        #expect(abs(model.uiState.viewport.scale - model.uiState.viewport.maximumScale) < 0.0001)
        let fitted = model.slideZoom(to: 0)
        #expect(fitted && model.uiState.zoomMode == .fit)
        model.slideZoom(to: .nan)
        #expect(model.uiState.zoomMode == .fit)
    }

    @Test func tappingZoomGoesToTheWholeDesktopAndBackToTheLastZoom() async throws {
        let model = try await Fixture().connectedModel()
        defer { model.disconnect() }
        model.stageLayoutChanged(size: CGSize(width: 390, height: 700), safeArea: .zero, deviceScale: 1)
        model.toggleZoom()
        #expect(model.uiState.zoomMode == .actualSize)
        model.slideZoom(to: 0.8)
        model.toggleZoom()
        #expect(model.uiState.zoomMode == .fit)
        model.toggleZoom()
        #expect(abs(model.zoomFraction - 0.8) < 0.001)
    }

    @Test func aDesktopAlreadyFittedAtActualSizeStillZoomsIn() async throws {
        let model = try await Fixture().connectedModel()
        defer { model.disconnect() }
        let content = model.uiState.viewport.contentSize
        model.stageLayoutChanged(size: CGSize(width: content.width, height: content.height), safeArea: .zero, deviceScale: 1)
        model.setScaleToFit(true)
        model.toggleZoom()
        #expect(model.uiState.viewport.scale == model.uiState.viewport.fitScale * 2)
    }

    @Test func fittingAfterATinyTrackpadPinchDoesNotChooseActualSize() async throws {
        let model = try await Fixture().connectedModel()
        defer { model.disconnect() }
        let viewport = model.uiState.viewport
        #expect(viewport.actualSizeScale < viewport.fitScale)
        model.pointerMagnified(by: 1.01, at: viewport.availableRect.center)
        #expect(model.uiState.zoomMode == .free)
        model.setScaleToFit(true)
        model.toggleZoom()
        #expect(model.uiState.viewport.scale == viewport.fitScale * 2)
    }

    @Test(arguments: [0.4, 0.5, 0.505, 0.75])
    func aSmallerWindowCannotTrapZoomAtFit(fit: Double) async throws {
        let model = try await Fixture().connectedModel()
        defer { model.disconnect() }
        let content = model.uiState.viewport.contentSize
        func resize(_ factor: Double) {
            let size = CGSize(width: Double(content.width) * factor, height: Double(content.height) * factor)
            model.stageLayoutChanged(size: size, safeArea: .zero, deviceScale: 2)
        }
        resize(1)
        model.pointerMagnified(by: 0.7, at: model.uiState.viewport.availableRect.center)
        model.toggleZoom()
        #expect(model.uiState.zoomMode == .fit)
        resize(fit)
        for _ in 0..<2 {
            model.toggleZoom()
            let viewport = model.uiState.viewport
            #expect(abs(viewport.scale / viewport.fitScale - 1) > 0.02)
            if fit == 0.75 { #expect(abs(viewport.scale / viewport.fitScale - 0.7) < 0.001) }
            model.toggleZoom()
            #expect(model.uiState.zoomMode == .fit)
        }
    }

    @Test(arguments: [1.0, 0.475])
    func fittingFromActualSizeRestoresItOnEitherSideOfFit(fit: Double) async throws {
        let model = try await Fixture().connectedModel()
        defer { model.disconnect() }
        let content = model.uiState.viewport.contentSize
        let size = CGSize(width: Double(content.width) * fit, height: Double(content.height) * fit)
        model.stageLayoutChanged(size: size, safeArea: .zero, deviceScale: 2)
        model.setZoomMode(.actualSize)
        model.toggleZoom()
        #expect(model.uiState.zoomMode == .fit)
        model.toggleZoom()
        #expect(model.uiState.zoomMode == .actualSize)
    }

    @Test func passingActualSizeDoesNotChooseItForTheNextSession() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        model.stageLayoutChanged(size: CGSize(width: 390, height: 700), safeArea: .zero, deviceScale: 1)
        let actual = try #require(model.uiState.viewport.actualSizeFraction)
        model.slideZoom(to: actual)
        model.slideZoom(to: 1)
        model.finishSlidingZoom()
        #expect(SessionPreferences(defaults: fixture.defaults).zoomMode == .fit)
        model.slideZoom(to: actual)
        model.finishSlidingZoom()
        #expect(SessionPreferences(defaults: fixture.defaults).zoomMode == .actualSize)
    }

    @Test func fittingFromTheMenuRemembersTheZoomOnlyOnThisDisplay() async throws {
        let model = try await Fixture([fastScenario(.twoDisplays)]).connectedModel()
        defer { model.disconnect() }
        model.stageLayoutChanged(size: CGSize(width: 390, height: 700), safeArea: .zero, deviceScale: 1)
        model.slideZoom(to: 0.8)
        model.setScaleToFit(true)
        model.toggleZoom()
        #expect(abs(model.zoomFraction - 0.8) < 0.001)

        model.slideZoom(to: 0.8)
        model.toggleZoom()
        model.selectDisplay(model.layout.displays[1].id)
        model.toggleZoom()
        #expect(model.uiState.zoomMode == .actualSize)
    }

    @Test func aHardwareKeyIsOneDownAndOneUpHoweverLongItIsHeld() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        let session = fixture.backend.sessions[0]
        model.keyDown(.a, characters: "a", charactersIgnoringModifiers: "a", source: .hardware)
        // The system repeats a held key; the remote machine must not see that.
        model.keyDown(.a, characters: "a", charactersIgnoringModifiers: "a", source: .hardware)
        model.keyDown(.a, characters: "a", charactersIgnoringModifiers: "a", source: .hardware)
        #expect(model.hasHeldKeys)
        model.keyUp(.a, source: .hardware)
        let keys = session.receivedInput.compactMap(\.key)
        #expect(keys.map(\.phase) == [.down, .up])
        #expect(keys.allSatisfy { $0.key == .a })
        #expect(!model.hasHeldKeys)
        model.keyUp(.a, source: .hardware)
        #expect(session.receivedInput.count == 2, "a stray key-up sends nothing")
        model.disconnect()
    }

    /// When the remote machine's pointer is moved there (its own mouse), this client's pointer,
    /// which trackpad-style touches move from where it is, goes on from that place.
    @Test func aPointerMovedAtTheRemoteMachineIsWhereThePointerGoesOnFrom() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        let session = fixture.backend.sessions[0]
        let display = try #require(session.layout.displays.first)
        let frame = display.frameInDesktop
        session.simulateRemotePointerMove(to: PixelPoint(x: Double(frame.x + 30), y: Double(frame.y + 20)))
        try await waitUntil { model.uiState.pointer == PixelPoint(x: 30, y: 20) }
        model.disconnect()
    }

    @Test func aHeldAccessoryModifierJoinsTheChordOnceAndAScrollCancelsIt() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        model.touchAccessoryKey(.leftCommand, .began)
        model.insertText("w")
        model.touchAccessoryKey(.leftCommand, .ended)
        model.insertText("q")
        #expect(session.receivedInput.compactMap(\.key).map(\.key) == [.leftCommand, .w, .w, .leftCommand])
        #expect(session.receivedInput.last == .text("q"))
        model.touchAccessoryKey(.leftShift, .began)
        model.touchAccessoryKey(.leftShift, .cancelled)
        model.keyDown(.leftArrow)
        model.keyUp(.leftArrow)
        #expect(session.receivedInput.last?.key?.modifiers == [])
        #expect(model.uiState.modifiers.isEmpty)
    }

    @Test func hardwareModifiersTravelAsKeysAndAsFlags() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        let session = fixture.backend.sessions[0]
        model.keyDown(.rightCommand, source: .hardware)
        model.keyDown(.c, characters: "c", charactersIgnoringModifiers: "c", source: .hardware)
        model.keyUp(.c, source: .hardware)
        model.keyUp(.rightCommand, source: .hardware)
        let keys = session.receivedInput.compactMap(\.key)
        #expect(keys.map(\.key) == [.rightCommand, .c, .c, .rightCommand])
        #expect(keys[1].modifiers == .rightCommand)
        #expect(keys[3].modifiers.isEmpty)
        model.disconnect()
    }

    @Test func copyBorrowsTheHardwareCommandKeyUntilTheUserReleasesIt() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        model.keyDown(.rightCommand, source: .hardware)
        model.perform(try #require(ShortcutCatalog.shortcut(withID: "editing.copy")))
        try await waitUntil { session.receivedInput.compactMap(\.key).contains { $0.key == .c && $0.phase == .up } }
        let keys = session.receivedInput.compactMap(\.key)
        #expect(keys.map(\.key) == [.rightCommand, .c, .c])
        #expect(keys.last?.modifiers == .rightCommand)
        model.keyUp(.rightCommand, source: .hardware)
        let released = session.receivedInput.compactMap(\.key).last
        #expect(released?.key == .rightCommand && released?.phase == .up)
    }

    @Test(arguments: [false, true])
    func copyUsesOneShotCommandButLeavesALockAlone(locked: Bool) async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        model.tapModifier(.command)
        if locked { model.tapModifier(.command) }
        model.perform(try #require(ShortcutCatalog.shortcut(withID: "editing.copy")))
        model.pressKey(.tab)
        let keys = session.receivedInput.compactMap(\.key)
        #expect(model.uiState.modifiers.isEmpty == !locked)
        let expected: [KeyCode?] = locked
            ? [.leftCommand, .c, .c, .tab, .tab]
            : [.leftCommand, .c, .c, .leftCommand, .tab, .tab]
        #expect(keys.map(\.key) == expected)
        #expect(keys.last?.modifiers.hasCommand == locked)
    }

    @Test(arguments: [true, false])
    func hardwareAndOneShotCommandShareOneRemotePress(hardwareFirst: Bool) async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        if hardwareFirst { model.keyDown(.leftCommand, source: .hardware) }
        model.tapModifier(.command)
        if !hardwareFirst { model.keyDown(.leftCommand, source: .hardware) }
        let copy = try #require(ShortcutCatalog.shortcut(withID: "editing.copy"))
        model.perform(copy)
        model.perform(copy)
        model.keyUp(.leftCommand, source: .hardware)
        let keys = session.receivedInput.compactMap(\.key)
        #expect(model.uiState.modifiers.isEmpty)
        #expect(keys.map(\.key) == [.leftCommand, .c, .c, .c, .c, .leftCommand])
        #expect(keys.map(\.phase) == [.down, .down, .up, .down, .up, .up])
        #expect(keys.filter { $0.key == .c }.allSatisfy { $0.modifiers == .leftCommand })
    }

    @Test func releasingHardwareCommandWhileItIsLockedLeavesTheLatchInCharge() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        model.keyDown(.leftCommand, source: .hardware)
        model.tapModifier(.command)
        model.tapModifier(.command)
        model.synchronizeHardwareModifiers([])
        model.pressKey(.tab)
        model.tapModifier(.command)
        let keys = session.receivedInput.compactMap(\.key)
        #expect(keys.map(\.key) == [.leftCommand, .tab, .tab, .leftCommand])
        #expect(keys.map(\.phase) == [.down, .down, .up, .up])
    }

    @Test func releasingOneShotCommandKeepsTheOtherSideHeld() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        model.keyDown(.rightCommand, source: .hardware)
        model.tapModifier(.command)
        model.perform(try #require(ShortcutCatalog.shortcut(withID: "editing.copy")))
        model.keyUp(.rightCommand, source: .hardware)
        let keys = session.receivedInput.compactMap(\.key)
        #expect(keys.map(\.key) == [.rightCommand, .leftCommand, .c, .c, .leftCommand, .rightCommand])
        #expect(keys.filter { $0.key == .leftCommand }.allSatisfy { $0.modifiers == .rightCommand })
    }

    @Test func rapidShortcutsFinishBeforeTheNextPressAndBeforeReleaseAll() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        let copy = try #require(ShortcutCatalog.shortcut(withID: "editing.copy"))
        model.perform(copy)
        model.perform(copy)
        model.releaseAllInput()
        #expect(session.receivedInput == copy.events + copy.events + [.releaseAll])
    }

    @Test func aLatchedModifierAppliesToAHardwareKeyAndIsUsedUpByIt() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        let session = fixture.backend.sessions[0]
        model.tapModifier(.command)
        model.keyDown(.q, characters: "q", charactersIgnoringModifiers: "q", source: .hardware)
        #expect(model.uiState.modifiers.state(of: .command) == .oneShot, "still held while the key is down")
        model.keyUp(.q, source: .hardware)
        #expect(model.uiState.modifiers.isEmpty)
        let keys = session.receivedInput.compactMap(\.key)
        #expect(keys.map(\.key) == [.leftCommand, .q, .q, .leftCommand])
        #expect(keys[1].modifiers.hasCommand)
        model.disconnect()
    }

    @Test func theFunctionLayerWorksOnTheOnScreenKeyboard() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        let session = fixture.backend.sessions[0]
        model.tapModifier(.function)
        model.keyDown(.rightArrow)
        model.keyUp(.rightArrow)
        let keys = session.receivedInput.compactMap(\.key)
        #expect(keys.map(\.key) == [.end, .end])
        #expect(keys.allSatisfy { !$0.modifiers.contains(.function) })
        #expect(model.uiState.modifiers.isEmpty)
        model.disconnect()
    }

    @Test func resigningActiveReleasesHeldKeysAndMouseButtons() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        let session = fixture.backend.sessions[0]
        model.keyDown(.leftShift, source: .hardware)
        model.keyDown(.downArrow)
        model.pointerButtons(.primary, at: ViewPoint(x: 200, y: 150))
        model.sceneDidResignActive()
        #expect(!model.hasHeldKeys)
        let received = session.receivedInput
        #expect(received.last == .releaseAll)
        let downs = received.compactMap(\.key).filter { $0.phase == .down }.map(\.key)
        let ups = received.compactMap(\.key).filter { $0.phase == .up }.map(\.key)
        #expect(Set(downs.compactMap(\.self)) == Set(ups.compactMap(\.self)))
        #expect(received.compactMap(\.pointer).last?.buttons == [])
        model.disconnect()
    }

    @Test func theMouseIsAnAbsolutePointerWithButtonsAndScroll() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        let session = fixture.backend.sessions[0]
        // 640×400 fitted into 400×300: scale 0.625, 25 pt of letterbox above.
        model.pointerMoved(to: ViewPoint(x: 100, y: 75))
        var pointer = try #require(session.receivedInput.compactMap(\.pointer).last)
        #expect(abs(pointer.position.x - 160) < 1 && abs(pointer.position.y - 80) < 1)
        #expect(pointer.buttons.isEmpty)
        #expect(abs(model.uiState.pointer.x - 160) < 1, "the locally drawn cursor follows")

        model.pointerButtons(.secondary, at: ViewPoint(x: 100, y: 75))
        model.pointerButtons([], at: ViewPoint(x: 100, y: 75))
        #expect(model.inputTally.secondaryClicks == 1)
        pointer = try #require(session.receivedInput.compactMap(\.pointer).last)
        #expect(pointer.buttons.isEmpty)

        model.pointerScrolled(by: ViewVector(dx: 0, dy: -20), at: ViewPoint(x: 100, y: 75), phase: .began)
        model.pointerScrolled(by: ViewVector(dx: 0, dy: -20), at: ViewPoint(x: 100, y: 75), phase: .changed)
        model.pointerScrolled(by: .zero, at: ViewPoint(x: 100, y: 75), phase: .ended)
        let scrolls = session.receivedInput.compactMap { event -> ScrollEvent? in
            if case .scroll(let scroll) = event { scroll } else { nil }
        }
        #expect(scrolls.first?.phase == .began)
        #expect(scrolls.last?.phase == .ended)
        #expect(scrolls.contains { $0.deltaY != 0 })

        let before = model.uiState.viewport.scale
        let count = session.receivedInput.count
        model.pointerMagnified(by: 1.5, at: ViewPoint(x: 200, y: 150))
        #expect(model.uiState.viewport.scale > before)
        #expect(session.receivedInput.count == count, "zooming the view sends nothing")
        model.disconnect()
    }

    @Test func aCoastingScrollCannotLatchAModifierUnderASwipe() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        model.setInputMode(.trackpad)
        func fingers(_ phase: TouchSample.Phase, _ step: Int) {
            let samples = [1, 2].map { id in
                TouchSample(id: id, phase: phase, location: ViewPoint(x: Double(id * 50), y: Double(60 + min(5, step) * 20)),
                            timestamp: Double(step) * 0.016)
            }
            model.handleTouches(samples, on: .stage)
        }
        fingers(.began, 0)
        for step in 1...5 { fingers(.moved, step) }
        fingers(.ended, 6)

        // A finger that stops the coasting scroll, without pressing anything, while one is on ⌘.
        model.touchAccessoryKey(.leftCommand, .began)
        fingers(.began, 7)
        model.touchAccessoryKey(.leftCommand, .cancelled)
        let input = fixture.backend.sessions[0].receivedInput
        #expect(input.contains { if case .scroll(let scroll) = $0 { scroll.momentumPhase == .cancelled } else { false } })
        #expect(input.compactMap(\.key).isEmpty)
        #expect(model.uiState.modifiers.isEmpty)
    }

    @Test func aHeldAccessoryModifierJoinsPencilScrollAndHardwarePaste() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        let point = ViewPoint(x: 200, y: 150)
        model.touchAccessoryKey(.leftCommand, .began)
        model.pointerMoved(to: point)
        #expect(session.receivedInput.compactMap(\.key).isEmpty)
        model.pencil(TouchSample(id: 0, phase: .began, location: point, timestamp: 1))
        model.pencil(TouchSample(id: 0, phase: .ended, location: point, timestamp: 1.1))
        let input = session.receivedInput
        let down = try #require(input.firstIndex { $0.key?.key == .leftCommand && $0.key?.phase == .down })
        let click = try #require(input.firstIndex { $0.pointer?.buttons == .primary })
        #expect(down < click)
        #expect(input.last?.key == nil, "held until its finger lifts")
        model.touchAccessoryKey(.leftCommand, .ended)
        #expect(session.receivedInput.last?.key?.key == .leftCommand)
        #expect(session.receivedInput.last?.key?.phase == .up)
        #expect(model.uiState.modifiers.isEmpty)

        model.touchAccessoryKey(.leftOption, .began)
        model.pointerScrolled(by: ViewVector(dx: 0, dy: -10), at: point, phase: .none)
        let scroll = try #require(session.receivedInput.compactMap { event -> ScrollEvent? in
            if case .scroll(let scroll) = event { return scroll }
            return nil
        }.first)
        #expect(scroll.modifiers.hasOption)
        model.releaseAllInput()

        model.keyDown(.leftCommand, source: .hardware)
        model.touchAccessoryKey(.leftShift, .began)
        model.pasteFromHardwareKeyboard(nil, changeCount: nil)
        model.keyUp(.leftCommand, source: .hardware)
        let paste = try #require(session.receivedInput.compactMap(\.key).first { $0.key == .v })
        #expect(paste.modifiers.hasShift && paste.modifiers.hasCommand)
        model.touchAccessoryKey(.leftShift, .ended)
        #expect(model.uiState.modifiers.isEmpty && !model.hasHeldKeys)
    }

    @Test func thePencilClicksWhereItTouches() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        let session = fixture.backend.sessions[0]
        let point = ViewPoint(x: 200, y: 150)
        model.pencil(TouchSample(id: 0, phase: .began, location: point, timestamp: 1))
        model.pencil(TouchSample(id: 0, phase: .moved, location: ViewPoint(x: 220, y: 150), timestamp: 1.1))
        model.pencil(TouchSample(id: 0, phase: .ended, location: ViewPoint(x: 220, y: 150), timestamp: 1.2))
        let pointers = session.receivedInput.compactMap(\.pointer)
        #expect(pointers.first { $0.buttons == .primary } != nil)
        #expect(pointers.last?.buttons == [])
        #expect(model.inputTally.clicks == 1)
        model.disconnect()
    }

    @Test func pastePutsTheTextOnTheRemoteClipboardThenPressesCommandV() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        let session = fixture.backend.sessions[0]
        model.paste("from the phone", changeCount: nil)
        try await waitUntil { session.receivedInput.compactMap(\.key).contains { $0.key == .v && $0.phase == .up } }
        #expect(session.remoteClipboard.first?.text == "from the phone")
        let keys = session.receivedInput.compactMap(\.key)
        #expect(keys.first?.key == .leftCommand)
        #expect(keys.first { $0.key == .v }?.modifiers.hasCommand == true)
        model.disconnect()
    }

    @Test func anUnreliableNetworkFallsBackToStandardAndSaysWhy() async throws {
        var scenario = fastScenario()
        scenario.failure = (.startingMedia, .modeUnavailable(mode: .highPerformance, reason: .unreliableNetwork))
        let fixture = try Fixture([scenario], claimedModes: [.highPerformance, .standard])
        let model = try await fixture.connectedModel()
        #expect(model.info?.mode == .standard)
        #expect(model.banner?.kind == .fallback)
        #expect(model.banner?.title == "Connected in Standard Mode")
        #expect(model.banner?.message.contains("losing too much data") == true)
        model.disconnect()
    }

    @Test(arguments: [false, true])
    func scrollDirectionAndPointerSpeedComeFromTheSavedSettings(practice: Bool) async throws {
        var fixture = try Fixture()
        fixture.computer.isDemo = practice
        var preferences = SessionPreferences()
        #expect(preferences.naturalScrolling && preferences.pointerSpeed == 1)
        preferences.naturalScrolling = false
        preferences.pointerSpeed = 9
        preferences.save(to: fixture.defaults)
        let stored = SessionPreferences(defaults: fixture.defaults)
        #expect(!stored.naturalScrolling)
        #expect(stored.pointerSpeed == 2, "out-of-range speeds are pulled back into range")

        let model = try await fixture.connectedModel()
        let session = fixture.backend.sessions[0]
        model.pointerScrolled(by: ViewVector(dx: 0, dy: 10), at: ViewPoint(x: 100, y: 100), phase: .none)
        let scroll = session.receivedInput.compactMap { event -> ScrollEvent? in
            if case .scroll(let scroll) = event { scroll } else { nil }
        }.first
        #expect((scroll?.deltaY ?? 0) < 0, "with natural scrolling off the direction is reversed")
        // At a steady 120 pt/s there is no acceleration. A 12-point move at 2× travels 24 points.
        model.setInputMode(.trackpad)
        func slide(_ phase: TouchSample.Phase, _ x: Double, _ timestamp: Double) {
            let sample = TouchSample(id: 1, phase: phase, location: ViewPoint(x: x, y: 100), timestamp: timestamp)
            model.handleTouches([sample], on: .stage)
        }
        slide(.began, 100, 1)
        slide(.moved, 112, 1.1)
        let before = model.uiState.pointer.x
        slide(.moved, 124, 1.2)
        let travel = (model.uiState.pointer.x - before) * model.uiState.viewport.scale
        #expect(abs(travel - 24) < 0.01)
        slide(.ended, 124, 1.3)
        model.disconnect()
        let after = SessionPreferences(defaults: fixture.defaults)
        #expect(after.inputMode == (practice ? .touch : .trackpad))
        #expect(!after.naturalScrolling && after.pointerSpeed == 2)
    }

    @Test func aPaneLearnedAfterConnectingStillGetsItsFittedDisplay() async throws {
        var fixture = try Fixture()
        fixture.computer.display = .fitToDevice
        let model = fixture.makeModel()
        // The session starts before its screen exists, as it does when a computer is tapped.
        model.start()
        try await waitUntil { model.phase == .connected }
        model.stageLayoutChanged(size: CGSize(width: 402, height: 874), safeArea: .zero, deviceScale: 3)
        try await waitUntil { model.selectedDisplay?.pixelSize == PixelSize(width: 804, height: 1748) }
        #expect(model.selectedDisplay?.kind == .virtual)
        model.disconnect()
    }

    @Test func aStalledHighPerformanceSessionReconnectsInStandardAndSaysWhy() async throws {
        var stalling = fastScenario()
        stalling.disconnect = (.milliseconds(120), .mediaStalled(.lossy))
        let fixture = try Fixture([stalling, fastScenario()], claimedModes: [.highPerformance, .standard])
        // Only the end state is waited for: the first session stalls 120 ms after it connects,
        // which a loaded machine can miss.
        let model = try await fixture.startedModel { $0.phase == .connected && $0.info?.mode == .standard }
        #expect(fixture.backend.sessions.first?.info.mode == .highPerformance)
        #expect(model.banner?.title == "Reconnected in Standard Mode")
        #expect(model.banner?.message.contains("losing too much data") == true)
        #expect(fixture.backend.attempts == 2, "no second attempt at High Performance")
        model.disconnect()
    }

    @Test func aPhoneHeldUprightGetsAPortraitDisplayThatFillsItsPane() async throws {
        var fixture = try Fixture()
        fixture.computer.display = .fitToDevice
        let model = fixture.makeModel()
        model.stageLayoutChanged(size: CGSize(width: 402, height: 874), safeArea: .zero, deviceScale: 3)
        model.start()
        try await waitUntil { model.phase == .connected }
        let display = try #require(model.selectedDisplay)
        #expect(display.kind == .virtual)
        #expect(display.pixelSize == PixelSize(width: 804, height: 1748))
        #expect(abs(model.uiState.viewport.contentFrame.width - 402) < 1, "fitted, it fills the pane")
        #expect(abs(model.uiState.viewport.contentFrame.height - 874) < 1)

        // A bar's worth of change is not worth a resize…
        model.stageLayoutChanged(size: CGSize(width: 402, height: 874), safeArea: ViewInsets(bottom: 50), deviceScale: 3)
        try await Task.sleep(for: .milliseconds(700))
        #expect(model.selectedDisplay?.pixelSize == PixelSize(width: 804, height: 1748))
        // …turning the device is. On its side the phone has a shape the Mac makes at Retina: its
        // own pixels at 2x.
        model.stageLayoutChanged(size: CGSize(width: 874, height: 402), safeArea: .zero, deviceScale: 3)
        try await waitUntil { model.selectedDisplay?.pixelSize == PixelSize(width: 2624, height: 1208) }
        #expect(model.selectedDisplay?.scale == 2)
        model.disconnect()
    }
}

/// Touch mode on a remote machine that takes touches: fingers go to it as they are, and nothing
/// here turns them into clicks.
@MainActor
@Suite struct DirectTouchInputTests {
    private static func fixture(touchContacts: Int) throws -> Fixture {
        var scenario = fastScenario()
        scenario.touchContacts = touchContacts
        return try Fixture([scenario])
    }

    private static func touch(_ model: SessionModel, _ id: Int, _ phase: TouchSample.Phase, _ x: Double, _ y: Double) {
        model.handleTouches([TouchSample(id: id, phase: phase, location: ViewPoint(x: x, y: y), timestamp: 0)], on: .stage)
    }

    @Test func aTapIsAFingerOnTheRemoteScreenNotAClick() async throws {
        let fixture = try Self.fixture(touchContacts: 5)
        let model = try await fixture.connectedModel()
        let session = fixture.backend.sessions[0]
        #expect(model.features.touch == TouchInput(maximumContacts: 5))
        #expect(model.uiState.inputMode == .touch)
        Self.touch(model, 1, .began, 100, 100)
        Self.touch(model, 2, .began, 120, 100)
        Self.touch(model, 1, .ended, 100, 100)
        Self.touch(model, 2, .ended, 120, 100)
        let touches: [TouchEvent] = session.receivedInput.compactMap(\.touch)
        let phases: [[TouchEvent.Contact.Phase]] = touches.map { $0.contacts.map(\.phase) }
        #expect(phases == [[.touching], [.touching, .touching], [.lifted, .touching], [.lifted]])
        #expect(touches.map { $0.contacts.map(\.id) } == [[0], [0, 1], [0, 1], [1]])
        #expect(session.receivedInput.compactMap(\.pointer).isEmpty)
        #expect(model.inputTally.touches == 2)
        #expect(model.inputTally.clicks == 0)
        model.disconnect()
    }

    @Test func trackpadModeAndAMachineWithoutTouchesKeepPointerInput() async throws {
        let fixture = try Self.fixture(touchContacts: 5)
        let model = try await fixture.connectedModel()
        let session = fixture.backend.sessions[0]
        model.setInputMode(.trackpad)
        Self.touch(model, 1, .began, 100, 100)
        Self.touch(model, 1, .ended, 100, 100)
        try await waitUntil { !session.receivedInput.compactMap(\.pointer).isEmpty }
        #expect(session.receivedInput.compactMap(\.touch).isEmpty)
        model.disconnect()

        let plainFixture = try Self.fixture(touchContacts: 0)
        let plain = try await plainFixture.connectedModel()
        let plainSession = plainFixture.backend.sessions[0]
        #expect(plain.features.touch == nil)
        Self.touch(plain, 1, .began, 100, 100)
        Self.touch(plain, 1, .ended, 100, 100)
        #expect(plainSession.receivedInput.compactMap(\.pointer).contains { $0.buttons == .primary })
        #expect(plainSession.receivedInput.compactMap(\.touch).isEmpty)
        plain.disconnect()
    }

    /// Switching to the trackpad with a finger down lets the finger go on the remote machine.
    @Test func changingModeWithAFingerDownCancelsIt() async throws {
        let fixture = try Self.fixture(touchContacts: 5)
        let model = try await fixture.connectedModel()
        let session = fixture.backend.sessions[0]
        Self.touch(model, 1, .began, 100, 100)
        model.setInputMode(.trackpad)
        let last: [TouchEvent.Contact.Phase]? = session.receivedInput.compactMap(\.touch).last?.contacts.map(\.phase)
        #expect(last == [.cancelled])
        model.disconnect()
    }
}
