// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
import Foundation
import RemoteDesktopCore
import Testing
@preconcurrency import WebRTC
@testable import TailRemoteBackend

private final class StereoSource: NSObject, RTCAudioDeviceDelegate {
    let preferredInputSampleRate = 48_000.0
    let preferredOutputSampleRate = 48_000.0
    let preferredInputIOBufferDuration = 0.01
    let preferredOutputIOBufferDuration = 0.01
    let deliverRecordedData: RTCAudioDeviceDeliverRecordedDataBlock = { _, _, _, _, _, _, _ in
        Issue.record("Receive-only session requested microphone data")
        return -1
    }
    let getPlayoutData: RTCAudioDeviceGetPlayoutDataBlock = { _, _, _, frames, list in
        let buffer = list.pointee.mBuffers
        guard buffer.mNumberChannels == 2, buffer.mDataByteSize == frames * 4,
              let samples = buffer.mData?.assumingMemoryBound(to: Int16.self) else { return -1 }
        for i in 0..<Int(frames) {
            samples[2 * i] = .min
            samples[2 * i + 1] = 16384
        }
        return 0
    }
    func notifyAudioInputParametersChange() {}
    func notifyAudioOutputParametersChange() {}
    func notifyAudioInputInterrupted() {}
    func notifyAudioOutputInterrupted() {}
    func dispatchSync(_ block: @escaping () -> Void) { block() }
    func dispatchAsync(_ block: @escaping () -> Void) { block() }
}

@Suite struct TailRemoteAudioTests {
    @Test(.timeLimit(.minutes(1))) func playsInterleavedStereoAndRestarts() async throws {
        let audio = TailRemoteAudio()
        #expect(!audio.startRecording())
        #expect(!audio.startPlayout())
        try #require(audio.initialize(with: StereoSource()))
        defer { _ = audio.terminateDevice() }
        for _ in 0..<2 {
            var stream = audio.chunks().makeAsyncIterator()
            try #require(audio.initializePlayout())
            try #require(audio.startPlayout())
            let chunk = try #require(await stream.next())
            #expect(audio.stopPlayout())
            #expect(!audio.isPlaying)
            #expect(chunk.channelCount == 2)
            #expect(chunk.sampleRate == 48000)
            #expect(chunk.frameCount == 480)
            chunk.samples.withUnsafeBytes { bytes in
                let floats = bytes.bindMemory(to: Float.self)
                #expect(floats[0] == -1)
                #expect(floats[1] == 0.5)
            }
        }
        var previous = audio.chunks().makeAsyncIterator()
        var current = audio.chunks().makeAsyncIterator()
        #expect(await previous.next() == nil)
        audio.finish()
        #expect(await current.next() == nil)
    }
}
#endif
