// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopSimulated
import Synchronization
import Testing
@testable import TailRemoteBackend

@Suite struct TailRemoteConnectionTests {
    private let endpoint = Endpoint(host: "desktop.example.ts.net", port: 7443)
    private var request: ConnectionRequest {
        ConnectionRequest(options: SessionOptions(displays: .virtual([.init(pointSize: .init(width: 800, height: 600), scale: 1)]),
                                                   wantsAudio: false),
                          transport: SimulatedTransport(peer: endpoint), prompts: StaticPromptHandler(username: "", password: ""))
    }

    @Test(arguments: [true, false])
    func failedNegotiationRetriesAndOnlyDeletesItsOwnMacDisplay(preexisting: Bool) async throws {
        let calls = Mutex<[String]>([])
        let backend = TailRemoteBackend { request in
            let path = try #require(request.url?.path)
            let display = #"{"id":"virtual","isVirtual":true,"width":800,"height":600,"pixelWidth":800,"pixelHeight":600}"#
            if path == "/api/status" {
                let exists = calls.withLock { $0.last == "DELETE /api/sessions/test" }
                let extra = preexisting || exists ? "," + display : ""
                return (200, Data("{\"platform\":\"macos\",\"sessions\":[],\"displays\":[{\"id\":\"main\"}\(extra)]}".utf8))
            }
            if path == "/api/offer" {
                let offer = try JSONDecoder().decode(TailRemoteHost.Offer.self, from: #require(request.httpBody))
                calls.withLock { $0.append(offer.codec) }
                return (200, Data(#"{"sessionID":"test","sdp":"invalid"}"#.utf8))
            }
            calls.withLock { $0.append("\(request.httpMethod ?? "") \(path)") }
            return (200, Data(display.utf8))
        }
        await #expect(throws: ConnectionFailure.self) { try await backend.connect(request) }
        let expected = ["H265", "H264"].flatMap { codec in
            ["POST /api/displays", codec, "DELETE /api/sessions/test"] + (preexisting ? [] : ["DELETE /api/displays/virtual"])
        }
        #expect(calls.withLock { $0 } == expected)
    }

    @Test func anotherRedialRecognizesAllEarlierAttempts() async throws {
        let attempts = Mutex(0)
        let history = TailRemoteHistory()
        history.record("first")
        let backend = TailRemoteBackend(history: history) { request in
            switch request.url?.path {
            case "/api/status":
                let id = attempts.withLock { $0 == 0 ? "first" : "partial" }
                return (200, Data("{\"platform\":\"linux\",\"displays\":[{\"id\":\"main\"}],\"sessions\":[{\"id\":\"\(id)\"}]}".utf8))
            case "/api/offer":
                attempts.withLock { $0 += 1 }
                return (200, Data(#"{"sessionID":"partial","sdp":"invalid"}"#.utf8))
            default: return (500, Data())
            }
        }
        for _ in 0..<2 {
            await #expect(throws: ConnectionFailure.self) { try await backend.connect(request) }
        }
        #expect(attempts.withLock { $0 } == 4)
    }

    @Test(arguments: [true, false])
    func abandonedDisplayIsRemovedBeforeFallbackOrCancellation(cancel: Bool) async throws {
        let calls = Mutex<[String]>([])
        let backend = TailRemoteBackend { request in
            let path = try #require(request.url?.path)
            if path == "/api/status" {
                if calls.withLock({ $0.isEmpty }) {
                    return (200, Data(#"{"platform":"macos","sessions":[],"displays":[{"id":"main"}]}"#.utf8))
                }
                return (200, Data(#"{"platform":"macos","sessions":[],"displays":[{"id":"virtual","isVirtual":true}]}"#.utf8))
            }
            calls.withLock { $0.append(path) }
            if path == "/api/offer" { return (403, Data()) }
            if path == "/api/displays/virtual" { #expect(!Task.isCancelled) }
            if cancel {
                return (200, Data(#"{"id":"virtual","isVirtual":true,"width":800,"height":600,"pixelWidth":800,"pixelHeight":600}"#.utf8))
            }
            return (200, Data(#"{"id":"virtual","isVirtual":true,"width":799,"height":600,"pixelWidth":799,"pixelHeight":600}"#.utf8))
        }
        var attempt = request
        attempt.progress = { if $0 == .negotiating && cancel { withUnsafeCurrentTask { $0?.cancel() } } }
        let result = await Task { [attempt] in try await backend.connect(attempt) }.result
        if case .success = result { Issue.record("Connected despite a rejected offer") }
        #expect(calls.withLock { $0 } == ["/api/displays", "/api/displays/virtual"] + (cancel ? [] : ["/api/offer"]))
    }
}
