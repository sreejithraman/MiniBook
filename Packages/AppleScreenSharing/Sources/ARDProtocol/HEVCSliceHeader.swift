// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

public import Foundation

/// The few fields of an HEVC picture's slice header that say which pictures it is predicted from,
/// and the means to write them anew (ITU-T H.265, 7.3.6.1).
///
/// Only the header changes: the coded picture data behind it starts on a byte of its own and does
/// not depend on what the header says about other pictures. So a picture can be numbered afresh, be
/// made to start a sequence when it is intra, and be predicted from another picture than the sender
/// had in mind.
///
/// Takes only the plain streams a screen encoder makes: one slice a picture, short-term references
/// written out in each header, no tiles, no wavefronts, no temporal motion vectors. Anything else
/// is refused rather than guessed at.
public struct HEVCSliceHeader: Sendable, Equatable {
    /// What of the sequence and picture parameter sets a slice header depends on.
    public struct Format: Sendable, Equatable {
        var orderBits = 16
        var hasSAO = false
        var isMonochrome = false
        var pictureSet: UInt32 = 0
        var hasOutputFlag = false
        var extraBits = 0
        var hasCABACChoice = false
        var defaultReferences: UInt32 = 1
        var hasChromaOffsets = false
        var overridesDeblocking = false
        var disablesDeblocking = false
        var filtersAcrossSlices = false

        /// `nil` when the sets are missing, damaged, or of a stream this type does not take.
        public init?(parameterSets: [Data]) {
            func only(_ type: UInt8) -> Data? {
                let found = parameterSets.filter { $0.count > 2 && HEVCNAL.type($0[$0.startIndex]) == type }
                return found.count == 1 ? found[0] : nil
            }
            guard let sequence = only(HEVCNAL.sps), let picture = only(HEVCNAL.pps),
                  readSequence(sequence), readPicture(picture) else { return nil }
        }

        private mutating func readSequence(_ unit: Data) -> Bool {
            var bits = HeaderReader(escaped: unit.dropFirst(2), limit: 256)
            bits.skip(4)
            // Sub-layers add fields of their own; a live screen has none.
            guard bits.read(3) == 0 else { return false }
            bits.skip(1 + 96) // temporal nesting; profile, tier and level
            _ = bits.unsigned()
            let chroma = bits.unsigned()
            if chroma == 3, bits.flag() { return false } // separate colour planes
            isMonochrome = chroma == 0
            _ = (bits.unsigned(), bits.unsigned()) // width, height
            if bits.flag() { for _ in 0..<4 { _ = bits.unsigned() } } // conformance window
            _ = (bits.unsigned(), bits.unsigned()) // bit depths
            let order = bits.unsigned() + 4
            guard order <= 16 else { return false }
            orderBits = Int(order)
            bits.skip(1)
            for _ in 0..<3 { _ = bits.unsigned() } // decoded picture buffer
            for _ in 0..<6 { _ = bits.unsigned() } // block sizes and depths
            guard !bits.flag() else { return false } // scaling lists
            bits.skip(1)
            hasSAO = bits.flag()
            guard !bits.flag() else { return false } // PCM
            // Reference sets the headers would only name, and long-term ones.
            guard bits.unsigned() == 0, !bits.flag() else { return false }
            guard !bits.flag() else { return false } // temporal motion vectors
            return !bits.overran
        }

        private mutating func readPicture(_ unit: Data) -> Bool {
            var bits = HeaderReader(escaped: unit.dropFirst(2), limit: 256)
            pictureSet = bits.unsigned()
            _ = bits.unsigned()
            bits.skip(1) // dependent slices: of no account to a picture's first slice
            hasOutputFlag = bits.flag()
            extraBits = Int(bits.read(3))
            bits.skip(1)
            hasCABACChoice = bits.flag()
            defaultReferences = bits.unsigned() &+ 1
            _ = bits.unsigned()
            _ = bits.signed()
            bits.skip(2)
            if bits.flag() { _ = bits.unsigned() } // quantizer changes
            _ = (bits.signed(), bits.signed())
            hasChromaOffsets = bits.flag()
            guard !bits.flag() else { return false } // weighted prediction
            bits.skip(2)
            guard !bits.flag(), !bits.flag() else { return false } // tiles, wavefronts
            filtersAcrossSlices = bits.flag()
            if bits.flag() {
                overridesDeblocking = bits.flag()
                disablesDeblocking = bits.flag()
                if !disablesDeblocking { _ = (bits.signed(), bits.signed()) }
            }
            guard !bits.flag() else { return false } // scaling lists
            bits.skip(1)
            _ = bits.unsigned()
            // Header extensions and everything later versions of the standard added.
            guard !bits.flag(), !bits.flag() else { return false }
            return !bits.overran
        }
    }

    /// A picture another one may be predicted from, by how far back in the numbering it lies.
    public struct Reference: Sendable, Equatable {
        public var distance: UInt32
        /// Whether this picture is predicted from it, rather than only leaving it for later ones.
        public var isUsed: Bool

        public init(distance: UInt32, isUsed: Bool) {
            self.distance = distance
            self.isUsed = isUsed
        }
    }

    /// The furthest one reference may lie behind the one before it.
    public static let longestStep: UInt32 = 1 << 15

    public let isIntra: Bool
    /// The picture's number, of which the header carries the low bits; 0 starts a sequence.
    public let order: UInt32
    public let references: [Reference]

    private let format: Format
    private let nuhLayerAndTemporalID: UInt8
    private let sliceType: UInt32
    private let extraBits: UInt32
    private let isOutput: Bool
    /// Everything after the references, bit by bit, and where the picture data starts.
    private let rest: [Bool]
    private let dataStart: Int

    /// `nil` for anything but the one slice of a whole picture, as ``Format`` describes it.
    public init?(_ unit: Data, format: Format) {
        guard unit.count > 4 else { return nil }
        let type = HEVCNAL.type(unit[unit.startIndex])
        let isSequenceStart = type == HEVCNAL.idrWithRADL || type == HEVCNAL.idrNoLP
        guard type <= 1 || isSequenceStart || type == HEVCNAL.cra else { return nil }
        var bits = HeaderReader(escaped: unit.dropFirst(2), limit: 128)
        guard bits.flag() else { return nil }
        if type >= 16 { bits.skip(1) }
        guard bits.unsigned() == format.pictureSet else { return nil }
        extraBits = bits.read(format.extraBits)
        sliceType = bits.unsigned()
        guard sliceType == 1 || sliceType == 2 else { return nil } // P or I
        isIntra = sliceType == 2
        isOutput = format.hasOutputFlag ? bits.flag() : true
        var references: [Reference] = []
        if isSequenceStart {
            order = 0
        } else {
            order = bits.read(format.orderBits)
            guard !bits.flag() else { return nil }
            let before = bits.unsigned()
            guard before <= 16, bits.unsigned() == 0 else { return nil }
            var distance: UInt32 = 0
            for _ in 0..<before {
                distance &+= bits.unsigned() &+ 1
                references.append(Reference(distance: distance, isUsed: bits.flag()))
            }
        }
        self.references = references
        guard !bits.overran else { return nil }

        let start = bits.position
        var usesSAO = false
        if format.hasSAO { usesSAO = bits.read(format.isMonochrome ? 1 : 2) != 0 }
        if !isIntra {
            let count = bits.flag() ? bits.unsigned() &+ 1 : format.defaultReferences
            // One picture to predict from, so that another can take its place.
            guard count == 1, references.count(where: \.isUsed) == 1 else { return nil }
            if format.hasCABACChoice { bits.skip(1) }
            _ = bits.unsigned()
        }
        _ = bits.signed()
        if format.hasChromaOffsets { _ = (bits.signed(), bits.signed()) }
        var disablesDeblocking = format.disablesDeblocking
        if format.overridesDeblocking, bits.flag() {
            disablesDeblocking = bits.flag()
            if !disablesDeblocking { _ = (bits.signed(), bits.signed()) }
        }
        if format.filtersAcrossSlices, usesSAO || !disablesDeblocking { bits.skip(1) }
        guard !bits.overran else { return nil }
        rest = bits.bits(from: start)
        // The header ends with a one and then zeros up to the next byte; anything else means it was
        // not understood.
        guard bits.flag() else { return nil }
        while !bits.position.isMultiple(of: 8) { guard !bits.flag() else { return nil } }
        guard !bits.overran, let end = bits.sourceOffset else { return nil }
        dataStart = 2 + end
        guard dataStart < unit.count else { return nil }
        self.format = format
        nuhLayerAndTemporalID = unit[unit.startIndex + 1]
    }

    /// Whether this picture is predicted from the one numbered `order`, as far as the bits a header
    /// carries tell.
    public func isPredicted(from order: UInt32) -> Bool {
        let mask: UInt32 = 1 << UInt32(format.orderBits) - 1
        return references.contains { $0.isUsed && (self.order &- $0.distance) & mask == order & mask }
    }

    /// `unit`, which this header was read from, as the first picture of a sequence.
    public func startingSequence(_ unit: Data) -> Data? {
        guard isIntra, unit.count > dataStart else { return nil }
        return write(unit, type: HEVCNAL.idrWithRADL) { _ in }
    }

    /// `unit`, which this header was read from, numbered `order` and with these references, the
    /// nearest first. An intra picture uses none of them; any other uses exactly one. `nil` for
    /// references no header can hold.
    public func following(_ unit: Data, order: UInt32, references: [Reference]) -> Data? {
        guard unit.count > dataStart, references.count <= 16, references.count(where: \.isUsed) == (isIntra ? 0 : 1),
              zip([0] + references.map(\.distance), references).allSatisfy({ $0 < $1.distance && $1.distance - $0 <= Self.longestStep })
        else { return nil }
        return write(unit, type: 1) { bits in
            bits.write(order & (1 << UInt32(format.orderBits) - 1), count: format.orderBits)
            bits.write(0, count: 1)
            bits.unsigned(UInt32(references.count))
            bits.unsigned(0)
            var previous: UInt32 = 0
            for reference in references {
                bits.unsigned(reference.distance - previous - 1)
                bits.write(reference.isUsed ? 1 : 0, count: 1)
                previous = reference.distance
            }
        }
    }

    private func write(_ unit: Data, type: UInt8, references: (inout HeaderWriter) -> Void) -> Data {
        var bits = HeaderWriter()
        bits.write(1, count: 1)
        if type >= 16 { bits.write(0, count: 1) }
        bits.unsigned(format.pictureSet)
        bits.write(extraBits, count: format.extraBits)
        bits.unsigned(sliceType)
        if format.hasOutputFlag { bits.write(isOutput ? 1 : 0, count: 1) }
        references(&bits)
        for bit in rest { bits.write(bit ? 1 : 0, count: 1) }
        bits.align()
        var output = Data(capacity: unit.count + 16)
        output.append(type << 1 | unit[unit.startIndex] & 1)
        output.append(nuhLayerAndTemporalID)
        output.append(bits.escaped)
        // The last byte of a header is never zero, so the data's own escapes still hold.
        output.append(unit[(unit.startIndex + dataStart)...])
        return output
    }
}

/// Reads the start of a NAL unit's payload, without its emulation prevention bytes.
private struct HeaderReader {
    private var bytes: [UInt8] = []
    /// Where each byte was in the escaped payload.
    private var offsets: [Int] = []
    private(set) var position = 0
    private(set) var overran = false

    init(escaped payload: Data, limit: Int) {
        var zeros = 0
        for (offset, byte) in payload.enumerated() {
            guard bytes.count < limit else { break }
            if zeros >= 2, byte == 3 {
                zeros = 0
                continue
            }
            zeros = byte == 0 ? zeros + 1 : 0
            bytes.append(byte)
            offsets.append(offset)
        }
    }

    /// Where the next byte lies in the escaped payload, once on a byte boundary.
    var sourceOffset: Int? {
        position.isMultiple(of: 8) && position > 0 && position / 8 <= offsets.count ? offsets[position / 8 - 1] + 1 : nil
    }

    private func bit(at position: Int) -> Bool { bytes[position / 8] >> (7 - position % 8) & 1 == 1 }

    mutating func flag() -> Bool {
        guard position < bytes.count * 8 else {
            overran = true
            return false
        }
        defer { position += 1 }
        return bit(at: position)
    }

    mutating func read(_ count: Int) -> UInt32 {
        var value: UInt32 = 0
        for _ in 0..<count { value = value << 1 | (flag() ? 1 : 0) }
        return value
    }

    mutating func skip(_ count: Int) { for _ in 0..<count { _ = flag() } }

    /// An Exp-Golomb number. Longer than any a header may hold counts as running out.
    mutating func unsigned() -> UInt32 {
        var zeros = 0
        while !flag() {
            zeros += 1
            guard !overran, zeros <= 20 else {
                overran = true
                return 0
            }
        }
        return 1 << UInt32(zeros) - 1 + read(zeros)
    }

    mutating func signed() -> Int32 {
        let value = Int32(unsigned())
        return value.isMultiple(of: 2) ? -value / 2 : value / 2 + 1
    }

    func bits(from start: Int) -> [Bool] { (start..<position).map(bit) }
}

private struct HeaderWriter {
    private var bytes: [UInt8] = []
    private var count = 0

    mutating func write(_ value: UInt32, count bits: Int) {
        for shift in (0..<bits).reversed() {
            if count.isMultiple(of: 8) { bytes.append(0) }
            if value >> UInt32(shift) & 1 == 1 { bytes[count / 8] |= 1 << (7 - count % 8) }
            count += 1
        }
    }

    mutating func unsigned(_ value: UInt32) {
        let length = 32 - (value + 1).leadingZeroBitCount
        write(0, count: length - 1)
        write(value + 1, count: length)
    }

    mutating func align() {
        write(1, count: 1)
        count = bytes.count * 8
    }

    var escaped: Data {
        var output = Data(capacity: bytes.count + 4)
        var zeros = 0
        for byte in bytes {
            if zeros >= 2, byte <= 3 {
                output.append(3)
                zeros = 0
            }
            output.append(byte)
            zeros = byte == 0 ? zeros + 1 : 0
        }
        return output
    }
}
