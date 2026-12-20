// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

public import AVFoundation
import CoreMedia
public import RemoteDesktopCore
import Synchronization

/// Shows a display's frames in a sample buffer layer, which is what Picture in Picture can show.
///
/// The ``DisplayRenderer`` cannot draw there: iOS ends an app that uses the GPU in the background.
/// This layer takes the frames' own surfaces, which the system composes. The remote pointer, which
/// the renderer draws, is not in them.
///
/// Thread-safe. While nobody is about to see it the layer holds a small black stand-in of the
/// picture's shape: a back end has few buffers for its pictures (`SnapshotBuffers`), and one kept
/// here all session would hold up the picture on screen. ``refresh()`` puts the latest picture in
/// its place, ``setLive(_:)`` every one, and ``rest()`` the stand-in again.
public final class PictureInPictureFeed: Sendable {
    private struct State {
        var latest: DisplayFrame?
        var isLive = false
        /// The layer holds the stand-in.
        var isResting = true
        /// The size of the picture last handed to the layer.
        var shownSize: PixelSize?
        var isEnqueueScheduled = false
        var enqueued = 0
    }

    /// `@unchecked Sendable`: the layer is handed out on the main actor only. Besides that the feed
    /// uses its `sampleBufferRenderer`, which takes samples from any one thread at a time, on `queue`.
    private final class LayerBox: @unchecked Sendable {
        let layer = AVSampleBufferDisplayLayer()
        let renderer: AVSampleBufferVideoRenderer

        @MainActor init() {
            renderer = layer.sampleBufferRenderer
            layer.videoGravity = .resizeAspect
        }
    }

    private let state = Mutex(State())
    private let queue = DispatchQueue(label: "world.sree.minibook.picture-in-picture", qos: .userInitiated, autoreleaseFrequency: .workItem)
    private let box: LayerBox
    /// How soon a layer that could take no sample is tried again.
    private static let retryDelay = DispatchTimeInterval.milliseconds(30)

    @MainActor public init() {
        box = LayerBox()
    }

    /// The layer for the Picture in Picture controller. It has to be in a window, behind whatever
    /// shows the session there.
    @MainActor public var layer: AVSampleBufferDisplayLayer { box.layer }

    /// Offers a frame; see ``DisplayRenderer/setFrameTap(_:)``.
    public func submit(_ frame: DisplayFrame) {
        let isWanted = state.withLock { state in
            state.latest = frame
            return state.isLive || state.shownSize != frame.pixelSize
        }
        if isWanted { scheduleEnqueue() }
    }

    /// Whether the layer follows every frame: while the Picture in Picture window is up.
    public func setLive(_ live: Bool) {
        state.withLock { $0.isLive = live }
        if live { refresh() }
    }

    /// Brings the layer up to the latest frame.
    public func refresh() {
        state.withLock { $0.isResting = false }
        scheduleEnqueue()
    }

    /// Lets go of the picture: the window is closed and is not about to open.
    public func rest() {
        let changed = state.withLock { state in
            defer { state.isResting = true }
            return !state.isResting
        }
        if changed { scheduleEnqueue() }
    }

    /// How many pictures the layer has been given. For tests.
    var enqueuedCount: Int { state.withLock { $0.enqueued } }

    /// Frames that arrive while an enqueue is pending collapse into it.
    private func scheduleEnqueue(after delay: DispatchTimeInterval = .nanoseconds(0)) {
        let shouldSchedule = state.withLock { state in
            guard !state.isEnqueueScheduled, state.latest != nil else { return false }
            state.isEnqueueScheduled = true
            return true
        }
        guard shouldSchedule else { return }
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in self?.enqueueLatest() }
    }

    private func enqueueLatest() {
        let (frame, isResting) = state.withLock { state in
            state.isEnqueueScheduled = false
            return (state.latest, state.isResting)
        }
        guard let frame else { return }
        let renderer = box.renderer
        // After a trip to the background the layer may have lost what it had.
        if renderer.status == .failed || renderer.requiresFlushToResumeDecoding { renderer.flush() }
        guard renderer.isReadyForMoreMediaData else {
            // A still desktop sends nothing more: without another try the old picture would stay.
            scheduleEnqueue(after: Self.retryDelay)
            return
        }
        guard let sample = isResting ? Self.standIn(for: frame.pixelSize) : Self.sample(of: frame) else { return }
        renderer.enqueue(sample)
        state.withLock { state in
            state.shownSize = frame.pixelSize
            state.enqueued += 1
        }
    }

    /// The frame's surface as a sample to be shown at once.
    static func sample(of frame: DisplayFrame) -> CMSampleBuffer? {
        var result: CMSampleBuffer?
        frame.surface.withUnsafeBuffer { result = sample(of: $0) }
        return result
    }

    /// A black picture of the same shape, at most 256 pixels on its longer side.
    static func standIn(for size: PixelSize) -> CMSampleBuffer? {
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = min(1, 256 / Double(max(size.width, size.height)))
        let (width, height) = (max(2, Int(Double(size.width) * scale)), max(2, Int(Double(size.height) * scale)))
        var created: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary
        guard CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, attributes, &created) == kCVReturnSuccess,
              let created, CVPixelBufferLockBaseAddress(created, []) == kCVReturnSuccess
        else { return nil }
        if let base = CVPixelBufferGetBaseAddress(created) { memset(base, 0, CVPixelBufferGetDataSize(created)) }
        CVPixelBufferUnlockBaseAddress(created, [])
        return sample(of: created)
    }

    private static func sample(of buffer: CVPixelBuffer) -> CMSampleBuffer? {
        var format: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: buffer, formatDescriptionOut: &format) == noErr,
              let format
        else { return nil }
        var timing = CMSampleTimingInfo(
            duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid
        )
        var result: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: buffer, formatDescription: format, sampleTiming: &timing, sampleBufferOut: &result
        )
        if let result, let attachments = CMSampleBufferGetSampleAttachmentsArray(result, createIfNecessary: true) as? [NSMutableDictionary] {
            attachments.first?[kCMSampleAttachmentKey_DisplayImmediately] = true
        }
        return result
    }
}
