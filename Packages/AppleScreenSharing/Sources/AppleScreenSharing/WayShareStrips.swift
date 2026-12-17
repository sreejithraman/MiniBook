// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import ARDProtocol
import Foundation

/// WayShare v0.4 uses one HEVC prediction chain across four RTP sources. Each source
/// numbers its packets separately, but the decoding order number (DON) is consecutive
/// across just the strips sent. Owned by one video leg, under the receiver's lock.
final class WayShareStrips {
    private final class Pending {
        let count: Int
        let timestamp: UInt32
        let ssrc: UInt32
        var packets: [UInt16: RTPPacket] = [:]
        var marker: UInt16?
        var intra = false

        init(_ packet: RTPPacket, count: Int) {
            self.count = count
            timestamp = packet.timestamp
            ssrc = packet.ssrc
        }
    }

    private var pending: [UInt16: Pending] = [:]
    private var bytes = 0
    private var packetCount = 0
    private var next: UInt16?
    private var packetNumber: UInt16 = 0
    private var frame: UInt32?
    private(set) var deadline: ContinuousClock.Instant?

    /// Bounded even if the sender omits a marker or a whole strip. Also time out an
    /// unfinished frame on a still desktop where there might never be another packet.
    func expire(at now: ContinuousClock.Instant, decoder: inout VideoDepacketizer) -> VideoDepacketizer.Output {
        guard let deadline, now >= deadline else { return .none }
        return discard(&decoder)
    }

    private func discard(_ decoder: inout VideoDepacketizer) -> VideoDepacketizer.Output {
        pending.removeAll()
        bytes = 0
        packetCount = 0
        deadline = nil
        next = nil
        frame = nil
        decoder = VideoDepacketizer(codec: .hevc)
        return .loss
    }

    func push(_ packet: RTPPacket, at now: ContinuousClock.Instant, decoder: inout VideoDepacketizer) -> [VideoDepacketizer.Output] {
        var packet = packet
        let start = packet.payload.startIndex
        guard let count = packet.mediaControl?.framePacketCount, (1...16384).contains(count),
              packet.payload.count >= 5 else { return [discard(&decoder)] }
        let type = packet.payload[start] >> 1 & 63
        // WayShare puts DONL on *every* FU, including continuation fragments.
        let offset = start + (type == 49 ? 3 : 2)
        guard offset + 2 < packet.payload.endIndex else { return [discard(&decoder)] }
        let don = UInt16(packet.payload[offset]) << 8 | UInt16(packet.payload[offset + 1])
        if let next, Int16(bitPattern: don &- next) < 0 { return [] }
        let nalType = type == 49 ? packet.payload[start + 2] & 63 : type
        packet.payload.removeSubrange(offset..<(offset + 2))
        packet.wantsAcknowledgement = false
        let strip = pending[don] ?? Pending(packet, count: Int(count))
        pending[don] = strip
        guard strip.count == Int(count), strip.timestamp == packet.timestamp, strip.ssrc == packet.ssrc,
              pending.count <= 32, packetCount < 16384, strip.packets.count < strip.count,
              bytes + packet.payload.count <= 16 << 20 else { return [discard(&decoder)] }
        guard strip.packets[packet.sequence] == nil else { return [] }
        strip.packets[packet.sequence] = packet
        packetCount += 1
        bytes += packet.payload.count
        if packet.marker { strip.marker = packet.sequence }
        if (19...21).contains(nalType) { strip.intra = true }
        if deadline == nil || next == don || (next == nil && strip.intra) { deadline = now + .milliseconds(100) }

        // Only the first strip of a full refresh is intra. Later strips can arrive first.
        if strip.ssrc & 15 == 0, strip.intra, strip.packets.count == strip.count, next != don {
            for old in pending.keys where Int16(bitPattern: old &- don) < 0 {
                if let removed = pending.removeValue(forKey: old) {
                    packetCount -= removed.packets.count
                    for packet in removed.packets.values { bytes -= packet.payload.count }
                }
            }
            next = don
            frame = nil
        }

        var output: [VideoDepacketizer.Output] = []
        while let order = next, let ready = pending[order], ready.packets.count == ready.count {
            guard let marker = ready.marker, frame == nil || frame == ready.timestamp else {
                output.append(discard(&decoder))
                break
            }
            let first = marker &- UInt16(ready.count - 1)
            var result = VideoDepacketizer.Output.none
            for offset in 0..<ready.count {
                guard var part = ready.packets[first &+ UInt16(offset)], part.marker == (offset == ready.count - 1) else { break }
                bytes -= part.payload.count
                // Feed the ordinary HEVC depacketizer one contiguous stream, only after
                // verifying all the real packet numbers within the strip.
                part.ssrc &= ~15
                part.sequence = packetNumber
                packetNumber &+= 1
                result = decoder.push(part)
            }
            guard case .picture(var unit) = result, let last = unit.nalUnits.indices.last,
                  let end = Self.removeTrailer(from: &unit.nalUnits[last]) else {
                output.append(discard(&decoder))
                break
            }
            unit.ssrc = ready.ssrc
            unit.strip = .init(index: Int(ready.ssrc & 15), order: order, endsFrame: end)
            output.append(.picture(unit))
            packetCount -= ready.count
            pending.removeValue(forKey: order)
            next = order &+ 1
            frame = end ? nil : ready.timestamp
            deadline = pending.isEmpty && end ? nil : now + .milliseconds(100)
        }
        return output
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
