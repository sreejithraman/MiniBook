// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Synchronization
import RemoteDesktopCore
import Testing
@testable import TailRemoteBackend

@Suite struct TailRemoteHostTests {
    @Test func detectionOnlyReadsStatusAndRequiresASupportedHost() async throws {
        for (body, expected) in [
            (#"{"platform":"linux","displays":[{"id":"main"}],"virtualDisplays":true}"#, true),
            (#"{"platform":"windows","displays":[{"id":"main"}]}"#, false),
            (#"{"platform":"linux","displays":[]}"#, false),
            ("<html>Not TailRemote</html>", false)
        ] {
            let host = try TailRemoteHost(endpoint: .init(host: "desk.example.ts.net", port: 7443)) { request in
                #expect(request.url?.absoluteString == "https://desk.example.ts.net:7443/api/status")
                #expect(request.httpMethod == "GET" && request.httpBody == nil)
                #expect(request.timeoutInterval <= 2)
                return (200, Data(body.utf8))
            }
            #expect((await host.availablePlatform() != nil) == expected)
        }
    }

    private let phone = SessionOptions.DisplayPreference.virtual([
        VirtualDisplayRequest(pointSize: .init(width: 804, height: 1748), scale: 1)
    ])

    private func displayHost(
        status: String = #"{"platform":"linux","virtualDisplays":true,"displays":[{"id":"secondary"},{"id":"main","primary":true}]}"#,
        code: Int = 200, reply: String = ""
    ) throws -> TailRemoteHost {
        try TailRemoteHost(endpoint: Endpoint(host: "desktop.tail123.ts.net", port: 7443)) { request in
            switch (request.httpMethod, request.url?.path) {
            case ("GET", "/api/status"):
                return (200, Data(status.utf8))
            case ("POST", "/api/displays"):
                return (code, Data(reply.utf8))
            default:
                Issue.record("Unexpected request")
                throw URLError(.badURL)
            }
        }
    }

    @Test func uncertainPhysicalIDsNeverIdentifyAnUnshownDisplay() {
        let shown = TailRemoteHost.Display(id: "virtual", isVirtual: true)
        let screen = TailRemoteHost.Display(id: UUID().uuidString, primary: true)
        #expect(TailRemoteBackend.MacDisplays(shown: shown, available: [screen, screen]) == nil)
        #expect(TailRemoteBackend.MacDisplays(shown: shown, available: [screen, .init(id: "unknown")]) == nil)
        #expect(TailRemoteBackend.MacDisplays(shown: .init(id: UUID().uuidString), available: [screen]) == nil)
        #expect(TailRemoteBackend.MacDisplays(shown: shown, available: [screen])?.physical.count == 1)
        #expect(TailRemoteBackend.MacDisplays(shown: shown, available: [screen])?.shown == nil)
    }

    @Test func aFittedMacKeepsBothPhysicalIDsEvenAtTheSameSize() async throws {
        let host = try displayHost(
            status: #"{"platform":"macos","displays":[{"id":"aaaaaaaa-0000-0000-0000-000000000001","width":804,"height":1748},{"id":"bbbbbbbb-0000-0000-0000-000000000002","width":804,"height":1748}]}"#,
            reply: #"{"id":"virtual","isVirtual":true,"width":804,"height":1748,"pixelWidth":804,"pixelHeight":1748}"#
        )
        let choice = try await host.select(phone)
        let screens = try #require(choice.macDisplays)
        #expect(choice.display.id == "virtual" && screens.shown == nil)
        #expect(screens.physical.count == 2 && screens.primary == nil)
    }

    @Test func turningFitOffSelectsThePrimaryPhysicalDisplay() async throws {
        let host = try displayHost(
            status: #"{"platform":"macos","displays":[{"id":"bbbbbbbb-0000-0000-0000-000000000002"},{"id":"virtual","isVirtual":true},{"id":"aaaaaaaa-0000-0000-0000-000000000001","primary":true}]}"#
        )
        let choice = try await host.select(.physical(.all))
        #expect(choice.display.id == "aaaaaaaa-0000-0000-0000-000000000001")
        #expect(choice.macDisplays?.primary == UUID(uuidString: choice.display.id))
        #expect(choice.macDisplays?.physical.count == 2)
    }

    @Test func macSupportsFractionalRatesAndVirtualDisplaysWithoutLinuxFlag() async throws {
        let host = try displayHost(
            status: #"{"platform":"macos","screenRecording":true,"accessibility":true,"displays":[{"id":"desk","refreshRate":59.94,"primary":true}]}"#,
            reply: #"{"id":"virtual","isVirtual":true,"width":804,"height":1748,"pixelWidth":804,"pixelHeight":1748,"refreshRate":119.88}"#
        )
        #expect(await host.availablePlatform() == .macos)
        let desktop = try await host.select(.physical(.all))
        #expect(desktop.platform == .macos && desktop.display.framesPerSecond == 60)
        let fitted = try await host.select(phone)
        #expect(fitted.display.id == "virtual" && fitted.display.framesPerSecond == 120)
    }

    @Test func macLandscapeRequestKeepsEvenVideoDimensionsAtTheMinimumHeight() {
        let request = VirtualDisplayRequest(pointSize: .init(width: 1076, height: 480), scale: 1)
        let mode = TailRemoteHost.DisplayRequest(request, platform: .macos)
        #expect(mode.width == 1344 && mode.height == 600)
        #expect(mode.matches(.init(id: "virtual", isVirtual: true, width: mode.width, height: mode.height,
                                   pixelWidth: mode.width, pixelHeight: mode.height)))
    }

    @Test func macChecksPermissionsBeforeCreatingADisplay() async throws {
        let observe = try displayHost(status: #"{"platform":"macos","screenRecording":true,"accessibility":false,"displays":[{"id":"desk"}]}"#)
        #expect(await observe.availablePlatform() == nil)
        await #expect(throws: ConnectionFailure.self) { try await observe.select(phone) }
        let target = try await observe.select(.physical(.all), control: false)
        #expect(target.display.id == "desk")
        let denied = try displayHost(status: #"{"platform":"macos","screenRecording":false,"displays":[{"id":"desk"}]}"#)
        #expect(await denied.availablePlatform() == nil)
        await #expect(throws: ConnectionFailure.self) { try await denied.select(phone, control: false) }
    }

    @Test func automaticReconnectYieldsToAnotherViewerButCanResumeItsOwnSession() async throws {
        let host = try displayHost(status: #"{"platform":"linux","displays":[{"id":"main"}],"sessions":[{"id":"other"}]}"#)
        await #expect(throws: ConnectionFailure.hostInterruption(.replaced)) {
            try await host.select(.physical(.all), intent: .retry(knownIDs: ["previous"]))
        }
        await #expect(throws: ConnectionFailure.hostInterruption(.replaced)) {
            try await host.select(.physical(.all), intent: .retry(knownIDs: []))
        }
        #expect(try await host.select(.physical(.all), intent: .retry(knownIDs: ["previous", "other"])).display.id == "main")
        #expect(try await host.select(.physical(.all)).display.id == "main")
    }

    @Test func lockedStatusStopsBeforeDisplayCreation() async throws {
        let host = try TailRemoteHost(endpoint: .init(host: "desk.example.ts.net", port: 7443)) { request in
            try #require(request.url?.path == "/api/status")
            return (200, Data(#"{"platform":"linux","displays":[{"id":"main"}],"virtualDisplays":true,"sessionLocked":true}"#.utf8))
        }
        await #expect(throws: ConnectionFailure.hostInterruption(.locked)) { try await host.select(phone) }
    }

    @Test func lockDuringOfferDoesNotReportAProtocolError() async throws {
        let host = try TailRemoteHost(endpoint: .init(host: "desk.example.ts.net", port: 7443)) { _ in
            (409, Data(#"{"code":"session-locked","error":"Locked"}"#.utf8))
        }
        do {
            _ = try await host.offer(sdp: "offer", display: .init(id: "main"), audio: false,
                                     stream: .init(quality: .adaptive, viewerFPS: 60, hostFPS: 60), hevc: true)
            Issue.record("A locked host accepted the offer")
        } catch let failure as ConnectionFailure {
            #expect(failure == .hostInterruption(.locked))
            #expect(failure.recoveryActions == [.retry])
        }
    }

    @Test(arguments: [400, 409, 422, 500])
    func unavailableDisplayKeepsTheDesktop(code: Int) async throws {
        let host = try displayHost(code: code)
        #expect(try await host.select(phone).display.id == "main")
    }

    @Test func fittedDisplayUsesTheRequestedVirtualOutput() async throws {
        let host = try displayHost(reply: #"{"id":"TAILREMOTE","isVirtual":true,"width":804,"height":1748,"pixelWidth":804,"pixelHeight":1748}"#)
        let display = try await host.select(phone).display
        #expect(display.id == "TAILREMOTE")
    }

    @Test(arguments: [
        #"{"id":"main","isVirtual":false,"width":804,"height":1748,"pixelWidth":804,"pixelHeight":1748}"#,
        #"{"id":"TAILREMOTE","isVirtual":true,"width":960,"height":540,"pixelWidth":1920,"pixelHeight":1080}"#
    ])
    func wrongDisplayFallsBackToPrimary(reply: String) async throws {
        let host = try displayHost(reply: reply)
        let display = try await host.select(phone).display
        #expect(display.id == "main")
    }

    @Test func validHiDPIAndEvenPixelRoundingKeepTheVirtualDisplay() async throws {
        let hidpi = try displayHost(reply: #"{"id":"retina","isVirtual":true,"width":1312,"height":604,"pixelWidth":2624,"pixelHeight":1208}"#)
        let wide = VirtualDisplayRequest(pointSize: .init(width: 1312, height: 604), scale: 2)
        let landscape = try await hidpi.select(.virtual([wide])).display
        #expect(landscape.id == "retina")

        let rounded = try displayHost(reply: #"{"id":"even","isVirtual":true,"width":804,"height":1748,"pixelWidth":804,"pixelHeight":1748}"#)
        let odd = VirtualDisplayRequest(pointSize: .init(width: 805, height: 1749), scale: 1)
        let portrait = try await rounded.select(.virtual([odd])).display
        #expect(portrait.id == "even")
    }

    @Test func resizeRebindsTheSameSessionToItsVirtualDisplay() async throws {
        let routes = Mutex<[String]>([])
        let host = try TailRemoteHost(endpoint: .init(host: "desktop.tail123.ts.net", port: 7443)) { request in
            routes.withLock { $0.append(request.url?.path ?? "") }
            #expect(request.httpMethod == "POST")
            let body = try #require(request.httpBody)
            switch request.url?.path {
            case "/api/displays/TAILREMOTE/mode":
                let mode = try JSONDecoder().decode(TailRemoteHost.DisplayRequest.self, from: body)
                #expect(mode.width == 1312 && mode.height == 604 && mode.hiDPI)
                return (200, Data(#"{"id":"TAILREMOTE","isVirtual":true,"width":1312,"height":604,"pixelWidth":2624,"pixelHeight":1208}"#.utf8))
            case "/api/sessions/test/display":
                let selection = try JSONDecoder().decode([String: String].self, from: body)
                #expect(selection["displayId"] == "TAILREMOTE")
                return (200, Data("{}".utf8))
            default:
                Issue.record("Unexpected resize request")
                throw URLError(.badURL)
            }
        }
        let target = VirtualDisplayRequest(pointSize: .init(width: 1312, height: 604), scale: 2)
        try await host.resize(target, displayID: "TAILREMOTE", sessionID: "test")
        let paths = routes.withLock { $0 }
        #expect(paths == ["/api/displays/TAILREMOTE/mode", "/api/sessions/test/display"])
    }

    @Test func rejectedResizeDoesNotSwitchDisplays() async throws {
        let host = try TailRemoteHost(endpoint: .init(host: "desktop.tail123.ts.net", port: 7443)) { request in
            #expect(request.url?.path == "/api/displays/TAILREMOTE/mode")
            return (200, Data(#"{"id":"main","primary":true}"#.utf8))
        }
        let target = VirtualDisplayRequest(pointSize: .init(width: 800, height: 600))
        await #expect(throws: (any Error).self) {
            try await host.resize(target, displayID: "TAILREMOTE", sessionID: "test")
        }
    }

    @Test func stockHyprlandFailureUsesPrimary() async throws {
        let host = try displayHost(code: 500, reply: #"{"error":"Could not create headless virtual display."}"#)
        let display = try await host.select(phone).display
        #expect(display.id == "main")
    }

    @Test func unsupportedFitSkipsCreationAndIgnoresVirtualOutputs() async throws {
        let host = try displayHost(status: #"{"platform":"linux","virtualDisplays":false,"displays":[{"id":"existing","isVirtual":true,"primary":true},{"id":"desk"}]}"#, code: 403)
        let display = try await host.select(phone).display
        #expect(display.id == "desk")
    }

    @Test func noPhysicalDisplayStopsTheConnection() async throws {
        let host = try displayHost(status: #"{"platform":"linux","displays":[{"id":"existing","isVirtual":true}]}"#)
        await #expect(throws: ConnectionFailure.self) { try await host.select(phone) }
    }

    @Test(arguments: [401, 403, 502])
    func accessAndGatewayErrorsDoNotSwitchDisplays(code: Int) async throws {
        let host = try displayHost(code: code)
        await #expect(throws: ConnectionFailure.self) { try await host.select(phone) }
    }

    @Test func fittedDisplayPreservesPhoneAspectWithinHostLimits() {
        let request = VirtualDisplayRequest(pointSize: .init(width: 390, height: 585))
        let target = TailRemoteHost.DisplayRequest(request)
        #expect(target.width == 640)
        #expect(target.height == 960)
        #expect(target.hiDPI)
    }

    @Test(arguments: ["linux", "macos"])
    func physicalSelectionAndOffer(platform: String) async throws {
        let origin = "https://desktop.tail123.ts.net:7443"
        let host = try TailRemoteHost(endpoint: Endpoint(host: "desktop.tail123.ts.net", port: 7443)) { request in
            #expect(request.value(forHTTPHeaderField: "Origin") == origin)
            switch (request.httpMethod, request.url?.path) {
            case ("GET", "/api/status"):
                let status = #"""
                {"platform":"\#(platform)","virtualDisplays":true,"displays":[
                    {"id":"virtual","primary":true,"isVirtual":true},
                    {"id":"a"},{"id":"b","primary":true,"isVirtual":false}
                ]}
                """#
                return (200, Data(status.utf8))
            case ("POST", "/api/offer"):
                let offer = try JSONDecoder().decode(TailRemoteHost.Offer.self, from: #require(request.httpBody))
                #expect(offer.displayID == "b")
                #expect(offer.audio)
                #expect(offer.codec == "H264")
                #expect(offer.sdp == "offer")
                return (200, Data(#"{"sessionID":"demo","sdp":"answer"}"#.utf8))
            default:
                Issue.record("Unexpected request")
                throw URLError(.badURL)
            }
        }
        let display = try await host.select(.physical(.all)).display
        let answer = try await host.offer(sdp: "offer", display: display, audio: true,
                                          stream: .init(quality: .adaptive, viewerFPS: 60, hostFPS: 60), hevc: false)
        #expect(answer.sessionID == "demo")
    }
}
