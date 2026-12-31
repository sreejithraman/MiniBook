// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
import AudioToolbox
import Foundation
import RemoteDesktopCore
import Synchronization
@preconcurrency import WebRTC

/// WebRTC serializes device lifecycle calls. Only the consumer crosses between
/// that thread, the playout thread and MiniBook's audio player.
final class TailRemoteAudio: NSObject, RTCAudioDevice, AudioOutput, @unchecked Sendable {
    private struct Consumer {
        var stream: AsyncStream<AudioChunk>.Continuation?
        var finished = false
    }

    private let consumer = Mutex(Consumer())
    private var delegate: RTCAudioDeviceDelegate?
    private var stop: DispatchSemaphore?
    private let stopped = DispatchGroup()

    func chunks() -> AsyncStream<AudioChunk> {
        AsyncStream(bufferingPolicy: .bufferingNewest(10)) { continuation in
            let previous = consumer.withLock { state -> AsyncStream<AudioChunk>.Continuation? in
                guard !state.finished else { return continuation }
                defer { state.stream = continuation }
                return state.stream
            }
            previous?.finish()
        }
    }

    func finish() {
        let last = consumer.withLock { state in
            state.finished = true
            defer { state.stream = nil }
            return state.stream
        }
        last?.finish()
    }

    let deviceOutputSampleRate = 48_000.0
    let outputNumberOfChannels = 2
    let outputIOBufferDuration = 0.01
    let outputLatency = 0.0
    var isInitialized: Bool { delegate != nil }
    var isPlayoutInitialized: Bool { isInitialized }
    var isPlaying: Bool { stop != nil }

    func initialize(with delegate: RTCAudioDeviceDelegate) -> Bool {
        self.delegate = delegate
        return true
    }

    func terminateDevice() -> Bool {
        _ = stopPlayout()
        delegate = nil
        return true
    }

    func initializePlayout() -> Bool { isInitialized }

    func startPlayout() -> Bool {
        guard isInitialized else { return false }
        if isPlaying { return true }
        let signal = DispatchSemaphore(value: 0)
        stop = signal
        stopped.enter()
        // WebRTC requires all pulls between start and stop on one thread.
        let thread = Thread { [self] in
            defer { stopped.leave() }
            render(until: signal)
        }
        thread.name = "TailRemote Audio"
        thread.qualityOfService = .userInitiated
        thread.start()
        return true
    }

    func stopPlayout() -> Bool {
        guard let signal = stop else { return true }
        signal.signal()
        stopped.wait()
        stop = nil
        // The next start will pull from a different thread.
        if let delegate {
            delegate.dispatchSync { delegate.notifyAudioOutputInterrupted() }
        }
        return true
    }

    private func render(until signal: DispatchSemaphore) {
        guard let pull = delegate?.getPlayoutData else { return }
        let frames = 480
        var samples = [Int16](repeating: 0, count: frames * outputNumberOfChannels)
        var timestamp = AudioTimeStamp()
        timestamp.mFlags = .sampleTimeValid
        var deadline = DispatchTime.now()
        repeat {
            var flags = AudioUnitRenderActionFlags()
            let result = samples.withUnsafeMutableBytes { bytes in
                var buffers = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                    mNumberChannels: UInt32(outputNumberOfChannels), mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress
                ))
                return pull(&flags, &timestamp, 0, UInt32(frames), &buffers)
            }
            if result == noErr, let stream = consumer.withLock({ $0.stream }) {
                var pcm = Data(count: samples.count * MemoryLayout<Float>.stride)
                if !flags.contains(.unitRenderAction_OutputIsSilence) {
                    pcm.withUnsafeMutableBytes { bytes in
                        let floats = bytes.bindMemory(to: Float.self)
                        for i in samples.indices { floats[i] = Float(samples[i]) / 32768 }
                    }
                }
                stream.yield(AudioChunk(sampleRate: deviceOutputSampleRate, channelCount: outputNumberOfChannels,
                                        samples: pcm, presentationTime: .now))
            }
            timestamp.mSampleTime += Double(frames)
            deadline = max(deadline + .milliseconds(10), .now())
        } while signal.wait(timeout: deadline) == .timedOut
    }

    // This device is receive-only. No microphone or recording session is opened.
    let deviceInputSampleRate = 48_000.0
    let inputNumberOfChannels = 1
    let inputIOBufferDuration = 0.01
    let inputLatency = 0.0
    let isRecordingInitialized = false
    let isRecording = false
    func initializeRecording() -> Bool { false }
    func startRecording() -> Bool { false }
    func stopRecording() -> Bool { true }
}
#endif
