// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

public import CoreGraphics
public import Foundation

/// The toolbar went somewhere by itself, to make room for iOS's keyboard, and its handle may now be where another of its buttons was.
/// A tap there was meant for that button, and would make the toolbar small.
public struct ToolbarShift: Sendable, Equatable {
    /// The longest it counts as moving. The animation can begin late, while iOS brings its keyboard up.
    static let limit = 2.0

    private let start: TimeInterval
    private let bar: CGRect, handle: CGRect, end: CGRect
    /// After it has come to rest, for a tap that was already on its way.
    private let wait: TimeInterval
    private var restedAt: TimeInterval?

    /// - Parameters:
    ///   - handle: Its part of the toolbar, `bar`, before the move.
    ///   - last: Until that one is over and waited for, its places are the ones a tap can be meant for.
    public init(from bar: CGRect, handle: CGRect, to end: CGRect, after last: ToolbarShift? = nil, wait: TimeInterval, at time: TimeInterval) {
        let first = last.flatMap { $0.isInForce(at: time) ? ($0.bar, $0.handle) : nil } ?? (bar, handle)
        (self.bar, self.handle, self.end, self.wait, start) = (first.0, first.1, end, wait, time)
    }

    /// The move to `place` is over. One before it may end later than this one begins.
    public mutating func rest(at place: CGRect, at time: TimeInterval) {
        if place == end, restedAt == nil { restedAt = time }
    }

    private func isInForce(at time: TimeInterval) -> Bool { time < min(restedAt ?? .infinity, start + Self.limit) + wait }

    /// Whether a tap on the handle was for what was there before.
    public func refuses(_ point: CGPoint, at time: TimeInterval) -> Bool {
        isInForce(at: time) && bar.contains(point) && !handle.contains(point)
    }
}
