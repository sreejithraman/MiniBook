// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import RemoteDesktopInteraction
import SwiftUI
import MiniBookKit

/// How the device is folded, as far as layout is concerned.
///
/// This file and `SessionArrangement.swift` are the only places that use iPhone Duo API; everything
/// in them is behind `#available(iOS 27.1, *)`. The pose comes from the system's *division* reserved
/// region — where it says content should split — never from the hinge angle.
struct FoldContext: Hashable {
    enum Pose: Hashable {
        /// No active fold: closed, opened flat, or a device that does not fold.
        case flat
        /// An active fold running across the screen (laptop pose): the input deck gets the lower pane.
        case docked
        /// An active fold running down the screen (book pose, partly open): panes stay overlaid.
        case book
    }

    var pose: Pose = .flat
    /// The fold's frame in the arrangement's coordinate space, when there is one.
    var division: CGRect?
    /// What the camera and the clock cover, in the coordinates of the whole screen. `nil` where the system
    /// does not say.
    var occlusions: [CGRect]?
    /// True when a test argument, not the system, produced this context.
    var isSimulated = false

    /// Reads the fold from the system for a view's geometry.
    @MainActor
    static func resolve(_ proxy: GeometryProxy) -> FoldContext {
        if #available(iOS 27.1, *) {
            guard let fold = proxy.reservedRegions(kind: .division).first(where: \.isActive) else { return FoldContext() }
            return FoldContext(pose: fold.frame.width >= fold.frame.height ? .docked : .book, division: fold.frame)
        }
        return FoldContext()
    }

    /// The column an iPhone Duo keeps for its camera and clock, for the stand-in that is open on its side.
    static let simulatedColumn: CGFloat = 84

    /// Reads what is covered. The view has to reach under it: the system only tells about its own frame.
    @MainActor
    static func occlusions(in proxy: GeometryProxy) -> [CGRect]? {
        guard #available(iOS 27.1, *) else { return nil }
        return proxy.reservedRegions(kind: .occlusion).filter(\.isActive).map(\.frame)
    }

    /// The width of the column that an open iPhone Duo on its side keeps for its camera and clock. `nil` on
    /// every other screen: a phone's margins are the same at both sides, and a closed iPhone Duo is too small
    /// to be `size`, the whole screen.
    func columnWidth(of size: CGSize, insets: EdgeInsets) -> CGFloat? {
        guard occlusions != nil, min(size.width, size.height) >= 600,
              insets.trailing > insets.leading, insets.trailing >= ToolbarPlan.button + 12 else { return nil }
        return insets.trailing
    }

    /// The part of that column, `inset` wide, where a toolbar fits, in the coordinates of the whole screen,
    /// `size`. It is as wide as the column. `bottom` is what a panel or a keyboard covers of it.
    func freeColumn(in size: CGSize, inset: CGFloat, isTrailing: Bool, bottom: CGFloat = 0) -> CGRect? {
        guard let occlusions else { return nil }
        let column = CGRect(x: isTrailing ? size.width - inset : 0, y: 0, width: inset, height: size.height)
        let toolbar = column.insetBy(dx: (inset - ToolbarPlan.button) / 2 - 2, dy: 0)
        let covered = occlusions.filter { $0.intersects(toolbar) }.map { Double($0.minY)..<Double($0.maxY) }
        return DeckLayout.freeSpan(height: size.height - bottom, occluded: covered).map {
            CGRect(x: column.minX, y: $0.lowerBound, width: inset, height: $0.upperBound - $0.lowerBound)
        }
    }

    /// The room at each side of a toolbar in a column this wide. The trackpad has the inner one, so that the
    /// margins at its two sides are the same.
    static func toolbarMargin(inset: CGFloat) -> CGFloat { max(0, (inset - ToolbarPlan.button) / 2) }

    /// How far the camera and the clock reach in from the screen's edge between two heights. Where the
    /// system does not say, all of the column is theirs.
    func coveredWidth(in size: CGSize, inset: CGFloat, isTrailing: Bool, from top: CGFloat, to bottom: CGFloat) -> CGFloat {
        guard let occlusions else { return inset }
        let band = CGRect(x: isTrailing ? size.width - inset : 0, y: top, width: inset, height: max(0, bottom - top))
        return occlusions.filter { $0.intersects(band) }.map { isTrailing ? size.width - $0.minX : $0.maxX }.max().map { min($0, inset) } ?? 0
    }

    /// The context a `-MiniBookFoldOverride` argument stands for, in a container of the given size.
    static func simulated(_ override: FoldOverride, in size: CGSize) -> FoldContext {
        let thickness = 12.0
        switch override {
        case .docked:
            return FoldContext(pose: .docked, division: CGRect(x: 0, y: (size.height - thickness) / 2, width: size.width, height: thickness), isSimulated: true)
        case .book:
            return FoldContext(pose: .book, division: CGRect(x: (size.width - thickness) / 2, y: 0, width: thickness, height: size.height), isSimulated: true)
        case .open:
            // In full screen nothing covers the column of a real one.
            return FoldContext(occlusions: [], isSimulated: true)
        }
    }
}

extension SessionModel {
    /// The column at the screen's edge is free: only in full screen has the system put its clock away.
    var hasFreeColumn: Bool { uiState.showsFullScreen && !uiState.isWindowed }
}

extension EnvironmentValues {
    @Entry var foldContext = FoldContext()
}

/// Tells its content which side the system stands its bars up along, when it does: on the outer
/// display of a closed iPhone Duo the title bar becomes a column on the trailing side. `nil`
/// everywhere bars are horizontal, and on systems without the notion.
struct VerticalBarEdgeReader<Content: View>: View {
    @ViewBuilder var content: (HorizontalEdge?) -> Content

    var body: some View {
        if #available(iOS 27.1, *) {
            Reader(content: content)
        } else {
            content(nil)
        }
    }

    @available(iOS 27.1, *)
    private struct Reader<Inner: View>: View {
        @Environment(\.toolbarVerticalEdge) private var edge
        @ViewBuilder var content: (HorizontalEdge?) -> Inner

        var body: some View { content(edge) }
    }
}
