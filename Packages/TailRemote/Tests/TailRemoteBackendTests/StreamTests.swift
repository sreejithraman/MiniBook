// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import Testing
@testable import TailRemoteBackend

@Suite struct StreamTests {
    @Test func adaptiveHonorsBothScreens() {
        for (viewer, host, fps) in [(120, 144, 120), (120, 90, 90), (60, 120, 60), (120, 60, 60), (60, 30, 30)] {
            let stream = TailRemoteStream(quality: .adaptive, viewerFPS: viewer, hostFPS: host)
            #expect(stream.fps == fps)
            #expect(stream.maxBitrateMbps == nil)
        }
    }

    @Test func saverLimitsTheOfferAndCanBeTurnedOff() async throws {
        let host = try TailRemoteHost(endpoint: .init(host: "desk.example.ts.net", port: 7443)) { request in
            let data = try #require(request.httpBody)
            switch request.url?.path {
            case "/api/offer":
                let offer = try JSONDecoder().decode(TailRemoteHost.Offer.self, from: data)
                #expect(offer.fps == 30)
                #expect(offer.maxBitrateMbps == 3)
                #expect(offer.codec == "H265")
                return (200, Data(#"{"sessionID":"test","sdp":"answer"}"#.utf8))
            case "/api/sessions/test/stream":
                let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
                #expect(body["fps"] as? Int == 120)
                #expect(body["updateBitrate"] as? Bool == true)
                #expect(body["maxBitrateMbps"] == nil || body["maxBitrateMbps"] is NSNull)
                return (200, Data())
            default:
                Issue.record("Unexpected stream request")
                throw URLError(.badURL)
            }
        }
        _ = try await host.offer(sdp: "offer", display: .init(id: "desk"), audio: false,
                                 stream: .init(quality: .dataSaver, viewerFPS: 120, hostFPS: 120), hevc: true)
        try await host.updateStream(.init(quality: .adaptive, viewerFPS: 120, hostFPS: 120), sessionID: "test")
    }
}
