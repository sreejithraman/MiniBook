// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0
// Modified 2026-12-21 for MiniBook. Lay the toolbar out in zones.

public import Foundation

extension SessionModel {
    /// The demo echoes text on screen. Keep the device clipboard and password picker out of it.
    public var offersDevicePaste: Bool { acceptsInput && !computer.isDemo }
}

/// A physical edge and a position in the space the toolbar can travel along it. A fraction keeps
/// the same corner or centre when the window changes size.
public struct ControlStripPosition: Sendable, Hashable {
    public let edge: DisplayEdge
    public let fraction: Double

    public init(edge: DisplayEdge, fraction: Double = 0.5) {
        self.edge = edge
        self.fraction = fraction.isFinite ? min(max(fraction, 0), 1) : 0.5
    }
}

/// Geometry in stage points. A keyboard or fold can temporarily displace the toolbar without
/// overwriting where the person put it.
public struct ControlStripLayout: Sendable {
    private let bounds: CGRect
    private let row: CGRect
    private let column: CGRect
    public let edge: DisplayEdge
    public let vertical: Bool
    public let contents: ToolbarContents
    public let plan: ToolbarPlan
    public let isCollapsed: Bool
    /// The whole edge for islands, which spread along it. The bar and the handle are only as long as
    /// their buttons.
    public let frame: CGRect
    public var isSplit: Bool { !isCollapsed && !plan.isJoined }

    /// How far a finger takes islands off their edge before they go to another. They reach into the
    /// corners, where the next edge is as near as their own.
    private static let release: CGFloat = 60

    /// `rowMargin` is kept clear at each end of a toolbar that runs across, beyond `bounds`.
    public init(bounds: CGRect, position: ControlStripPosition, collapsed: Bool, contents: ToolbarContents,
                rowStart: CGFloat? = nil, rowMargin: CGFloat = 0, systemColumn: CGRect? = nil) {
        // The hinge and system icons limit where the strip rests, never which edge is nearest.
        self.bounds = bounds
        self.contents = contents
        isCollapsed = collapsed
        let start = min(max(rowStart ?? bounds.minX + rowMargin, bounds.minX), bounds.maxX - ToolbarPlan.button)
        row = CGRect(x: start, y: bounds.minY, width: max(ToolbarPlan.button, bounds.maxX - rowMargin - start), height: bounds.height)
        column = systemColumn ?? bounds
        // The keyboard and the way back, beside a transfer's progress.
        let handle = CGFloat((contents.pageCount > 0 ? 2 : 1) + (contents.isTransferring ? 1 : 0)) * ToolbarPlan.button
        let least = collapsed ? handle : ToolbarPlan.leastLength(for: contents)
        let side = position.edge.isVertical
        if side && column.height < least && row.width > column.height {
            edge = .bottom
        } else if !side && row.width < least && column.height > row.width {
            edge = .right
        } else {
            edge = position.edge
        }
        vertical = edge.isVertical
        let available = vertical ? column.height : row.width
        plan = ToolbarPlan.fitting(available, contents: contents, vertical: vertical)
        let extent = collapsed ? handle : plan.isJoined ? min(available, plan.length(of: contents)) : available
        let offset = (available - extent) * position.fraction
        if vertical {
            frame = CGRect(x: edge == .left ? column.minX : column.maxX - ToolbarPlan.button,
                           y: column.minY + offset, width: ToolbarPlan.button, height: extent)
        } else {
            frame = CGRect(x: row.minX + offset, y: edge == .top ? bounds.minY : bounds.maxY - ToolbarPlan.button,
                           width: extent, height: ToolbarPlan.button)
        }
    }

    /// Whether a column this long can hold the toolbar without giving up Zoom.
    public func fits(columnOf height: CGFloat) -> Bool {
        isCollapsed ? height >= frame.height : ToolbarPlan.fitting(height, contents: contents, vertical: true).showsZoom
    }

    /// While dragging the toolbar follows the finger without rotating under it.
    public func centre(translation: CGSize) -> CGPoint {
        if isSplit {
            // They fill their edge, so there is nothing along it to stop at.
            return CGPoint(x: frame.midX + translation.width, y: frame.midY + translation.height)
        }
        let travel = bounds.union(frame)
        let x = min(max(frame.minX + translation.width, travel.minX), travel.maxX - frame.width)
        let y = min(max(frame.minY + translation.height, travel.minY), travel.maxY - frame.height)
        return CGPoint(x: x + frame.width / 2, y: y + frame.height / 2)
    }

    /// The width a panel beside the toolbar can have.
    public var panelRoom: CGFloat { bounds.width - (vertical ? ToolbarPlan.button + 10 : 0) }

    /// Where the middle of a panel of `size` goes to stand beside `anchor` on the picture's side of the
    /// toolbar, within the bounds.
    public func panelCentre(beside anchor: CGRect, size: CGSize) -> CGPoint {
        let gap: CGFloat = 10
        let (width, height) = (size.width / 2, size.height / 2)
        let point = switch edge {
        case .left: CGPoint(x: anchor.maxX + gap + width, y: anchor.midY)
        case .right: CGPoint(x: anchor.minX - gap - width, y: anchor.midY)
        case .top: CGPoint(x: anchor.midX, y: anchor.maxY + gap + height)
        case .bottom: CGPoint(x: anchor.midX, y: anchor.minY - gap - height)
        }
        return CGPoint(x: max(min(point.x, bounds.maxX - width), bounds.minX + width),
                       y: max(min(point.y, bounds.maxY - height), bounds.minY + height))
    }

    /// Snap to the edge nearest the drop. Along the same axis keep the grab point under the finger.
    /// Islands have no place along their edge to keep.
    public func drop(at point: CGPoint, translation: CGSize) -> ControlStripPosition {
        let travelled = switch edge {
        case .left: translation.width
        case .right: -translation.width
        case .top: translation.height
        case .bottom: -translation.height
        }
        if isSplit, travelled < Self.release { return ControlStripPosition(edge: edge) }
        let distances: [(DisplayEdge, CGFloat)] = [
            (.left, point.x - bounds.minX), (.right, bounds.maxX - point.x),
            (.top, point.y - bounds.minY), (.bottom, bounds.maxY - point.y),
        ]
        let target = distances.min { $0.1 < $1.1 }?.0 ?? edge
        if isSplit { return ControlStripPosition(edge: target) }
        let side = target.isVertical
        let fraction: CGFloat
        if side != vertical {
            fraction = side ? (point.y - bounds.minY) / bounds.height : (point.x - row.minX) / row.width
        } else {
            let centre = centre(translation: translation)
            let track = target == edge ? column : bounds
            let travel = side ? track.height - frame.height : row.width - frame.width
            let offset = side ? centre.y - track.minY - frame.height / 2 : centre.x - row.minX - frame.width / 2
            fraction = travel > 0 ? offset / travel : 0.5
        }
        return ControlStripPosition(edge: target, fraction: fraction)
    }
}

private extension DisplayEdge {
    var isVertical: Bool { self == .left || self == .right }
}
