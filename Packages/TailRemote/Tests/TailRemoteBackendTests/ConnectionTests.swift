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

    @Test func aRedialCleansUpTheDisplayLeftByALostConnection() async throws {
        let deletes = Mutex(0)
        let exists = Mutex(false)
        let history = TailRemoteHistory()
        let backend = TailRemoteBackend(history: history) { request in
            let display = #"{"id":"virtual","isVirtual":true,"width":800,"height":600,"pixelWidth":800,"pixelHeight":600}"#
            switch request.url?.path {
            case "/api/status":
                let extra = exists.withLock { $0 } ? "," + display : ""
                return (200, Data(#"{"platform":"macos","sessions":[],"displays":[{"id":"main"}\#(extra)]}"#.utf8))
            case "/api/displays":
                exists.withLock { $0 = true }
                return (200, Data(display.utf8))
            case "/api/displays/virtual":
                if deletes.withLock({ $0 += 1; return $0 }) == 1 { throw URLError(.networkConnectionLost) }
                exists.withLock { $0 = false }
                return (200, Data())
            default: throw URLError(.networkConnectionLost)
            }
        }
        await #expect(throws: ConnectionFailure.self) { try await backend.connect(request) }
        #expect(exists.withLock { $0 })
        await #expect(throws: ConnectionFailure.self) { try await backend.connect(request) }
        #expect(deletes.withLock { $0 } == 2)
        #expect(!exists.withLock { $0 })
    }

    @Test func manualReconnectCanTakeOverButStillRemovesItsOwnDisplay() async throws {
        let history = TailRemoteHistory()
        history.record("old")
        let calls = Mutex<[String]>([])
        let backend = TailRemoteBackend(history: history) { request in
            let display = #"{"id":"virtual","isVirtual":true,"width":800,"height":600,"pixelWidth":800,"pixelHeight":600}"#
            let path = try #require(request.url?.path)
            if path == "/api/status" {
                let count = calls.withLock { $0.count }
                let extra = count == 0 ? "" : "," + display
                let sessions = count == 3 ? #"{"id":"other"}"# : ""
                return (200, Data(#"{"platform":"macos","sessions":[\#(sessions)],"displays":[{"id":"main"}\#(extra)]}"#.utf8))
            }
            let count = calls.withLock { $0.append(path); return $0.count }
            if path == "/api/offer" || count == 3 { throw URLError(.networkConnectionLost) }
            return (200, Data(display.utf8))
        }
        await #expect(throws: ConnectionFailure.self) { try await backend.connect(request) }
        await #expect(throws: ConnectionFailure.hostInterruption(.replaced)) { try await backend.connect(request) }
        let manual = backend.reopening()
        await #expect(throws: ConnectionFailure.self) { try await manual.connect(request) }
        #expect(calls.withLock { $0 } == Array(repeating: ["/api/displays", "/api/offer", "/api/displays/virtual"], count: 2).flatMap { $0 })
    }

    @Test(arguments: [true, false])
    func cleanupCannotDeleteTheDisplayUnderARedial(deleteStarted: Bool) async throws {
        let history = TailRemoteHistory()
        let entered = AsyncStream.makeStream(of: Void.self)
        let resume = AsyncStream.makeStream(of: Void.self)
        let state = Mutex((exists: false, checks: 0, deletes: 0))
        let host = try TailRemoteHost(endpoint: endpoint) { request in
            let display = #"{"id":"virtual","isVirtual":true,"width":800,"height":600,"pixelWidth":800,"pixelHeight":600}"#
            switch request.url?.path {
            case "/api/status":
                let count = state.withLock { $0.checks += 1; return $0.checks }
                if count == 2 && !deleteStarted {
                    entered.continuation.finish()
                    for await _ in resume.stream {}
                }
                let extra = state.withLock { $0.exists } ? "," + display : ""
                return (200, Data(#"{"platform":"macos","sessions":[],"displays":[{"id":"main"}\#(extra)]}"#.utf8))
            case "/api/displays":
                state.withLock { $0.exists = true }
                return (200, Data(display.utf8))
            default:
                if deleteStarted && state.withLock({ $0.deletes == 0 }) {
                    entered.continuation.finish()
                    for await _ in resume.stream {}
                }
                state.withLock { $0.exists = false; $0.deletes += 1 }
                return (200, Data())
            }
        }
        let preference = request.options.displays
        let first = try await host.select(preference, history: history)
        let lease = try #require(first.createdDisplay)
        let cleanup = Task { await host.removeCreatedDisplay(lease, history: history) }
        for await _ in entered.stream {}
        let redial = Task { try await host.select(preference, history: history) }
        if deleteStarted {
            try await Task.sleep(for: .milliseconds(100))
            #expect(state.withLock { $0.checks } == 2)
        } else {
            _ = try await redial.value
        }
        resume.continuation.finish()
        await cleanup.value
        let second = try await redial.value
        #expect(state.withLock { $0.exists })
        #expect(state.withLock { $0.deletes } == (deleteStarted ? 1 : 0))
        let inherited = try #require(second.createdDisplay)
        await host.removeCreatedDisplay(inherited, history: history)
        #expect(!state.withLock { $0.exists })
    }

    @Test func aStalledDeletionCannotHoldOrRaceTheNextAttempt() async throws {
        let ownership = MacDisplayOwnership()
        let origin = try #require(TailRemoteBackend.origin(for: endpoint))
        let claim = try #require(await ownership.record("virtual", on: origin))
        let entered = AsyncStream.makeStream(of: Void.self)
        let resume = AsyncStream.makeStream(of: Void.self)
        let cleanup = Task {
            await ownership.remove(claim) {
                entered.continuation.finish()
                for await _ in resume.stream {}
                return true
            }
        }
        for await _ in entered.stream {}
        let start = ContinuousClock.now
        await #expect(throws: URLError(.timedOut)) { try await ownership.take(on: origin) }
        resume.continuation.finish()
        await cleanup.value
        #expect(start.duration(to: .now) < .seconds(5))
        #expect(try await ownership.take(on: origin) == nil)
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
