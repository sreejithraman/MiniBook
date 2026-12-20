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
/// Thread-safe. Until ``setLive(_:)`` the layer holds a picture only so that it has one to start
/// from: the first, the first of every new size, and the latest at each ``refresh()``.
public final class PictureInPictureFeed: Sendable {
    private struct State {
        var latest: DisplayFrame?
        var isLive = false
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
        scheduleEnqueue()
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
        let frame = state.withLock { state in
            state.isEnqueueScheduled = false
            return state.latest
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
        guard let sample = Self.sample(of: frame) else { return }
        renderer.enqueue(sample)
        state.withLock { state in
            state.shownSize = frame.pixelSize
            state.enqueued += 1
        }
    }

    /// The frame's surface as a sample to be shown at once.
    static func sample(of frame: DisplayFrame) -> CMSampleBuffer? {
        var result: CMSampleBuffer?
        frame.surface.withUnsafeBuffer { buffer in
            var format: CMVideoFormatDescription?
            guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: buffer, formatDescriptionOut: &format) == noErr,
                  let format
            else { return }
            var timing = CMSampleTimingInfo(
                duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid
            )
            CMSampleBufferCreateReadyWithImageBuffer(
                allocator: kCFAllocatorDefault, imageBuffer: buffer, formatDescription: format, sampleTiming: &timing, sampleBufferOut: &result
            )
        }
        if let result, let attachments = CMSampleBufferGetSampleAttachmentsArray(result, createIfNecessary: true) as? [NSMutableDictionary] {
            attachments.first?[kCMSampleAttachmentKey_DisplayImmediately] = true
        }
        return result
    }
}
