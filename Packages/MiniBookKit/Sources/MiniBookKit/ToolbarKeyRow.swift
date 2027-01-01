// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

public import Foundation

/// How far apart the toolbar's keys are, and where they rest when they do not all fit. Offsets are from the first key's
/// edge, along the toolbar.
public struct ToolbarKeyRow: Sendable, Hashable {
    /// From one key to the next, all of which is the key's to touch.
    public let step: CGFloat
    /// How many whole keys there are in view at the start. If there are more, half of the next one follows.
    public let whole: Int
    /// They do not all fit.
    public let scrolls: Bool
    /// The last offset, with the end of the last key in view.
    public let end: CGFloat

    public init(length: CGFloat, count: Int) {
        let fitting = length / ToolbarPlan.button
        scrolls = fitting < CGFloat(count) - 0.001
        if scrolls {
            whole = max(1, Int(fitting - 0.5))
            // The room for less than half a key more goes to the keys in view. No key is ever smaller than a finger.
            step = max(ToolbarPlan.button, length / (CGFloat(whole) + 0.5))
        } else {
            whole = count
            step = ToolbarPlan.button
        }
        end = max(0, CGFloat(count) * step - length)
    }

    /// How many keys are at least partly in view.
    public var shown: Int { scrolls ? whole + 1 : whole }

    /// The nearest offset to `offset` that starts with a whole key and so cuts the last one in half, or the end, which cuts
    /// the first one.
    public func rest(near offset: CGFloat) -> CGFloat {
        guard offset > 0, offset < end else { return min(max(0, offset), end) }
        let inside = min((offset / step).rounded(), (end / step).rounded(.down)) * step
        return abs(end - offset) < abs(inside - offset) ? end : inside
    }

    /// As far as a nudge takes the keys: the one that is cut shows whole.
    public var nudge: CGFloat { scrolls ? step / 2 : 0 }
}

/// The toolbar's keys slide over a little and come back, to say that they can be swiped: once in a session, in the first few
/// sessions that have more keys than fit, and never again once the person has swiped them. This is one wait for a quiet
/// moment, with a clock of its own.
public struct ToolbarNudge: Sendable {
    /// What must stay as it is for a while before a nudge, and during it.
    public struct Moment: Sendable, Hashable {
        /// A finger is down, a word is being composed, or something is open over the toolbar.
        public var isBusy: Bool
        public var touches: Int
        /// Of ``SessionModel/inputRevision``.
        public var inputs: Int
        public var panel: InputPanel

        public init(isBusy: Bool = false, touches: Int = 0, inputs: Int = 0, panel: InputPanel = .hidden) {
            self.isBusy = isBusy
            self.touches = touches
            self.inputs = inputs
            self.panel = panel
        }
    }

    public static let times = 3
    /// Longer than the toolbar and the panels take to move, and than a pause between two keys.
    public static let quiet: TimeInterval = 1.2
    /// How many the person has had, or ``times`` once they have swiped. About them and not the computer, so the demo counts too.
    public static let preferenceKey = "toolbar.nudges"

    private var last: Moment?
    private var since: TimeInterval = 0

    public init() {}

    /// Whether nothing has happened for long enough, asked every so often.
    mutating func isCalm(_ moment: Moment, at now: TimeInterval) -> Bool {
        if moment != last {
            last = moment
            since = now
        }
        return !moment.isBusy && now - since >= Self.quiet
    }

    static let out: TimeInterval = 0.35, rest: TimeInterval = 0.15, back: TimeInterval = 0.45

    /// Where the keys are during a nudge: `distance` out, a short rest, and back. `nil` once it is over.
    public static func offset(of distance: CGFloat, after time: TimeInterval) -> CGFloat? {
        func eased(_ part: Double) -> CGFloat {
            let part = min(max(part, 0), 1)
            return part * part * (3 - 2 * part)
        }
        guard time < out + rest + back else { return nil }
        return distance * (eased(time / out) - eased((time - out - rest) / back))
    }
}

extension SessionModel {
    /// One may still come in this session. `given`: of ``ToolbarNudge/preferenceKey``.
    public func awaitsToolbarNudge(given: Int) -> Bool { !controls.hadToolbarNudge && given < ToolbarNudge.times }

    /// Whether the keys are to be nudged now.
    public func isToolbarNudgeDue(after wait: inout ToolbarNudge, in moment: ToolbarNudge.Moment, at now: TimeInterval, given: Int) -> Bool {
        var moment = moment
        // Until the desktop shows, the person looks for that.
        if !hasFirstFrame { moment.isBusy = true }
        return awaitsToolbarNudge(given: given) && wait.isCalm(moment, at: now)
    }

    /// The person could see one, and this session has no other.
    public func noteToolbarNudge() { controls.hadToolbarNudge = true }
}
