// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

@preconcurrency import AVFAudio
import CoreMedia
import Foundation
import Speech

/// Dictation with Apple's on-device speech recognition (SpeechAnalyzer). The microphone's audio is
/// converted and analysed as it arrives, and kept nowhere.
public struct SpeechDictation: DictationEngine {
    public var locale: Locale

    public init(locale: Locale = .current) {
        self.locale = locale
    }

    public func start() -> DictationRun {
        let (events, continuation) = AsyncThrowingStream<DictationEvent, any Error>.makeStream()
        // A call or Siri closed the microphone: the session settles what it has, as on Stop.
        let microphone = Microphone { continuation.yield(.finishing) }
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
        let input = try await microphone.open(convertingTo: format)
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
                        for try await result in module.results {
                            continuation.yield(DictationSegment(result.text, result.range, finalizedAt: result.resultsFinalizationTime, isFinal: result.isFinal))
                        }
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
                        for try await result in module.results {
                            continuation.yield(DictationSegment(result.text, result.range, finalizedAt: result.resultsFinalizationTime, isFinal: result.isFinal))
                        }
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
    /// A result without a usable time range is placed where the recogniser had finalised up to,
    /// which only moves forward.
    init(_ text: AttributedString, _ range: CMTimeRange, finalizedAt finalized: CMTime, isFinal: Bool) {
        let fallback = finalized.isNumeric ? finalized.seconds : 0
        let start = range.start.isNumeric ? range.start.seconds : fallback
        let end = range.end.isNumeric ? range.end.seconds : max(start, fallback)
        self.init(String(text.characters), isFinal: isFinal, start: start, end: end)
    }
}

/// The microphone, from opening to closing, feeding converted buffers to the analyser.
///
/// Everything it holds is confined to `queue`, where the engine is started, restarted and stopped,
/// so that callers on the main thread never wait for audio hardware. The tap's block runs on the
/// audio thread and touches only its own converter and the input continuation, which is
/// thread-safe.
private final class Microphone: @unchecked Sendable {
    private let queue = DispatchQueue(label: "world.sree.minibook.dictation.microphone", qos: .userInitiated)
    /// Called when listening stopped by itself (a call, Siri) rather than on ``finish()``.
    private let stoppedByItself: @Sendable () -> Void
    private var engine: AVAudioEngine?
    private var format: AVAudioFormat?
    private var input: AsyncStream<AnalyzerInput>.Continuation?
    private var observers: [any NSObjectProtocol] = []
    /// Stopped on purpose: what was heard is still settled.
    private var isFinished = false
    /// Given up: nothing more is settled or opened.
    private var isClosed = false
    /// Waiting in ``waitUntilStopped()``, by ID.
    private var waiters: [UUID: CheckedContinuation<Bool, Never>] = [:]

    init(stoppedByItself: @escaping @Sendable () -> Void) {
        self.stoppedByItself = stoppedByItself
    }

    func open(convertingTo format: AVAudioFormat) async throws -> AsyncStream<AnalyzerInput> {
        try await withCheckedThrowingContinuation { done in
            queue.async { [self] in
                done.resume(with: Result { try openOnQueue(format) })
            }
        }
    }

    /// Stops listening; the analyser settles what it already has.
    func finish() {
        queue.async { [self] in finishOnQueue() }
    }

    /// Stops listening for good, opening and settling nothing more.
    func close() {
        queue.async { [self] in
            isClosed = true
            stopOnQueue()
            resumeWaiters(returning: false)
        }
    }

    /// True once listening was stopped on purpose; false once it was closed, or the caller cancelled.
    func waitUntilStopped() async -> Bool {
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (waiter: CheckedContinuation<Bool, Never>) in
                guard !Task.isCancelled else { return waiter.resume(returning: false) }
                // Enqueued before any cancellation's removal below, which the queue runs after it.
                queue.async { [self] in
                    if isClosed {
                        waiter.resume(returning: false)
                    } else if isFinished {
                        waiter.resume(returning: true)
                    } else {
                        waiters[id] = waiter
                    }
                }
            }
        } onCancel: {
            queue.async { [self] in waiters.removeValue(forKey: id)?.resume(returning: false) }
        }
    }

    // MARK: On the queue

    private func openOnQueue(_ format: AVAudioFormat) throws -> AsyncStream<AnalyzerInput> {
        // Closed, or stopped before it began listening: there is nothing to settle.
        guard !isClosed, !isFinished else { throw CancellationError() }
        try Self.activateAudioSession()
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        self.format = format
        input = continuation
        do {
            try startEngine()
        } catch {
            input = nil
            continuation.finish()
            Self.restoreAudioSession()
            throw DictationFailure.interrupted
        }
        observe()
        return stream
    }

    private func startEngine() throws {
        guard let format, let input else { throw DictationFailure.interrupted }
        let engine = AVAudioEngine()
        let node = engine.inputNode
        let natural = node.outputFormat(forBus: 0)
        guard natural.sampleRate > 0, let converter = AVAudioConverter(from: natural, to: format) else {
            throw DictationFailure.interrupted
        }
        let tap = Converter(converter: converter, format: format)
        node.installTap(onBus: 0, bufferSize: 4096, format: natural) { buffer, _ in
            if let converted = tap.convert(buffer) { input.yield(AnalyzerInput(buffer: converted)) }
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            node.removeTap(onBus: 0)
            throw error
        }
        self.engine = engine
    }

    /// A new route (AirPods coming or going, a new sample rate) stops the engine and may change the
    /// microphone's format: listening goes on with a new engine. A call or Siri ends it, and the
    /// words heard until then are settled.
    private func observe() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
            guard let self else { return }
            queue.async { self.restartOnQueue() }
        })
        #if !os(macOS)
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: AVAudioSession.sharedInstance(), queue: nil) { [weak self] notification in
            let type = (notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init(rawValue:))
            guard let self, type == .began else { return }
            queue.async { self.stopByItselfOnQueue() }
        })
        #endif
    }

    private func restartOnQueue() {
        guard let old = engine, !isFinished, !isClosed else { return }
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        old.stop()
        old.inputNode.removeTap(onBus: 0)
        engine = nil
        do {
            try startEngine()
            observe()
        } catch {
            stopByItselfOnQueue()
        }
    }

    private func stopByItselfOnQueue() {
        guard !isFinished, !isClosed else { return }
        finishOnQueue()
        stoppedByItself()
    }

    private func finishOnQueue() {
        if !isClosed { isFinished = true }
        stopOnQueue()
        resumeWaiters(returning: !isClosed)
    }

    private func resumeWaiters(returning answer: Bool) {
        let waiting = waiters.values
        waiters = [:]
        for waiter in waiting { waiter.resume(returning: answer) }
    }

    private func stopOnQueue() {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        input?.finish()
        input = nil
        guard let engine else { return }
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        self.engine = nil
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
            // During a call, say: remote sound must not be left in the recording category.
            restoreAudioSession()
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
