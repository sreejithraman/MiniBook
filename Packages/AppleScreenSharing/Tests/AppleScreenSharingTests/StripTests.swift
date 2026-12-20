// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import ARDProtocol
@testable import AppleScreenSharing
import Foundation
import SwiftSRTP
import Testing

/// Strips that predict across places, as x265 makes them: passed on unchanged, and stopped by a loss.
@Suite struct StripTests {
    @Test func wraparoundAndReorderingPreserveTheOriginalSlices() throws {
        let strips = WayShareStrips()
        let now = ContinuousClock.now
        var units: [AccessUnit] = []
        for index in [3, 2, 0, 1, 4] {
            for data in WayShareVideo.packets(index).reversed() {
                var packet = try RTPPacket.parse(data)
                // Strip 1's three packets cross the RTP sequence boundary.
                packet.sequence &-= 1101
                for result in strips.push(packet, at: now) {
                    if case .picture(let unit) = result { units.append(unit) } else { Issue.record("unexpected loss") }
                }
            }
        }
        #expect(units.compactMap { $0.strip?.order } == [65534, 65535, 0, 1, 2])
        #expect(units.compactMap { $0.strip?.endsFrame } == [false, false, false, true, true])
        #expect(units.compactMap { $0.nalUnits.last } == Array(WayShareVideo.units.dropFirst(3)))
        #expect(strips.deadline == nil)
    }

    @Test func aMalformedTrailerIsNeverDecoded() throws {
        let strips = WayShareStrips()
        for data in WayShareVideo.packets(0) {
            var packet = try RTPPacket.parse(data)
            if packet.marker { packet.payload[packet.payload.endIndex - 1] = 0 }
            let results = strips.push(packet, at: .now)
            if packet.marker { #expect(results == [.loss]) }
        }
        #expect(strips.needsRefresh)
        #expect(!strips.showsWholeDisplay)
    }

    @Test(arguments: [1, 3])
    func aMissingStripRequiresAKeyframeEvenOnAStillDesktop(missing: Int) async throws {
        var timing = FakeMac.quick
        timing.stripStartGap = .milliseconds(50)
        timing.stripRequestGap = .seconds(60)
        let peer = try await FakeMac(timing: timing, decodes: false)
        defer { peer.receiver.stop() }
        var offer = FakeMac.offer
        offer.videos[0].tilesPerFrame = 4
        try peer.receiver.beginStream(offer)
        let sender = try SRTPSession(direction: .outbound, masterKey: offer.videos[0].keys.serverToViewer.bytes)
        for index in 0..<4 where index != missing {
            for packet in WayShareVideo.packets(index) { peer.channel.arrive(try sender.protect(packet)) }
        }
        await until("the strip deadline", timeout: .seconds(1)) { peer.events.last == "loss" }
        let waiting = try #require(peer.receiver.videoStatistics(leg: 0).waitingForRestartSince)
        #expect(peer.receiver.videoStatistics(leg: 0).streamStartedAt == waiting)
        #expect(peer.units.count == missing)
        #expect(peer.receiver.videoStatistics(leg: 0).pictures == 0)
        #expect(await peer.nextRequests("a new intra picture") == ["keyframe request"])

        // A delta that cannot be shown while waiting for the keyframe must not bring on another
        // request. Without strip 3 before it, it also expires.
        for packet in WayShareVideo.packets(4) { peer.channel.arrive(try sender.protect(packet)) }
        if missing == 3 {
            await until("the delta expires", timeout: .seconds(1)) { peer.events.filter { $0 == "loss" }.count == 2 }
        }
        await peer.settle()
        #expect(peer.requests().isEmpty)

        // The next complete keyframe restores the prediction chain.
        for index in 0..<4 {
            for var packet in WayShareVideo.packets(index, start: 5) {
                packet[3] &+= 10
                peer.channel.arrive(try sender.protect(packet))
            }
        }
        await peer.settle()
        #expect(peer.units.count == missing + 4)
        #expect(peer.units.suffix(4).compactMap { $0.strip?.index } == [0, 1, 2, 3])
        #expect(peer.receiver.videoStatistics(leg: 0).pictures == 1)
        #expect(peer.receiver.videoStatistics(leg: 0).waitingForRestartSince == nil)
    }

    /// What went missing before a whole refresh is of no account after it.
    @Test func aWholeRefreshLeavesNothingToMend() throws {
        let strips = WayShareStrips()
        var now = ContinuousClock.now
        var losses = 0
        func play(_ numbers: Range<Int>, start: UInt16, cycle: UInt16) throws {
            for number in numbers {
                for data in WayShareVideo.packets(number, start: start, cycle: cycle) {
                    losses += strips.push(try RTPPacket.parse(data), at: now).count { $0 == .loss }
                }
            }
        }
        try play(0..<4, start: 10, cycle: 0)
        #expect(!strips.needsRefresh)
        // The update after it, to place 1, is lost.
        try play(0..<4, start: 11, cycle: 1)
        now += .milliseconds(20)
        losses += strips.expire(at: now).count { $0 == .loss }
        #expect(losses == 1)
        #expect(strips.showsWholeDisplay)
        #expect(!strips.needsRefresh)
    }

    @Test func aGapInsideAFragmentNeverReachesTheDecoder() throws {
        let strips = WayShareStrips()
        let now = ContinuousClock.now
        for index in 0..<4 {
            for (offset, data) in WayShareVideo.packets(index).enumerated() where index != 1 || offset != 1 {
                let packet = try RTPPacket.parse(data)
                let results = strips.push(packet, at: now)
                if index > 0 { #expect(results.isEmpty) }
            }
        }
        #expect(strips.expire(at: now + .seconds(1)).filter { $0 == .loss }.count == 1)
        #expect(!strips.showsWholeDisplay)
        #expect(strips.deadline == nil)
    }
}
