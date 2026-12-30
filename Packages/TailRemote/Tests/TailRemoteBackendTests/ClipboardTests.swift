// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import Testing
@testable import TailRemoteBackend

@Suite struct TailRemoteClipboardTests {
    @Test(.timeLimit(.minutes(1))) func textOffersAndLazyFetch() async throws {
        let host = try TailRemoteHost(endpoint: .init(host: "desk.example.ts.net", port: 7443)) { request in
            #expect(request.url?.path == "/api/clipboard")
            #expect(request.httpMethod == "GET")
            return (200, Data(#"{"text":"larger copy"}"#.utf8))
        }
        let clipboard = TailRemoteClipboard(host: host)
        var offers = clipboard.remoteOffers().makeAsyncIterator()
        clipboard.receive(Data([0x12, 0, 10, 0, 0, 0, 1]))
        clipboard.receive(Data([0x12, 0, 3, 0, 0, 0]) + Data("✓".utf8))
        let first = try #require(await offers.next())
        #expect(first.changeCount == 1)
        #expect(try await first.load() == [ClipboardItem(text: "✓")])
        clipboard.receive(Data([0x12, 1, 0, 0, 0, 0]))
        let second = try #require(await offers.next())
        #expect(try await second.load() == [ClipboardItem(text: "larger copy")])
        clipboard.finish()
        #expect(await offers.next() == nil)
        await #expect(throws: CancellationError.self) { try await clipboard.sendToRemote([ClipboardItem(text: "late")]) }
    }

    @Test func writeText() async throws {
        let host = try TailRemoteHost(endpoint: .init(host: "desk.example.ts.net", port: 7443)) { request in
            #expect(request.url?.path == "/api/clipboard")
            #expect(request.httpMethod == "POST")
            let data = try #require(request.httpBody)
            #expect(try JSONDecoder().decode([String: String].self, from: data) == ["text": "hello 🌍"])
            return (200, Data())
        }
        let clipboard = TailRemoteClipboard(host: host)
        try await clipboard.sendToRemote([ClipboardItem(text: "hello 🌍")])
        await #expect(throws: (any Error).self) {
            try await clipboard.sendToRemote([ClipboardItem(representations: ["public.png": Data()])])
        }
    }
}
