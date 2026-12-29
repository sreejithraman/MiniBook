// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Synchronization

/// One stretch of recognised speech. A volatile segment is a guess that later results replace; a
/// final one is settled and is never revised.
public struct DictationSegment: Sendable, Hashable {
    public var text: String
    public var isFinal: Bool
    /// Where the stretch begins and ends in the audio, in seconds since listening began.
    public var start: Double
    public var end: Double

    public init(_ text: String, isFinal: Bool, start: Double, end: Double) {
        self.text = text
        self.isFinal = isFinal
        self.start = start
        self.end = end
    }
}

/// What a dictation engine reports while it runs.
public enum DictationEvent: Sendable, Hashable {
    /// The microphone is open and the recogniser is ready: speech from now on is heard.
    case listening
    case segment(DictationSegment)
    /// The microphone closed by itself (a call, Siri): what was heard is being settled, and the run
    /// ends after it.
    case finishing
}

/// Why dictation stopped by itself.
public enum DictationFailure: Error, Sendable, Hashable {
    case microphoneDenied
    case speechRecognitionDenied
    /// The device cannot recognise speech in the person's language.
    case languageUnsupported
    /// The language's model could not be downloaded.
    case modelUnavailable
    /// The microphone or the recogniser failed while listening.
    case interrupted

    public var message: String {
        switch self {
        case .microphoneDenied:
            String(localized: "MiniBook needs the microphone to dictate. Allow it in Settings.", bundle: #bundle)
        case .speechRecognitionDenied:
            String(localized: "MiniBook needs Speech Recognition to dictate. Allow it in Settings.", bundle: #bundle)
        case .languageUnsupported:
            String(localized: "Dictation isn’t available in your language on this device.", bundle: #bundle)
        case .modelUnavailable:
            String(localized: "The speech model for your language couldn’t be downloaded. Check your connection and try again.", bundle: #bundle)
        case .interrupted:
            String(localized: "Dictation stopped because something else needed the audio, such as a call.", bundle: #bundle)
        }
    }

    /// The person can fix this in the app's settings.
    public var opensSettings: Bool { self == .microphoneDenied || self == .speechRecognitionDenied }
}

/// One run of listening. `events` ends after the last final segment, or throws a
/// ``DictationFailure``. Stopping consumption of `events` ends the run at once.
public struct DictationRun: Sendable {
    public var events: AsyncThrowingStream<DictationEvent, any Error>
    /// Closes the microphone. What was already heard is still settled and delivered before `events`
    /// ends.
    public var finish: @Sendable () -> Void

    public init(events: AsyncThrowingStream<DictationEvent, any Error>, finish: @escaping @Sendable () -> Void) {
        self.events = events
        self.finish = finish
    }
}

/// Speech recognition behind a seam, so a session can be tested without a microphone.
public protocol DictationEngine: Sendable {
    /// Asks for whatever permission is still needed, prepares the recogniser and starts listening.
    /// Audio is analysed as it arrives and never saved.
    func start() -> DictationRun
}

/// Turns recognition results into text to type: each final phrase once, in order, never revised.
///
/// Phrases are joined with a space. Line breaks and tabs in a result become spaces, so dictation
/// never presses Return or Tab on the remote computer.
public struct DictationTranscript: Sendable, Hashable {
    /// Everything typed in this run.
    public private(set) var typed = ""
    /// The current guess at what is being said, not yet typed.
    public private(set) var pending = ""
    /// The end of the last final segment: anything settled before it has been typed already.
    private var settledThrough = -Double.infinity

    public init() {}

    /// The text to type for `segment`, if any.
    public mutating func receive(_ segment: DictationSegment) -> String? {
        let text = Self.normalized(segment.text)
        guard segment.isFinal else {
            if segment.end > settledThrough { pending = text }
            return nil
        }
        // A final result the recogniser repeats, or one for audio already settled, is typed once.
        // Punctuation can come as a final of its own with no length, where the last phrase ended.
        let isPunctuationAtTheEnd = segment.end == settledThrough && segment.start == segment.end
        guard segment.end > settledThrough || isPunctuationAtTheEnd else { return nil }
        settledThrough = segment.end
        pending = ""
        guard !text.isEmpty else { return nil }
        let joined = typed.isEmpty || Self.attachesToPrevious(text) ? text : " " + text
        typed += joined
        return joined
    }

    /// One line of words: runs of whitespace (line breaks and tabs included) become one space.
    static func normalized(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
    }

    /// Punctuation that a recogniser may deliver on its own, belonging to the phrase before.
    private static func attachesToPrevious(_ text: String) -> Bool {
        guard let first = text.unicodeScalars.first else { return false }
        return ".,!?;:…)".unicodeScalars.contains(first)
    }
}

/// What the session shows while dictating.
public struct DictationState: Sendable, Hashable {
    public enum Phase: Sendable, Hashable {
        /// Asking for permission, or getting the recogniser ready.
        case starting
        case listening
        /// The microphone is closed; the last words are being settled and typed.
        case finishing
        case failed(DictationFailure)
    }

    public internal(set) var phase: Phase = .starting
    public internal(set) var transcript = DictationTranscript()
    /// The microphone closed by itself; once settled, the bar says why.
    var endsUnexpectedly = false

    public var isFailed: Bool {
        if case .failed = phase { true } else { false }
    }

    /// The last words heard, typed or not, for a one-line display.
    public var heard: String {
        let parts = [String(transcript.typed.suffix(160)), transcript.pending].filter { !$0.isEmpty }
        return parts.joined(separator: " ")
    }
}

/// The one microphone the sessions share: whichever window dictates, the others stop. Used only by
/// sessions, on the main actor.
public final class DictationMicrophone {
    @MainActor weak var listener: SessionModel?

    public init() {}
}

/// An engine that says the same thing every time, for the demo scenarios and tests.
public struct ScriptedDictation: DictationEngine {
    public struct Step: Sendable {
        public var delay: Duration
        public var event: DictationEvent

        public init(after delay: Duration, _ event: DictationEvent) {
            self.delay = delay
            self.event = event
        }
    }

    public var steps: [Step]
    /// Thrown after the last step, instead of ending normally.
    public var failure: DictationFailure?

    public init(_ steps: [Step], failure: DictationFailure? = nil) {
        self.steps = steps
        self.failure = failure
    }

    /// A sentence heard in two phrases, with guesses along the way, at about the pace of speech.
    public static var demo: Self {
        let phrases: [(guesses: [String], final: String, start: Double, end: Double)] = [
            (["Meet", "Meet me at"], "Meet me at the café", 0, 1.4),
            (["at", "at noon"], "at noon tomorrow.", 1.4, 2.6),
        ]
        var steps = [Step(after: .milliseconds(300), .listening)]
        for phrase in phrases {
            for (index, guess) in phrase.guesses.enumerated() {
                let end = phrase.start + (phrase.end - phrase.start) * Double(index + 1) / Double(phrase.guesses.count + 1)
                steps.append(Step(after: .milliseconds(600), .segment(DictationSegment(guess, isFinal: false, start: phrase.start, end: end))))
            }
            steps.append(Step(after: .milliseconds(600), .segment(DictationSegment(phrase.final, isFinal: true, start: phrase.start, end: phrase.end))))
        }
        return Self(steps)
    }

    /// ``demo``, with the second phrase guessed at for longer: its last word is only heard after
    /// 20.7 s. For a test that has to stop it before then, however slow the simulator is.
    static var longDemo: Self {
        var script = demo
        let last = script.steps.removeLast()
        // At the same pace, as finishing takes effect at the next step.
        let guesses = script.steps.suffix(2)
        for _ in 0..<14 { script.steps += guesses }
        script.steps.append(last)
        return script
    }

    public func start() -> DictationRun {
        let (events, continuation) = AsyncThrowingStream<DictationEvent, any Error>.makeStream()
        let finishing = FinishFlag()
        let steps = steps
        let failure = failure
        let task = Task {
            for step in steps {
                try? await Task.sleep(for: step.delay)
                // Finishing skips the rest of the script, as closing a microphone would.
                guard !Task.isCancelled, !finishing.isSet else { break }
                continuation.yield(step.event)
            }
            if let failure, !Task.isCancelled, !finishing.isSet {
                continuation.finish(throwing: failure)
            } else {
                continuation.finish()
            }
        }
        continuation.onTermination = { _ in task.cancel() }
        return DictationRun(events: events) { finishing.set() }
    }
}

/// Set once, from any thread.
final class FinishFlag: Sendable {
    private let value = Mutex(false)

    var isSet: Bool { value.withLock { $0 } }

    func set() { value.withLock { $0 = true } }
}
