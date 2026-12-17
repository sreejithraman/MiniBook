// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
@testable import RemoteDesktopRender
import RemoteDesktopSimulated
import Testing

/// A chunk of a constant-amplitude 1 kHz tone.
private func tone(frames: Int = 480, sampleRate: Double = 48_000, channels: Int = 2, amplitude: Float = 0.5, at time: ContinuousClock.Instant = .now) -> AudioChunk {
    var samples = [Float32](repeating: 0, count: frames * channels)
    for frame in 0..<frames {
        let value = amplitude * Float(sin(2 * Double.pi * 1000 * Double(frame) / sampleRate))
        for channel in 0..<channels {
            samples[frame * channels + channel] = value
        }
    }
    return AudioChunk(
        sampleRate: sampleRate,
        channelCount: channels,
        samples: samples.withUnsafeBufferPointer { Data(buffer: $0) },
        presentationTime: time
    )
}

/// The first engine of a process can take several seconds to come up in the iOS simulator.
private let engineStartTimeout: Duration = .seconds(45)

private func peak(_ samples: [Float]) -> Float {
    samples.reduce(0) { max($0, abs($1)) }
}

/// How many samples can be heard: a tone's zero crossings cannot.
private func audibleSamples(_ samples: [Float]) -> Int {
    samples.filter { abs($0) >= 0.001 }.count
}

/// The first channel of a chunk.
private func firstChannel(_ chunk: AudioChunk) -> [Float] {
    chunk.samples.withUnsafeBytes { raw in
        (0..<chunk.frameCount).map { frame in
            raw.loadUnaligned(fromByteOffset: frame * chunk.channelCount * MemoryLayout<Float32>.size, as: Float32.self)
        }
    }
}

/// Renders until the engine reports every scheduled frame played, and returns all of it.
///
/// A buffer scheduled on a player node that is already playing does not always reach the next
/// offline render: now and then (about one time in 140 on a loaded CI runner) it and the buffers
/// after it come out at the start of the render after. What is queued is therefore gathered over
/// as many renders as it takes, never read from a single render.
private func renderUntilPlayed(_ player: AudioPlayer, sourceLocation: SourceLocation = #_sourceLocation) async throws -> [Float] {
    var output: [Float] = []
    let deadline = ContinuousClock.now + .seconds(5)
    // The engine reports frames played a moment after rendering them, so a few silent renders
    // can follow; a second of audio is more than any test queues.
    while !player.hasPlayedEverything, ContinuousClock.now < deadline {
        if output.count < 48_000 {
            output += try #require(player.renderOffline(frameCount: 960), sourceLocation: sourceLocation)
        }
        try await Task.sleep(for: .milliseconds(1))
    }
    #expect(player.hasPlayedEverything, "the engine reports everything queued played", sourceLocation: sourceLocation)
    return output
}

/// Every test plays into an offline engine: nothing reaches the speakers.
@Suite(.serialized)
struct AudioPlayerTests {
    /// Without a cushion, so that no silence is queued ahead of the sound; ``PlayoutCushionTests``
    /// and the tests at the end cover the cushion.
    private func offlinePlayer(cushion: PlayoutCushion = PlayoutCushion(floor: .zero)) -> AudioPlayer {
        AudioPlayer(output: .offline(sampleRate: 48_000, channelCount: 2), cushion: cushion)
    }

    @Test func nothingStartsBeforeTheFirstChunk() async throws {
        // The public initialiser must not touch audio hardware either.
        let idle = AudioPlayer()
        #expect(!idle.isEngineRunning)
        #expect(idle.statistics == AudioPlayer.Statistics())
        idle.stop()
        #expect(!idle.isEngineRunning)

        let player = offlinePlayer()
        let (stream, continuation) = AsyncStream<AudioChunk>.makeStream()
        player.start(stream)
        try await Task.sleep(for: .milliseconds(50))
        player.waitUntilIdle()
        #expect(!player.isEngineRunning)
        #expect(player.scheduledChunkCount == 0)
        #expect(player.renderOffline(frameCount: 480) == nil)

        continuation.yield(tone())
        #expect(await eventually(within: engineStartTimeout) { player.scheduledChunkCount == 1 })
        #expect(player.isEngineRunning)
        player.stop()
        #expect(!player.isEngineRunning)
    }

    @Test func chunksComeOutOfTheEngine() async throws {
        let player = offlinePlayer()
        for _ in 0..<4 { player.enqueue(tone()) }
        player.waitUntilIdle()
        #expect(player.scheduledChunkCount == 4)
        #expect(player.droppedChunkCount == 0)
        #expect(player.statistics.underruns == 0)

        let rendered = try await renderUntilPlayed(player)
        #expect(peak(rendered) > 0.3)
        #expect(peak(rendered) < 0.6)
        // Every sample of the four chunks is heard, and nothing else.
        #expect(audibleSamples(rendered) == 4 * audibleSamples(firstChannel(tone())))

        let after = try #require(player.renderOffline(frameCount: 960))
        #expect(peak(after) < 0.001)
        player.stop()
    }

    @Test func muteSilencesOutputWithoutStoppingTheStream() async throws {
        let player = offlinePlayer()
        // One stream throughout, however long the test takes: chunks stamped as they are made
        // would look like a new stream after a pause, which starts without the cushion's silence.
        var presentation = ContinuousClock.now
        func next() -> AudioChunk {
            defer { presentation += .milliseconds(10) }
            return tone(at: presentation)
        }
        player.isMuted = true
        #expect(player.isMuted)
        for _ in 0..<2 { player.enqueue(next()) }
        player.waitUntilIdle()
        #expect(player.isEngineRunning)
        #expect(player.scheduledChunkCount == 2)
        #expect(peak(try await renderUntilPlayed(player)) < 0.001)

        player.isMuted = false
        for _ in 0..<2 { player.enqueue(next()) }
        player.waitUntilIdle()
        // The queue had run dry, so the cushion grew: 40 ms of silence come first.
        let unmuted = try await renderUntilPlayed(player)
        #expect(peak(Array(unmuted.prefix(1920))) < 0.001)
        #expect(peak(unmuted) > 0.3)

        // Muting while running takes effect on audio already queued. Having run dry again, the queue
        // starts with 80 ms of silence, over which the mixer fades out; the tones after it are
        // what is checked.
        for _ in 0..<4 { player.enqueue(next()) }
        player.isMuted = true
        player.waitUntilIdle()
        let muted = try await renderUntilPlayed(player)
        #expect(muted.count >= 3840 + 1920)
        #expect(peak(Array(muted.dropFirst(3840))) < 0.001)
        player.stop()
    }

    @Test func dropsChunksWhenPlaybackFallsBehind() async throws {
        let player = offlinePlayer()
        // 600 ms of audio with nobody pulling it out of the engine.
        for _ in 0..<60 { player.enqueue(tone()) }
        player.waitUntilIdle()
        let statistics = player.statistics
        #expect(statistics.scheduledChunks + statistics.droppedChunks == 60)
        // Up to 200 ms beyond the cushion is allowed to queue; then the backlog is skipped.
        #expect(statistics.scheduledChunks == 21)
        #expect(statistics.droppedChunks == 39)

        // Once the queue drains, chunks are accepted again; having run dry, it keeps more in hand.
        _ = try await renderUntilPlayed(player)
        player.enqueue(tone())
        player.waitUntilIdle()
        #expect(player.scheduledChunkCount == statistics.scheduledChunks + 1)
        #expect(player.statistics.underruns == 1)
        player.stop()
    }

    @Test func theFirstChunkWaitsBehindTheCushion() throws {
        let player = offlinePlayer(cushion: PlayoutCushion())
        for _ in 0..<4 { player.enqueue(tone()) }
        player.waitUntilIdle()
        #expect(player.scheduledChunkCount == 4)
        // 60 ms of silence, in which later chunks can arrive late without a gap, then the sound.
        #expect(peak(try #require(player.renderOffline(frameCount: 2880))) < 0.001)
        #expect(peak(try #require(player.renderOffline(frameCount: 1920))) > 0.3)
        player.stop()
    }

    @Test func aJumpInPresentationTimeStartsTheQueueAfresh() throws {
        let player = offlinePlayer()
        let start = ContinuousClock.now
        for index in 0..<15 { player.enqueue(tone(amplitude: 0.2, at: start + .milliseconds(10 * index))) }
        // A new stream, two seconds on: the 150 ms still queued of the old one is not played.
        player.enqueue(tone(amplitude: 0.8, at: start + .seconds(2)))
        player.waitUntilIdle()
        let rendered = try #require(player.renderOffline(frameCount: 480))
        #expect(peak(rendered) > 0.6)
        #expect(player.statistics.underruns == 0)
        player.stop()
    }

    @Test(arguments: [false, true])
    func aStreamChangeDuringDropsStartsOnAFreshEngine(formatChange: Bool) throws {
        let player = offlinePlayer()
        defer { player.stop() }
        let start = ContinuousClock.now
        player.enqueue(tone(at: start))
        _ = try #require(player.renderOffline(frameCount: 480))
        // Stop pulling audio until the player drops chunks, short of the one-second reset.
        for index in 1...30 {
            player.enqueue(tone(amplitude: 0.2, at: start + .milliseconds(10 * index)))
        }
        player.waitUntilIdle()
        try #require(player.droppedChunkCount > 0)
        #expect(player.offlineSampleTime == 480)

        if formatChange {
            player.enqueue(tone(channels: 1, amplitude: 0.8, at: start + .milliseconds(310)))
        } else {
            player.enqueue(tone(amplitude: 0.8, at: start + .seconds(2)))
        }
        player.waitUntilIdle()
        #expect(player.offlineSampleTime == 0)
        // The adaptive cushion can grow after the initial render emptied the queue.
        let output = try #require(player.renderOffline(frameCount: 12_000))
        #expect(peak(output) > 0.6)
    }

    @Test func recoversWhenTheQueueNeverDrains() throws {
        let player = offlinePlayer()
        defer { player.stop() }
        let start = ContinuousClock.now
        // Without a render pull, 21 chunks fill the queue. Another 101 are dropped.
        for index in 0..<122 {
            player.enqueue(tone(amplitude: 0.2, at: start + .milliseconds(10 * index)))
        }
        player.waitUntilIdle()
        #expect(player.droppedChunkCount == 101)
        #expect(!player.isEngineRunning, "Never restart a stalled player while dropping audio")

        // Only fresh input should start playback again.
        player.enqueue(tone(amplitude: 0.8, at: start + .milliseconds(1220)))
        player.waitUntilIdle()
        #expect(player.isEngineRunning)
        #expect(peak(try #require(player.renderOffline(frameCount: 480))) > 0.6)
    }

    @Test func followsAFormatChange() throws {
        let player = offlinePlayer()
        player.enqueue(tone())
        player.enqueue(tone(frames: 441, sampleRate: 44_100, channels: 1))
        player.enqueue(tone(frames: 441, sampleRate: 44_100, channels: 1))
        player.waitUntilIdle()
        #expect(player.scheduledChunkCount == 3)
        #expect(player.isEngineRunning)
        #expect(peak(try #require(player.renderOffline(frameCount: 960))) > 0.3)

        // Wider than stereo: the first two channels are played.
        player.enqueue(tone(channels: 6))
        player.waitUntilIdle()
        #expect(player.scheduledChunkCount == 4)
        player.stop()
    }

    @Test func malformedChunksAreIgnored() {
        let player = offlinePlayer()
        player.enqueue(AudioChunk(sampleRate: 48_000, channelCount: 2, samples: Data(), presentationTime: .now))
        player.enqueue(AudioChunk(sampleRate: 0, channelCount: 2, samples: Data(count: 64), presentationTime: .now))
        player.enqueue(AudioChunk(sampleRate: 48_000, channelCount: 0, samples: Data(count: 64), presentationTime: .now))
        // Three bytes short of a whole frame: the partial frame is not read.
        player.enqueue(AudioChunk(sampleRate: 48_000, channelCount: 2, samples: Data(count: 8 * 10 + 5), presentationTime: .now))
        player.waitUntilIdle()
        #expect(player.scheduledChunkCount == 1)
        #expect(player.droppedChunkCount == 0)
        player.stop()
    }

    @Test func stopTearsDownAndIgnoresTheOldStream() async throws {
        let player = offlinePlayer()
        let (stream, continuation) = AsyncStream<AudioChunk>.makeStream()
        player.start(stream)
        continuation.yield(tone())
        #expect(await eventually(within: engineStartTimeout) { player.isEngineRunning })

        player.stop()
        #expect(!player.isEngineRunning)
        continuation.yield(tone())
        try await Task.sleep(for: .milliseconds(50))
        player.waitUntilIdle()
        #expect(!player.isEngineRunning)
        #expect(player.scheduledChunkCount == 1)

        let (next, nextContinuation) = AsyncStream<AudioChunk>.makeStream()
        player.start(next)
        player.waitUntilIdle()
        #expect(!player.isEngineRunning)
        nextContinuation.yield(tone())
        #expect(await eventually(within: engineStartTimeout) { player.isEngineRunning })
        player.stop()
    }

    @Test func playsTheSimulatedSessionsTone() async throws {
        var scenario = SimulationScenario.highPerformance
        scenario.phaseDelay = .milliseconds(1)
        scenario.displays = [.init(name: "Built-in Display", pixelSize: PixelSize(width: 320, height: 200), scale: 1)]
        let session = try await SimulatedBackend(scenario: scenario).connectSimulated(
            ConnectionRequest(transport: SimulatedTransport(), prompts: StaticPromptHandler(username: "demo", password: "demo"))
        )
        let audio = try #require(session.capabilities.audio.value)
        let player = offlinePlayer()
        #expect(!player.isEngineRunning)
        player.start(audio.chunks())
        #expect(await eventually(within: engineStartTimeout) { player.scheduledChunkCount >= 5 })
        #expect(player.isEngineRunning)
        // The simulated tone is quiet (amplitude 0.05) but not silent.
        let rendered = try #require(player.renderOffline(frameCount: 480 * 4))
        #expect(peak(rendered) > 0.02)
        player.stop()
        await session.disconnect()
    }
}

@Suite struct PlayoutCushionTests {
    private let start = ContinuousClock.now

    @Test func startsWithItsFloorOfSilence() {
        var cushion = PlayoutCushion()
        #expect(cushion.admit(queued: .zero, at: start) == .play(leadIn: .milliseconds(60)))
        #expect(cushion.admit(queued: .milliseconds(60), at: start) == .play(leadIn: .zero))
    }

    @Test func growsEachTimeTheQueueRunsDryUpToItsMaximum() {
        var cushion = PlayoutCushion()
        _ = cushion.admit(queued: .zero, at: start)
        #expect(cushion.admit(queued: .zero, at: start) == .play(leadIn: .milliseconds(100)))
        for _ in 0..<10 { _ = cushion.admit(queued: .zero, at: start) }
        #expect(cushion.target == .milliseconds(240))
        #expect(cushion.underruns == 11)
        // A flush is no underrun.
        cushion.restart()
        #expect(cushion.admit(queued: .zero, at: start) == .play(leadIn: .milliseconds(240)))
        #expect(cushion.underruns == 11)
    }

    @Test func shrinksAfterAQuietHalfMinute() {
        var cushion = PlayoutCushion()
        _ = cushion.admit(queued: .zero, at: start)
        _ = cushion.admit(queued: .zero, at: start)
        #expect(cushion.target == .milliseconds(100))
        _ = cushion.admit(queued: .milliseconds(100), at: start + .seconds(29))
        #expect(cushion.target == .milliseconds(100))
        _ = cushion.admit(queued: .milliseconds(100), at: start + .seconds(30))
        #expect(cushion.target == .milliseconds(80))
        _ = cushion.admit(queued: .milliseconds(80), at: start + .seconds(60))
        _ = cushion.admit(queued: .milliseconds(80), at: start + .seconds(90))
        #expect(cushion.target == .milliseconds(60))
    }

    @Test func aBacklogIsSkippedBackToTheCushion() {
        var cushion = PlayoutCushion()
        _ = cushion.admit(queued: .zero, at: start)
        // A burst: far more queued than the cushion.
        #expect(cushion.admit(queued: .milliseconds(270), at: start) == .drop)
        // Dropping goes on until the queue is back to the cushion, not just under the limit.
        #expect(cushion.admit(queued: .milliseconds(150), at: start) == .drop)
        #expect(cushion.admit(queued: .milliseconds(60), at: start) == .play(leadIn: .zero))
        #expect(cushion.admit(queued: .milliseconds(90), at: start) == .play(leadIn: .zero))
    }

    @Test func aQueueThatStaysALittleTooLongIsDrainedToo() {
        var cushion = PlayoutCushion()
        _ = cushion.admit(queued: .zero, at: start)
        for step in 0..<20 {
            #expect(cushion.admit(queued: .milliseconds(120), at: start + .milliseconds(100 * step)) == .play(leadIn: .zero))
        }
        #expect(cushion.admit(queued: .milliseconds(120), at: start + .seconds(2)) == .drop)
        #expect(cushion.admit(queued: .milliseconds(50), at: start + .seconds(2)) == .play(leadIn: .zero))
    }
}
