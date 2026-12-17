// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import ARDProtocol
import CoreVideo
import RemoteDesktopCore
import RemoteDesktopDecode

/// The decoder returns its caller's source tag with each picture. Keep the strip identity
/// there, since all strips of a display frame have the same presentation timestamp.
struct StripCanvas {
    static func source(for unit: AccessUnit) -> UInt32 {
        guard let strip = unit.strip else { return unit.ssrc }
        var tag = UInt32(strip.order) << 16 | UInt32(strip.index)
        if strip.endsFrame { tag |= 4 }
        if unit.isKeyframe { tag |= 8 }
        return tag
    }

    enum Failure: Error { case missingStrip, invalidSizeOrFormat }

    private var strips = [CVReadOnlyPixelBuffer?](repeating: nil, count: 4)
    private var next: UInt16?
    private var buffers = SnapshotBuffers()
    private var changed = DamageRegion()
    private var pending: (picture: DecodedPicture, size: PixelSize, bands: [CVReadOnlyPixelBuffer?])?
    var retryScheduled = false
    var needsSnapshot: Bool { pending != nil }

    /// Hold the latest surface for each band. A sparse update can end on any band.
    /// A missing decoded picture invalidates the chain, including the unchanged bands.
    mutating func take(_ picture: DecodedPicture, size: PixelSize) throws(Failure) {
        let order = UInt16(picture.source >> 16)
        let index = Int(picture.source & 3)
        if picture.source & 8 != 0 {
            strips = Array(repeating: nil, count: 4)
            next = order
            changed = .full(size)
        }
        let height = (size.height + 63) / 64 * 16
        guard next == order else { throw .missingStrip }
        guard picture.height == height, picture.width == size.width,
              picture.surface.withUnsafeBuffer({ CVPixelBufferGetPixelFormatType($0) == kCVPixelFormatType_32BGRA }) else { throw .invalidSizeOrFormat }
        next = order &+ 1
        strips[index] = picture.surface
        changed.add(PixelRect(x: 0, y: index * height, width: size.width, height: height))
        guard picture.source & 4 != 0 else { return }
        guard strips.allSatisfy({ $0 != nil }) else { throw .missingStrip }
        for rect in changed.rectangles { buffers.noteChange(in: rect) }
        changed = DamageRegion()
        // Keep a complete frame apart from any strips arriving for the next one.
        pending = (picture, size, strips)
    }

    mutating func snapshot() -> DecodedPicture? {
        guard let (picture, size, bands) = pending,
              let output = buffers.buffer(for: PixelRect(x: 0, y: 0, width: size.width, height: size.height)),
              fill(output, bands: bands, size: size, height: picture.height) else { return nil }
        pending = nil
        var frame = picture
        frame.height = size.height
        frame.surface = output.finish()
        return frame
    }

    private func fill(_ output: SnapshotBuffers.Snapshot, bands: [CVReadOnlyPixelBuffer?], size: PixelSize, height: Int) -> Bool {
        let buffer = output.buffer
        guard CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let target = CVPixelBufferGetBaseAddress(buffer) else { return false }
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        for (index, strip) in bands.enumerated() {
            let y = index * height
            guard y < size.height else { break }
            if index == 0 { strip?.withUnsafeBuffer { CVBufferPropagateAttachments($0, buffer) } }
            let band = PixelRect(x: 0, y: y, width: size.width, height: height)
            guard output.stale.rectangles.contains(where: { $0.intersects(band) }) else { continue }
            let copied = strip?.withUnsafeBuffer { source in
                guard CVPixelBufferGetWidth(source) == size.width, CVPixelBufferGetHeight(source) == height,
                      CVPixelBufferLockBaseAddress(source, .readOnly) == kCVReturnSuccess else { return false }
                defer { CVPixelBufferUnlockBaseAddress(source, .readOnly) }
                guard let base = CVPixelBufferGetBaseAddress(source) else { return false }
                let pitch = CVPixelBufferGetBytesPerRow(source)
                for row in 0..<min(height, size.height - y) {
                    (target + (y + row) * stride).copyMemory(from: base + row * pitch, byteCount: size.width * 4)
                }
                return true
            }
            if copied != true { return false }
        }
        return true
    }
}
