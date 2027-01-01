// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0
// Modified 2026-12-12 for MiniBook.

import CoreGraphics
import Foundation
import ImageIO
import Observation
import RemoteDesktopCore
import RemoteDesktopInteraction
import RemoteDesktopSimulated
import Synchronization
import Testing
@testable import MiniBookKit

@MainActor
@Suite struct ClipboardTests {
    private func fixture(mode: ClipboardMode, remoteText: String? = nil) throws -> Fixture {
        var scenario = fastScenario()
        scenario.initialRemoteClipboard = remoteText
        let fixture = try Fixture([scenario])
        var preferences = SessionPreferences(defaults: fixture.defaults)
        preferences.clipboardMode = mode
        preferences.save(to: fixture.defaults)
        return fixture
    }

    private func connected(_ fixture: Fixture) async throws -> SessionModel {
        var fixture = fixture
        fixture.clipboardPollInterval = .milliseconds(10)
        return try await fixture.connectedModel()
    }

    private func copyLocally(_ fixture: Fixture, _ items: [ClipboardItem]) async {
        await fixture.pasteboard.write(items, localOnly: false)
    }

    /// Waits until two looks at the local clipboard have finished: the second began after this was
    /// called, so it has seen whatever the test did before.
    private func settle(_ model: SessionModel) async throws {
        let polls = model.clipboard.finishedPolls
        try await waitUntil { model.clipboard.finishedPolls >= polls + 2 }
    }

    // MARK: Preferences

    @Test func theModeIsExplicitByDefaultAndPersists() throws {
        let fixture = try Fixture()
        #expect(SessionPreferences(defaults: fixture.defaults).clipboardMode == .explicit)
        var preferences = SessionPreferences(defaults: fixture.defaults)
        preferences.clipboardMode = .automatic
        preferences.save(to: fixture.defaults)
        #expect(SessionPreferences(defaults: fixture.defaults).clipboardMode == .automatic)
        fixture.defaults.set("nonsense", forKey: "clipboard.mode")
        #expect(SessionPreferences(defaults: fixture.defaults).clipboardMode == .explicit)
        #expect(ClipboardMode.allCases.map(\.title) == ["When You Paste", "Automatically", "Off"])
    }

    // MARK: Remote to local

    @Test(arguments: [ClipboardMode.explicit, .automatic])
    func remoteCopiesArriveLocallyKeptOffUniversalClipboard(mode: ClipboardMode) async throws {
        let fixture = try fixture(mode: mode, remoteText: "from the Mac")
        let model = try await connected(fixture)
        #expect(model.clipboard.isAvailable)
        #expect(model.clipboard.isWatching)
        try await waitUntil { await fixture.pasteboard.items.first?.text == "from the Mac" }
        #expect(await fixture.pasteboard.lastWriteWasLocalOnly)
        try await settle(model)
        // Our own write is not a local change: no dot, and nothing goes back.
        #expect(!model.clipboard.hasUnsentChange)
        #expect(await fixture.pasteboard.readCount == 0)
        model.disconnect()
    }

    @Test func offSharesNothingInEitherDirection() async throws {
        let fixture = try fixture(mode: .off, remoteText: "from the Mac")
        let model = try await connected(fixture)
        #expect(!model.clipboard.isAvailable)
        #expect(!model.clipboard.isWatching, "nothing looks at either clipboard")
        #expect(!model.features.clipboard.isAvailable, "the session is not even asked for the clipboard")
        #expect(!model.routesHardwarePaste)
        await copyLocally(fixture, [ClipboardItem(text: "secret")])
        #expect(await fixture.pasteboard.items.first?.text == "secret")
        #expect(!model.clipboard.hasUnsentChange)
        #expect(fixture.backend.sessions[0].remoteClipboard.first?.text == "from the Mac")
        model.disconnect()
    }

    /// A copy made here straight after the Mac's arrived is the user's, and is flagged at once: a
    /// write of MiniBook's own moves the count once, before it returns, and never again.
    @Test func aLocalCopyRightAfterARemoteOneIsNews() async throws {
        let fixture = try fixture(mode: .explicit)
        let model = try await connected(fixture)
        let session = fixture.backend.sessions[0]
        session.simulateRemoteCopy("from the Mac")
        try await waitUntil { await fixture.pasteboard.items.first?.text == "from the Mac" }
        try await settle(model)
        #expect(!model.clipboard.hasUnsentChange)
        await copyLocally(fixture, [ClipboardItem(text: "copied here at once")])
        try await waitUntil { model.clipboard.hasUnsentChange }
        model.disconnect()
    }

    /// Another app can copy between MiniBook's write and its next look at the change count; that
    /// copy is the user's, and is flagged.
    @Test func aCopyInAnotherAppStraightAfterARemoteDeliveryIsNews() async throws {
        var fixture = try fixture(mode: .explicit)
        let pasteboard = CopiedOverAfterWrite()
        fixture.localPasteboard = pasteboard
        let model = try await connected(fixture)
        fixture.backend.sessions[0].simulateRemoteCopy("from the Mac")
        try await waitUntil { await pasteboard.items.first?.text == "copied in another app" }
        try await waitUntil { model.clipboard.hasUnsentChange }
        model.disconnect()
    }

    /// A look at the change count that MiniBook's own write overtakes answers with the count from
    /// before the write; that is not a change.
    @Test func aRemoteCopyIsNotNewsWhileTheChangeCountIsSlowToRead() async throws {
        var fixture = try fixture(mode: .explicit)
        let pasteboard = SlowToCount()
        fixture.localPasteboard = pasteboard
        let model = try await connected(fixture)
        // The first look is the one made as the session opened; the next is a poll's.
        try await waitUntil { await pasteboard.looks >= 2 }
        fixture.backend.sessions[0].simulateRemoteCopy("from the Mac")
        try await waitUntil { await pasteboard.items.first?.text == "from the Mac" }
        try await Task.sleep(for: SlowToCount.delay * 2)
        #expect(!model.clipboard.hasUnsentChange)
        model.disconnect()
    }

    /// The count an app sees can catch up late with writes made elsewhere before, and so move
    /// after MiniBook's own write with nothing new on the clipboard; that is not a change. A copy
    /// made afterwards still is.
    @Test func aChangeCountThatCatchesUpAfterARemoteDeliveryIsNotNews() async throws {
        var fixture = try fixture(mode: .explicit)
        let pasteboard = CatchesUpLate()
        fixture.localPasteboard = pasteboard
        let model = try await connected(fixture)
        fixture.backend.sessions[0].simulateRemoteCopy("from the Mac")
        try await waitUntil { await pasteboard.items.first?.text == "from the Mac" }
        await pasteboard.catchUp()
        try await settle(model)
        #expect(!model.clipboard.hasUnsentChange)
        await pasteboard.write([ClipboardItem(text: "copied here")], localOnly: false)
        try await waitUntil { model.clipboard.hasUnsentChange }
        model.disconnect()
    }

    @Test func aRepeatedRemoteDeliveryDoesNotReplaceANewerLocalCopy() async throws {
        let fixture = try fixture(mode: .explicit)
        let model = try await connected(fixture)
        let session = fixture.backend.sessions[0]
        session.simulateRemoteCopy("from the Mac")
        try await waitUntil { await fixture.pasteboard.items.first?.text == "from the Mac" }
        await copyLocally(fixture, [ClipboardItem(text: "newer, from the phone")])
        try await waitUntil { model.clipboard.hasUnsentChange }
        // The Mac announces its unchanged clipboard again after a click.
        session.simulateRemoteCopy("from the Mac")
        try await waitUntil { model.clipboard.handledOffers == 2 }
        #expect(await fixture.pasteboard.items.first?.text == "newer, from the phone")
        #expect(model.clipboard.hasUnsentChange)

        // Once something has been pasted there, the Mac's earlier contents are a change again.
        model.paste("newer, from the phone", changeCount: await fixture.pasteboard.changeCount)
        // The Mac holds it before the send returns; the dot goes once MiniBook has noted the send.
        try await waitUntil { session.remoteClipboard.first?.text == "newer, from the phone" && !model.clipboard.hasUnsentChange }
        session.simulateRemoteCopy("from the Mac")
        try await waitUntil { await fixture.pasteboard.items.first?.text == "from the Mac" }
        model.disconnect()
    }

    /// A look at the clipboard that a paste overtakes found a copy the paste has just sent; that is
    /// not news, and the dot stays out.
    @Test func aLookThatAPasteOvertakesDoesNotBringTheDotBack() async throws {
        var fixture = try fixture(mode: .explicit)
        let pasteboard = HoldingPasteboard()
        fixture.localPasteboard = pasteboard
        let model = try await connected(fixture)
        let session = fixture.backend.sessions[0]
        session.simulateRemoteCopy("from the Mac")
        try await waitUntil { await pasteboard.items.first?.text == "from the Mac" }
        await pasteboard.hold(.stamp)
        await pasteboard.write([ClipboardItem(text: "from the phone")], localOnly: false)
        // A look has seen the new count and asks whether MiniBook's own write is still there.
        try await waitUntil { await pasteboard.heldLooks == 1 }
        model.paste("from the phone", changeCount: await pasteboard.changeCount)
        try await waitUntil { model.clipboard.sendCount == 1 }
        #expect(session.remoteClipboard.first?.text == "from the phone")
        await pasteboard.release()
        try await settle(model)
        #expect(!model.clipboard.hasUnsentChange)
        // A copy made after the paste is still news.
        await pasteboard.write([ClipboardItem(text: "copied after")], localOnly: false)
        try await waitUntil { model.clipboard.hasUnsentChange }
        model.disconnect()
    }

    /// A paste sends the copy read with it. Another app can copy again before the paste is on its
    /// way; that copy is newer and stays news, even when a look had found it before the paste went.
    @Test func aCopyMadeAfterThePastedOneStaysNews() async throws {
        var fixture = try fixture(mode: .explicit)
        let pasteboard = HoldingPasteboard()
        fixture.localPasteboard = pasteboard
        let model = try await connected(fixture)
        let session = fixture.backend.sessions[0]
        session.simulateRemoteCopy("from the Mac")
        try await waitUntil { await pasteboard.items.first?.text == "from the Mac" }
        // Nothing looks while the app is in the background, so both copies are made before any look.
        model.sceneDidEnterBackground()
        await pasteboard.write([ClipboardItem(text: "first")], localOnly: false)
        let first = await pasteboard.changeCount
        await pasteboard.write([ClipboardItem(text: "second")], localOnly: false)
        await pasteboard.hold(.stamp)
        model.sceneWillEnterForeground()
        // A look has found the second copy and asks whether MiniBook's own write is still there.
        try await waitUntil { await pasteboard.heldLooks >= 1 }
        model.paste("first", changeCount: first)
        try await waitUntil { model.clipboard.sendCount == 1 }
        #expect(session.remoteClipboard.first?.text == "first")
        await pasteboard.release()
        try await waitUntil { model.clipboard.hasUnsentChange }
        try await settle(model)
        #expect(model.clipboard.hasUnsentChange)
        model.disconnect()
    }

    /// As above, in automatic mode: the newer copy is still sent.
    @Test func automaticSendsACopyMadeAfterThePastedOne() async throws {
        var fixture = try fixture(mode: .automatic)
        let pasteboard = HoldingPasteboard()
        fixture.localPasteboard = pasteboard
        let model = try await connected(fixture)
        let session = fixture.backend.sessions[0]
        model.sceneDidEnterBackground()
        await pasteboard.write([ClipboardItem(text: "first")], localOnly: false)
        let first = await pasteboard.changeCount
        await pasteboard.write([ClipboardItem(text: "second")], localOnly: false)
        await pasteboard.hold(.contents)
        model.sceneWillEnterForeground()
        // A look has found the second copy and is reading it.
        try await waitUntil { await pasteboard.heldLooks == 1 }
        model.paste("first", changeCount: first)
        try await waitUntil { model.clipboard.sendCount == 1 }
        #expect(session.remoteClipboard.first?.text == "first")
        await pasteboard.release()
        // The simulated Mac updates its clipboard before the send returns to the bridge.
        try await waitUntil { model.clipboard.sendCount == 2 }
        #expect(session.remoteClipboard.first?.text == "second")
        #expect(!model.clipboard.hasUnsentChange)
        model.disconnect()
    }

    /// The paste key must refresh when the copy changes even if the dot was already up. The old
    /// key may still deliver its text, but only the new key can clear the dot.
    @Test func anotherUnsentCopyRefreshesThePasteKey() async throws {
        let fixture = try fixture(mode: .explicit)
        let model = try await connected(fixture)
        defer { model.disconnect() }
        await copyLocally(fixture, [ClipboardItem(text: "first")])
        try await waitUntil { model.clipboard.hasUnsentChange }
        let changed = Mutex(false)
        _ = withObservationTracking { model.clipboard.hasUnsentChange } onChange: {
            changed.withLock { $0 = true }
        }
        await copyLocally(fixture, [ClipboardItem(text: "second")])
        try await settle(model)
        #expect(changed.withLock { $0 })
        model.paste("first", changeCount: nil)
        try await waitUntil { model.clipboard.sendCount == 1 }
        #expect(model.clipboard.hasUnsentChange)
        model.paste("second", changeCount: await fixture.pasteboard.changeCount)
        try await waitUntil { model.clipboard.sendCount == 2 }
        try await settle(model)
        #expect(!model.clipboard.hasUnsentChange)
    }

    /// A paste of the very copy a look is asking about settles it: the look reads nothing, so iOS
    /// asks nothing, and sends nothing.
    @Test func aLookThatAPasteOvertakesReadsNothing() async throws {
        var fixture = try fixture(mode: .automatic)
        let pasteboard = HoldingPasteboard()
        fixture.localPasteboard = pasteboard
        let model = try await connected(fixture)
        await pasteboard.hold(.concealment)
        await pasteboard.write([ClipboardItem(text: "from the phone")], localOnly: false)
        try await waitUntil { await pasteboard.heldLooks == 1 }
        model.paste("from the phone", changeCount: await pasteboard.changeCount)
        try await waitUntil { model.clipboard.sendCount == 1 }
        await pasteboard.release()
        try await settle(model)
        #expect(await pasteboard.readCount == 0)
        #expect(model.clipboard.sendCount == 1)
        #expect(!model.clipboard.hasUnsentChange)
        model.disconnect()
    }

    /// A look that found a copy can stay away while that copy and a later one are both pasted. It
    /// has nothing left to do: it neither raises the dot nor reads the clipboard.
    @Test(arguments: [ClipboardMode.explicit, .automatic])
    func aLookOvertakenByTwoPastesDoesNothing(mode: ClipboardMode) async throws {
        var fixture = try fixture(mode: mode)
        let pasteboard = HoldingPasteboard()
        fixture.localPasteboard = pasteboard
        let model = try await connected(fixture)
        let session = fixture.backend.sessions[0]
        if mode == .explicit {
            // The look waits where it asks whether MiniBook's own write is still there.
            session.simulateRemoteCopy("from the Mac")
            try await waitUntil { await pasteboard.items.first?.text == "from the Mac" }
            await pasteboard.hold(.stamp)
        } else {
            await pasteboard.hold(.concealment)
        }
        await pasteboard.write([ClipboardItem(text: "first")], localOnly: false)
        try await waitUntil { await pasteboard.heldLooks == 1 }
        model.paste("first", changeCount: await pasteboard.changeCount)
        try await waitUntil { model.clipboard.sendCount == 1 }
        await pasteboard.write([ClipboardItem(text: "second")], localOnly: false)
        model.paste("second", changeCount: await pasteboard.changeCount)
        try await waitUntil { model.clipboard.sendCount == 2 }
        await pasteboard.release()
        try await settle(model)
        #expect(!model.clipboard.hasUnsentChange)
        #expect(await pasteboard.readCount == 0)
        #expect(model.clipboard.sendCount == 2)
        #expect(session.remoteClipboard.first?.text == "second")
        model.disconnect()
    }

    @Test func aReadTheSessionEndsOnIsNotSentOverTheNext() async throws {
        var fixture = try fixture(mode: .explicit)
        let pasteboard = HoldingPasteboard()
        fixture.localPasteboard = pasteboard
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        await pasteboard.write([ClipboardItem(text: "from the phone")], localOnly: false)
        await pasteboard.hold(.contents)
        let send = Task { await model.clipboard.sendCurrentContents() }
        try await waitUntil { await pasteboard.heldLooks == 1 }
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { fixture.backend.sessions.count == 2 && model.phase == .connected }
        let next = fixture.backend.sessions[1]
        await pasteboard.release()
        await send.value
        #expect(model.clipboard.sendCount == 0 && next.remoteClipboard.isEmpty)

        await model.clipboard.sendCurrentContents()
        #expect(next.remoteClipboard.first?.text == "from the phone")
    }

    @Test func aReadOutlastsSharingThatStopsAndStartsDuringTheSession() async throws {
        var fixture = try fixture(mode: .explicit)
        let pasteboard = HoldingPasteboard()
        fixture.localPasteboard = pasteboard
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        let sharing = session.capabilities.clipboard
        await pasteboard.write([ClipboardItem(text: "first")], localOnly: false)
        await pasteboard.hold(.contents)
        let send = Task { await model.clipboard.sendCurrentContents() }
        try await waitUntil { await pasteboard.heldLooks == 1 }
        session.simulateCapabilities { $0.clipboard = .unavailable(.notPermitted) }
        try await waitUntil { !model.clipboard.isAvailable }
        session.simulateCapabilities { $0.clipboard = sharing }
        try await waitUntil { model.clipboard.isAvailable }
        await pasteboard.release()
        await send.value
        #expect(session.remoteClipboard.first?.text == "first")

        await pasteboard.write([ClipboardItem(text: "second")], localOnly: false)
        await model.clipboard.sendCurrentContents()
        #expect(session.remoteClipboard.first?.text == "second")
        #expect(fixture.backend.attempts == 1)
    }

    /// An automatic send that fails after a paste sent the same copy, or after the session ended,
    /// raises no dot: the copy has gone, or there is nowhere left to paste it.
    @Test(arguments: [false, true])
    func aSendThatFailsLateRaisesNoDot(disconnecting: Bool) async throws {
        let pasteboard = InMemoryPasteboard()
        let bridge = ClipboardBridge(mode: .automatic, pasteboard: pasteboard, clock: SystemClock(), pollInterval: .milliseconds(10))
        let sync = HeldClipboard()
        bridge.connected(sync, isEncrypted: true)
        // The count at the start has been read, and is no news.
        try await waitUntil { bridge.finishedPolls >= 2 }
        await pasteboard.write([ClipboardItem(text: "from the phone")], localOnly: false)
        try await waitUntil { sync.isHoldingASend }
        if disconnecting {
            bridge.disconnected()
        } else {
            try await bridge.sendPasted([ClipboardItem(text: "from the phone")], changeCount: await pasteboard.changeCount)
        }
        let polls = bridge.finishedPolls
        sync.finishSend()
        // The look whose send failed has finished.
        try await waitUntil { bridge.finishedPolls > polls }
        #expect(!bridge.hasUnsentChange)
        if !disconnecting {
            try await waitUntil { bridge.finishedPolls >= polls + 3 }
            #expect(!bridge.hasUnsentChange)
            bridge.disconnected()
        }
    }

    private nonisolated static let sentLink = ClipboardItem(representations: [
        ClipboardConversion.url: Data("https://example.com/a".utf8),
        ClipboardConversion.utf8Text: Data("https://example.com/a".utf8),
        ClipboardConversion.html: Data("<a>link</a>".utf8),
    ])

    /// What the remote clipboard holds after a reconnect, having been sent `sent` before it and
    /// with something newer copied here in between; the answer is what this device then holds.
    private func localTextAfterReconnecting(sent: [ClipboardItem], delivering offered: [ClipboardItem]) async throws -> String? {
        let pasteboard = InMemoryPasteboard()
        let bridge = ClipboardBridge(mode: .explicit, pasteboard: pasteboard, clock: SystemClock(), pollInterval: .milliseconds(10))
        bridge.connected(Offers([]), isEncrypted: true)
        await pasteboard.write(sent, localOnly: false)
        await bridge.sendCurrentContents()
        #expect(bridge.sendCount == 1)
        bridge.disconnected()
        await pasteboard.write([ClipboardItem(text: "newer, from the phone")], localOnly: false)
        bridge.connected(Offers(offered), isEncrypted: true)
        try await waitUntil { bridge.handledOffers == 1 }
        bridge.disconnected()
        return await pasteboard.items.first?.text
    }

    /// A server may keep only some forms of what was sent: WayShare drops links and every item
    /// after the first. A Mac adds names of its own. Either is still what was sent from here.
    @Test(arguments: [
        [ClipboardItem(text: "https://example.com/a")],
        [ClipboardItem(representations: [
            ClipboardConversion.html: Data("<a>link</a>".utf8),
            ClipboardConversion.utf8Text: Data("https://example.com/a".utf8),
        ])],
        [ClipboardItem(representations: [
            ClipboardConversion.utf8Text: Data("https://example.com/a".utf8),
            "NSStringPboardType": Data("https://example.com/a".utf8),
        ])],
    ])
    func whatWasSentDoesNotReplaceANewerLocalCopyAfterAReconnect(offered: [ClipboardItem]) async throws {
        let sent = [Self.sentLink, ClipboardItem(text: "a second item")]
        #expect(try await localTextAfterReconnecting(sent: sent, delivering: offered) == "newer, from the phone")
    }

    /// Anything the remote clipboard holds that was not sent from here was copied there.
    @Test(arguments: [
        [ClipboardItem(text: "copied there")],
        [ClipboardItem(representations: [
            ClipboardConversion.rtf: Data("{\\rtf1}".utf8),
            ClipboardConversion.utf8Text: Data("https://example.com/a".utf8),
        ])],
        [sentLink, ClipboardItem(text: "another item")],
    ])
    func aCopyMadeThereStillArrivesAfterAReconnect(offered: [ClipboardItem]) async throws {
        #expect(try await localTextAfterReconnecting(sent: [Self.sentLink], delivering: offered) == offered.first?.text)
    }

    /// A send into a connection that is already lost looks like any other. The remote clipboard then
    /// still holds what was sent, or copied there, before it.
    @Test(arguments: [false, true])
    func whatWasThereBeforeALostSendDoesNotReplaceTheCopyThatWasLost(copiedThere: Bool) async throws {
        // A Mac can also offer items of which nothing here can use any form.
        let unusable = ClipboardItem(representations: ["dyn.x": Data([1])])
        let older = (copiedThere ? [unusable] : []) + [ClipboardItem(text: "older")]
        let pasteboard = InMemoryPasteboard()
        let bridge = ClipboardBridge(mode: .explicit, pasteboard: pasteboard, clock: SystemClock(), pollInterval: .milliseconds(10))
        bridge.connected(Offers(copiedThere ? older : []), isEncrypted: true)
        if copiedThere {
            try await waitUntil { bridge.handledOffers == 1 }
        } else {
            await pasteboard.write(older, localOnly: false)
            await bridge.sendCurrentContents()
        }
        // The same copy can be pasted again and again while nothing seems to happen.
        for lost in ["lost"] + Array(repeating: "lost too", count: 6) {
            await pasteboard.write([ClipboardItem(text: lost)], localOnly: false)
            await bridge.sendCurrentContents()
        }
        let handled = bridge.handledOffers
        bridge.connected(Offers(older), isEncrypted: true)
        try await waitUntil { bridge.handledOffers == handled + 1 }
        #expect(await pasteboard.items.first?.text == "lost too")
        bridge.disconnected()
    }

    /// Only the first delivery after a reconnect can be from before a lost send.
    @Test func anEarlierCopyMadeThereAgainAfterAReconnectArrives() async throws {
        let pasteboard = InMemoryPasteboard()
        let bridge = ClipboardBridge(mode: .explicit, pasteboard: pasteboard, clock: SystemClock(), pollInterval: .milliseconds(10))
        bridge.connected(Offers([]), isEncrypted: true)
        for text in ["first", "second"] {
            await pasteboard.write([ClipboardItem(text: text)], localOnly: false)
            await bridge.sendCurrentContents()
        }
        bridge.connected(Offers([ClipboardItem(text: "copied there")], then: [ClipboardItem(text: "first")]), isEncrypted: true)
        try await waitUntil { bridge.handledOffers == 2 }
        #expect(await pasteboard.items.first?.text == "first")
        bridge.disconnected()
    }

    /// A session that delivered `items` and was lost before they were converted.
    private func cutOffWhileConverting(
        _ items: [ClipboardItem], on pasteboard: InMemoryPasteboard, pasting pasted: [String] = [],
        conversion: HeldConversion = HeldConversion()
    ) async throws -> ClipboardBridge {
        let bridge = ClipboardBridge(
            mode: .explicit, pasteboard: pasteboard, clock: SystemClock(), pollInterval: .milliseconds(10),
            convert: { await conversion.convert($0, known: $1) }
        )
        if !pasted.isEmpty { bridge.connected(Offers([]), isEncrypted: true) }
        for text in pasted {
            await pasteboard.write([ClipboardItem(text: text)], localOnly: false)
            await bridge.sendCurrentContents()
        }
        let before = await pasteboard.changeCount
        bridge.connected(Offers(items), isEncrypted: true)
        try await waitUntil { await conversion.isHolding }
        bridge.disconnected()
        await conversion.release()
        try await waitUntil { bridge.handledOffers == 1 }
        // The session may have been closed for good, so nothing of it is written any more.
        #expect(await pasteboard.changeCount == before)
        return bridge
    }

    /// It was never written here, so the same contents delivered after the reconnect are news, once.
    @Test func aRemoteCopyCutOffWhileItIsConvertedArrivesAfterTheReconnect() async throws {
        let pasteboard = InMemoryPasteboard()
        let copy = [ClipboardItem(text: "copied there")]
        let bridge = try await cutOffWhileConverting(copy, on: pasteboard)
        bridge.connected(Offers(copy), isEncrypted: true)
        try await waitUntil { bridge.handledOffers == 2 }
        #expect(await pasteboard.items.first?.text == "copied there")

        await pasteboard.write([ClipboardItem(text: "newer, from the phone")], localOnly: false)
        bridge.connected(Offers(copy), isEncrypted: true)
        try await waitUntil { bridge.handledOffers == 3 }
        #expect(await pasteboard.items.first?.text == "newer, from the phone")
        bridge.disconnected()
    }

    @Test func aRemoteCopyCutOffWhileItIsConvertedDoesNotReplaceACopyMadeHereSince() async throws {
        let pasteboard = InMemoryPasteboard()
        let copy = [ClipboardItem(text: "copied there")]
        let bridge = try await cutOffWhileConverting(copy, on: pasteboard)
        await pasteboard.write([ClipboardItem(text: "newer, from the phone")], localOnly: false)
        bridge.connected(Offers(copy), isEncrypted: true)
        try await waitUntil { bridge.handledOffers == 2 }
        #expect(await pasteboard.items.first?.text == "newer, from the phone")
        try await waitUntil { bridge.hasUnsentChange }
        bridge.disconnected()
    }

    /// Nor one made or pasted while the copy is converted again.
    @Test(arguments: [false, true])
    func aRemoteCopyTakenUpAgainDoesNotReplaceWhatIsNewerHere(pasted: Bool) async throws {
        let pasteboard = InMemoryPasteboard()
        let newer = [ClipboardItem(text: "newer, from the phone")]
        if pasted { await pasteboard.write(newer, localOnly: false) }
        let conversion = HeldConversion()
        let copy = [ClipboardItem(text: "copied there")]
        let bridge = try await cutOffWhileConverting(copy, on: pasteboard, conversion: conversion)
        await conversion.holdTheNext()
        bridge.connected(Offers(copy), isEncrypted: true)
        try await waitUntil { await conversion.isHolding }
        if pasted { await bridge.sendCurrentContents() } else { await pasteboard.write(newer, localOnly: false) }
        await conversion.release()
        try await waitUntil { bridge.handledOffers == 2 }
        #expect(await pasteboard.items.first?.text == "newer, from the phone")
        bridge.disconnected()
    }

    @Test func aConversionThatOutlastsItsConnectionDoesNotReplaceTheNextCopyMadeThere() async throws {
        let pasteboard = InMemoryPasteboard()
        let conversion = HeldConversion()
        let bridge = ClipboardBridge(
            mode: .explicit, pasteboard: pasteboard, clock: SystemClock(), pollInterval: .milliseconds(10),
            convert: { await conversion.convert($0, known: $1) }
        )
        bridge.connected(Offers([ClipboardItem(text: "copied there")]), isEncrypted: true)
        try await waitUntil { await conversion.isHolding }
        bridge.connected(Offers([ClipboardItem(text: "copied there since")]), isEncrypted: true)
        try await waitUntil { bridge.handledOffers == 1 }
        await conversion.release()
        try await waitUntil { bridge.handledOffers == 2 }
        #expect(await pasteboard.items.first?.text == "copied there since")
        bridge.disconnected()
    }

    /// What was there before a lost send is recognised also when the connection is lost again meanwhile.
    @Test func anEchoCutOffWhileItIsCheckedIsStillAnEcho() async throws {
        let pasteboard = InMemoryPasteboard()
        let bridge = try await cutOffWhileConverting([ClipboardItem(text: "older")], on: pasteboard, pasting: ["older", "lost"])
        bridge.connected(Offers([ClipboardItem(text: "older")]), isEncrypted: true)
        try await waitUntil { bridge.handledOffers == 2 }
        #expect(await pasteboard.items.first?.text == "lost")
        bridge.disconnected()
    }

    @Test func aRepeatedDeliveryOfWhatIsAlreadyHereIsNotWrittenAgain() async throws {
        let fixture = try fixture(mode: .explicit, remoteText: "from the Mac")
        let model = try await connected(fixture)
        try await waitUntil { await fixture.pasteboard.items.first?.text == "from the Mac" }
        let count = await fixture.pasteboard.changeCount
        fixture.backend.sessions[0].simulateRemoteCopy("from the Mac")
        try await waitUntil { model.clipboard.handledOffers == 2 }
        #expect(await fixture.pasteboard.changeCount == count)
        model.disconnect()
    }

    // MARK: Local to remote, explicit

    @Test func explicitFlagsALocalChangeButSendsNothingUntilPasted() async throws {
        let fixture = try fixture(mode: .explicit)
        let model = try await connected(fixture)
        let session = fixture.backend.sessions[0]
        try await settle(model)
        #expect(!model.clipboard.hasUnsentChange, "what was there before the session is not news")

        await copyLocally(fixture, [ClipboardItem(text: "from the phone")])
        try await waitUntil { model.clipboard.hasUnsentChange }
        try await settle(model)
        #expect(session.remoteClipboard.isEmpty)
        #expect(await fixture.pasteboard.readCount == 0, "explicit mode never reads the clipboard by itself")

        model.paste("from the phone", changeCount: await fixture.pasteboard.changeCount)
        try await waitUntil { session.receivedInput.compactMap(\.key).contains { $0.key == .v && $0.phase == .up } }
        #expect(session.remoteClipboard.first?.text == "from the phone")
        #expect(!model.clipboard.hasUnsentChange)
        model.disconnect()
    }

    @Test func aRemoteCopyClearsTheDot() async throws {
        var fixture = try fixture(mode: .explicit)
        let poll = fixture.clipboardPollInterval
        let clock = StillClock(runs: true) { $0 == poll ? .held : .usual }
        fixture.clock = clock
        let model = try await fixture.connectedModel()
        let session = fixture.backend.sessions[0]
        await copyLocally(fixture, [ClipboardItem(text: "local")])
        try await clock.runOut(poll)
        try await waitUntil { model.clipboard.hasUnsentChange }
        session.simulateRemoteCopy("remote")
        try await waitUntil { !model.clipboard.hasUnsentChange }
        #expect(await fixture.pasteboard.items.first?.text == "remote")

        // Send even before the next poll has put the dot back.
        await copyLocally(fixture, [ClipboardItem(text: "new")])
        #expect(!model.clipboard.hasUnsentChange)
        model.sendLocalClipboard()
        try await waitUntil { session.remoteClipboard.first?.text == "new" }
        model.disconnect()
    }

    // MARK: Local to remote, automatic

    @Test func automaticSendsALocalChangeOnceAndDoesNotEchoIt() async throws {
        let fixture = try fixture(mode: .automatic)
        let model = try await connected(fixture)
        let session = fixture.backend.sessions[0]
        await copyLocally(fixture, [ClipboardItem(text: "from the phone")])
        try await waitUntil { session.remoteClipboard.first?.text == "from the phone" }
        try await settle(model)
        #expect(await fixture.pasteboard.readCount == 1, "one change, one read (one paste prompt at most)")
        #expect(!model.clipboard.hasUnsentChange)
        #expect(session.receivedInput.compactMap(\.key).isEmpty, "sending is not pasting")

        session.simulateRemoteCopy("from the Mac")
        try await waitUntil { await fixture.pasteboard.items.first?.text == "from the Mac" }
        try await settle(model)
        #expect(await fixture.pasteboard.readCount == 1)
        model.disconnect()
    }

    @Test func automaticWaitsForAPasteOnAConnectionThatIsNotEncrypted() async throws {
        var scenario = fastScenario()
        scenario.encryptsSession = false
        let fixture = try Fixture([scenario])
        var preferences = SessionPreferences(defaults: fixture.defaults)
        preferences.clipboardMode = .automatic
        preferences.save(to: fixture.defaults)
        let model = try await connected(fixture)
        #expect(model.clipboard.isAvailable && !model.clipboard.sendsAutomatically)
        await copyLocally(fixture, [ClipboardItem(text: "a password")])
        try await waitUntil { model.clipboard.hasUnsentChange }
        try await settle(model)
        #expect(fixture.backend.sessions[0].remoteClipboard.isEmpty)
        #expect(await fixture.pasteboard.readCount == 0)
        model.disconnect()
    }

    @Test func automaticNeverSendsConcealedContents() async throws {
        let fixture = try fixture(mode: .automatic)
        let model = try await connected(fixture)
        let session = fixture.backend.sessions[0]
        let password = ClipboardItem(representations: [
            "public.utf8-plain-text": Data("hunter2".utf8),
            PasteboardType.concealed: Data(),
        ])
        await copyLocally(fixture, [password])
        try await waitUntil { model.clipboard.hasUnsentChange }
        try await settle(model)
        #expect(session.remoteClipboard.isEmpty)
        #expect(await fixture.pasteboard.readCount == 0, "concealed contents are not even read")
        model.paste("hunter2", changeCount: await fixture.pasteboard.changeCount)
        // The Mac holds it before the send returns, so the dot can go out a moment later.
        try await waitUntil { session.remoteClipboard.first?.text == "hunter2" && !model.clipboard.hasUnsentChange }
        model.disconnect()
    }

    @Test func automaticAsksOnlyOncePerChangeEvenWhenRefused() async throws {
        let fixture = try fixture(mode: .automatic)
        let model = try await connected(fixture)
        // A refused paste prompt reads as an empty clipboard.
        await copyLocally(fixture, [])
        try await waitUntil { await fixture.pasteboard.readCount == 1 }
        try await settle(model)
        #expect(await fixture.pasteboard.readCount == 1)
        #expect(fixture.backend.sessions[0].remoteClipboard.isEmpty)
        model.disconnect()
    }

    @Test func nothingIsReadInTheBackground() async throws {
        let fixture = try fixture(mode: .automatic)
        let model = try await connected(fixture)
        model.sceneDidEnterBackground()
        await copyLocally(fixture, [ClipboardItem(text: "later")])
        try await settle(model)
        #expect(await fixture.pasteboard.readCount == 0)
        model.sceneWillEnterForeground()
        try await waitUntil { fixture.backend.sessions[0].remoteClipboard.first?.text == "later" }
        model.disconnect()
    }

    @Test func aNewHardwarePressCannotInheritAnEarlierRepeat() async throws {
        let fixture = try fixture(mode: .explicit)
        let model = try await connected(fixture)
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        let sync = HeldClipboard(succeeds: true)
        model.clipboard.connected(sync, isEncrypted: true)
        model.keyDown(.tab, source: .hardware)
        model.paste("plain", changeCount: nil)
        defer { sync.finishSend() }
        try await waitUntil { sync.isHoldingASend }
        model.letGoOfHardwareKeys()
        model.keyDown(.tab, source: .hardware)
        let second = model.inputRevision
        try await waitUntil { model.inputRevision > second }
        model.keyUp(.tab, source: .hardware)
        sync.finishSend()
        try await waitUntil { !model.hasHeldKeys }
        let tabs = session.receivedInput.compactMap(\.key).filter { $0.key == .tab }
        #expect(tabs.map(\.phase) == [.down, .up, .down, .up])
    }

    @Test(arguments: [false, true])
    func changingFieldsRetiresTheEntireQueue(lock: Bool) async throws {
        let fixture = try fixture(mode: .explicit)
        let model = try await connected(fixture)
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        let point = ViewPoint(x: 200, y: 150)
        for active in [true, false] {
            let sync = HeldClipboard(succeeds: true)
            model.clipboard.connected(sync, isEncrypted: true)
            defer { sync.finishSend() }
            model.pointerButtons(.primary, at: point)
            model.paste("first", changeCount: nil)
            try await waitUntil { sync.isHoldingASend }
            let before = session.receivedInput
            let clicks = model.inputTally.clicks
            model.pointerButtons([], at: point)
            model.insertText("old")
            model.pressKey(.returnOrEnter)
            model.paste("another", changeCount: nil)
            model.pointerButtons(.primary, at: point)
            model.keyDown(.leftShift, source: .hardware)
            session.simulateNotice(lock ? .remoteScreenLocked(active) : .remoteSecureInput(active))
            try await waitUntil { (lock ? model.isRemoteScreenLocked : model.isRemoteSecureInputActive) == active }
            #expect(!model.hasHeldKeys && model.inputTally.clicks == clicks)
            #expect(model.banner?.needsAttention == true)
            model.insertText("fresh")
            let expected = before + [.releaseAll, .text("fresh")]
            #expect(session.receivedInput == expected)
            sync.finishSend()
            try await Task.sleep(for: .milliseconds(30))
            #expect(session.receivedInput == expected && session.remoteClipboard.isEmpty)
        }
    }

    @Test(arguments: ["unlock", "relock", "secure"])
    func changingFieldsDuringClipboardSendDiscardsThePasswordAndItsReceipt(_ change: String) async throws {
        let fixture = try fixture(mode: .explicit)
        let model = try await connected(fixture)
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        let secure = change == "secure"
        session.simulateNotice(secure ? .remoteSecureInput(true) : .remoteScreenLocked(true))
        try await waitUntil { secure ? model.isRemoteSecureInputActive : model.isRemoteScreenLocked }
        let sync = HeldClipboard(succeeds: true)
        model.clipboard.connected(sync, isEncrypted: true)
        model.tapModifier(.command)
        let before = session.receivedInput
        model.paste("first", changeCount: nil)
        try await waitUntil { sync.isHoldingASend }
        defer { sync.finishSend() }
        model.setPasswordEntryPresented(true)
        model.submitPasswordEntry("chosen")
        try await waitUntil { !model.holdsKeysBack }
        model.pressKey(.returnOrEnter)
        session.simulateNotice(secure ? .remoteSecureInput(false) : .remoteScreenLocked(false))
        try await waitUntil { !model.isRemoteScreenLocked && !model.isRemoteSecureInputActive }
        if change == "relock" {
            session.simulateNotice(.remoteScreenLocked(true))
            try await waitUntil { model.isRemoteScreenLocked }
        }
        #expect(session.receivedInput == before + [.releaseAll])
        model.paste("fresh", changeCount: nil)
        model.insertText("after")
        try await waitUntil { session.receivedInput.last == .text("after") }
        let delivered = Array(session.receivedInput.dropFirst(before.count + 1))
        #expect(delivered.compactMap(\.key?.key) == [.leftCommand, .v, .v, .leftCommand])
        #expect(delivered.count == 5)
        sync.finishSend()
        try await waitUntil { model.clipboard.sendCount == 2 }
        #expect(session.receivedInput == before + [.releaseAll] + delivered)
        #expect(!model.isReturnAwaited && model.loginPasswordsTyped == 0 && model.inputTally.passwords == 0)
        #expect(!model.uiState.isPasswordEntryPresented && model.prompts.pending == nil)
    }

    // MARK: A copy that takes its time

    /// Ends when it is told to, or when it is cancelled.
    private func reading() -> (read: DeviceClipboardRead, answer: (DeviceClipboardRead) -> Void) {
        let (answers, answer) = AsyncStream<DeviceClipboardRead>.makeStream()
        return (.waiting(Task {
            for await answer in answers { return answer }
            return .failed
        }), { answer.yield($0) })
    }

    /// A paste goes through at once, and keys pressed behind one keep their turn.
    @Test func keysBehindAPasteKeepTheirTurn() async throws {
        let fixture = try fixture(mode: .off), model = try await connected(fixture)
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0], (read, answer) = reading()
        model.setPasswordEntryPresented(true)
        model.setPasswordEntryPresented(false)
        model.paste("pasted", changeCount: nil)
        #expect(session.receivedInput.last == .text("pasted") && model.holdsKeysBack)
        try await waitUntil { !model.holdsKeysBack }

        model.paste { read }
        model.tapModifier(.option)
        model.pressDeckKey(MacKeyboardLayout.Key(id: "a", key: .a, role: .character, label: "a", accessibilityName: "A"))
        model.keyUp(.a)
        model.setPasswordEntryPresented(true)
        model.setPasswordEntryPresented(false)
        answer(.text("late", changeCount: nil))
        try await waitUntil { session.receivedInput.contains(.text("late")) }
        #expect(model.holdsKeysBack)
        #expect(session.receivedInput.compactMap(\.key).contains { $0.key == .a && $0.phase == .down && $0.modifiers.hasOption })
        #expect(!model.hasHeldKeys && model.uiState.modifiers.isEmpty)
    }

    /// Pressed twice, it is pasted once, and before what was typed meanwhile. With sharing off it is typed.
    @Test(arguments: [(ClipboardMode.explicit, false), (.explicit, true), (.off, false)])
    func aSlowCopyIsPastedOnceBeforeWhatWasTypedAfterIt(mode: ClipboardMode, hardware: Bool) async throws {
        let fixture = try fixture(mode: mode), model = try await connected(fixture)
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0], (read, answer) = reading()
        for read in [read, .text("again", changeCount: nil)] {
            if hardware { model.pasteFromHardwareKeyboard(read) } else { model.paste { read } }
        }
        model.insertText("after")
        try await Task.sleep(for: .milliseconds(50))
        #expect(session.receivedInput.isEmpty && model.banner == nil)
        answer(.text("slow", changeCount: nil))
        try await waitUntil { session.receivedInput.last == .text("after") }
        let keys = session.receivedInput.compactMap(\.key?.key)
        if mode == .off {
            #expect(keys.isEmpty && session.receivedInput == [.text("slow"), .text("after")])
        } else {
            #expect(keys == [.leftCommand, .v, .v, .leftCommand] && session.remoteClipboard.first?.text == "slow")
        }
        #expect(model.banner == nil)
    }

    @Test(arguments: ["field", "background", "disconnect"])
    func aSlowCopyGoesNowhereOnceThePersonMovedOn(_ change: String) async throws {
        let fixture = try fixture(mode: .explicit), model = try await connected(fixture)
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0], (read, answer) = reading()
        model.paste { read }
        switch change {
        case "field":
            session.simulateNotice(.remoteSecureInput(true))
            try await waitUntil { model.isRemoteSecureInputActive }
        case "background": model.sceneDidEnterBackground()
        default: model.disconnect()
        }
        answer(.text("slow", changeCount: nil))
        try await Task.sleep(for: .milliseconds(50))
        #expect(session.receivedInput.compactMap(\.key).isEmpty && session.remoteClipboard.first?.text != "slow")
    }

    @Test func aCopyThatNeverComesHoldsUpWhatIsTypedForOnlySoLong() async throws {
        let clock = StillClock(runs: true) { $0 == SessionModel.clipboardPatience ? .held : .usual }
        var fixture = try fixture(mode: .explicit)
        fixture.clock = clock
        let model = try await connected(fixture)
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        model.paste { reading().read }
        model.insertText("after")
        try await settle(model)
        #expect(session.receivedInput.isEmpty)
        try await clock.runOut(SessionModel.clipboardPatience)
        try await waitUntil { session.receivedInput == [.text("after")] }
        #expect(model.banner?.title == "Couldn’t Paste")
    }

    /// The notice names the setting first only where iOS said no. One-shot modifiers come up all the same.
    @Test func aPasteWithoutTextSaysWhatIsKnown() async throws {
        let fixture = try fixture(mode: .explicit), model = try await connected(fixture)
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        for (outcome, title, offersSettings) in [(DeviceClipboardRead.nothing, "Nothing to Paste", false), (.refused, "Pasting Is Off", true), (.failed, "Couldn’t Paste", true)] {
            for isSlow in [false, true] {
                let (read, answer) = reading()
                model.tapModifier(.shift)
                model.paste { isSlow ? read : outcome }
                if isSlow { answer(outcome) }
                try await waitUntil { model.banner?.title == title }
                #expect(model.banner?.offersSettings == offersSettings && model.banner?.needsAttention == true)
                model.dismissBanner()
                model.releaseAllInput()
            }
        }
        let keys = session.receivedInput.compactMap(\.key)
        #expect(!keys.contains { $0.key == .v } && keys.last { $0.key == .leftShift }?.phase == .up)
    }

    /// With nothing here ⌘V pastes what the remote machine has, but not in place of text that couldn't be read.
    @Test func hardwarePasteOfASlowReadFallsBackOnlyWhereThereIsNothing() async throws {
        let fixture = try fixture(mode: .explicit, remoteText: "already there"), model = try await connected(fixture)
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        for outcome in [DeviceClipboardRead.refused, .failed] {
            let (read, answer) = reading()
            model.pasteFromHardwareKeyboard(read)
            answer(outcome)
            try await waitUntil { model.banner != nil }
            model.dismissBanner()
        }
        #expect(session.receivedInput.compactMap(\.key).isEmpty)
        let (read, answer) = reading()
        model.pasteFromHardwareKeyboard(read)
        answer(.nothing)
        try await waitUntil { session.receivedInput.compactMap(\.key).count == 4 }
        #expect(session.remoteClipboard.first?.text == "already there" && model.banner == nil)
    }

    // MARK: Hardware ⌘V

    @Test func hardwareCommandVPushesTheClipboardThenPressesOnlyV() async throws {
        let fixture = try fixture(mode: .explicit)
        let model = try await connected(fixture)
        let session = fixture.backend.sessions[0]
        #expect(model.routesHardwarePaste)
        model.keyDown(.leftCommand, source: .hardware)
        model.pasteFromHardwareKeyboard("from the phone", changeCount: nil)
        try await waitUntil { session.receivedInput.compactMap(\.key).contains { $0.key == .v && $0.phase == .up } }
        #expect(session.remoteClipboard.first?.text == "from the phone")
        model.keyUp(.leftCommand, source: .hardware)
        let keys = session.receivedInput.compactMap(\.key)
        // ⌘ down (hardware), V down and up with ⌘, ⌘ up (hardware): ⌘ is never let go early.
        #expect(keys.map(\.key) == [.leftCommand, .v, .v, .leftCommand])
        #expect(keys.map(\.phase) == [.down, .down, .up, .up])
        #expect(keys[1].modifiers.contains(.leftCommand) && keys[2].modifiers.contains(.leftCommand))
        model.disconnect()
    }

    /// The first is refused in the end. What was done after it still waits, and the second goes with what was
    /// down when it was made.
    @Test func aPasteWaitsForTheOneBeforeIt() async throws {
        let fixture = try fixture(mode: .explicit), sync = HeldClipboard()
        let model = try await connected(fixture)
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0]
        model.clipboard.connected(sync, isEncrypted: true)
        model.keyDown(.leftShift, source: .hardware)
        let revision = model.inputRevision
        model.paste("first", changeCount: nil)
        // At once, though nothing has been sent.
        #expect(model.inputRevision > revision)
        try await waitUntil { sync.isHoldingASend }
        model.keyUp(.leftShift, source: .hardware)
        model.tapModifier(.option)
        model.paste("second", changeCount: nil)
        model.insertText("q")
        try await Task.sleep(for: .milliseconds(50))
        #expect(session.receivedInput.compactMap(\.key?.key) == [.leftShift])
        sync.finishSend()
        try await waitUntil { session.receivedInput.last == .text("q") }
        let keys = session.receivedInput.compactMap(\.key)
        #expect(keys.filter { $0.key == .v }.map(\.modifiers) == [[.leftCommand, .leftOption], [.leftCommand, .leftOption]])
        #expect(Set(keys.compactMap(\.key)).allSatisfy { key in keys.last { $0.key == key }?.phase == .up })
    }

    @Test func aPasteCutOffByTheEndOfItsSessionLeavesNothingDown() async throws {
        let fixture = try fixture(mode: .explicit), sync = HeldClipboard()
        let model = try await connected(fixture)
        let session = fixture.backend.sessions[0]
        model.clipboard.connected(sync, isEncrypted: true)
        model.keyDown(.leftShift, source: .hardware)
        model.paste("first", changeCount: nil)
        try await waitUntil { sync.isHoldingASend }
        model.disconnect()
        sync.finishSend()
        try await Task.sleep(for: .milliseconds(50))
        let keys = session.receivedInput.compactMap(\.key)
        #expect(keys.map(\.key) == [.leftShift, .leftShift] && keys.last?.phase == .up)
    }

    @Test func aPasteOfALostSessionHoldsUpNothingInTheNext() async throws {
        let fixture = try fixture(mode: .explicit), sync = HeldClipboard()
        let model = try await connected(fixture)
        defer { model.disconnect() }
        model.clipboard.connected(sync, isEncrypted: true)
        model.paste("first", changeCount: nil)
        try await waitUntil { sync.isHoldingASend }
        model.insertText("old")
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { fixture.backend.sessions.count == 2 && model.acceptsInput }
        let next = fixture.backend.sessions[1]
        model.insertText("new")
        #expect(next.receivedInput == [.text("new")])
        sync.finishSend()
        try await Task.sleep(for: .milliseconds(50))
        #expect(next.receivedInput == [.text("new")])
    }

    @Test func keysTypedStraightAfterAPasteFollowIt() async throws {
        let fixture = try fixture(mode: .explicit)
        let model = try await connected(fixture)
        let session = fixture.backend.sessions[0]
        model.keyDown(.leftCommand, source: .hardware)
        model.pasteFromHardwareKeyboard("from the phone", changeCount: nil)
        // Before the clipboard has arrived: ⌘ is let go of and X is typed.
        model.keyUp(.leftCommand, source: .hardware)
        model.keyDown(.x, characters: "x", charactersIgnoringModifiers: "x", source: .hardware)
        model.keyUp(.x, source: .hardware)
        try await waitUntil { session.receivedInput.compactMap(\.key).count == 6 }
        let keys = session.receivedInput.compactMap(\.key)
        #expect(keys.map(\.key) == [.leftCommand, .v, .v, .leftCommand, .x, .x])
        #expect(keys.map(\.phase) == [.down, .down, .up, .up, .down, .up])
        // V went with ⌘, as it was held when ⌘V was pressed.
        #expect(keys[1].modifiers.contains(.leftCommand))
        #expect(session.remoteClipboard.first?.text == "from the phone")
        model.disconnect()
    }

    @Test func hardwarePasteWithAnEmptyClipboardPastesWhatTheRemoteHas() async throws {
        let fixture = try fixture(mode: .explicit, remoteText: "already there")
        let model = try await connected(fixture)
        let session = fixture.backend.sessions[0]
        model.pasteFromHardwareKeyboard(nil, changeCount: nil)
        let keys = session.receivedInput.compactMap(\.key)
        #expect(keys.map(\.key) == [.leftCommand, .v, .v, .leftCommand])
        #expect(session.remoteClipboard.first?.text == "already there")
        model.disconnect()
    }

    @Test func pastingWithALatchedCommandDoesNotReleaseIt() async throws {
        let fixture = try fixture(mode: .explicit)
        let model = try await connected(fixture)
        let session = fixture.backend.sessions[0]
        model.tapModifier(.command)
        model.tapModifier(.command)   // locked
        model.paste("text", changeCount: nil)
        try await waitUntil { session.receivedInput.compactMap(\.key).contains { $0.key == .v && $0.phase == .up } }
        let keys = session.receivedInput.compactMap(\.key)
        #expect(keys.map(\.key) == [.leftCommand, .v, .v])
        #expect(model.uiState.modifiers.state(of: .command) == .locked)
        model.disconnect()
    }

    @Test func withoutClipboardSharingThePasteControlTypes() async throws {
        let fixture = try fixture(mode: .off)
        let model = try await connected(fixture)
        let session = fixture.backend.sessions[0]
        let revision = model.inputRevision
        model.paste("hi", changeCount: nil)
        #expect(session.receivedInput == [.text("hi")] && model.inputRevision > revision)
        model.disconnect()
    }

    /// It is text and not a press of a key: Shift does not change it and ⌘ makes no shortcut of it.
    @Test(arguments: [ModifierLatch.Modifier.shift, .option, .command, .control], ["a", "quit\n"])
    func withoutClipboardSharingTheBarsModifiersLeaveWhatIsPastedAlone(modifier: ModifierLatch.Modifier, text: String) async throws {
        let fixture = try fixture(mode: .off)
        let model = try await connected(fixture)
        defer { model.disconnect() }
        let session = fixture.backend.sessions[0], key = try #require(modifier.key)
        model.tapModifier(modifier)
        model.tapModifier(modifier)   // locked
        model.paste(text, changeCount: nil)
        let keys = session.receivedInput.compactMap(\.key)
        #expect(keys.prefix(2).map(\.key) == [key, key] && keys.prefix(2).map(\.phase) == [.down, .up])
        #expect(session.receivedInput.contains(.text(text.trimmingCharacters(in: .newlines))))
        #expect(keys.dropFirst(2).allSatisfy { $0.key == .returnOrEnter && $0.modifiers.isEmpty })
        #expect(model.uiState.modifiers.isEmpty)
    }
}

@Suite struct ClipboardConversionTests {
    private func image(_ type: String) throws -> Data {
        let context = try #require(CGContext(
            data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        let output = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(output, type as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(destination))
        return output as Data
    }

    @Test func aMacsLegacyAndPrivateNamesBecomeStandardTypes() {
        let item = ClipboardItem(representations: [
            "NSStringPboardType": Data("legacy".utf8),
            "Apple HTML pasteboard type": Data("<b>x</b>".utf8),
            "dyn.ah62d4rv4gu8yc6durvwwaznwmuuha2pxsvw0e55bsmwca7d3sbwu": Data([1, 2]),
            "com.apple.webarchive": Data([3]),
        ])
        let converted = ClipboardConversion.incoming([item])
        #expect(converted == [ClipboardItem(representations: [
            ClipboardConversion.utf8Text: Data("legacy".utf8),
            ClipboardConversion.html: Data("<b>x</b>".utf8),
        ])])
        // A standard name beats its legacy twin.
        let both = ClipboardItem(representations: ["public.utf8-plain-text": Data("new".utf8), "NSStringPboardType": Data("old".utf8)])
        #expect(ClipboardConversion.incoming([both]).first?.text == "new")
        #expect(ClipboardConversion.incoming([ClipboardItem(representations: ["dyn.x": Data([1])])]).isEmpty)
    }

    @Test func utf16TextBecomesUTF8() throws {
        let text = "Grüße ❤️"
        var littleEndian = try #require(text.data(using: .utf16LittleEndian))
        #expect(ClipboardConversion.incoming([ClipboardItem(representations: [ClipboardConversion.utf16Text: littleEndian])]).first?.text == text)
        littleEndian.insert(contentsOf: [0xFF, 0xFE], at: 0)
        #expect(ClipboardConversion.incoming([ClipboardItem(representations: ["public.utf16-external-plain-text": littleEndian])]).first?.text == text)
        let bigEndian = Data([0xFE, 0xFF]) + (try #require(text.data(using: .utf16BigEndian)))
        #expect(ClipboardConversion.incoming([ClipboardItem(representations: [ClipboardConversion.utf16Text: bigEndian])]).first?.text == text)
        // Real UTF-8 wins over a converted copy.
        let both = ClipboardItem(representations: [ClipboardConversion.utf16Text: littleEndian, ClipboardConversion.utf8Text: Data("utf8".utf8)])
        #expect(ClipboardConversion.incoming([both]).first?.text == "utf8")
    }

    @Test func anImageOfferedOnlyAsTIFFGetsAPNG() throws {
        let tiff = try image("public.tiff")
        let converted = try #require(ClipboardConversion.incoming([
            ClipboardItem(representations: ["NeXT TIFF v4.0 pasteboard type": tiff]),
        ]).first)
        #expect(converted.representations[ClipboardConversion.tiff] == tiff)
        let png = try #require(converted.representations[ClipboardConversion.png])
        let source = try #require(CGImageSourceCreateWithData(png as CFData, nil))
        #expect(CGImageSourceGetType(source) as String? == "public.png")
        #expect(CGImageSourceCreateImageAtIndex(source, 0, nil)?.width == 2)

        // An item that already has an image every app reads is left alone.
        let jpeg = try image("public.jpeg")
        let withJPEG = try #require(ClipboardConversion.incoming([ClipboardItem(representations: ["public.tiff": tiff, "public.jpeg": jpeg])]).first)
        #expect(withJPEG.representations[ClipboardConversion.png] == nil)
        // Data that is not an image is not converted, and BMP is never written.
        let broken = ClipboardConversion.incoming([ClipboardItem(representations: ["com.microsoft.bmp": Data([1, 2, 3]), "public.utf8-plain-text": Data("x".utf8)])])
        #expect(broken == [ClipboardItem(text: "x")])
        #expect(ClipboardConversion.incoming([ClipboardItem(representations: ["com.microsoft.bmp": Data([1, 2, 3])])]).isEmpty)
    }

    /// A PNG made here from a TIFF is not something the remote computer added.
    @Test func aReturnedTIFFIsAnEchoWhateverImagesWentWithIt() throws {
        let tiff = try image("public.tiff"), png = try image("public.png")
        let returned = [ClipboardItem(representations: [ClipboardConversion.tiff: tiff])]
        for others in [[:], [ClipboardConversion.heic: Data([1])], [ClipboardConversion.png: png + Data([0])]] {
            let sent = ClipboardItem(representations: others.merging([ClipboardConversion.tiff: tiff]) { $1 })
            #expect(ClipboardConversion.isEcho(returned, of: [sent]))
        }
        #expect(!ClipboardConversion.isEcho(returned, of: [ClipboardItem(representations: [ClipboardConversion.tiff: png])]))
    }

    @Test func aChangedFormOrItemIsNoEcho() {
        func page(_ html: String) -> ClipboardItem {
            ClipboardItem(representations: [ClipboardConversion.utf8Text: Data("x".utf8), ClipboardConversion.html: Data(html.utf8)])
        }
        let sent = [page("<b>x</b>"), ClipboardItem(text: "second")]
        #expect(ClipboardConversion.isEcho(sent, of: sent))
        #expect(!ClipboardConversion.isEcho([page("<i>x</i>")], of: sent))
        #expect(!ClipboardConversion.isEcho([page("<b>x</b>"), ClipboardItem(text: "changed")], of: sent))
        #expect(!ClipboardConversion.isEcho([ClipboardItem(representations: ["dyn.x": Data([1])])], of: sent))
    }

    @Test func whatIsCopiedHereTravelsWithItsRichForms() throws {
        let link = try #require(URL(string: "https://example.com/a"))
        let page = try #require(ClipboardConversion.outgoing([
            "public.url": link,
            "public.html": "<a>link</a>",
            "public.rtf": Data("{\\rtf1}".utf8),
            "com.apple.uikit.attributedstring": Data([1]),
        ]))
        #expect(page.representations[ClipboardConversion.url] == Data("https://example.com/a".utf8))
        #expect(page.text == "https://example.com/a", "a link travels as text too")
        #expect(page.representations[ClipboardConversion.html] == Data("<a>link</a>".utf8))
        #expect(page.representations[ClipboardConversion.rtf] != nil)
        #expect(page.representations.count == 4)

        let png = try image("public.png")
        #expect(ClipboardConversion.outgoing(["public.png": png, "public.plain-text": "caption"]) == ClipboardItem(representations: [
            ClipboardConversion.png: png, ClipboardConversion.utf8Text: Data("caption".utf8),
        ]))
        #expect(ClipboardConversion.outgoing(["com.example.private": Data([1])]) == nil)
    }
}

/// A clipboard on which another app copies something the moment MiniBook's first write is done.
private actor CopiedOverAfterWrite: LocalPasteboard {
    private(set) var items: [ClipboardItem] = []
    private(set) var changeCount = 0
    private var hasBeenCopiedOver = false

    var isConcealed: Bool { false }

    func contains(_ type: String) -> Bool { items.contains { $0.representations[type] != nil } }

    func read() -> [ClipboardItem] { items }

    func write(_ items: [ClipboardItem], localOnly: Bool) -> Int {
        self.items = items
        changeCount += 1
        let written = changeCount
        if !hasBeenCopiedOver {
            hasBeenCopiedOver = true
            self.items = [ClipboardItem(text: "copied in another app")]
            changeCount += 1
        }
        return written
    }
}

/// A clipboard that takes a while to answer with its change count, and answers with the count it
/// had when asked.
private actor SlowToCount: LocalPasteboard {
    static let delay = Duration.milliseconds(300)
    private(set) var items: [ClipboardItem] = []
    /// How many times the change count has been asked for.
    private(set) var looks = 0
    private var count = 0

    var changeCount: Int {
        get async {
            let asked = count
            looks += 1
            try? await Task.sleep(for: Self.delay)
            return asked
        }
    }

    var isConcealed: Bool { false }

    func contains(_ type: String) -> Bool { items.contains { $0.representations[type] != nil } }

    func read() -> [ClipboardItem] { items }

    func write(_ items: [ClipboardItem], localOnly: Bool) -> Int {
        self.items = items
        count += 1
        return count
    }
}

/// A clipboard whose change count, as this app sees it, lags behind writes made elsewhere until
/// told to catch up.
private actor CatchesUpLate: LocalPasteboard {
    private(set) var items: [ClipboardItem] = []
    private(set) var changeCount = 0

    func catchUp() { changeCount += 2 }

    var isConcealed: Bool { false }

    func contains(_ type: String) -> Bool { items.contains { $0.representations[type] != nil } }

    func read() -> [ClipboardItem] { items }

    @discardableResult
    func write(_ items: [ClipboardItem], localOnly: Bool) -> Int {
        self.items = items
        changeCount += 1
        return changeCount
    }
}

/// A clipboard that, once told to, keeps MiniBook waiting at the chosen kinds of look until told
/// to answer.
private actor HoldingPasteboard: LocalPasteboard {
    enum Look: Hashable {
        /// Whether MiniBook's own write is still there.
        case stamp
        /// Whether the contents are concealed.
        case concealment
        /// The contents themselves.
        case contents
    }

    private(set) var items: [ClipboardItem] = []
    private(set) var changeCount = 0
    /// How many times the contents were read (each would be a paste prompt on iOS).
    private(set) var readCount = 0
    /// How many looks have been kept waiting.
    private(set) var heldLooks = 0
    private var holding: Set<Look> = []
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func hold(_ look: Look) { holding.insert(look) }

    func release() {
        holding.removeAll()
        for continuation in waiting { continuation.resume() }
        waiting.removeAll()
    }

    private func pass(_ look: Look) async {
        guard holding.contains(look) else { return }
        heldLooks += 1
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            waiting.append(continuation)
        }
    }

    var isConcealed: Bool {
        get async {
            await pass(.concealment)
            return false
        }
    }

    func contains(_ type: String) async -> Bool {
        await pass(.stamp)
        return items.contains { $0.representations[type] != nil }
    }

    func read() async -> [ClipboardItem] {
        readCount += 1
        await pass(.contents)
        return items
    }

    @discardableResult
    func write(_ items: [ClipboardItem], localOnly: Bool) -> Int {
        self.items = items
        changeCount += 1
        return changeCount
    }
}

/// Keeps the first conversion, and others when told to, waiting until told to finish it.
private actor HeldConversion {
    private var held: CheckedContinuation<Void, Never>?
    private var holdsTheNext = true

    var isHolding: Bool { held != nil }

    func convert(_ items: [ClipboardItem], known: [[ClipboardItem]]) async -> [ClipboardItem] {
        if holdsTheNext {
            holdsTheNext = false
            await withCheckedContinuation { held = $0 }
        }
        return ClipboardBridge.converted(items, known: known)
    }

    func holdTheNext() { holdsTheNext = true }

    func release() {
        held?.resume()
        held = nil
    }
}

/// A remote clipboard that makes these deliveries, if any, as the session opens, and takes every send.
private struct Offers: ClipboardSync {
    let deliveries: [[ClipboardItem]]

    init(_ first: [ClipboardItem], then second: [ClipboardItem] = []) {
        deliveries = [first, second].filter { !$0.isEmpty }
    }

    func remoteOffers() -> AsyncStream<RemoteClipboardOffer> {
        AsyncStream { [deliveries] continuation in
            for (index, items) in deliveries.enumerated() {
                continuation.yield(RemoteClipboardOffer(changeCount: UInt64(index + 1), typeIdentifiers: []) { items })
            }
        }
    }

    func sendToRemote(_ items: [ClipboardItem]) async throws {}
}

private struct SendFailed: Error {}

/// A remote clipboard whose first send waits for a reply; later sends succeed.
final class HeldClipboard: ClipboardSync {
    private let succeeds: Bool
    init(succeeds: Bool = false) { self.succeeds = succeeds }

    private struct State {
        var sends = 0
        var held: CheckedContinuation<Void, Never>?
    }

    private let state = Mutex(State())

    var isHoldingASend: Bool { state.withLock { $0.held != nil } }

    func remoteOffers() -> AsyncStream<RemoteClipboardOffer> {
        AsyncStream { _ in }
    }

    func sendToRemote(_ items: [ClipboardItem]) async throws {
        let isFirst = state.withLock { state in
            state.sends += 1
            return state.sends == 1
        }
        guard isFirst else { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            state.withLock { $0.held = continuation }
        }
        if !succeeds { throw SendFailed() }
    }

    func finishSend() {
        let held: CheckedContinuation<Void, Never>? = state.withLock { state in
            defer { state.held = nil }
            return state.held
        }
        held?.resume()
    }
}
