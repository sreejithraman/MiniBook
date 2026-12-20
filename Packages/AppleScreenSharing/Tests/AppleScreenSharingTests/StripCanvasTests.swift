// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

@testable import AppleScreenSharing
import CoreVideo
import RemoteDesktopCore
@testable import RemoteDesktopDecode
import Testing

@Suite struct StripCanvasTests {
    private static let size = PixelSize(width: 64, height: 64)

    private func strip(_ index: UInt32, level: UInt8, endsFrame: Bool = false, isKeyframe: Bool = false) throws -> DecodedPicture {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, 64, 16, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &made)
        let buffer = try #require(made)
        CVPixelBufferLockBaseAddress(buffer, [])
        memset(CVPixelBufferGetBaseAddress(buffer), Int32(level), CVPixelBufferGetDataSize(buffer))
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return DecodedPicture(
            surface: CVReadOnlyPixelBuffer(unsafeBuffer: buffer), width: 64, height: 16, timestamp: 0,
            source: index | (endsFrame ? 4 : 0) | (isKeyframe ? 8 : 0)
        )
    }

    private func levels(_ picture: DecodedPicture?) -> [UInt8]? {
        picture?.surface.withUnsafeBuffer { buffer in
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
            let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
            return (0..<4).map { base[($0 * 16 + 8) * CVPixelBufferGetBytesPerRow(buffer)] }
        }
    }

    /// Strips may be missing from what is decoded. A frame shows once its last strip is there and
    /// every place has something to show.
    @Test func lostStripsLeaveTheirPlaceAsItWas() throws {
        var canvas = StripCanvas()
        try canvas.take(strip(1, level: 10, isKeyframe: true), size: Self.size)
        try canvas.take(strip(3, level: 30, endsFrame: true), size: Self.size)
        #expect(!canvas.needsSnapshot, "places 0 and 2 have nothing to show")
        try canvas.take(strip(0, level: 1), size: Self.size)
        try canvas.take(strip(2, level: 20), size: Self.size)
        #expect(!canvas.needsSnapshot)
        try canvas.take(strip(3, level: 31, endsFrame: true), size: Self.size)
        #expect(levels(canvas.snapshot()) == [1, 10, 20, 31])

        // The end of this frame is lost; its other strip shows with the next.
        try canvas.take(strip(0, level: 2), size: Self.size)
        #expect(!canvas.needsSnapshot)
        try canvas.take(strip(2, level: 21, endsFrame: true), size: Self.size)
        #expect(levels(canvas.snapshot()) == [2, 10, 21, 31])
    }
}
