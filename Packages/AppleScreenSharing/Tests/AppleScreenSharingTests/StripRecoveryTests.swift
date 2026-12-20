// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

@testable import AppleScreenSharing
import ARDProtocol
import CoreVideo
import Foundation
import RemoteDesktopDecode
import SwiftSRTP
import Synchronization
import Testing

/// Strips as WayShare's hardware encoder makes them, each predicted only from the one before it at
/// the same place, with packets lost.
@Suite struct StripRecoveryTests {
    /// What the recording holds, strip by strip.
    private struct Strip {
        var order: UInt16
        var place: Int
        var packets: [RTPPacket] = []
        var isIntra = false
    }

    private static func recorded() throws -> [Strip] {
        var strips: [Strip] = []
        for data in WayShareRecording.packets {
            let packet = try RTPPacket.parse(data)
            let bytes = [UInt8](packet.payload.prefix(5))
            let isFragment = bytes[0] >> 1 & 63 == 49
            let order = isFragment ? UInt16(bytes[3]) << 8 | UInt16(bytes[4]) : UInt16(bytes[2]) << 8 | UInt16(bytes[3])
            if strips.last?.order != order { strips.append(Strip(order: order, place: Int(packet.ssrc & 15))) }
            strips[strips.count - 1].packets.append(packet)
            // Each strip of a refresh comes with parameter sets.
            if bytes[0] >> 1 & 63 == 48 { strips[strips.count - 1].isIntra = true }
        }
        return strips
    }

    /// Decodes strips with the system's decoder, and keeps the colour in the middle of each.
    private final class Screen: Sendable {
        struct Shown: Equatable {
            var place: Int
            var colour: [UInt8]
        }

        let shown = Mutex<[UInt16: Shown]>([:])
        let failures = Mutex(0)
        private let orders = Mutex<[UInt32: UInt16]>([:])
        private let decoder = Mutex<VideoDecoder?>(nil)

        init() {
            let made = VideoDecoder { [unowned self] result in
                guard case .success(let picture) = result, let order = orders.withLock({ $0[picture.source] }) else {
                    failures.withLock { $0 += 1 }
                    return
                }
                let colour = picture.surface.withUnsafeBuffer { buffer -> [UInt8] in
                    CVPixelBufferLockBaseAddress(buffer, .readOnly)
                    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
                    let row = CVPixelBufferGetHeight(buffer) / 2 * CVPixelBufferGetBytesPerRow(buffer)
                    let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
                    return (0..<3).map { base[row + CVPixelBufferGetWidth(buffer) / 2 * 4 + $0] }
                }
                shown.withLock { $0[order] = Shown(place: Int(picture.source & 3), colour: colour) }
            }
            decoder.withLock { $0 = made }
        }

        func decode(_ units: [AccessUnit]) throws {
            for unit in units {
                let strip = try #require(unit.strip)
                let source = UInt32(strip.order) << 2 | UInt32(strip.index)
                orders.withLock { $0[source] = strip.order }
                try decoder.withLock { $0! }.decode(EncodedPicture(
                    codec: .hevc, nalUnits: unit.nalUnits, isKeyframe: unit.isKeyframe, timestamp: unit.timestamp, source: source
                ))
            }
            decoder.withLock { $0! }.finishPending()
        }
    }

    /// Feeds the strips one packet every 0.1 ms and one frame every 16 ms, without the packets
    /// `isLost` picks, and returns what comes out for the decoder.
    private static func play(
        _ strips: [Strip], into receiver: WayShareStrips = WayShareStrips(), isLost: (Int, Int) -> Bool = { _, _ in false }
    ) -> (units: [AccessUnit], losses: Int) {
        var now = ContinuousClock.now
        var outputs: [WayShareStrips.Output] = []
        var timestamp: UInt32?
        for (index, strip) in strips.enumerated() {
            for (number, packet) in strip.packets.enumerated() {
                now += packet.timestamp == timestamp ? .microseconds(100) : .milliseconds(16)
                timestamp = packet.timestamp
                if let deadline = receiver.deadline, deadline <= now { outputs += receiver.expire(at: deadline) }
                if !isLost(index, number) { outputs += receiver.push(packet, at: now) }
            }
        }
        while let deadline = receiver.deadline { outputs += receiver.expire(at: deadline) }
        let units = outputs.compactMap { output -> AccessUnit? in
            if case .strip(let unit) = output { unit } else { nil }
        }
        return (units, outputs.count { $0 == .loss })
    }

    @Test func headersSurviveBeingWrittenAnew() throws {
        let strips = try Self.recorded()
        var format: HEVCSliceHeader.Format?
        var kinds = Set<Bool>()
        for strip in strips {
            var assembly = VideoDepacketizer(waitsForKeyframe: false)
            var unit: AccessUnit?
            for var packet in strip.packets {
                let offset = packet.payload.startIndex + (packet.payload.first! >> 1 & 63 == 49 ? 3 : 2)
                packet.payload.removeSubrange(offset..<(offset + 2))
                if case .picture(let whole) = assembly.push(packet) { unit = whole }
            }
            let units = try #require(unit).nalUnits
            if units.count > 1 { format = HEVCSliceHeader.Format(parameterSets: Array(units.dropLast())) }
            let slice = try #require(units.last)
            let known = try #require(format)
            let header = try #require(HEVCSliceHeader(slice, format: known))
            kinds.insert(header.isIntra)
            let isStart = slice.first! >> 1 == 19
            #expect((isStart ? header.startingSequence(slice) : header.following(slice, order: header.order, references: header.references)) == slice)
            // Cut short anywhere in the header, it is refused rather than misread.
            for length in 0..<5 { #expect(HEVCSliceHeader(slice.prefix(length), format: known) == nil) }
        }
        #expect(kinds == [true, false])
    }

    @Test func aWholeStreamDecodesAsSent() throws {
        let strips = try Self.recorded()
        let receiver = WayShareStrips()
        let (units, losses) = Self.play(strips, into: receiver)
        #expect(losses == 0)
        #expect(units.compactMap { $0.strip?.order } == strips.map(\.order))
        #expect(units.map(\.isKeyframe) == [true] + Array(repeating: false, count: units.count - 1))
        #expect(!receiver.needsRefresh)
        let screen = Screen()
        try screen.decode(units)
        #expect(screen.failures.withLock { $0 } == 0)
        #expect(screen.shown.withLock { $0.count } == strips.count)
    }

    /// The first strip of each place after the opening refresh, lost whole or in part.
    @Test(arguments: 0..<WayShareStrips.count)
    func aLossConcernsOnePlace(place: Int) throws {
        let strips = try Self.recorded()
        let lost = try #require(strips.indices.first { $0 >= 4 && strips[$0].place == place && !strips[$0].isIntra })
        let truth = Screen()
        try truth.decode(Self.play(strips).units)

        let receiver = WayShareStrips()
        let (units, losses) = Self.play(strips, into: receiver) { strip, _ in strip == lost }
        #expect(losses == 1)
        #expect(units.count == strips.count - 1, "every other strip is shown")
        let screen = Screen()
        try screen.decode(units)
        #expect(screen.failures.withLock { $0 } == 0)
        let (shown, expected) = (screen.shown.withLock { $0 }, truth.shown.withLock { $0 })
        // The place is right again from its next intra strip on; the others were never wrong.
        let mended = strips.indices.first { $0 > lost && strips[$0].place == place && strips[$0].isIntra }
        for (index, strip) in strips.enumerated() where index != lost {
            if strip.place == place, index > lost, index < mended ?? .max { continue }
            #expect(shown[strip.order] == expected[strip.order], "strip \(index), place \(strip.place)")
        }
        #expect(receiver.needsRefresh == (mended == nil))
    }

    @Test func aRefreshMendsWhatArrivesOfIt() throws {
        let strips = try Self.recorded()
        let refresh = try #require(strips.indices.first { $0 >= 4 && strips[$0].isIntra && strips[$0].place == 0 })
        // Before it, one strip of each of two places; of itself, the top strip, which starts a new
        // sequence as sent, and one other.
        let last = { (place: Int) in strips.indices.last { $0 < refresh && strips[$0].place == place }! }
        let dropped: Set = [last(0), last(1), refresh, refresh + 2]
        let receiver = WayShareStrips()
        let units = Self.play(Array(strips[..<(refresh + 4)]), into: receiver) { strip, _ in dropped.contains(strip) }.units
        #expect(receiver.showsWholeDisplay)
        #expect(receiver.needsRefresh, "the top strip is still damaged")
        #expect(units.suffix(2).compactMap { $0.strip?.index } == [1, 3])
        #expect(units.suffix(2).allSatisfy { $0.isRefresh && !$0.isKeyframe })
        let screen = Screen()
        try screen.decode(units)
        #expect(screen.failures.withLock { $0 } == 0)
    }

    /// The first refresh may lose strips too; the stream starts at whichever comes first, and shows
    /// the display once the next refresh has brought the rest.
    @Test func aStreamStartsFromPartsOfTwoRefreshes() throws {
        let strips = try Self.recorded()
        let receiver = WayShareStrips()
        _ = Self.play(Array(strips[..<4]), into: receiver) { strip, _ in strip == 0 }
        #expect(!receiver.showsWholeDisplay)

        let again = WayShareStrips()
        let units = Self.play(strips, into: again) { strip, _ in strip == 0 }.units
        #expect(again.showsWholeDisplay)
        #expect(units.first?.strip?.index == 1)
        #expect(units.first?.isKeyframe == true)
        let screen = Screen()
        try screen.decode(units)
        #expect(screen.failures.withLock { $0 } == 0)
    }

    @Test func aDecoderThatLostItsFootingStartsAgainFromAnIntraStrip() throws {
        let strips = try Self.recorded()
        let refresh = try #require(strips.indices.first { $0 >= 4 && strips[$0].isIntra })
        let receiver = WayShareStrips()
        _ = Self.play(Array(strips[..<4]), into: receiver)
        receiver.restart()
        #expect(receiver.needsRefresh)
        let units = Self.play(Array(strips[4...]), into: receiver).units
        #expect(units.count == strips.count - refresh, "nothing before the refresh can be decoded")
        #expect(units.first?.isKeyframe == true)
    }

    /// A radio that holds everything back for a tenth of a second loses nothing.
    @Test func aPauseIsNotALoss() throws {
        let strips = try Self.recorded()
        let receiver = WayShareStrips()
        let long = try #require(strips.indices.first { $0 >= 4 && strips[$0].packets.count > 1 })
        var now = ContinuousClock.now
        var outputs: [WayShareStrips.Output] = []
        for (index, strip) in strips.prefix(long + 1).enumerated() {
            for (number, packet) in strip.packets.enumerated() {
                if index == long, number == 1 { now += .milliseconds(150) }
                if let deadline = receiver.deadline { #expect(deadline > now) }
                outputs += receiver.push(packet, at: now)
            }
        }
        #expect(outputs.count == long + 1)
        #expect(!outputs.contains(.loss))
    }

    /// On a still desktop nothing follows to tell that the last strip of a frame went missing.
    @Test func aFrameThatIsNeverFinishedIsALoss() throws {
        let strips = try Self.recorded()
        let receiver = WayShareStrips()
        let (units, losses) = Self.play(Array(strips[..<8]), into: receiver) { strip, _ in strip == 7 }
        #expect(units.count == 7)
        #expect(losses == 1)
        #expect(receiver.needsRefresh)
        #expect(receiver.showsWholeDisplay)
        // It was only held up after all.
        let late = strips[7].packets.flatMap { receiver.push($0, at: .now) }
        #expect(late.count == 1)
        #expect(receiver.deadline == nil)
    }

    /// WayShare drops a request within half a second of the last, and lowers its bitrate for three
    /// within two seconds.
    @Test func refreshesAreAskedForAtOnceButNotTooOften() {
        var pacing = StripRequestPacing(MediaStreamReceiver.Timing())
        let start = ContinuousClock.now
        var times: [Int] = []
        for milliseconds in 0..<6000 {
            let now = start + .milliseconds(milliseconds)
            guard pacing.allowsRequest(at: now, streamStartedAt: start) else { continue }
            pacing.noteRequest(at: now)
            times.append(milliseconds)
        }
        #expect(times == [250, 900, 2450, 3100, 4650, 5300])
    }

    @Test func aLossBringsOnARequestWhilePicturesGoOn() async throws {
        var timing = FakeMac.quick
        timing.stripStartGap = .zero
        let peer = try await FakeMac(timing: timing, decodes: false)
        defer { peer.receiver.stop() }
        var offer = FakeMac.offer
        offer.videos[0].tilesPerFrame = WayShareStrips.count
        try peer.receiver.beginStream(offer)
        let sender = try SRTPSession(direction: .outbound, masterKey: offer.videos[0].keys.serverToViewer.bytes)
        let strips = try Self.recorded()
        let lost = try #require(strips.indices.first { $0 >= 4 && !strips[$0].isIntra })
        let refresh = try #require(strips.indices.first { $0 >= 4 && strips[$0].isIntra })
        var sent = 0
        for (index, strip) in strips.prefix(refresh).enumerated() {
            for _ in strip.packets {
                if index != lost { peer.channel.arrive(try sender.protect(WayShareRecording.packets[sent])) }
                sent += 1
            }
        }
        #expect(await peer.nextRequests("a refresh") == ["keyframe request"])
        await until("the other strips") { peer.units.count == refresh - 1 }
        #expect(peer.receiver.videoStatistics(leg: 0).waitingForRestartSince == nil)
    }
}
