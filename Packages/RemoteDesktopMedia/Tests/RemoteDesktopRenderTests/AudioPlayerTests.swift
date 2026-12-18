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

/// Tones stamped back to back, 10 ms apart, however long the test takes to make them: stamps
/// taken from the clock would look like a new stream after a stall of a quarter of a second.
private final class ToneStream {
    private var presentation = ContinuousClock.now

    func next(amplitude: Float = 0.5) -> AudioChunk {
        defer { presentation += .milliseconds(10) }
        return tone(amplitude: amplitude, at: presentation)
    }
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

/// Where each stretch of sound in `samples` starts, after silence of more than 8 samples. A
/// tone's zero crossings are single silent samples, and each chunk of it starts with one.
private func soundStarts(_ samples: [Float]) -> [Int] {
    var starts: [Int] = []
    var last: Int?
    for (index, value) in samples.enumerated() where abs(value) >= 0.001 {
        if last.map({ index - $0 > 8 }) ?? true { starts.append(index) }
        last = index
    }
    return starts
}

/// The frames rendered at a time by ``renderUntilPlayed(_:sourceLocation:)``. Not a multiple of a
/// chunk's 480 frames, so a render's start is never where a chunk or the cushion's silence
/// would end anyway.
private let pullFrames = 1000

/// What is wrong with `output`, rendered ``pullFrames`` at a time, as the sound of `chunks` tone
/// chunks queued behind `leadIn` frames of silence. Empty if nothing is.
///
/// All of every chunk must be heard, at its level, and nothing else. The only silence allowed
/// besides the lead-in is the wait for buffers that reached the engine a render late (see
/// ``renderUntilPlayed(_:sourceLocation:)``): it ends where a render starts. A chunk queued before
/// the node started playing (`firstChunkIsOnTime`) is never late.
private func flaws(in output: [Float], chunks: Int, leadIn: Int = 0, firstChunkIsOnTime: Bool) -> [String] {
    var flaws: [String] = []
    let audible = audibleSamples(output), expected = chunks * audibleSamples(firstChannel(tone()))
    if audible != expected { flaws.append("\(audible) audible samples, not \(expected)") }
    let loudest = peak(output)
    if !(loudest > 0.3 && loudest < 0.6) { flaws.append("peak \(loudest)") }
    let starts = soundStarts(output)
    guard let first = starts.first else { return flaws + ["no sound"] }
    // A chunk starts with a silent sample.
    let onset = first - 1
    let onsetFits = onset == leadIn
        || !firstChunkIsOnTime && onset > leadIn && (onset % pullFrames == 0 || (onset - leadIn) % pullFrames == 0)
    if !onsetFits { flaws.append("the sound starts at frame \(onset), not \(leadIn)") }
    for start in starts.dropFirst() where (start - 1) % pullFrames != 0 {
        flaws.append("silence up to frame \(start - 1), where no render starts")
    }
    return flaws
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
            let pulled = try #require(player.renderOffline(frameCount: pullFrames), sourceLocation: sourceLocation)
            #expect(pulled.count == pullFrames, sourceLocation: sourceLocation)
            output += pulled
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
        let tones = ToneStream()
        for _ in 0..<4 { player.enqueue(tones.next()) }
        player.waitUntilIdle()
        #expect(player.scheduledChunkCount == 4)
        #expect(player.droppedChunkCount == 0)
        #expect(player.statistics.underruns == 0)
        // The four chunks, with no silence queued ahead of them.
        #expect(player.queuedFrameCount == 4 * 480)

        let rendered = try await renderUntilPlayed(player)
        let found = flaws(in: rendered, chunks: 4, firstChunkIsOnTime: true)
        #expect(found.isEmpty, "\(found)")

        let after = try #require(player.renderOffline(frameCount: 960))
        #expect(peak(after) < 0.001)
        player.stop()
    }

    @Test func muteSilencesOutputWithoutStoppingTheStream() async throws {
        let player = offlinePlayer()
        // One stream throughout, however long the test takes: chunks stamped as they are made
        // would look like a new stream after a pause, which starts without the cushion's silence.
        let tones = ToneStream()
        player.isMuted = true
        #expect(player.isMuted)
        for _ in 0..<2 { player.enqueue(tones.next()) }
        player.waitUntilIdle()
        #expect(player.isEngineRunning)
        #expect(player.scheduledChunkCount == 2)
        #expect(player.queuedFrameCount == 2 * 480)
        #expect(peak(try await renderUntilPlayed(player)) < 0.001)

        player.isMuted = false
        for _ in 0..<2 { player.enqueue(tones.next()) }
        player.waitUntilIdle()
        // The queue had run dry, so the cushion grew: 40 ms of silence come first.
        #expect(player.statistics.underruns == 1)
        #expect(player.queuedFrameCount == 1920 + 2 * 480)
        let unmuted = try await renderUntilPlayed(player)
        let found = flaws(in: unmuted, chunks: 2, leadIn: 1920, firstChunkIsOnTime: false)
        #expect(found.isEmpty, "\(found)")

        // Muting while running takes effect on audio already queued. Having run dry again, the queue
        // starts with 80 ms of silence, over which the mixer fades out; the tones after it are
        // what is checked.
        for _ in 0..<4 { player.enqueue(tones.next()) }
        player.isMuted = true
        player.waitUntilIdle()
        #expect(player.statistics.underruns == 2)
        #expect(player.queuedFrameCount == 3840 + 4 * 480)
        let muted = try await renderUntilPlayed(player)
        #expect(muted.count >= 3840 + 1920)
        #expect(peak(Array(muted.dropFirst(3840))) < 0.001)
        player.stop()
    }

    @Test func dropsChunksWhenPlaybackFallsBehind() async throws {
        let player = offlinePlayer()
        let tones = ToneStream()
        // 600 ms of audio with nobody pulling it out of the engine.
        for _ in 0..<60 { player.enqueue(tones.next()) }
        player.waitUntilIdle()
        let statistics = player.statistics
        #expect(statistics.scheduledChunks + statistics.droppedChunks == 60)
        // Up to 200 ms beyond the cushion is allowed to queue; then the backlog is skipped.
        #expect(statistics.scheduledChunks == 21)
        #expect(statistics.droppedChunks == 39)

        // Once the queue drains, chunks are accepted again; having run dry, it keeps more in hand.
        _ = try await renderUntilPlayed(player)
        player.enqueue(tones.next())
        player.waitUntilIdle()
        #expect(player.scheduledChunkCount == statistics.scheduledChunks + 1)
        #expect(player.statistics.underruns == 1)
        player.stop()
    }

    @Test func theFirstChunkWaitsBehindTheCushion() throws {
        let player = offlinePlayer(cushion: PlayoutCushion())
        let tones = ToneStream()
        for _ in 0..<4 { player.enqueue(tones.next()) }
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

/// ``flaws(in:chunks:leadIn:firstChunkIsOnTime:)`` on sound laid out by hand: it accepts what
/// buffers that reach the engine a render late explain, and nothing else.
@Suite struct LateRenderTests {
    /// Chunks of tone starting at the given frames, in 6000 frames of silence.
    private func sound(_ starts: [Int]) -> [Float] {
        let chunk = firstChannel(tone())
        var output = [Float](repeating: 0, count: 6000)
        for start in starts { output.replaceSubrange(start..<(start + chunk.count), with: chunk) }
        return output
    }

    @Test(arguments: [
        [0, 480, 960, 1440],    // on time
        [0, 1000, 1480, 1960],  // the second chunk and those after it a render late, as on CI
        [0, 2000, 2480, 2960],  // two renders late
        [0, 480, 1000, 1480],   // the third chunk and the fourth a render late
    ])
    func soundALateRenderExplainsPasses(starts: [Int]) {
        let found = flaws(in: sound(starts), chunks: 4, firstChunkIsOnTime: true)
        #expect(found.isEmpty, "\(found)")
    }

    @Test(arguments: [
        [2880, 3360, 3840, 4320],   // 60 ms of silence ahead of the first chunk
        [1000, 1480, 1960, 2440],   // the first chunk late, although it was queued before the node played
        [0, 2400, 2880, 3360],      // 40 ms of silence ahead of the second chunk
        [0, 700, 1180, 1660],       // silence that ends where no render starts
        [0, 480, 960],              // a chunk missing
        [0, 480, 960, 1440, 1920],  // a chunk too many
        [],                         // nothing at all
    ])
    func soundALateRenderDoesNotExplainFails(starts: [Int]) {
        #expect(!flaws(in: sound(starts), chunks: 4, firstChunkIsOnTime: true).isEmpty)
    }

    @Test func aCutChunkOrTheWrongLevelFails() {
        var cut = sound([0, 480, 960, 1440])
        cut.replaceSubrange(1700..<1920, with: repeatElement(0, count: 220))
        #expect(!flaws(in: cut, chunks: 4, firstChunkIsOnTime: true).isEmpty)
        let loud = sound([0, 480, 960, 1440]).map { $0 * 1.6 }
        #expect(!flaws(in: loud, chunks: 4, firstChunkIsOnTime: true).isEmpty)
        let quiet = sound([0, 480, 960, 1440]).map { $0 * 0.4 }
        #expect(!flaws(in: quiet, chunks: 4, firstChunkIsOnTime: true).isEmpty)
    }

    @Test(arguments: [
        [1920, 2400],  // on time, behind the 40 ms of silence
        [2920, 3400],  // the silence and the chunks a render late
        [2000, 2480],  // the chunks a render late, after the silence has played
    ])
    func soundBehindALeadInThatALateRenderExplainsPasses(starts: [Int]) {
        let found = flaws(in: sound(starts), chunks: 2, leadIn: 1920, firstChunkIsOnTime: false)
        #expect(found.isEmpty, "\(found)")
    }

    @Test(arguments: [
        [1440, 1920],  // too little silence ahead
        [2400, 2880],  // too much, ending where no render starts
        [0, 480],      // none
    ])
    func soundBehindALeadInThatALateRenderDoesNotExplainFails(starts: [Int]) {
        #expect(!flaws(in: sound(starts), chunks: 2, leadIn: 1920, firstChunkIsOnTime: false).isEmpty)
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
