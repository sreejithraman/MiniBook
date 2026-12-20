// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import ARDProtocol
import ARDTestSupport
import Foundation
import Testing

/// Parameter sets and slices written bit by bit, as ITU-T H.265 7.3 lays them out.
@Suite struct HEVCSliceHeaderTests {
    private struct Bits {
        private var bits: [Bool] = []

        mutating func flag(_ value: Bool) { bits.append(value) }
        mutating func write(_ value: UInt32, _ count: Int) {
            for shift in (0..<count).reversed() { bits.append(value >> UInt32(shift) & 1 == 1) }
        }
        mutating func unsigned(_ value: UInt32) {
            let length = 32 - (value + 1).leadingZeroBitCount
            write(0, length - 1)
            write(value + 1, length)
        }

        /// The NAL unit: ended with a one and zeros, then `data`, escaped.
        func unit(type: UInt8, data: [UInt8] = []) -> Data {
            var all = bits + [true]
            while !all.count.isMultiple(of: 8) { all.append(false) }
            let bytes = stride(from: 0, to: all.count, by: 8).map { start in
                all[start..<(start + 8)].reduce(UInt8(0)) { $0 << 1 | ($1 ? 1 : 0) }
            }
            var output: [UInt8] = [type << 1, 1]
            var zeros = 0
            for byte in bytes + data {
                if zeros >= 2, byte <= 3 {
                    output.append(3)
                    zeros = 0
                }
                output.append(byte)
                zeros = byte == 0 ? zeros + 1 : 0
            }
            return Data(output)
        }
    }

    /// The choices a stream makes that a slice header depends on.
    struct Stream: Sendable {
        var orderBits: UInt32 = 16
        var hasSAO = true
        var disablesDeblocking = false
        var usesTiles = false
        var usesTemporalVectors = false

        fileprivate var sets: [Data] {
            var sequence = Bits()
            sequence.write(0, 4 + 3 + 1)
            for _ in 0..<96 { sequence.flag(false) } // profile, tier and level
            sequence.unsigned(0)
            sequence.unsigned(1) // 4:2:0
            sequence.unsigned(640)
            sequence.unsigned(96)
            sequence.flag(false)
            sequence.unsigned(0)
            sequence.unsigned(0)
            sequence.unsigned(orderBits - 4)
            sequence.flag(true)
            for value: UInt32 in [4, 0, 0, 0, 0, 0, 3, 0, 0] { sequence.unsigned(value) }
            sequence.flag(false) // scaling lists
            sequence.flag(false)
            sequence.flag(hasSAO)
            sequence.flag(false) // PCM
            sequence.unsigned(0)
            sequence.flag(false)
            sequence.flag(usesTemporalVectors)
            sequence.write(0, 3)

            var picture = Bits()
            picture.unsigned(0)
            picture.unsigned(0)
            picture.write(0, 2 + 3 + 2)
            picture.unsigned(0)
            picture.unsigned(0)
            picture.unsigned(0)
            picture.write(0, 3)
            picture.unsigned(0)
            picture.unsigned(0)
            picture.write(0, 4)
            picture.flag(usesTiles)
            picture.flag(false) // wavefronts
            picture.flag(true) // filters across slices
            picture.flag(true) // deblocking control
            picture.flag(false)
            picture.flag(disablesDeblocking)
            if !disablesDeblocking { picture.unsigned(0); picture.unsigned(0) }
            picture.write(0, 2)
            picture.unsigned(0)
            picture.write(0, 2)
            return [Data([32 << 1, 1, 0, 0]), sequence.unit(type: 33), picture.unit(type: 34)]
        }

        /// A picture predicted from the one `distance` before it.
        fileprivate func slice(order: UInt32, distance: UInt32, usesSAO: Bool = true) -> Data {
            var bits = Bits()
            bits.flag(true)
            bits.unsigned(0)
            bits.unsigned(1) // P
            bits.write(order & (1 << orderBits - 1), Int(orderBits))
            bits.flag(false)
            bits.unsigned(1)
            bits.unsigned(0)
            bits.unsigned(distance - 1)
            bits.flag(true)
            if hasSAO { bits.flag(usesSAO); bits.flag(false) }
            bits.flag(false)
            bits.unsigned(0)
            bits.unsigned(0)
            if hasSAO && usesSAO || !disablesDeblocking { bits.flag(true) }
            return bits.unit(type: 1, data: Self.data)
        }

        fileprivate static let data: [UInt8] = [0xA5, 0, 0, 1, 0x5A, 0, 0, 3, 0x80]
    }

    @Test(arguments: [
        Stream(), Stream(orderBits: 4), Stream(orderBits: 8, hasSAO: false), Stream(disablesDeblocking: true),
        Stream(hasSAO: false, disablesDeblocking: true),
    ], [true, false])
    func aHeaderIsReadAndWrittenAnew(stream: Stream, usesSAO: Bool) throws {
        let format = try #require(HEVCSliceHeader.Format(parameterSets: stream.sets))
        let slice = stream.slice(order: 9, distance: 4, usesSAO: usesSAO)
        let header = try #require(HEVCSliceHeader(slice, format: format))
        #expect(!header.isIntra)
        #expect(header.order == 9)
        #expect(header.references == [.init(distance: 4, isUsed: true)])
        #expect(header.following(slice, order: 9, references: header.references) == slice)
        #expect(header.startingSequence(slice) == nil, "it is not intra")
        // Other numbers change nothing behind the header.
        let other = try #require(header.following(slice, order: 7, references: [.init(distance: 1, isUsed: false), .init(distance: 3, isUsed: true)]))
        #expect(other == stream.sliceAlike(order: 7, usesSAO: usesSAO))
    }

    @Test(arguments: [4, 8, 16] as [UInt32])
    func predictionIsFollowedWhereTheNumbersStartOver(orderBits: UInt32) throws {
        let stream = Stream(orderBits: orderBits)
        let format = try #require(HEVCSliceHeader.Format(parameterSets: stream.sets))
        let first: UInt32 = 1 << orderBits
        let header = try #require(HEVCSliceHeader(stream.slice(order: first, distance: 4), format: format))
        #expect(header.order == 0)
        #expect(header.isPredicted(from: first - 4))
        #expect(!header.isPredicted(from: first - 3))
    }

    @Test func streamsItDoesNotTakeAreRefused() {
        #expect(HEVCSliceHeader.Format(parameterSets: Stream(usesTiles: true).sets) == nil)
        #expect(HEVCSliceHeader.Format(parameterSets: Stream(usesTemporalVectors: true).sets) == nil)
        #expect(HEVCSliceHeader.Format(parameterSets: []) == nil)
        #expect(HEVCSliceHeader.Format(parameterSets: Array(Stream().sets.dropLast())) == nil)
    }

    @Test func referencesNoHeaderCanHoldAreRefused() throws {
        let stream = Stream()
        let format = try #require(HEVCSliceHeader.Format(parameterSets: stream.sets))
        let slice = stream.slice(order: 9, distance: 4)
        let header = try #require(HEVCSliceHeader(slice, format: format))
        let refused: [[UInt32]] = [[], [0], [4, 4], [4, 2], [HEVCSliceHeader.longestStep + 1], Array(1...17)]
        for distances in refused {
            let references = distances.enumerated().map { HEVCSliceHeader.Reference(distance: $1, isUsed: $0 == 0) }
            #expect(header.following(slice, order: 10, references: references) == nil, "\(distances)")
        }
        #expect(header.following(slice.prefix(6), order: 10, references: header.references) == nil, "another unit")
    }

    @Test func damagedUnitsAreRefusedOrReadWithoutHarm() throws {
        let stream = Stream()
        let sets = stream.sets, slice = stream.slice(order: 9, distance: 4)
        let format = try #require(HEVCSliceHeader.Format(parameterSets: sets))
        let headerLength = slice.count - Stream.data.count - 2 // less the two escapes in the data
        for length in 0...headerLength { #expect(HEVCSliceHeader(slice.prefix(length), format: format) == nil, "\(length) bytes") }
        for index in 1...2 {
            for length in 0..<(sets[index].count - 1) {
                var cut = sets
                cut[index] = sets[index].prefix(length)
                #expect(HEVCSliceHeader.Format(parameterSets: cut) == nil, "set \(index), \(length) bytes")
            }
        }
        var generator = SeededGenerator(seed: 1)
        for _ in 0..<5_000 {
            var units = sets + [slice]
            for _ in 0..<Int.random(in: 1...4, using: &generator) {
                let unit = Int.random(in: 1...3, using: &generator)
                units[unit][Int.random(in: 0..<units[unit].count, using: &generator)] = .random(in: .min ... .max, using: &generator)
            }
            guard let format = HEVCSliceHeader.Format(parameterSets: Array(units.prefix(3))),
                  let header = HEVCSliceHeader(units[3], format: format) else { continue }
            _ = header.startingSequence(units[3])
            _ = header.following(units[3], order: 10, references: header.references)
        }
    }
}

private extension HEVCSliceHeaderTests.Stream {
    /// As ``slice(order:distance:usesSAO:)`` with distance 3, also keeping the picture before it.
    func sliceAlike(order: UInt32, usesSAO: Bool) -> Data {
        guard let format = HEVCSliceHeader.Format(parameterSets: sets) else { return Data() }
        let alike = slice(order: order, distance: 3, usesSAO: usesSAO)
        return HEVCSliceHeader(alike, format: format)?.following(
            alike, order: order, references: [.init(distance: 1, isUsed: false), .init(distance: 3, isUsed: true)]
        ) ?? Data()
    }
}
