// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopInteraction
import RemoteDesktopSimulated
import Synchronization
import Testing
@testable import MiniBookKit

/// Zooming to a Mac's front window, with a scripted Mac that answers over a scripted SSH connection.
/// One at a time: each session draws the Mac's displays in full.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(5))) struct WindowZoomSessionTests {
    /// What the Mac answers with, and the commands it was asked since the page was closed.
    private final class Server: Sendable {
        let mac: ScriptedMac
        let asked = Mutex<[String]>([])
        /// Answers in place of the Mac's own, where it is not `nil`.
        let answer = Mutex<(@Sendable (String) async throws -> Data?)?>(nil)

        init(_ mac: ScriptedMac.Mac) { self.mac = ScriptedMac(mac) }

        func run(_ command: String) async throws -> Data {
            asked.withLock { $0.append(command) }
            if let answer = answer.withLock({ $0 }), let data = try await answer(command) { return data }
            return mac.run(command)
        }
        func answers(_ body: (@Sendable (String) async throws -> Data?)?) { answer.withLock { $0 = body } }
        var count: Int { asked.withLock { $0.count } }
    }

    private struct Session {
        let model: SessionModel, server: Server, connector: ScriptedSSHConnector, fixture: Fixture
        @MainActor var viewport: ViewportModel { model.uiState.viewport }
    }

    private nonisolated static func isMap(_ command: String) -> Bool { command.contains("CGWindowListCopyWindowInfo") }

    /// A session that shows the Mac's own displays and is signed in for its apps, whose page is closed again.
    private func session(_ mac: ScriptedMac.Mac = .twoDisplays, matching: Bool = true) async throws -> Session {
        var scenario = fastScenario()
        scenario.fileTransferCanBrowse = false
        scenario.frameRate = 5
        if matching {
            scenario.displays = mac.displays.map { .init(name: $0.name, pixelSize: PixelSize(width: Int($0.frame.width), height: Int($0.frame.height)), scale: 1) }
        }
        var fixture = try Fixture([scenario])
        fixture.repository.setKind(.macStudio, id: fixture.computer.id)
        let server = Server(mac)
        var ssh = ScriptedSSHConnector.Server()
        ssh.shell = { try await server.run($0) }
        let connector = ScriptedSSHConnector(ssh)
        fixture.ssh = SSHServices(connector: connector, hostKeys: InMemoryKnownHostsStore(), keys: SSHKeyStore(secrets: fixture.secrets))
        let model = try await fixture.connectedModel()
        model.setDeckPage(.apps)
        #expect(model.windowZoomState == .unsupported, "not signed in")
        model.setShowsWindows(true)
        try await waitUntil { model.prompts.pending != nil }
        model.prompts.reply(.trustHostKey(remember: true))
        try await waitUntil { model.macDesk.state != nil && !model.isOpeningWindows }
        // As the page does while it shows. It leaves its map behind.
        model.macDesk.beginWatching()
        try await waitUntil { model.macDesk.map != nil }
        model.macDesk.endWatching()
        model.setDeckPage(.trackpad)
        return Session(model: model, server: server, connector: connector, fixture: fixture)
    }

    private func isInSight(_ window: ViewRect, _ viewport: ViewportModel) -> Bool {
        let from = viewport.viewPoint(for: PixelPoint(x: window.minX, y: window.minY)), to = viewport.viewPoint(for: PixelPoint(x: window.maxX, y: window.maxY))
        return from.x >= -0.01 && from.y >= -0.01 && to.x <= viewport.viewSize.width + 0.01 && to.y <= viewport.viewSize.height + 0.01
    }

    /// Safari's, on the built-in display.
    private let safari = ViewRect(x: 60, y: 70, width: 980, height: 760)

    @Test func itWorksWithTheAppsClosedAndOpensNoConnection() async throws {
        let it = try await session()
        defer { it.model.disconnect() }
        let logins = it.connector.logins.count
        #expect(it.model.frontApp == nil && it.model.windowZoomState == .unknown)
        await it.model.checkWindowZoom()
        #expect(it.model.windowZoomState == .available)
        #expect(await it.model.zoom(to: .whole) == .zoomed)
        #expect(it.model.uiState.zoomMode == .free && it.viewport.scale > it.viewport.fitScale && isInSight(safari, it.viewport))
        let whole = it.viewport.scale
        #expect(await it.model.zoom(to: .width) == .zoomed)
        #expect(it.viewport.scale > whole)
        #expect(it.connector.logins.count == logins)
        // Nothing goes on asking, and the page's own state is as it was.
        let asked = it.server.count
        try await Task.sleep(for: .milliseconds(300))
        #expect(it.server.count == asked && it.model.frontApp == nil)
    }

    /// The scripted Mac's own tall window, in front: all of it for one, and only its width for the other.
    @Test func aTallWindowIsWholeOrAsWideAsItGoes() async throws {
        let it = try await session()
        defer { it.model.disconnect() }
        let place = try #require(ScriptedMac.Mac.twoDisplays.displays[0].spaces.first { $0.id == 3 })
        let window = try #require(place.windows.first { $0.frame.3 > $0.frame.2 })
        let tall = ViewRect(x: window.frame.0, y: window.frame.1, width: window.frame.2, height: window.frame.3)
        it.server.mac.change { mac in
            mac.displays[0].current = place.id
            mac.displays[0].spaces[2].windows.removeAll { $0.id == window.id }
            mac.displays[0].spaces[2].windows.insert(window, at: 0)
            mac.front = window.app
        }
        #expect(it.model.deckPage == .trackpad && it.model.frontApp == nil, "the apps are closed")
        func corners() -> (left: Double, top: Double, right: Double, bottom: Double) {
            let from = it.viewport.viewPoint(for: PixelPoint(x: tall.minX, y: tall.minY)), to = it.viewport.viewPoint(for: PixelPoint(x: tall.maxX, y: tall.maxY))
            return (from.x, from.y, to.x, to.y)
        }
        let room = it.viewport.availableRect
        #expect(await it.model.zoom(to: .whole) == .zoomed)
        let whole = it.viewport.scale, inside = corners()
        #expect(abs(whole - (room.height - 16) / tall.height) < 0.0001)
        #expect(inside.left >= room.minX && inside.right <= room.maxX && inside.top >= room.minY && inside.bottom <= room.maxY)
        #expect(await it.model.zoom(to: .width) == .zoomed)
        let width = it.viewport.scale, wide = corners()
        #expect(abs(width - (room.width - 16) / tall.width) < 0.0001 && width > whole * 1.5)
        #expect(wide.left >= room.minX && wide.right <= room.maxX)
        // Taller than the view by design, and no gap above or below it.
        #expect(wide.top <= room.minY + 8.01 && wide.bottom >= room.maxY - 8.01)
        print("WINDOW-ZOOM window \(tall) room \(room) whole \(whole) \(inside) width \(width) \(wide)")
    }

    /// The map that the page left behind is not what is gone by.
    @Test func theWindowsPlaceIsTheOneItHasWhenChosen() async throws {
        let it = try await session()
        defer { it.model.disconnect() }
        await it.model.checkWindowZoom()
        #expect(it.model.windowZoomState == .available)
        it.server.mac.change { $0.displays[0].spaces[0].windows[0].frame = (900, 500, 400, 300) }
        #expect(await it.model.zoom(to: .whole) == .zoomed)
        #expect(isInSight(ViewRect(x: 900, y: 500, width: 400, height: 300), it.viewport) && !isInSight(safari, it.viewport))
    }

    enum Silence: CaseIterable { case broken, refused, silent, moving, noWindow, otherAppOnTop, otherDisplay, ambiguous }

    /// Neither an earlier map nor an earlier yes counts once the Mac does not say clearly.
    @Test(arguments: Silence.allCases) func withoutAClearAnswerNothingMoves(why: Silence) async throws {
        let it = try await session()
        defer { it.model.disconnect() }
        await it.model.checkWindowZoom()
        #expect(it.model.windowZoomState == .available && it.model.macDesk.map != nil)
        switch why {
        case .broken: it.server.answers { Self.isMap($0) ? Data("{".utf8) : nil }
        case .refused: it.server.answers { if Self.isMap($0) { throw TransportError.unreachable(detail: "") } else { nil } }
        case .silent: it.server.answers { if Self.isMap($0) { try await Task.sleep(for: .seconds(60)) }; return nil }
        case .moving: it.server.mac.change { $0.isInMissionControl = true }
        case .noWindow: it.server.mac.change { $0.front = "com.apple.Music" }
        case .otherAppOnTop: it.server.mac.change { $0.displays[0].spaces[0].windows.swapAt(0, 1) }
        case .otherDisplay: it.server.mac.change { $0.front = "com.apple.dt.Xcode" }
        case .ambiguous: it.server.mac.change { $0.displays[1].spaces[0].windows[0].app = "com.apple.Safari" }
        }
        let before = it.viewport, began = ProcessInfo.processInfo.systemUptime
        #expect(await it.model.zoom(to: .whole) == .unavailable)
        #expect(it.viewport == before && it.model.windowZoomState == .unavailable)
        await it.model.checkWindowZoom()
        #expect(it.model.windowZoomState == .unavailable)
        // Three seconds for each. Also on a very busy machine it ends long before the silent Mac would answer.
        #expect(ProcessInfo.processInfo.systemUptime - began < 50)
        // It comes back with the next clear answer.
        it.server.answers(nil)
        it.server.mac.change { $0 = .twoDisplays }
        await it.model.checkWindowZoom()
        #expect(it.model.windowZoomState == .available)
    }

    @Test func aPictureThatIsNoneOfTheMacsDisplaysHasNoWindow() async throws {
        let it = try await session(matching: false)
        defer { it.model.disconnect() }
        await it.model.checkWindowZoom()
        #expect(it.model.windowZoomState == .unavailable)
        #expect(await it.model.zoom(to: .whole) == .unavailable)
    }

    enum Change: CaseIterable { case input, viewport, display, connection, another, cancelled }

    @Test(arguments: Change.allCases) func whatHappensMeanwhileEndsIt(change: Change) async throws {
        let it = try await session()
        defer { it.model.disconnect() }
        let model = it.model
        let isHeld = Mutex(true)
        it.server.answers { command in
            while Self.isMap(command), isHeld.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }
            return nil
        }
        let asked = it.server.count
        let zooming = Task { await model.zoom(to: .whole) }
        // The apps, and then the windows.
        try await waitUntil { it.server.count >= asked + 2 }
        var other: Task<WindowZoomResult, Never>?
        switch change {
        case .input: model.keyDown(.a)
        case .viewport: model.setZoomMode(.actualSize)
        case .display: model.selectDisplay(model.layout.displays[1].id)
        case .connection: model.macDesk.connect(nil)
        case .another: other = Task { await model.zoom(to: .width) }
        case .cancelled: zooming.cancel()
        }
        if change == .another { try await waitUntil { it.server.count >= asked + 3 } }
        let before = it.viewport
        isHeld.withLock { $0 = false }
        #expect(await zooming.value == .overtaken)
        if let other { #expect(await other.value == .zoomed) } else { #expect(it.viewport == before) }
    }

    /// The Mac's page asks too, at the same time. Neither ends the other's looks or its count of who watches.
    @Test func itGetsAlongWithTheOpenPage() async throws {
        let it = try await session()
        defer { it.model.disconnect() }
        let desk = it.model.macDesk
        desk.beginWatching()
        try await waitUntil { desk.state?.frontApp != nil }
        it.server.mac.change { $0.displays[0].spaces[0].windows[0].frame = (900, 500, 400, 300) }
        async let first = it.model.zoom(to: .whole)
        #expect(await first == .zoomed)
        #expect(isInSight(ViewRect(x: 900, y: 500, width: 400, height: 300), it.viewport))
        #expect(desk.state?.frontApp != nil)
        desk.endWatching()
        try await waitUntil { desk.state?.frontApp == nil }
        let asked = it.server.count
        try await Task.sleep(for: .milliseconds(300))
        #expect(it.server.count <= asked + 1)
    }

    /// One that is closed before the answer leaves no yes or no behind.
    @Test func aLookThatIsCancelledSaysNothing() async throws {
        let it = try await session()
        defer { it.model.disconnect() }
        let model = it.model
        it.server.answers { if Self.isMap($0) { try await Task.sleep(for: .seconds(60)) }; return nil }
        let looking = Task { await model.checkWindowZoom() }
        try await waitUntil { model.windowZoomState == .checking }
        looking.cancel()
        await looking.value
        #expect(model.windowZoomState == .unknown)
    }

    @Test func aYesDoesNotOutlastItsDisplayOrConnection() async throws {
        let it = try await session()
        defer { it.model.disconnect() }
        await it.model.checkWindowZoom()
        #expect(it.model.windowZoomState == .available)
        it.model.selectDisplay(it.model.layout.displays[1].id)
        #expect(it.model.windowZoomState == .unknown)
        await it.model.checkWindowZoom()
        #expect(it.model.windowZoomState == .unavailable, "Safari is on the other display")
        it.server.mac.change { $0.front = "com.apple.dt.Xcode" }
        #expect(await it.model.zoom(to: .whole) == .zoomed)
        it.model.setShowsWindows(false)
        try await waitUntil { it.model.windowZoomState == .unsupported }
        #expect(await it.model.zoom(to: .whole) == .unavailable)
    }
}
