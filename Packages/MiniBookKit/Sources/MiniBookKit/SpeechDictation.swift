// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

@preconcurrency import AVFAudio
import CoreMedia
import Foundation
import Speech
import Synchronization

/// Dictation with Apple's on-device speech recognition (SpeechAnalyzer). The microphone's audio is
/// converted and analysed as it arrives, and kept nowhere.
public struct SpeechDictation: DictationEngine {
    public var locale: Locale

    public init(locale: Locale = .current) {
        self.locale = locale
    }

    public func start() -> DictationRun {
        let (events, continuation) = AsyncThrowingStream<DictationEvent, any Error>.makeStream()
        let microphone = Microphone()
        let locale = locale
        let task = Task {
            do {
                try await Self.listen(locale: locale, microphone: microphone, continuation: continuation)
                continuation.finish()
            } catch is CancellationError {
                continuation.finish()
            } catch let failure as DictationFailure {
                continuation.finish(throwing: failure)
            } catch {
                continuation.finish(throwing: Task.isCancelled ? CancellationError() : DictationFailure.interrupted)
            }
            microphone.close()
        }
        continuation.onTermination = { _ in
            microphone.close()
            task.cancel()
        }
        return DictationRun(events: events) { microphone.finish() }
    }

    private static func listen(
        locale: Locale,
        microphone: Microphone,
        continuation: AsyncThrowingStream<DictationEvent, any Error>.Continuation
    ) async throws {
        try await requestPermissions()
        try Task.checkCancellation()
        let transcriber = try await makeTranscriber(locale: locale)
        try Task.checkCancellation()
        let analyzer = SpeechAnalyzer(modules: [transcriber.module])
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber.module]) else {
            throw DictationFailure.languageUnsupported
        }
        try await analyzer.prepareToAnalyze(in: format)
        let input = try microphone.open(convertingTo: format)
        try await analyzer.start(inputSequence: input)
        continuation.yield(.listening)
        try await withTaskCancellationHandler {
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask {
                    // However the results end, nothing more is listened for.
                    defer { microphone.close() }
                    for try await segment in transcriber.results {
                        continuation.yield(.segment(segment))
                    }
                }
                group.addTask {
                    // Stopped, rather than closed or cancelled: the input has ended, so the last
                    // words are settled and the results end after them.
                    guard await microphone.waitUntilStopped(), !Task.isCancelled else { return }
                    try await analyzer.finalizeAndFinishThroughEndOfInput()
                }
                try await group.waitForAll()
            }
        } onCancel: {
            microphone.close()
            Task { await analyzer.cancelAndFinishNow() }
        }
    }

    private static func requestPermissions() async throws {
        guard await AVAudioApplication.requestRecordPermission() else { throw DictationFailure.microphoneDenied }
        let status = await withCheckedContinuation { (done: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
            SFSpeechRecognizer.requestAuthorization { done.resume(returning: $0) }
        }
        guard status == .authorized else { throw DictationFailure.speechRecognitionDenied }
    }

    /// The module that recognises dictation in `locale`, with its model installed. SpeechTranscriber
    /// where the device has it; DictationTranscriber, the keyboard's recogniser, elsewhere.
    private static func makeTranscriber(locale: Locale) async throws -> Transcriber {
        let transcriber: Transcriber
        if SpeechTranscriber.isAvailable, let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) {
            let module = SpeechTranscriber(locale: supported, preset: .progressiveTranscription)
            transcriber = Transcriber(module: module, results: AsyncThrowingStream { continuation in
                let task = Task {
                    do {
                        for try await result in module.results { continuation.yield(DictationSegment(result.text, result.range, isFinal: result.isFinal)) }
                        continuation.finish()
                    } catch {
                        continuation.finish(throwing: error)
                    }
                }
                continuation.onTermination = { _ in task.cancel() }
            })
        } else if let supported = await DictationTranscriber.supportedLocale(equivalentTo: locale) {
            let module = DictationTranscriber(locale: supported, preset: .progressiveLongDictation)
            transcriber = Transcriber(module: module, results: AsyncThrowingStream { continuation in
                let task = Task {
                    do {
                        for try await result in module.results { continuation.yield(DictationSegment(result.text, result.range, isFinal: result.isFinal)) }
                        continuation.finish()
                    } catch {
                        continuation.finish(throwing: error)
                    }
                }
                continuation.onTermination = { _ in task.cancel() }
            })
        } else {
            throw DictationFailure.languageUnsupported
        }
        do {
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber.module]) {
                try await request.downloadAndInstall()
            }
        } catch {
            throw DictationFailure.modelUnavailable
        }
        return transcriber
    }

    private struct Transcriber: Sendable {
        let module: any SpeechModule
        let results: AsyncThrowingStream<DictationSegment, any Error>
    }
}

private extension DictationSegment {
    init(_ text: AttributedString, _ range: CMTimeRange, isFinal: Bool) {
        let start = range.start.isNumeric ? range.start.seconds : 0
        let end = range.end.isNumeric ? range.end.seconds : start
        self.init(String(text.characters), isFinal: isFinal, start: start, end: end)
    }
}

/// The microphone, from opening to closing, feeding converted buffers to the analyser.
///
/// The engine is set up and torn down under `state`'s lock; the tap's block runs on the audio
/// thread and touches only the converter it was given and the input continuation, which is
/// thread-safe.
private final class Microphone: @unchecked Sendable {
    private struct State {
        var engine: AVAudioEngine?
        var input: AsyncStream<AnalyzerInput>.Continuation?
        var observers: [any NSObjectProtocol] = []
        /// Stopped on purpose, by ``finish()`` or an interruption: what was heard is still settled.
        var isFinished = false
        /// Given up: nothing more is settled or opened.
        var isClosed = false
        /// Waiting in ``waitUntilStopped()``, by ID.
        var waiters: [UUID: CheckedContinuation<Bool, Never>] = [:]
    }

    private let state = Mutex(State())

    func open(convertingTo format: AVAudioFormat) throws -> AsyncStream<AnalyzerInput> {
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        try state.withLock { state in
            // Stopped before it began listening: there is nothing to settle.
            guard !state.isClosed, !state.isFinished else { throw CancellationError() }
            try Self.activateAudioSession()
            let engine = AVAudioEngine()
            let node = engine.inputNode
            let natural = node.outputFormat(forBus: 0)
            guard natural.sampleRate > 0, let converter = AVAudioConverter(from: natural, to: format) else {
                Self.restoreAudioSession()
                throw DictationFailure.interrupted
            }
            let tap = Converter(converter: converter, format: format)
            node.installTap(onBus: 0, bufferSize: 4096, format: natural) { buffer, _ in
                if let converted = tap.convert(buffer) { continuation.yield(AnalyzerInput(buffer: converted)) }
            }
            engine.prepare()
            do {
                try engine.start()
            } catch {
                node.removeTap(onBus: 0)
                Self.restoreAudioSession()
                throw DictationFailure.interrupted
            }
            state.engine = engine
            state.input = continuation
            state.observers = observe(engine)
        }
        return stream
    }

    /// A call, Siri or a new route (AirPods coming or going) stops the input engine; the words
    /// heard until then are settled rather than left waiting for audio that will not come.
    private func observe(_ engine: AVAudioEngine) -> [any NSObjectProtocol] {
        let center = NotificationCenter.default
        var observers = [center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
            self?.finish()
        }]
        #if !os(macOS)
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: AVAudioSession.sharedInstance(), queue: nil) { [weak self] _ in
            self?.finish()
        })
        #endif
        return observers
    }

    /// Stops listening; the analyser settles what it already has.
    func finish() {
        let (waiting, settles) = state.withLock { state in
            if !state.isClosed { state.isFinished = true }
            stop(&state)
            return (takeWaiters(&state), !state.isClosed)
        }
        for waiter in waiting { waiter.resume(returning: settles) }
    }

    /// Stops listening for good, opening and settling nothing more.
    func close() {
        let waiting = state.withLock { state -> [CheckedContinuation<Bool, Never>] in
            state.isClosed = true
            stop(&state)
            return takeWaiters(&state)
        }
        for waiter in waiting { waiter.resume(returning: false) }
    }

    /// True once listening was stopped on purpose; false once it was closed, or the caller cancelled.
    func waitUntilStopped() async -> Bool {
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (waiter: CheckedContinuation<Bool, Never>) in
                let answer: Bool? = state.withLock { state in
                    if state.isClosed || Task.isCancelled { return false }
                    if state.isFinished { return true }
                    state.waiters[id] = waiter
                    return nil
                }
                if let answer { waiter.resume(returning: answer) }
            }
        } onCancel: {
            let waiter = state.withLock { $0.waiters.removeValue(forKey: id) }
            waiter?.resume(returning: false)
        }
    }

    private func takeWaiters(_ state: inout State) -> [CheckedContinuation<Bool, Never>] {
        defer { state.waiters = [:] }
        return Array(state.waiters.values)
    }

    private func stop(_ state: inout State) {
        for observer in state.observers { NotificationCenter.default.removeObserver(observer) }
        state.observers = []
        guard let engine = state.engine else {
            state.input?.finish()
            state.input = nil
            return
        }
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        state.engine = nil
        state.input?.finish()
        state.input = nil
        Self.restoreAudioSession()
    }

    /// Recording shares the app's audio session with the remote computer's sound, which goes on
    /// playing through the speaker meanwhile and mixes with other apps', as it does without dictation.
    private static func activateAudioSession() throws {
        #if !os(macOS)
        let session = AVAudioSession.sharedInstance()
        do {
            // AirPods stay on their high-quality route for the remote sound, so the device's own
            // microphone listens.
            try session.setCategory(.playAndRecord, mode: .default, options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP])
            try session.setActive(true)
        } catch {
            throw DictationFailure.interrupted
        }
        #endif
    }

    /// Back to the remote sound's settings (see `AudioPlayer`).
    private static func restoreAudioSession() {
        #if !os(macOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [.mixWithOthers])
        #endif
    }
}

/// Converts the microphone's buffers to the analyser's format. Used only from the tap's thread.
private final class Converter: @unchecked Sendable {
    private let converter: AVAudioConverter
    private let format: AVAudioFormat

    init(converter: AVAudioConverter, format: AVAudioFormat) {
        self.converter = converter
        self.format = format
    }

    func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 1
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            if supplied {
                inputStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            inputStatus.pointee = .haveData
            return buffer
        }
        guard status != .error, output.frameLength > 0 else { return nil }
        return output
    }
}
