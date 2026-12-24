// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import CoreMedia
import RemoteDesktopCore
import Testing
@testable import RemoteDesktopRender

@MainActor
@Suite(.timeLimit(.minutes(10))) struct PictureInPictureFeedTests {
    private func enqueued(_ feed: PictureInPictureFeed, reaches count: Int) async throws {
        while feed.enqueuedCount < count { try await Task.sleep(for: .milliseconds(5)) }
    }

    @Test func theSampleIsTheFramesOwnSurfaceShownAtOnce() throws {
        let frame = try makeFrame(width: 64, height: 40) { _, _ in .red }
        let sample = try #require(PictureInPictureFeed.sample(of: frame))
        let image = try #require(CMSampleBufferGetImageBuffer(sample))
        #expect(frame.surface.withUnsafeBuffer { $0 === image }, "no copy")
        let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]]
        #expect(attachments?.first?[kCMSampleAttachmentKey_DisplayImmediately] as? Bool == true)
    }

    /// A picture kept by a layer nobody sees is one the back end cannot use for the next.
    @Test func whileAtRestTheLayerHoldsOnlyASmallStandInOfTheSameShape() throws {
        let sample = try #require(PictureInPictureFeed.standIn(for: PixelSize(width: 2560, height: 1600)))
        let image = try #require(CMSampleBufferGetImageBuffer(sample))
        #expect(CVPixelBufferGetWidth(image) == 256)
        #expect(CVPixelBufferGetHeight(image) == 160)
    }

    @Test func aFrameIsLetGoAtRest() async throws {
        let feed = PictureInPictureFeed()
        feed.submit(try makeFrame(width: 64, height: 40) { _, _ in .red })
        try await enqueued(feed, reaches: 1)
        feed.rest()
        feed.refresh()
        try await enqueued(feed, reaches: 2)
        feed.rest()
        try await enqueued(feed, reaches: 3)
    }

    /// Full-rate video into a layer nobody sees would cost power all session long.
    @Test func theLayerFollowsEveryFrameOnlyWhileLive() async throws {
        let feed = PictureInPictureFeed()
        feed.submit(try makeFrame(width: 64, height: 40) { _, _ in .red })
        try await enqueued(feed, reaches: 1)
        for _ in 0..<5 { feed.submit(try makeFrame(width: 64, height: 40) { _, _ in .green }) }
        feed.submit(try makeFrame(width: 80, height: 40) { _, _ in .green })
        try await enqueued(feed, reaches: 2)
        #expect(feed.enqueuedCount == 2, "the first frame and the new size")

        feed.setLive(true)
        try await enqueued(feed, reaches: 3)
        feed.submit(try makeFrame(width: 80, height: 40) { _, _ in .blue })
        try await enqueued(feed, reaches: 4)
    }

    /// Three buffers is what a back end has. The renderer's last picture may not keep one of them.
    @Test func aSuspendedRendererLetsGoOfThePictureItDrew() throws {
        let renderer = DisplayRenderer()
        renderer.setGeometry(RenderGeometry(viewSize: CGSize(width: 64, height: 40), deviceScale: 1, contentFrame: CGRect(x: 0, y: 0, width: 64, height: 40)))
        weak var drawn: CVPixelBuffer?
        try autoreleasepool {
            let frame = try makeFrame(width: 64, height: 40) { _, _ in .red }
            frame.surface.withUnsafeBuffer { drawn = $0 }
            renderer.submit(frame)
            _ = renderer.renderOffscreen(pixelWidth: 64, pixelHeight: 40)
            renderer.suspendDrawing()
        }
        autoreleasepool { renderer.submit(try! makeFrame(width: 64, height: 40) { _, _ in .green }) }
        #expect(drawn == nil)
    }

    @Test func waitingForAFrameAfterTheLastOneIsNotAnsweredByTheLastOne() async throws {
        let renderer = DisplayRenderer()
        renderer.submit(try makeFrame(width: 64, height: 40) { _, _ in .red })
        let shown = renderer.frameCount
        let waiting = Task { await renderer.frame(after: shown); return renderer.frameCount }
        try await Task.sleep(for: .milliseconds(20))
        renderer.submit(try makeFrame(width: 64, height: 40) { _, _ in .green })
        #expect(await waiting.value == shown + 1)
    }

    @Test func theRendererHandsFramesOnWhileItsDrawingIsSuspended() async throws {
        let renderer = DisplayRenderer()
        let feed = PictureInPictureFeed()
        renderer.setFrameTap { feed.submit($0) }
        feed.setLive(true)
        renderer.suspendDrawing()
        renderer.submit(try makeFrame(width: 64, height: 40) { _, _ in .red })
        try await enqueued(feed, reaches: 1)
    }
}
