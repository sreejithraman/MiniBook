// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import ARDProtocol
import Foundation

/// Five synthetic 640 × 96 pictures encoded together with x265 (4:2:0, no B frames or
/// scene cuts). Red, green, blue and white open a 640 × 360 screen. Yellow replaces green.
/// The first three NALs are VPS, SPS and PPS. Only the first picture is intra.
enum WayShareVideo {
    static let units = [
        "QAEMAf//AWAAAAMAkAAAAwAAAwA8ugJA",
        "QgEBAWAAAAMAkAAAAwAAAwA8oAUCBhZbpKTC5oCAAAADAIAAAAyE",
        "RAHAc8GJ",
        "KAGsdZZJgCQr/4IJ+KsFs6Cd/ymfE0AAARkOv5TPiaAAAAa8EV4xkAAAAwADjg==",
        "AgHQCXiDrLZskJ6WjJ1/sz3+GKhR16HXw8JR8AAAfsCJmBy5iPCUfAAAAwC8gICOYjwlHwAAAwABUQ==",
        "AgHQEf4g4y3dkJ6X/3EUj0pN7+YS0j10wh6dsUAAANeAhjTVMJgWz93kAAADAJ2AgOCi8/deQAAAAwA/wA==",
        "AgHQGf4g4ywZj8VHyQ7ZjaIx1+UjGAAAPmCKP0Rjr8pGMAAAAwK6gZjr8pGMAAADAAVU",
        "AgHQIf4g6y1ZJql/3OX/Skr/+wvZwxtjEjWxLgAEVJFoktUiEjWxLgAAFXCFd2MSNbEuAAADAJWA"
    ].map { Data(base64Encoded: $0)! }

    /// WayShare v0.4 sends the same decoding order number on an aggregation packet and
    /// every fragment, and an escaped control trailer inside the last slice of each strip.
    static func packets(_ number: Int, base: UInt32 = 0x1230, start: UInt16 = 65534, cycle: UInt16 = 0) -> [Data] {
        let index = number == 4 ? 1 : number
        let last = number >= 3
        let don = start &+ (cycle &* 4) &+ UInt16(number)
        let order = Data([UInt8(don >> 8), UInt8(truncatingIfNeeded: don)])
        var payloads = [Data]()
        if number < 4 {
            var parameters = WireWriter()
            parameters.bytes(Data([96, 1]) + order)
            for unit in units.prefix(3) {
                parameters.u16(UInt16(unit.count))
                parameters.bytes(unit)
            }
            payloads.append(parameters.data)
        }
        var slice = units[3 + number]
        var trailer = WireWriter()
        if last { trailer.u32(0); trailer.u16(640); trailer.u16(360) }
        if number < 4 { trailer.u16(640); trailer.u16(360) }
        trailer.u16(0)
        trailer.u16(UInt16(index * 96))
        trailer.u16(0)
        trailer.u8(0x10 | (last ? 3 : 0) | (number < 4 ? 8 : 0))
        for byte in trailer.data {
            if byte <= 3, slice.suffix(2) == Data([0, 0]) { slice.append(3) }
            slice.append(byte)
        }
        if number == 1 {
            let type = slice[0] >> 1
            payloads.append(Data([98, 1, 0x80 | type]) + order + slice[2..<28])
            payloads.append(Data([98, 1, 0x40 | type]) + order + slice[28...])
        } else {
            payloads.append(slice.prefix(2) + order + slice.dropFirst(2))
        }
        return payloads.enumerated().map { offset, payload in
            var packet = WireWriter()
            packet.u8(0x90)
            packet.u8(100 | (offset == payloads.count - 1 ? 0x80 : 0))
            packet.u16(UInt16(1000 + index * 100 + (number == 4 ? 3 : 0) + offset) &+ (cycle &* 8))
            packet.u32(UInt32(cycle) * 1600 + (number == 4 ? 1800 : 1000))
            packet.u32(base + UInt32(index))
            packet.u16(0x9311)
            packet.u16(1)
            packet.u16(UInt16(payloads.count))
            packet.u16(number == 4 ? 2 : 1)
            packet.bytes(payload)
            return packet.data
        }
    }
}
