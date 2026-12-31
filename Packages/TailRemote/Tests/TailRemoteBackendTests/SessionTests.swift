// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

import AVFoundation
import Foundation
import RemoteDesktopCore
import RemoteDesktopDecode
import Testing
@preconcurrency import WebRTC
@testable import TailRemoteBackend

@Suite struct TailRemoteSessionTests {
    @Test(arguments: [1, 2])
    func macDisplayReportsTheScaleOfTheDeliveredPicture(scale: Int) async throws {
        let host = try TailRemoteHost(endpoint: .init(host: "desk.example.ts.net", port: 7443)) { _ in (200, Data()) }
        let session = try TailRemoteSession(host: host, platform: .macos, audio: false, control: false)
        session.bind(sessionID: "test", display: .init(id: "virtual", isVirtual: true, width: 64, height: 48,
                                                      pixelWidth: 128, pixelHeight: 96), viewerFPS: 60)
        try session.render(width: 64 * scale, height: 48 * scale)
        #expect(session.layout.displays.first?.scale == Double(scale))
        await session.disconnect()
    }

    @Test(arguments: [true, false])
    func onlyTheMacReportsPhysicalRetinaScale(mac: Bool) async throws {
        let host = try TailRemoteHost(endpoint: .init(host: "desk.example.ts.net", port: 7443)) { _ in (200, Data()) }
        let session = try TailRemoteSession(host: host, platform: mac ? .macos : .linux, audio: false, control: false)
        session.bind(sessionID: "test", display: .init(id: UUID().uuidString, width: 64, height: 48,
                                                      pixelWidth: 128, pixelHeight: 96), viewerFPS: 60)
        try session.render(width: 128, height: 96)
        #expect(session.layout.displays.first?.scale == (mac ? 2 : 1))
        #expect(session.layout.displays.first?.kind == .physical)
        try session.render(width: 128, height: 72)
        #expect(session.layout.displays.first?.scale == 1)
        await session.disconnect()
    }

    @Test func resumeKeepsAPictureThatFinishedConvertingWhileSuspended() async throws {
        let host = try TailRemoteHost(endpoint: .init(host: "desk.example.ts.net", port: 7443)) { _ in (200, Data()) }
        let session = try TailRemoteSession(host: host, platform: .macos, audio: false, control: false)
        try session.render(width: 32, height: 32)
        var pixels: CVPixelBuffer?
        try #require(CVPixelBufferCreate(nil, 64, 32, kCVPixelFormatType_32BGRA, nil, &pixels) == kCVReturnSuccess)
        // The sink already checked the connection before converting this picture.
        await session.suspend()
        let size = PixelSize(width: 64, height: 32)
        session.publish(.adopting(try #require(pixels)), size: size)
        await session.resume()
        let picture = await session.frames(for: DisplayID(1)).next()
        #expect(picture?.pixelSize == size)
        #expect(picture?.layoutGeneration == session.layout.generation)
        #expect(session.layout.displays.first?.pixelSize == size)
        await session.disconnect()
    }

    @Test(arguments: [true, false])
    func resizeRecomputesScaleWhenTheNewFrameBeatsTheModeReply(suspended: Bool) async throws {
        let delivered = AsyncStream<Void>.makeStream(), release = AsyncStream<Void>.makeStream()
        let host = try TailRemoteHost(endpoint: .init(host: "desk.example.ts.net", port: 7443)) { request in
            if request.url?.path.hasSuffix("/mode") == true {
                delivered.continuation.finish()
                for await _ in release.stream {}
                return (200, Data(#"{"id":"virtual","isVirtual":true,"width":800,"height":600,"pixelWidth":1600,"pixelHeight":1200}"#.utf8))
            }
            return (200, Data())
        }
        let session = try TailRemoteSession(host: host, platform: .macos, audio: false, control: true)
        session.bind(sessionID: "test", display: .init(id: "virtual", isVirtual: true, width: 1280, height: 720, pixelWidth: 1280, pixelHeight: 720), viewerFPS: 60)
        let change = Task { try await session.setVirtualDisplays([.init(pointSize: .init(width: 800, height: 600), scale: 2)]) }
        for await _ in delivered.stream {}
        try session.render(width: 1600, height: 1200)
        if suspended { await session.suspend() }
        release.continuation.finish()
        try await change.value
        if suspended { await session.resume() }
        #expect(session.layout.displays.first?.scale == 2)
        let picture = await session.frames(for: DisplayID(1)).next()
        #expect(picture?.layoutGeneration == session.layout.generation)
        await session.disconnect()
    }

    @Test(arguments: [true, false])
    func aResizeKeepsRequestingTheRateFromConnection(reportsSlowerRate: Bool) async throws {
        let host = try TailRemoteHost(endpoint: .init(host: "desk.example.ts.net", port: 7443)) { request in
            if request.url?.path.hasSuffix("/mode") == true {
                let mode = try JSONDecoder().decode(TailRemoteHost.DisplayRequest.self, from: #require(request.httpBody))
                #expect(mode.refreshRate == 120)
                let reply = TailRemoteHost.Display(id: "virtual", refreshRate: reportsSlowerRate ? 60 : nil, isVirtual: true,
                                                   width: mode.width, height: mode.height, pixelWidth: mode.width, pixelHeight: mode.height)
                return (200, try JSONEncoder().encode(reply))
            }
            return (200, Data())
        }
        let session = try TailRemoteSession(host: host, platform: .macos, audio: false, control: true)
        session.bind(sessionID: "test", display: .init(id: "virtual", refreshRate: 120, isVirtual: true), viewerFPS: 120)
        for width in [800, 1000] {
            try await session.setVirtualDisplays([.init(pointSize: .init(width: width, height: 600), scale: 1)])
        }
        await session.disconnect()
    }

    @Test func resumeShowsTheLastFrameEvenOnAnIdleDesktop() async throws {
        let host = try TailRemoteHost(endpoint: .init(host: "desk.example.ts.net", port: 7443)) { _ in (200, Data()) }
        let session = try TailRemoteSession(host: host, platform: .macos, audio: false, control: false)
        await session.suspend()
        for width in [32, 64] {
            var pixels: CVPixelBuffer?
            try #require(CVPixelBufferCreate(nil, width, 32, kCVPixelFormatType_32BGRA, nil, &pixels) == kCVReturnSuccess)
            let buffer = RTCCVPixelBuffer(pixelBuffer: try #require(pixels))
            session.sink.renderFrame(RTCVideoFrame(buffer: buffer, rotation: ._0, timeStampNs: 0))
        }
        #expect(session.layout.displays.isEmpty)
        await session.resume()
        #expect(session.layout.displays.first?.pixelSize == PixelSize(width: 64, height: 32))
        await session.disconnect()
    }

    @Test(arguments: [true, false])
    func decodeSignalsMissingPicturesWithoutDiscardingGoodReferences(asynchronous: Bool) {
        final class Stub: HEVCDecoder.Decoding {
            var failure: VideoDecoderError?
            var resets = 0
            func decode(_ picture: EncodedPicture) throws(VideoDecoderError) {
                if let failure { throw failure }
            }
            func invalidate() { resets += 1 }
        }
        let stub = Stub()
        let receiver = HEVCDecoder.Receiver()
        let decoder = HEVCDecoder(receiver: receiver, decoder: stub)
        func decode(_ error: VideoDecoderError?) -> Int {
            if asynchronous, let error { receiver.deliver(.failure(error)) }
            stub.failure = asynchronous ? nil : error
            let image = RTCEncodedImage()
            image.buffer = Data([0, 0, 0, 1, 2, 1, 2, 3])
            return decoder.decode(image, missingFrames: false, codecSpecificInfo: nil, renderTimeMs: 0)
        }
        #expect(decode(.noImage) == 0)
        #expect(decode(.pictureSkipped(status: -12909)) == -1)
        #expect(stub.resets == 0)
        if asynchronous { receiver.deliver(.failure(.decodeFailed(status: -1))) }
        #expect(decode(asynchronous ? .pictureSkipped(status: -12909) : .decodeFailed(status: -1)) == -1)
        #expect(stub.resets == 1)
        #expect(decode(nil) == 0)
        #expect(stub.resets == 1)
    }

    @Test(arguments: [true, false]) func codecChangeRequestsRecoveryOnlyOnce(hevc: Bool) async throws {
        let host = try TailRemoteHost(endpoint: .init(host: "desk.example.ts.net", port: 7443)) { _ in (200, Data()) }
        let session = try TailRemoteSession(host: host, platform: .linux, audio: false, control: false, hevc: hevc)
        session.receive(RTCDataBuffer(data: Data("display-configuration-changed".utf8), isBinary: false))
        let stopped = session.state
        await session.disconnect()
        guard case .disconnected(let reason) = stopped else {
            Issue.record("The old codec is no longer sending pictures")
            return
        }
        if hevc { #expect(reason == .mediaStalled(.codecChanged)) }
        #expect(reason.isRecoverable == hevc)
    }

    @Test(arguments: ["session-locked", "session-replaced", "direction-switched"])
    func hostStopsDoNotRedial(message: String) async throws {
        let host = try TailRemoteHost(endpoint: .init(host: "desk.example.ts.net", port: 7443)) { _ in (200, Data()) }
        let session = try TailRemoteSession(host: host, platform: .linux, audio: false, control: false)
        let data = Data(message.utf8)
        session.receive(RTCDataBuffer(data: data, isBinary: true))
        session.receive(RTCDataBuffer(data: Data("unknown".utf8), isBinary: false))
        #expect(session.state == .connected)
        session.receive(RTCDataBuffer(data: data, isBinary: false))
        let stopped = session.state
        await session.disconnect()
        guard case .disconnected(let reason) = stopped else {
            Issue.record("The host ended the session but MiniBook stayed connected")
            return
        }
        let expected: HostInterruption = switch message {
        case "session-locked": .locked
        case "session-replaced": .replaced
        default: .directionSwitched
        }
        #expect(reason == .hostInterruption(expected))
        #expect(!reason.isRecoverable)
        #expect(session.state == stopped)
    }

    @Test func fallbackOffersOnlyH264OfTheTwoCodecs() async throws {
        let host = try TailRemoteHost(endpoint: .init(host: "desk.example.ts.net", port: 7443)) { _ in (200, Data()) }
        let session = try TailRemoteSession(host: host, platform: .linux, audio: false, control: true, hevc: false)
        let sdp = try await session.localOffer()
        await session.disconnect()
        #expect(sdp.contains("H264/90000"))
        #expect(!sdp.contains("H265/90000"))
    }

    @Test(arguments: [true, false]) func clipboardRequiresControl(enabled: Bool) async throws {
        let host = try TailRemoteHost(endpoint: .init(host: "desk.example.ts.net", port: 7443)) { _ in (200, Data()) }
        for control in [true, false] {
            let session = try TailRemoteSession(host: host, platform: .linux, audio: false, control: control, clipboard: enabled)
            #expect(session.capabilities.clipboard.isAvailable == (enabled && control))
            await session.disconnect()
        }
    }

    @Test func nativeOfferCoversPhoneAndHiDPIDesktopsWhenSupported() async throws {
        let host = try TailRemoteHost(endpoint: .init(host: "desk.example.ts.net", port: 7443)) { _ in (200, Data()) }
        let session = try TailRemoteSession(host: host, platform: .linux, audio: false, control: false)
        let sdp = try await session.localOffer()
        await session.disconnect()

        // 1080p60 needs Level 4.2, and 2624 × 1208 at 60 fps needs Level 5.1.
        for profile in ["640c", "42e0"] {
            let levels = sdp.components(separatedBy: "profile-level-id=" + profile).dropFirst()
                .compactMap { Int($0.prefix(2), radix: 16) }
            for level in [42, 51] {
                let id = profile + String(level, radix: 16)
                if AVURLAsset.isPlayableExtendedMIMEType("video/mp4; codecs=\"avc1.\(id)\"") {
                    #expect(levels.contains { $0 >= level })
                }
            }
        }
    }

    @Test(arguments: [true, false], [TailRemoteBackend.Platform.macos, .linux])
    func nativeOfferIsReceiveOnlyAndCloses(audio: Bool, platform: TailRemoteBackend.Platform) async throws {
        let host = try TailRemoteHost(endpoint: .init(host: "desk.example.ts.net", port: 7443)) { _ in (200, Data()) }
        let session = try TailRemoteSession(host: host, platform: platform, audio: audio, control: true)
        #expect((session.info.desktopEnvironment == .hyprland) == (platform == .linux))
        let sdp = try await session.localOffer()
        #expect(sdp.contains("m=video"))
        #expect(sdp.contains("H264/90000"))
        #expect(sdp.contains("H265/90000"))
        #if os(iOS)
        #expect(sdp.contains("m=audio") == audio)
        #expect(session.capabilities.audio.isAvailable == audio)
        #else
        #expect(!sdp.contains("m=audio"))
        #expect(!session.capabilities.audio.isAvailable)
        #endif
        #expect(!session.capabilities.displayConfiguration.isAvailable)
        #expect(sdp.contains("m=application"))
        #expect(!sdp.contains("a=sendrecv"))
        #expect(sdp.contains("a=recvonly"))
        await session.disconnect()
        #expect(session.state.isDisconnected)
    }

    /// Closing a WebRTC peer blocks its thread. With a session for every thread of Swift's pool, none
    /// was left for the work that the closes waited for, and the whole process stopped.
    @Test func moreSessionsThanCoresCloseAtOnce() async throws {
        let host = try TailRemoteHost(endpoint: .init(host: "desk.example.ts.net", port: 7443)) { _ in (200, Data()) }
        let sessions = try (0..<2 * ProcessInfo.processInfo.activeProcessorCount).map { _ in
            try TailRemoteSession(host: host, platform: .linux, audio: false, control: true)
        }
        // A test's time limit needs the pool too, so it can't report this hang.
        let stuck = DispatchWorkItem { fatalError("TailRemote sessions that closed at once are stuck.") }
        DispatchQueue(label: "TailRemote shutdown watchdog").asyncAfter(deadline: .now() + 60, execute: stuck)
        await withTaskGroup(of: Void.self) { group in
            for session in sessions { group.addTask { await session.disconnect() } }
        }
        stuck.cancel()
        #expect(sessions.allSatisfy { $0.state.isDisconnected })
    }
}

extension TailRemoteSession {
    func render(width: Int, height: Int) throws {
        var pixels: CVPixelBuffer?
        try #require(CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &pixels) == kCVReturnSuccess)
        let buffer = RTCCVPixelBuffer(pixelBuffer: try #require(pixels))
        let frame = RTCVideoFrame(buffer: buffer, rotation: ._0, timeStampNs: 0)
        sink.renderFrame(frame)
    }
}
