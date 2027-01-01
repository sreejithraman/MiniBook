// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

public import CoreGraphics
public import Foundation

/// A part of the toolbar on its way to another place, and when it is at rest there. New touches wait for that. One that is
/// already down isn't asked. Between a side and the bottom the keys are other views, and a held one lets go.
///
/// Only a finger landing asks, by the event's own time, so nothing has to end this.
public struct ToolbarTravel: Sendable, Equatable {
    /// From when it can be seen, however short it is.
    public static let least = 0.4
    /// After it is there.
    public static let rest = 0.2

    /// The longest it counts as moving, should it never be seen to arrive.
    private let limit: TimeInterval
    private var place: CGRect?, target: CGRect?
    /// All that the way leads over.
    private var way = CGRect.null
    private var start: TimeInterval?, arrival: TimeInterval?
    /// When the first of it was drawn, which can be later than it began.
    private var sight: TimeInterval?

    public init(limit: TimeInterval = 2) { self.limit = limit }

    /// - Parameters:
    ///   - place: Where it is at this moment.
    ///   - target: Where it is going, or `place`.
    ///   - isSent: The person is moving it, or makes it smaller or larger.
    public mutating func note(_ place: CGRect, to target: CGRect, isSent: Bool, at time: TimeInterval) {
        let isNew = self.target.map { $0 != target } ?? false
        if isSent {
            (start, arrival, sight, way) = (nil, nil, nil, .null)
        } else if isNew {
            // One that is turned round on its way has both ways.
            let last = isMoving(at: time) ? way : .null
            (start, arrival, sight, way) = (time, nil, nil, last.union(self.place ?? place).union(place).union(target))
        }
        (self.place, self.target) = (place, target)
        if start != nil, arrival == nil, Self.isSame(place, target) { arrival = time }
    }

    /// The handle's place, in which ``ToolbarShift`` has the say.
    /// - Parameter jumps: With Reduce Motion the toolbar is at its target at once.
    public static func handle(_ length: CGFloat, at place: CGRect, to target: CGRect, jumps: Bool, isLeftToRight: Bool = true) -> CGRect {
        guard length > 0 else { return .null }
        let shown = ToolbarDrag.capsule(in: jumps ? target : place, isLeftToRight: isLeftToRight)
        let end: CGRectEdge = shown.height > shown.width ? .maxYEdge : isLeftToRight ? .maxXEdge : .minXEdge
        return shown.divided(atDistance: length, from: end).slice
    }

    public var isUnseen: Bool { start != nil && sight == nil }
    public mutating func isDrawn(at time: TimeInterval) { if isUnseen { sight = time } }

    private static func isSame(_ one: CGRect, _ other: CGRect) -> Bool {
        abs(one.minX - other.minX) < 0.01 && abs(one.minY - other.minY) < 0.01 && abs(one.maxX - other.maxX) < 0.01 && abs(one.maxY - other.maxY) < 0.01
    }

    private func isMoving(at time: TimeInterval) -> Bool { start.map { time < min(max(arrival ?? .infinity, sight ?? .infinity), $0 + limit) } ?? false }

    /// Whether the point was part of the move at `time`.
    public func refuses(_ point: CGPoint, at time: TimeInterval) -> Bool {
        guard let start, let place else { return false }
        if isMoving(at: time) { return way.contains(point) }
        return place.contains(point) && time < min(max((sight ?? .infinity) + Self.least, (arrival ?? .infinity) + Self.rest), start + limit + Self.rest)
    }
}
