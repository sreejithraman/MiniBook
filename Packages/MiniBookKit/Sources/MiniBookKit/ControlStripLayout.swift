// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0
// Modified 2026-12-21 for MiniBook. Lay the toolbar out in zones.

public import Foundation
public import RemoteDesktopInteraction

extension SessionModel {
    /// The demo echoes text on screen. Keep the device clipboard and password picker out of it.
    public var offersDevicePaste: Bool { acceptsInput && !computer.isDemo }

    /// The toolbar has the Paste menu. It stays while a dropped connection comes back.
    public var hasPasteMenu: Bool { offersInput && !computer.isDemo }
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
    private let floatingHandleLength: CGFloat?
    private let column: CGRect?
    /// All it can be dragged over.
    private let area: CGRect
    /// The edge with a free column beyond `bounds`, and whether the toolbar is in it.
    public let columnEdge: DisplayEdge?
    public let isInColumn: Bool
    public let edge: DisplayEdge
    public let vertical: Bool
    public let contents: ToolbarContents
    public let plan: ToolbarPlan
    public var isCollapsed: Bool { !isInColumn && floatingHandleLength != nil }
    /// The whole edge for islands, which spread along it. The bar and the handle are only as long as
    /// their buttons.
    public let frame: CGRect
    /// A finger sliding on Zoom still has the length of the edge when the handle is short.
    public let zoomTrack: CGRect
    /// All the room there is along the edge, which an open toolbar is planned for.
    public let available: CGFloat
    public var isSplit: Bool { !isCollapsed && !plan.isJoined }

    /// How far a finger takes islands off their edge before they go to another. They reach into the
    /// corners, where the next edge is as near as their own.
    private static let release: CGFloat = 60
    /// And how near the edge across from theirs counts as there, for a finger that came straight over.
    /// What they are dragged by is at the end of them, always near another edge.
    private static let reach: CGFloat = 120

    /// Where a toolbar can be on a stage of `size`: inside the safe area, whatever the system has beyond
    /// it. The iPhone Duo has its clock and signal there, down one side. `bottom` is what else covers
    /// the bottom, and in a window the system's controls take a top corner inside the safe area.
    public static func bounds(in size: CGSize, safe: ViewInsets, bottom: CGFloat = 0, isWindowed: Bool = false) -> CGRect {
        let margin: CGFloat = 8
        let (left, top) = (safe.left + margin, safe.top + (isWindowed ? 44 : margin))
        return CGRect(x: left, y: top, width: max(ToolbarPlan.button, size.width - left - safe.right - margin),
                      height: max(ToolbarPlan.button, size.height - top - max(safe.bottom, bottom) - margin))
    }

    /// `rowMargin` is kept clear at each end of a toolbar that runs across, beyond `bounds`. `column` is a
    /// free strip of the screen beyond `bounds`, on the far side of the trackpad. The toolbar stays
    /// open there. Its floating position and collapse preference apply again when it leaves.
    public init(bounds: CGRect, position: ControlStripPosition, collapsed: Bool, contents: ToolbarContents,
                rowStart: CGFloat? = nil, rowMargin: CGFloat = 0, column: CGRect? = nil, usesColumn: Bool = true) {
        // The hinge limits where the strip rests, never which edge is nearest.
        self.bounds = bounds
        self.column = column
        area = column.map(bounds.union) ?? bounds
        columnEdge = column.map { $0.midX < bounds.midX ? .left : .right }
        self.contents = contents
        isInColumn = usesColumn && column != nil
        let start = min(max(rowStart ?? bounds.minX + rowMargin, bounds.minX), bounds.maxX - ToolbarPlan.button)
        row = CGRect(x: start, y: bounds.minY, width: max(ToolbarPlan.button, bounds.maxX - rowMargin - start), height: bounds.height)
        let handle = CGFloat(1 + [contents.keptButton != .nothing, contents.isTransferring].count { $0 }) * ToolbarPlan.button
        floatingHandleLength = collapsed ? handle : nil
        let handleLength = isInColumn ? nil : floatingHandleLength
        let least = handleLength ?? ToolbarPlan.leastLength(for: contents)
        let side = position.edge.isVertical
        if isInColumn, let columnEdge {
            edge = columnEdge
        } else if side && bounds.height < least && row.width > bounds.height {
            edge = .bottom
        } else if !side && row.width < least && bounds.height > row.width {
            edge = .right
        } else {
            edge = position.edge
        }
        vertical = edge.isVertical
        // Where a toolbar that runs down is: a side of `bounds`, or the column.
        let rail = if isInColumn, let column {
            CGRect(x: column.midX - ToolbarPlan.button / 2, y: column.minY, width: ToolbarPlan.button, height: column.height)
        } else {
            CGRect(x: edge == .left ? bounds.minX : bounds.maxX - ToolbarPlan.button, y: bounds.minY,
                   width: ToolbarPlan.button, height: bounds.height)
        }
        available = vertical ? rail.height : row.width
        plan = ToolbarPlan.fitting(available, contents: contents, vertical: vertical)
        let extent = handleLength ?? (plan.isJoined ? min(available, plan.length(of: contents)) : available)
        let offset = (available - extent) * (isInColumn ? 0.5 : position.fraction)
        if vertical {
            frame = CGRect(x: rail.minX, y: rail.minY + offset, width: ToolbarPlan.button, height: extent)
        } else {
            frame = CGRect(x: row.minX + offset, y: edge == .top ? bounds.minY : bounds.maxY - ToolbarPlan.button,
                           width: extent, height: ToolbarPlan.button)
        }
        let track = vertical ? rail : CGRect(x: row.minX, y: frame.minY, width: row.width, height: frame.height)
        zoomTrack = handleLength == nil ? frame : track
    }

    /// The picture can run under a collapsed handle. Other controls still need to clear it.
    public func fittedInsets(in size: CGSize, preserving insets: ViewInsets) -> (picture: ViewInsets, controls: ViewInsets) {
        if isInColumn { return (insets, insets) }
        var fit = insets
        switch edge {
        case .left: fit.left = max(fit.left, frame.maxX + 6)
        case .right: fit.right = max(fit.right, size.width - frame.minX + 6)
        case .top: fit.top = max(fit.top, frame.maxY + 6)
        case .bottom: fit.bottom = max(fit.bottom, size.height - frame.minY + 6)
        }
        return (isCollapsed ? insets : fit, fit)
    }

    /// While dragging the toolbar follows the finger without rotating under it, and stays within the
    /// bounds. Islands fill their edge, so they only leave it across.
    public func centre(translation: CGSize) -> CGPoint {
        let x = min(max(frame.minX + translation.width, area.minX), area.maxX - frame.width)
        let y = min(max(frame.minY + translation.height, area.minY), area.maxY - frame.height)
        return CGPoint(x: x + frame.width / 2, y: y + frame.height / 2)
    }

    /// How far a toolbar in the column is from the desktop: the trackpad can be between them.
    public var distanceFromDesktop: CGFloat {
        guard isInColumn else { return 0 }
        return max(0, edge == .left ? bounds.minX - frame.maxX : frame.minX - bounds.maxX)
    }

    /// The width a panel beside the toolbar can have.
    public var panelRoom: CGFloat { bounds.width - (vertical ? ToolbarPlan.button + 10 : 0) }

    /// Where the middle of a panel of `size` goes to stand beside `anchor` on the picture's side of the
    /// toolbar, within the bounds: not over the trackpad, which would cover it.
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

    /// Snap to the edge nearest the drop, or into the column if it is there. Along the same axis keep the grab
    /// point under the finger. Islands, and a toolbar in the column, have no place along their edge to keep.
    public func drop(at point: CGPoint, translation: CGSize) -> ControlStripPosition {
        if let columnEdge, let column, (column.minX...column.maxX).contains(point.x) { return ControlStripPosition(edge: columnEdge) }
        let distances: [DisplayEdge: CGFloat] = [
            .left: point.x - bounds.minX, .right: bounds.maxX - point.x,
            .top: point.y - bounds.minY, .bottom: bounds.maxY - point.y,
        ]
        let nearest = DisplayEdge.allCases.min { distances[$0, default: 0] < distances[$1, default: 0] } ?? edge
        // Dragging an open column out into a previously collapsed edge restores the handle under the finger.
        if isInColumn, let length = floatingHandleLength {
            let travel = (nearest.isVertical ? bounds.height : row.width) - length
            let offset = (nearest.isVertical ? point.y - bounds.minY : point.x - row.minX) - length / 2
            return ControlStripPosition(edge: nearest, fraction: travel > 0 ? offset / travel : 0.5)
        }
        if isSplit {
            let travelled = switch edge {
            case .left: translation.width
            case .right: -translation.width
            case .top: translation.height
            case .bottom: -translation.height
            }
            if travelled < Self.release { return ControlStripPosition(edge: edge) }
            let isStraight = travelled > abs(vertical ? translation.height : translation.width)
            return ControlStripPosition(edge: isStraight && distances[edge.opposite, default: 0] < Self.reach ? edge.opposite : nearest)
        }
        let side = nearest.isVertical
        let fraction: CGFloat
        if side != vertical {
            fraction = side ? (point.y - bounds.minY) / bounds.height : (point.x - row.minX) / row.width
        } else {
            let centre = centre(translation: translation)
            let travel = side ? bounds.height - frame.height : row.width - frame.width
            let offset = side ? centre.y - bounds.minY - frame.height / 2 : centre.x - row.minX - frame.width / 2
            fraction = travel > 0 ? offset / travel : 0.5
        }
        return ControlStripPosition(edge: nearest, fraction: fraction)
    }
}

private extension DisplayEdge {
    var isVertical: Bool { self == .left || self == .right }
}
