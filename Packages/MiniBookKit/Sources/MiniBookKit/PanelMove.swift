// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

public import CoreGraphics
public import Foundation

/// The transition from one panel to another, or to none: the places it leaves and comes to, and when it has ended.
public struct PanelMove: Sendable, Hashable {
    private enum End { case arrival, removal, limit, keyboard }

    public let start: TimeInterval
    public let places: Set<CGRect>
    private let ending: End
    /// `nil`: it is still under way.
    public private(set) var readyAt: TimeInterval?

    /// The longest that a transition lasts, whatever is reported of it.
    public var limit: Duration { ending == .keyboard ? .seconds(1) : .milliseconds(500) }

    /// - Parameters:
    ///   - opensKeyboard: iOS's comes up in its place, which it takes with a ``KeyboardCover``.
    ///   - last: One that hasn't ended. Its panels may still be on their way, so this one has their places too. Nothing says
    ///     when they have all gone, but iOS's keyboard is the last to come.
    public init?(from old: CGRect?, to new: CGRect?, opensKeyboard: Bool = false, after last: PanelMove? = nil, at time: TimeInterval) {
        let last = last?.readyAt == nil ? last : nil
        places = Set([old, new].compactMap(\.self)).union(last?.places ?? [])
        guard !places.isEmpty else { return nil }
        start = time
        ending = opensKeyboard ? .keyboard : last != nil ? .limit : new == nil ? .removal : .arrival
    }

    /// The panel that set out at `time` is where it belongs.
    public func ends(byArrivalOf time: TimeInterval) -> Bool { readyAt == nil && ending == .arrival && time == start }
    /// A panel is gone.
    public var endsByRemoval: Bool { readyAt == nil && ending == .removal }

    public var endsByKeyboard: Bool { readyAt == nil && ending == .keyboard }

    public mutating func end(at time: TimeInterval) { if readyAt == nil { readyAt = time } }

    /// Whether the point was part of the transition at `time`.
    public func refuses(_ point: CGPoint, at time: TimeInterval) -> Bool {
        readyAt.map { time < $0 } != false && places.contains { $0.contains(point) }
    }
}
