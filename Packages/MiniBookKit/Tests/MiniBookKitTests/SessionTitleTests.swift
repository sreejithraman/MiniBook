// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopInteraction
import RemoteDesktopSimulated
import Testing
@testable import MiniBookKit

@MainActor
@Suite struct SessionTitleTests {
    private let monitor = ExternalScreen(size: ViewSize(width: 1920, height: 1080), scale: 1)

    @Test func theTitleHasFilesAndTheConnectionEvenWhenIdle() async throws {
        let model = try await Fixture().connectedModel()
        #expect(model.titleActions(isCompactHeight: false) == [.connection, .files])
        #expect(!model.offersDisplays)
        model.setFullScreen(true)
        #expect(model.hidesTitleBar(isCompactHeight: false))
        #expect(model.titleActions(isCompactHeight: false).isEmpty)
        #expect(model.availableTitleActions == [.connection, .files], "More has them instead")
        model.setFullScreen(false)
        model.setDeckDocked(true)
        #expect(model.hidesTitleBar(isCompactHeight: false), "folded like a laptop")
        model.setDeckDocked(false)
        model.setInputPanel(.trackpad)
        #expect(model.hidesTitleBar(isCompactHeight: true) && !model.hidesTitleBar(isCompactHeight: false))
        model.disconnect()
    }

    @Test func displaysAreOfferedForAnotherDisplayOrAMonitor() async throws {
        let one = try await Fixture().connectedModel()
        one.externalScreenChanged(monitor)
        #expect(one.offersDisplays && one.titleActions(isCompactHeight: false).contains(.displays))
        one.externalScreenDisconnected()
        #expect(!one.offersDisplays)
        one.disconnect()

        var scenario = fastScenario()
        scenario.displays = SimulationScenario.twoDisplays.displays
        let two = try await Fixture([scenario]).connectedModel()
        #expect(two.offersDisplays)
        let other = try #require(two.layout.displays.last)
        #expect(two.number(of: two.selectedDisplay?.id) == 1 && two.number(of: other.id) == 2)
        two.selectDisplay(other.id)
        #expect(two.selectedDisplay?.id == other.id && two.uiState.zoomMode == .fit)
        two.disconnect()
        #expect(!two.offersDisplays)
    }

    /// Displays is no stand-in for View, which also has zoom.
    @Test func onlyTheConnectionAndFilesReplaceACommand() {
        #expect(SessionTitleAction.allCases.map(\.command) == [nil, .connection, .files])
        #expect(SessionTitleAction.allCases.map(\.identifier) == ["title-displays", "title-connection", "title-files"])
    }

    @Test(arguments: [false, true], [false, true])
    func theTitleWaitsForANewPictureAndKeepsTheWarning(encrypted: Bool, sendsFrames: Bool) async throws {
        var first = fastScenario()
        first.encryptsSession = encrypted
        var next = first
        next.sendsFrames = sendsFrames
        let fixture = try Fixture([first, next])
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        try await waitUntil { model.hasFirstFrame }
        #expect(model.titleStatus == (encrypted ? "Connected" : "Not Secure"))
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { fixture.backend.attempts == 2 && model.phase == .connected && (!sendsFrames || model.hasFirstFrame) }
        #expect(model.isRecovering == !sendsFrames)
        let status = sendsFrames ? "Connected" : "Reconnecting…"
        #expect(model.spokenStatus == status)
        #expect(model.titleStatus == (encrypted ? status : "Not Secure"))
    }

    @Test func soundSaysWhyThereIsNoneApartFromMuted() async throws {
        var scenario = fastScenario()
        scenario.playsTone = true
        let model = try await Fixture([scenario]).connectedModel()
        model.setAudioMuted(true)
        #expect(model.sound == .muted)
        model.setAudioMuted(false)
        #expect(model.sound == .on)
        model.disconnect()

        scenario.playsTone = false
        let silent = try await Fixture([scenario]).connectedModel()
        #expect({ if case .unavailable = silent.sound { true } else { false } }())
        silent.disconnect()
    }

    /// The simulated VNC scenario has the simulated back end's identifier, so this needs the real ones.
    @Test func theProtocolIsNamedAfterTheBackEnd() async throws {
        let model = try await Fixture().connectedModel()
        var info = try #require(model.info)
        model.disconnect()
        info.backendID = BackendID.tailRemote
        #expect(SessionModel.protocolName(of: info) == "TailRemote")
        info.desktopEnvironment = .hyprland
        #expect(SessionModel.protocolName(of: info) == "TailRemote")
        info.desktopEnvironment = nil
        info.backendID = BackendID.vnc
        #expect(SessionModel.protocolName(of: info) == "VNC")
        info.backendID = BackendID.appleScreenSharing
        #expect(SessionModel.protocolName(of: info) == "Screen Sharing")
        info.desktopEnvironment = .hyprland
        info.isTunnelled = false
        #expect(SessionModel.protocolName(of: info) == "WayShare")
        info.backendID = BackendID.vnc
        info.isTunnelled = true
        #expect(SessionModel.protocolName(of: info) == "VNC")
    }

    @Test func readingsThatAreMissingAreLeftOut() {
        let locale = Locale(identifier: "en_US")
        let all = SessionStatistics(framesPerSecond: 59.4, bitrate: 12_800_000, packetLoss: 0.001, videoCodec: "HEVC")
        #expect(StreamReading.readings(of: all, locale: locale).map(\.value) == ["59 fps", "12.8 Mbps", "0.1%", "HEVC"])
        let some = SessionStatistics(framesPerSecond: 30, bitrate: 1_500_000)
        #expect(StreamReading.readings(of: some, locale: locale).map(\.id) == [.frameRate, .bitrate])
        #expect(StreamReading.readings(of: SessionStatistics()).isEmpty)
    }
}
