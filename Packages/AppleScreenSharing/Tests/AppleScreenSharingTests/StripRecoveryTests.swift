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

    /// The strip as sent: parameter sets, if any, and the slice.
    private static func nalUnits(of strip: Strip) throws -> [Data] {
        var assembly = VideoDepacketizer(waitsForKeyframe: false)
        var unit: AccessUnit?
        for var packet in strip.packets {
            let offset = packet.payload.startIndex + (packet.payload.first! >> 1 & 63 == 49 ? 3 : 2)
            packet.payload.removeSubrange(offset..<(offset + 2))
            if case .picture(let whole) = assembly.push(packet) { unit = whole }
        }
        return try #require(unit).nalUnits
    }

    private static func format(of strips: [Strip]) throws -> HEVCSliceHeader.Format {
        try #require(HEVCSliceHeader.Format(parameterSets: nalUnits(of: strips[0]).dropLast()))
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
            if case .picture(let unit) = output { unit } else { nil }
        }
        return (units, outputs.count { $0 == .loss })
    }

    @Test func headersSurviveBeingWrittenAnew() throws {
        let strips = try Self.recorded()
        var format: HEVCSliceHeader.Format?
        var kinds = Set<Bool>()
        for strip in strips {
            let units = try Self.nalUnits(of: strip)
            if units.count > 1 { format = HEVCSliceHeader.Format(parameterSets: Array(units.dropLast())) }
            let slice = try #require(units.last)
            let known = try #require(format)
            let header = try #require(HEVCSliceHeader(slice, format: known))
            kinds.insert(header.isIntra)
            let isStart = slice.first! >> 1 == 19
            #expect((isStart ? header.startingSequence(slice) : header.following(slice, order: header.order, references: header.references)) == slice)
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

    /// All of a strip arrived, but it makes no sense. Its place must not be taken for one predicted
    /// from another.
    @Test func anUnreadableStripIsLikeALostOne() throws {
        var strips = try Self.recorded()
        let last = strips[4].packets.count - 1
        strips[4].packets[last].payload[strips[4].packets[last].payload.endIndex - 1] = 0
        let receiver = WayShareStrips()
        let (units, losses) = Self.play(strips, into: receiver)
        #expect(losses == 1)
        #expect(units.count == strips.count - 1, "every other strip is shown")
        #expect(!receiver.needsRefresh, "the refresh mended it")
    }

    /// A place where nothing changes is kept for a while, and then renewed before the picture stops.
    @Test func aPlaceThatStandsStillIsRenewedInTime() throws {
        let strips = try Self.recorded()
        let receiver = WayShareStrips()
        receiver.oldestReference = 24
        _ = Self.play(Array(strips[..<12]), into: receiver)
        let model = try #require(strips[8].packets.first)
        #expect(strips[8].place == 0 && strips[8].packets.count == 1)
        let format = try Self.format(of: strips)
        var slice = Data(model.payload)
        slice.removeSubrange(2..<4)
        let header = try #require(HEVCSliceHeader(slice, format: format))

        // Only the top goes on changing.
        let start = ContinuousClock.now + .seconds(10)
        var renewalDue: Int?
        for step in 1...40 {
            var next = try #require(header.following(
                slice, order: header.order + 3 + UInt32(step), references: [.init(distance: step == 1 ? 4 : 1, isUsed: true)]
            ))
            let order = strips[11].order &+ UInt16(step)
            next.insert(contentsOf: [UInt8(order >> 8), UInt8(order & 0xff)], at: 2)
            var packet = model
            packet.payload = next
            packet.sequence &+= UInt16(step)
            packet.timestamp &+= UInt32(step) * 1500
            let shown = receiver.push(packet, at: start + .milliseconds(16 * step))
            #expect(shown.count == 1 && shown.first != .loss, "step \(step)")
            if receiver.needsRefresh, renewalDue == nil { renewalDue = step }
        }
        #expect((20...24).contains(try #require(renewalDue)))
        #expect(receiver.showsWholeDisplay)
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
        let later = ContinuousClock.now + .seconds(10)
        let late = strips[7].packets.flatMap { receiver.push($0, at: later) }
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
            guard pacing.allowsRequest(at: now, streamStartedAt: start, isOpeningIntact: false) else { continue }
            pacing.noteRequest(at: now)
            times.append(milliseconds)
        }
        #expect(times == [250, 900, 2450, 3100, 4650, 5300])
    }

    /// On a slow path the opening refresh is still arriving when a lost one would be asked for again.
    @Test func aRefreshThatIsStillComingIsNotAskedForAgain() throws {
        let strips = try Self.recorded()
        let timing = MediaStreamReceiver.Timing()
        let start = ContinuousClock.now
        func allows(_ receiver: WayShareStrips, after delay: Duration) -> Bool {
            receiver.pacing.allowsRequest(
                at: start + delay, streamStartedAt: start, isOpeningIntact: receiver.isOpeningIntact
            )
        }
        func arrive(_ indices: [Int], into receiver: WayShareStrips) {
            for packet in indices.flatMap({ strips[$0].packets }) { _ = receiver.push(packet, at: start) }
        }
        let whole = WayShareStrips()
        for index in 0..<3 {
            arrive([index], into: whole)
            #expect(whole.needsRefresh)
            #expect(!allows(whole, after: timing.serverGap - .milliseconds(1)))
            #expect(allows(whole, after: timing.serverGap), "but not for ever")
        }
        arrive([3], into: whole)
        #expect(!whole.needsRefresh)

        // A decoder that lost its footing cannot use the rest of it.
        for arrived in 1...4 {
            let receiver = WayShareStrips()
            arrive(Array(0..<arrived), into: receiver)
            receiver.restart()
            arrive(Array(arrived..<4), into: receiver)
            #expect(receiver.needsRefresh && allows(receiver, after: timing.stripStartGap))
        }

        // Lost at the top, where the stream then starts further down, or in the middle.
        for arrived in [[1, 2, 3], [0, 2, 3]] {
            let receiver = WayShareStrips()
            arrive(arrived, into: receiver)
            _ = receiver.expire(at: start + .milliseconds(20))
            #expect(allows(receiver, after: timing.stripStartGap))
            // The pictures after it change nothing about that.
            arrive(Array(4..<12), into: receiver)
            #expect(receiver.needsRefresh && allows(receiver, after: timing.stripStartGap))
        }
    }

    /// Feeds a receiver the recording's strips, after its opening refresh has been shown.
    private struct Feed {
        let peer: FakeMac
        let strips: [Strip]
        private let sender: SRTPSession

        init() async throws {
            peer = try await FakeMac(decodes: false)
            var offer = FakeMac.offer
            offer.videos[0].tilesPerFrame = WayShareStrips.count
            try peer.receiver.beginStream(offer)
            sender = try SRTPSession(direction: .outbound, masterKey: offer.videos[0].keys.serverToViewer.bytes)
            strips = try StripRecoveryTests.recorded()
            try send(0..<4)
            let peer = peer
            await until("the opening refresh") { peer.receiver.videoStatistics(leg: 0).pictures == 1 }
            _ = peer.requests()
        }

        /// `change` alters the payload of each packet.
        func send(_ range: Range<Int>, without lost: Set<Int> = [], change: ((Data) throws -> Data)? = nil) throws {
            var first = strips[..<range.lowerBound].reduce(0) { $0 + $1.packets.count }
            var sent: [Data] = []
            for index in range {
                for packet in strips[index].packets {
                    var data = WayShareRecording.packets[first]
                    if let change { data = try data.dropLast(packet.payload.count) + change(Data(packet.payload)) }
                    if !lost.contains(index) { sent.append(try sender.protect(data)) }
                    first += 1
                }
            }
            peer.send(sent)
        }
    }

    @Test func aLossBringsOnARequestWhilePicturesGoOn() async throws {
        let feed = try await Feed()
        defer { feed.peer.receiver.stop() }
        try feed.send(4..<12, without: [4])
        // On a busy machine a second one, sent in good time, may already have followed.
        #expect(Set(await feed.peer.nextRequests("a refresh")) == ["keyframe request"])
        await until("the other strips") { feed.peer.units.count == 11 }
        #expect(feed.peer.receiver.videoStatistics(leg: 0).waitingForRestartSince == nil)
    }

    /// Nothing new is shown while the strips that end frames go missing, however much else arrives.
    @Test func framesThatNeverEndCountAsWithheld() async throws {
        let feed = try await Feed()
        defer { feed.peer.receiver.stop() }
        try feed.send(4..<12, without: [7, 11])
        await until("the losses") { feed.peer.receiver.videoStatistics(leg: 0).losses == 2 }
        let statistics = feed.peer.receiver.videoStatistics(leg: 0)
        #expect(statistics.pictures == 1)
        let since = try #require(statistics.waitingForRestartSince)
        #expect(statistics.health(
            at: since + .seconds(15), since: since, silenceLimit: .seconds(60), repairLimit: .seconds(15)
        ) == .unrepaired)
        try feed.send(12..<16)
        await until("a whole frame") { feed.peer.receiver.videoStatistics(leg: 0).waitingForRestartSince == nil }
    }

    /// Every packet arrives, but one strip turns out to be predicted from another place, and the
    /// stream can only go on from a whole refresh.
    @Test func aStreamThatStopsWithoutALossIsWithheldToo() async throws {
        let feed = try await Feed()
        defer { feed.peer.receiver.stop() }
        try feed.send(4..<8)
        try feed.send(8..<9) { payload in
            var slice = payload
            let order = Data(slice.dropFirst(2).prefix(2))
            slice.removeSubrange(2..<4)
            let header = try #require(HEVCSliceHeader(slice, format: Self.format(of: feed.strips)))
            var other = try #require(header.following(slice, order: header.order, references: [.init(distance: 3, isUsed: true)]))
            other.insert(contentsOf: order, at: 2)
            return other
        }
        try feed.send(9..<12)
        #expect(Set(await feed.peer.nextRequests("a refresh")) == ["keyframe request"])
        let statistics = feed.peer.receiver.videoStatistics(leg: 0)
        #expect(statistics.losses == 0)
        #expect(statistics.waitingForRestartSince != nil)
    }
}
