// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import ARDProtocol
import Foundation

/// Spaces out refresh requests to WayShare by its own rules (see `Timing.stripRequestGap`).
struct StripRequestPacing {
    private let timing: MediaStreamReceiver.Timing
    /// The latest two, newest last.
    private var requests: [ContinuousClock.Instant] = []

    init(_ timing: MediaStreamReceiver.Timing) { self.timing = timing }

    /// `refreshBeganAt` is for a refresh that is still coming in with nothing lost so far.
    func allowsRequest(
        at now: ContinuousClock.Instant, streamStartedAt: ContinuousClock.Instant?, refreshBeganAt: ContinuousClock.Instant? = nil
    ) -> Bool {
        if let streamStartedAt, now - streamStartedAt < timing.stripStartGap { return false }
        // A slow path takes a while to bring a refresh. Another would only be in its way.
        if let refreshBeganAt, now - refreshBeganAt < timing.serverGap { return false }
        if let last = requests.last, now - last < timing.stripRequestGap { return false }
        return requests.count < 2 || now - requests[0] >= timing.stripRequestWindow
    }

    mutating func noteRequest(at now: ContinuousClock.Instant) { requests = requests.suffix(1) + [now] }
}

/// Puts together the four strips WayShare v0.4 cuts each display frame into, and keeps them
/// coming when packets are lost.
///
/// Each strip has its own RTP source and packet numbers; the decoding order number (DON) runs
/// on across the strips sent. WayShare resends nothing, and its one answer to a loss is a refresh
/// of all four strips, often hundreds of packets, of which a lossy path seldom delivers every one.
///
/// Waiting for that is not necessary. WayShare's hardware encoder predicts a strip only from the
/// strip before it at the same place, so a loss concerns one place and no other. Each slice header
/// also lists pictures the decoder must hold, though, and a decoder refuses a picture when one it
/// needs is missing. So the headers are written anew here, with numbers of this side's own: the
/// decoder is told of exactly the strips it was given. After a loss the other places carry on
/// untouched, the damaged one goes on from its last good strip, a little wrong until an intra strip
/// mends it, and each intra strip that arrives whole mends its place whatever became of the rest.
///
/// WayShare's software encoder (x265) predicts across places. Its streams, and any other whose
/// headers are not of the plain kind, are passed on unchanged, and then a loss stops all four
/// strips until a whole refresh.
///
/// Owned by one video leg, under the receiver's lock.
final class WayShareStrips {
    static let count = 4

    /// A strip that came whole, or a loss. ``needsRefresh`` says whether anything came to harm.
    typealias Output = VideoDepacketizer.Output

    /// A class, so that adding a packet does not copy those before it.
    private final class Pending {
        let count: Int
        let timestamp: UInt32
        let place: Int
        let firstArrival: ContinuousClock.Instant
        var lastArrival: ContinuousClock.Instant
        /// The first and last packet numbers it is known to span.
        var lowest: UInt16
        var highest: UInt16
        var packets: [UInt16: RTPPacket] = [:]
        /// When a packet behind a missing one of this strip arrived.
        var gapSince: ContinuousClock.Instant?

        var isWhole: Bool { packets.count == count }

        init(_ packet: RTPPacket, count: Int, place: Int, at now: ContinuousClock.Instant) {
            self.count = count
            self.place = place
            timestamp = packet.timestamp
            firstArrival = now
            lastArrival = now
            lowest = packet.sequence
            highest = packet.sequence
        }
    }

    /// One place on the display, top to bottom.
    private struct Place {
        /// The packet number its next strip starts with, if nothing is lost.
        var nextSequence: UInt16?
        /// Its latest strip by the sender's numbers, and by those the decoder was given.
        var senderOrder: UInt32?
        var order: UInt32?
        /// Strips of this place went missing, and it shows something else than the sender's.
        var isDamaged = false
        /// A strip went missing altogether, and whether it was this place's is not known yet.
        var isSuspect = false
    }

    private let timing: MediaStreamReceiver.Timing
    var pacing: StripRequestPacing
    /// A Mac lowers its rate on loss by itself; WayShare has to be told to.
    var lossCeiling = LossCeiling()
    /// How long the rest of a strip or frame is waited for when nothing at all follows. A
    /// Wi-Fi radio that looks at other channels holds everything back for 100 ms at a time.
    static let silenceHold: Duration = .milliseconds(200)

    private static let maximumLateness: Int16 = 1024
    /// How far a place may fall behind before a refresh is wanted: about a minute and a half.
    var oldestReference = HEVCSliceHeader.longestStep / 2

    private var pending: [UInt16: Pending] = [:]
    private var bytes = 0
    private var packetCount = 0
    private var next: UInt16?
    /// When the latest strip came, if its frame has more to follow. On a still desktop nothing else
    /// would tell that the rest went missing.
    private var frameOpenSince: ContinuousClock.Instant?
    private var places = [Place](repeating: Place(), count: WayShareStrips.count)

    private var parameterSets: [Data] = []
    private var format: HEVCSliceHeader.Format?
    /// Places can be decoded apart from each other, as far as has been seen.
    private var isIndependent = true
    /// The decoder has a picture to go on from.
    private var hasStarted = false
    private var lastOrder: UInt32 = 0
    private(set) var deadline: ContinuousClock.Instant?

    init(_ timing: MediaStreamReceiver.Timing = .init()) {
        self.timing = timing
        pacing = StripRequestPacing(timing)
    }

    /// Whether only a refresh will set the display right.
    var needsRefresh: Bool {
        !showsWholeDisplay || places.contains { $0.isDamaged || $0.isSuspect }
    }

    /// Whether every place has a strip to show, so that a frame can be put together.
    var showsWholeDisplay: Bool { hasStarted && places.allSatisfy { $0.order != nil } }

    /// Whether the rest of a refresh is still to come, as far as anyone can tell: places have
    /// nothing to show yet, but nothing went missing either.
    var isRefreshComing: Bool {
        !places.contains { $0.isDamaged || $0.isSuspect } && places.contains { $0.order == nil }
            && (hasStarted || places.contains { $0.nextSequence == nil })
    }

    /// Starts over, for a decoder that has lost what it held.
    func restart() {
        hasStarted = false
        for index in places.indices { places[index].order = nil }
    }

    func push(_ packet: RTPPacket, at now: ContinuousClock.Instant) -> [Output] {
        guard let strip = insert(packet, at: now) else { return [] }
        guard strip else { return abandonAll() }
        return drain(at: now)
    }

    /// Gives up on what has been waited for long enough, also on a still desktop where there might
    /// never be another packet.
    func expire(at now: ContinuousClock.Instant) -> [Output] { drain(at: now) }

    /// Takes a packet in. `false` for one that makes no sense, `nil` for one that is not wanted.
    private func insert(_ packet: RTPPacket, at now: ContinuousClock.Instant) -> Bool? {
        var packet = packet
        let start = packet.payload.startIndex
        guard let count = packet.mediaControl?.framePacketCount.map(Int.init), (1...16384).contains(count),
              packet.payload.count >= 5 else { return false }
        let place = Int(packet.ssrc & 15)
        // WayShare puts the DON on *every* fragment, including continuations.
        let isFragment = packet.payload[start] >> 1 & 63 == 49
        let offset = start + (isFragment ? 3 : 2)
        guard place < Self.count, offset + 2 < packet.payload.endIndex else { return false }
        let order = UInt16(packet.payload[offset]) << 8 | UInt16(packet.payload[offset + 1])
        if let next, Int16(bitPattern: order &- next) < 0 {
            // A little behind is a straggler. Further back, the numbering moved on unseen.
            return Int16(bitPattern: order &- next) < -Self.maximumLateness ? false : nil
        }
        packet.payload.removeSubrange(offset..<(offset + 2))
        packet.wantsAcknowledgement = false

        let strip = pending[order] ?? Pending(packet, count: count, place: place, at: now)
        guard strip.packets[packet.sequence] == nil else { return nil }
        guard strip.count == count, strip.timestamp == packet.timestamp, strip.place == place, !strip.isWhole,
              pending.count <= 256, packetCount < 16384, bytes + packet.payload.count <= 16 << 20 else { return false }
        strip.packets[packet.sequence] = packet
        packetCount += 1
        bytes += packet.payload.count
        strip.lastArrival = now
        strip.lowest = Self.earlier(strip.lowest, packet.sequence)
        if Self.earlier(strip.highest, packet.sequence) == strip.highest { strip.highest = packet.sequence }
        // Where the strip must start is known unless one before it went missing.
        if next == order, !places[place].isSuspect, let first = places[place].nextSequence {
            strip.lowest = Self.earlier(strip.lowest, first)
        }
        let isMissingSome = Int(strip.highest &- strip.lowest) + 1 > strip.packets.count
        strip.gapSince = isMissingSome ? strip.gapSince ?? now : nil
        pending[order] = strip
        return true
    }

    private func drain(at now: ContinuousClock.Instant) -> [Output] {
        var output: [Output] = []
        deadline = nil
        while let earliest = pending.keys.min(by: { Int16(bitPattern: $0 &- $1) < 0 }) {
            guard let order = next else {
                // The stream starts at the top of the display, or if that does not come soon, at the
                // earliest strip that did.
                let due = pending.values.map(\.firstArrival).min()! + timing.startupHold
                if pending[earliest]!.isWhole && pending[earliest]!.place == 0 || now >= due {
                    next = earliest
                    // A refresh comes from top to bottom, so the strips above this one are lost.
                    for index in 0..<pending[earliest]!.place { places[index].isSuspect = true }
                    continue
                }
                deadline = due
                break
            }
            if let strip = pending[order], strip.isWhole {
                remove(order)
                next = order &+ 1
                output += deliver(strip, order: order, at: now)
                continue
            }
            let due = giveUpTime(for: order)
            guard now >= due else {
                deadline = due
                break
            }
            output.append(giveUp(order, nextInLine: earliest))
        }
        if pending.isEmpty, let since = frameOpenSince {
            let due = since + Self.silenceHold
            if now >= due {
                // Late strips are still welcome: nothing is skipped.
                frameOpenSince = nil
                output.append(noteMissingStrip())
            } else {
                deadline = due
            }
        }
        return output
    }

    /// When the strip that everything waits for counts as lost: soon after something later came.
    private func giveUpTime(for order: UInt16) -> ContinuousClock.Instant {
        let strip = pending[order]
        let later = pending.filter { $0.key != order }.map(\.value.firstArrival).min()
        let overtaken = [strip?.gapSince, later].compactMap { $0 }.min().map { $0 + timing.reorderHold }
        let silent = strip.map { $0.lastArrival + Self.silenceHold }
        return [overtaken, silent].compactMap { $0 }.min()!
    }

    private func giveUp(_ order: UInt16, nextInLine earliest: UInt16) -> Output {
        frameOpenSince = nil
        guard let strip = pending[order] else {
            next = earliest
            return noteMissingStrip()
        }
        remove(order)
        next = order &+ 1
        return noteDamage(to: strip.place)
    }

    /// A strip of `place` cannot be used, so the next one there does not follow the last.
    private func noteDamage(to place: Int) -> Output {
        places[place].isDamaged = true
        places[place].nextSequence = nil
        if !isIndependent { restart() }
        return .loss
    }

    /// Nothing of a strip arrived. The packet numbers of the strips to come will tell whose it was.
    private func noteMissingStrip() -> Output {
        for index in places.indices { places[index].isSuspect = true }
        if !isIndependent { restart() }
        return .loss
    }

    /// Something in the stream made no sense: nothing waiting can be relied on.
    private func abandonAll() -> [Output] {
        pending.removeAll()
        bytes = 0
        packetCount = 0
        next = nil
        deadline = nil
        frameOpenSince = nil
        return [noteMissingStrip()]
    }

    private func remove(_ order: UInt16) {
        guard let strip = pending.removeValue(forKey: order) else { return }
        packetCount -= strip.packets.count
        for packet in strip.packets.values { bytes -= packet.payload.count }
    }

    private func deliver(_ strip: Pending, order: UInt16, at now: ContinuousClock.Instant) -> [Output] {
        frameOpenSince = nil
        let place = strip.place
        // Every packet is here, so the highest number is the last one's.
        let anchor = strip.packets.first!.key
        let packets = strip.packets.values.sorted { Int16(bitPattern: $0.sequence &- anchor) < Int16(bitPattern: $1.sequence &- anchor) }
        let follows = places[place].nextSequence == packets[0].sequence
        if follows {
            places[place].isSuspect = false
        } else if places[place].nextSequence != nil {
            places[place].isDamaged = true
        }
        places[place].nextSequence = packets.last!.sequence &+ 1

        var assembly = VideoDepacketizer(codec: .hevc, waitsForKeyframe: false)
        var result = VideoDepacketizer.Output.none
        for packet in packets { result = assembly.push(packet) }
        guard case .picture(var unit) = result, let last = unit.nalUnits.indices.last,
              let ends = Self.removeTrailer(from: &unit.nalUnits[last]) else { return [noteDamage(to: place)] }
        unit.strip = .init(index: place, order: order, endsFrame: ends)
        if !ends { frameOpenSince = now }
        guard let prepared = prepare(unit, place: place, followsLast: follows) else { return [] }
        return [.picture(prepared)]
    }

    /// Makes a whole strip one the decoder can take. `nil` while there is nothing it could go on
    /// from.
    private func prepare(_ unit: AccessUnit, place: Int, followsLast: Bool) -> AccessUnit? {
        let sets = unit.nalUnits.filter(Self.isParameterSet)
        if !sets.isEmpty, sets != parameterSets {
            parameterSets = sets
            format = HEVCSliceHeader.Format(parameterSets: sets)
            isIndependent = format != nil
            restart()
        }
        let slices = unit.nalUnits.filter { !Self.isParameterSet($0) }
        guard isIndependent, let format else { return prepareUnchanged(unit, place: place) }
        guard slices.count == 1, let header = HEVCSliceHeader(slices[0], format: format) else {
            return fallBack(unit, place: place)
        }
        if !header.isIntra, followsLast, let before = places[place].senderOrder, !header.isPredicted(from: before) {
            return fallBack(unit, place: place)
        }
        places[place].senderOrder = header.order
        guard header.isIntra || places[place].order != nil else { return nil }

        var unit = unit
        let starts = !hasStarted
        let order = starts ? 0 : lastOrder + 1
        let slice: Data?
        if starts {
            slice = header.startingSequence(slices[0])
        } else {
            // The latest strip of each place stays with the decoder, as WayShare has it.
            let references = places.indices.compactMap { index -> HEVCSliceHeader.Reference? in
                guard let held = places[index].order, index != place || !header.isIntra else { return nil }
                return HEVCSliceHeader.Reference(distance: order - held, isUsed: index == place)
            }.sorted { $0.distance < $1.distance }
            // A part that stands still falls behind until no header can name it. A refresh in good
            // time renews it.
            for index in places.indices where index != place {
                if let held = places[index].order, order - held > oldestReference { places[index].isSuspect = true }
            }
            guard references.allSatisfy({ $0.distance <= HEVCSliceHeader.longestStep }) else {
                restart()
                return nil
            }
            slice = header.following(slices[0], order: order, references: references)
        }
        guard let slice else { return nil }
        unit.nalUnits = (starts ? parameterSets : []) + [slice]
        unit.isKeyframe = starts
        unit.isRefresh = header.isIntra && !starts
        hasStarted = true
        lastOrder = order
        places[place].order = order
        if header.isIntra {
            places[place].isDamaged = false
            places[place].isSuspect = false
        }
        return unit
    }

    /// The stream turned out to predict across places: it can only be decoded as sent.
    private func fallBack(_ unit: AccessUnit, place: Int) -> AccessUnit? {
        isIndependent = false
        restart()
        return prepareUnchanged(unit, place: place)
    }

    /// For a stream that is passed on as it is: from a whole refresh to the next loss.
    private func prepareUnchanged(_ unit: AccessUnit, place: Int) -> AccessUnit? {
        guard unit.isKeyframe || hasStarted else { return nil }
        if unit.isKeyframe {
            // What was lost before it no longer matters, at any place.
            places = places.indices.map { Place(nextSequence: $0 == place ? places[$0].nextSequence : nil) }
            hasStarted = true
        }
        places[place].order = 0
        return unit
    }

    private static func earlier(_ one: UInt16, _ other: UInt16) -> UInt16 {
        Int16(bitPattern: one &- other) < 0 ? one : other
    }

    private static func isParameterSet(_ unit: Data) -> Bool {
        (32...34).contains(unit[unit.startIndex] >> 1 & 63)
    }

    /// The control byte follows the escaped fields in the last slice. Walk only the tail,
    /// accounting for HEVC emulation-prevention bytes even across a fragment boundary.
    private static func removeTrailer(from nal: inout Data) -> Bool? {
        guard let flags = nal.last, [0x10, 0x13, 0x18, 0x1b].contains(flags) else { return nil }
        let length = 7 + (flags & 8 == 0 ? 0 : 4) + (flags & 1 == 0 ? 0 : 8)
        var index = nal.endIndex
        for _ in 0..<length {
            index -= 1
            guard index > nal.startIndex + 2 else { return nil }
            if index >= nal.startIndex + 5, nal[index] <= 3, nal[index - 1] == 3, nal[index - 2] == 0, nal[index - 3] == 0 {
                index -= 1
            }
        }
        nal.removeSubrange(index...)
        return flags & 2 != 0
    }
}
