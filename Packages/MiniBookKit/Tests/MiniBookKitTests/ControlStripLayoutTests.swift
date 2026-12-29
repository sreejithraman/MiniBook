// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0
// Modified 2026-12-13 for MiniBook.

import Foundation
import RemoteDesktopInteraction
import Testing
@testable import MiniBookKit

@Suite struct ControlStripLayoutTests {
    private let bounds = CGRect(x: 18, y: 80, width: 560, height: 320)
    private let phone = CGRect(x: 8, y: 8, width: 386, height: 800)
    /// Six pinned keys, as on a Mac.
    private let mac = ToolbarContents(desktopLength: 118, pinnedCount: 6, hasPaste: true)

    private func layout(_ edge: DisplayEdge, in area: CGRect, fraction: Double = 0.5, collapsed: Bool = false,
                        contents: ToolbarContents? = nil) -> ControlStripLayout {
        ControlStripLayout(bounds: area, position: ControlStripPosition(edge: edge, fraction: fraction), collapsed: collapsed,
                           contents: contents ?? mac)
    }

    @Test(arguments: DisplayEdge.allCases)
    func snapsToTheNearestEdgeAndRotates(_ edge: DisplayEdge) {
        let strip = layout(edge, in: bounds)
        let point = CGPoint(x: strip.frame.midX, y: strip.frame.midY)
        let other = layout(strip.vertical ? .bottom : .left, in: bounds)
        let travel = CGSize(width: point.x - other.frame.midX, height: point.y - other.frame.midY)
        #expect(other.drop(at: point, translation: travel) == ControlStripPosition(edge: edge))
        #expect(bounds.contains(strip.frame))
        #expect(strip.vertical == (edge == .left || edge == .right))
        // The short sides have room for one bar.
        #expect(strip.isSplit == !strip.vertical)
    }

    @Test(arguments: DisplayEdge.allCases)
    func islandsSpanTheirEdge(_ edge: DisplayEdge) {
        let area = CGRect(x: 8, y: 8, width: 900, height: 900)
        let strip = layout(edge, in: area, fraction: 0.2)
        #expect(strip.isSplit)
        #expect((strip.vertical ? strip.frame.height : strip.frame.width) == 900)
        let handle = layout(edge, in: area, collapsed: true)
        #expect(!handle.isSplit)
        #expect((handle.vertical ? handle.frame.height : handle.frame.width) == 88)
        #expect(handle.frame.midX == area.midX || handle.frame.midY == area.midY)
    }

    @Test func rowsKeepAMarginThatColumnsDoNot() {
        for edge in DisplayEdge.allCases {
            let strip = ControlStripLayout(bounds: CGRect(x: 8, y: 8, width: 736, height: 736), position: .init(edge: edge),
                                           collapsed: false, contents: mac, rowMargin: 4)
            #expect(strip.vertical ? strip.frame.minY == 8 && strip.frame.maxY == 744 : strip.frame.minX == 12 && strip.frame.maxX == 740)
        }
    }

    @Test func aBarAndTheHandleAreOnlyAsLongAsTheirButtonsAndCanBePlacedAlongTheEdge() {
        let wide = CGRect(x: 8, y: 8, width: 760, height: 380)
        #expect(layout(.bottom, in: wide).isSplit && layout(.bottom, in: wide).frame.width == wide.width)
        // Upright, a phone has one bar.
        #expect(!layout(.bottom, in: phone).isSplit && layout(.bottom, in: phone).frame.width <= phone.width)
        let bar = layout(.bottom, in: CGRect(x: 0, y: 0, width: 294, height: 294))
        #expect(!bar.isSplit && bar.frame.width == 290 && bar.frame.midX == 147)
        let handle = layout(.bottom, in: phone, collapsed: true)
        #expect(layout(.bottom, in: phone, fraction: 0, collapsed: true).frame.minX == phone.minX)
        #expect(handle.drop(at: CGPoint(x: 60, y: 780), translation: CGSize(width: -200, height: 0)) == .init(edge: .bottom, fraction: 0))
    }

    /// A button at the end of an island is as near the next edge as its own.
    @Test func aSmallMoveInACornerKeepsIslandsOnTheirEdge() {
        let area = CGRect(x: 8, y: 8, width: 1000, height: 700)
        let strip = layout(.bottom, in: area)
        let corner = CGPoint(x: area.maxX - 10, y: area.maxY - 30)
        #expect(strip.drop(at: corner, translation: CGSize(width: 9, height: -9)) == .init(edge: .bottom))
        #expect(strip.drop(at: CGPoint(x: corner.x, y: area.maxY - 122), translation: CGSize(width: 0, height: -100)) == .init(edge: .right))
        // Straight across is the edge across, though the finger is as near the side all the way.
        #expect(strip.drop(at: CGPoint(x: corner.x, y: area.minY + 100), translation: CGSize(width: 0, height: -570)) == .init(edge: .top))
        #expect(strip.drop(at: CGPoint(x: area.minX + 40, y: area.minY + 100), translation: CGSize(width: -900, height: -570)) == .init(edge: .left))
        // Not even a long way along the edge leaves it.
        #expect(strip.drop(at: CGPoint(x: area.minX + 5, y: area.maxY - 22), translation: CGSize(width: -900, height: 0)) == .init(edge: .bottom))
    }

    @Test func islandsFollowTheFingerAcrossTheStage() {
        let strip = layout(.bottom, in: CGRect(x: 8, y: 8, width: 1000, height: 700))
        #expect(strip.centre(translation: CGSize(width: -40, height: -300)) == CGPoint(x: strip.frame.midX, y: strip.frame.midY - 300))
    }

    /// The iPhone Duo's clock and signal stand down one side, outside the safe area. No edge, drag or
    /// panel puts any of the toolbar there, whichever side it is.
    @Test(arguments: DisplayEdge.allCases, [
        ViewInsets(top: 20, bottom: 21, right: 76), ViewInsets(top: 20, left: 76, bottom: 21),
        ViewInsets(top: 62, bottom: 34), ViewInsets(left: 62, bottom: 21, right: 62),
    ])
    func nothingCrossesTheSafeArea(_ edge: DisplayEdge, safe: ViewInsets) {
        let folded = CGSize(width: 458, height: 678), unfolded = CGSize(width: 951, height: 678), phone = CGSize(width: 402, height: 874)
        for size in [folded, CGSize(width: folded.height, height: folded.width), unfolded, phone] {
            let area = CGRect(x: safe.left, y: safe.top, width: size.width - safe.left - safe.right, height: size.height - safe.top - safe.bottom)
            for (collapsed, fraction) in [(false, 0.5), (true, 0), (true, 0.5), (true, 1)] {
                for rowStart in [nil, size.width / 2 + 14] {
                    let strip = ControlStripLayout(
                        bounds: ControlStripLayout.bounds(in: size, safe: safe), position: .init(edge: edge, fraction: fraction),
                        collapsed: collapsed, contents: mac, rowStart: rowStart, rowMargin: 4
                    )
                    #expect(area.contains(strip.frame))
                    // The buttons keep their size, so they have to fit.
                    #expect(collapsed || strip.plan.length(of: mac) <= (strip.vertical ? strip.frame.height : strip.frame.width))
                    for (x, y) in [(-900.0, 0.0), (900, 0), (0, -900), (0, 900), (900, -900), (-60, 60)] {
                        let centre = strip.centre(translation: CGSize(width: x, height: y))
                        #expect(area.contains(strip.frame.offsetBy(dx: centre.x - strip.frame.midX, dy: centre.y - strip.frame.midY)))
                    }
                    let panel = CGSize(width: 200, height: 80)
                    let centre = strip.panelCentre(beside: strip.frame, size: panel)
                    #expect(area.contains(CGRect(x: centre.x - 100, y: centre.y - 40, width: 200, height: 80)))
                }
            }
        }
    }

    /// A phone with its display zoomed. More shows a transfer's progress, which takes no room of its own.
    @Test func onTheNarrowestPhoneTheButtonsStillFit() {
        var contents = mac
        for isTransferring in [false, true] {
            contents.isTransferring = isTransferring
            let strip = ControlStripLayout(bounds: ControlStripLayout.bounds(in: CGSize(width: 320, height: 693), safe: ViewInsets(top: 47, bottom: 34)),
                                           position: .init(edge: .bottom), collapsed: false, contents: contents, rowMargin: 4)
            #expect(strip.edge == .bottom && strip.plan.showsKeys)
            #expect(strip.plan.length(of: contents) <= (strip.vertical ? strip.frame.height : strip.frame.width))
        }
    }

    @Test(arguments: DisplayEdge.allCases)
    func nothingLeavesNoButtonOrTouchTargetBesideExpand(_ edge: DisplayEdge) {
        var contents = mac
        contents.keptButton = .nothing
        for transferring in [false, true, false] {
            contents.isTransferring = transferring
            let handle = layout(edge, in: phone, collapsed: true, contents: contents)
            let length: CGFloat = transferring ? 88 : 44
            #expect((handle.vertical ? handle.frame.height : handle.frame.width) == length)
            let before = handle.vertical
                ? CGPoint(x: handle.frame.midX, y: phone.midY - length / 2 - 10)
                : CGPoint(x: phone.midX - length / 2 - 10, y: handle.frame.midY)
            #expect(!handle.frame.contains(before))
        }
    }

    @Test(arguments: DisplayEdge.allCases)
    func theZoomTrackStillSpansTheEdgeWhenOnlyZoomAndExpandAreShowing(_ edge: DisplayEdge) {
        var contents = mac
        contents.keptButton = .zoom
        let narrow = CGRect(x: 8, y: 8, width: 320, height: 320)
        let handle = layout(edge, in: narrow, fraction: 0.8, collapsed: true, contents: contents)
        #expect(!handle.plan.showsZoom)
        #expect(handle.zoomTrack.contains(handle.frame))
        #expect((handle.vertical ? handle.zoomTrack.height : handle.zoomTrack.width) == 320)
        let expanded = layout(edge, in: phone, contents: mac)
        #expect(expanded.zoomTrack == expanded.frame)
    }

    @Test func aTransferTakesAButtonInTheHandle() {
        var contents = mac
        contents.isTransferring = true
        #expect(layout(.bottom, in: bounds, collapsed: true, contents: contents).frame.width == 132)
        let open = layout(.bottom, in: phone, contents: contents)
        #expect(open.edge == .bottom && open.plan == layout(.bottom, in: phone).plan)
    }

    @Test func aFoldLimitsTheRestingRowButIsNeverASnapEdge() {
        let stage = CGRect(x: 8, y: 8, width: 784, height: 584)
        for collapsed in [true, false] {
            let strip = ControlStripLayout(bounds: stage, position: ControlStripPosition(edge: .bottom), collapsed: collapsed,
                                           contents: mac, rowStart: 414, rowMargin: 4)
            #expect(strip.frame.minX >= 414)
            let drag = CGSize(width: 300 - strip.frame.midX, height: -550)
            #expect(strip.centre(translation: drag).x == 300)
            let drop = strip.drop(at: CGPoint(x: 300, y: 18), translation: drag)
            #expect(drop == ControlStripPosition(edge: .top, fraction: collapsed ? 0 : 0.5))
        }
    }

    @Test func theColumnBesideTheTrackpadHoldsTheToolbarUntilItIsDraggedOut() {
        // An open iPhone Duo: the desktop, the trackpad from 549, and the column from 859.
        let desktop = CGRect(x: 8, y: 8, width: 533, height: 613), column = CGRect(x: 859, y: 86, width: 83, height: 565)
        func strip(_ usesColumn: Bool, edge: DisplayEdge = .left) -> ControlStripLayout {
            ControlStripLayout(bounds: desktop, position: .init(edge: edge), collapsed: false, contents: mac, column: column, usesColumn: usesColumn)
        }
        let inside = strip(true)
        #expect(inside.isInColumn && inside.edge == .right && inside.columnEdge == .right)
        #expect(column.contains(inside.frame) && inside.frame.midX == column.midX && inside.frame.height == column.height)
        #expect(inside.plan.length(of: mac) <= column.height)
        #expect(inside.drop(at: CGPoint(x: 700, y: 300), translation: CGSize(width: -200, height: 0)).edge == .right)
        #expect(inside.drop(at: CGPoint(x: 30, y: 300), translation: CGSize(width: -870, height: 0)).edge == .left)
        let outside = strip(false)
        #expect(!outside.isInColumn && outside.edge == .left && desktop.contains(outside.frame))
        #expect(outside.drop(at: CGPoint(x: 900, y: 300), translation: CGSize(width: 870, height: 0)).edge == outside.columnEdge)

        // Straight from the bottom, by the end of the row, which hardly leaves its edge.
        #expect(strip(false, edge: .bottom).drop(at: CGPoint(x: 900, y: 599), translation: CGSize(width: 385, height: 0)).edge == .right)

        // What opens beside it is on the desktop: the trackpad would cover it.
        let button = CGRect(x: inside.frame.minX, y: 180, width: 44, height: 44), tip = CGSize(width: 230, height: 90)
        let place = inside.panelCentre(beside: button, size: tip)
        #expect(desktop.contains(CGRect(x: place.x - 115, y: place.y - 45, width: 230, height: 90)) && place.y == button.midY)
        #expect(inside.distanceFromDesktop == inside.frame.minX - desktop.maxX && outside.distanceFromDesktop == 0)
    }

    @Test func onlyTheFloatingToolbarCanCollapse() {
        let desktop = CGRect(x: 8, y: 8, width: 533, height: 613), column = CGRect(x: 859, y: 86, width: 83, height: 565)
        func handle(at position: ControlStripPosition, usesColumn: Bool) -> ControlStripLayout {
            ControlStripLayout(bounds: desktop, position: position, collapsed: true, contents: mac, column: column, usesColumn: usesColumn)
        }
        let inside = handle(at: .init(edge: .bottom, fraction: 0), usesColumn: true)
        #expect(!inside.isCollapsed)
        #expect(inside.frame.height == column.height && inside.frame.midX == column.midX && inside.frame.midY == column.midY)
        let insets = inside.fittedInsets(in: CGSize(width: 950, height: 670), preserving: .zero)
        #expect(insets.picture == .zero && insets.controls == .zero)
        let floating = handle(at: .init(edge: .bottom, fraction: 0), usesColumn: false)
        #expect(floating.isCollapsed && floating.frame.width == 88)
        let across = inside.drop(at: CGPoint(x: 20, y: column.midY), translation: CGSize(width: 20 - column.midX, height: 0))
        let moved = handle(at: across, usesColumn: false)
        #expect(across.edge == .left && moved.isCollapsed && abs(moved.frame.midY - column.midY) < 0.001)
    }

    /// ``DeckLayout/freeSpan(height:occluded:)`` gives a column at least 320 points.
    @Test func everyToolbarFitsInTheShortestColumn() {
        #expect(DeckLayout.freeSpan(height: 344, occluded: []) != nil && DeckLayout.freeSpan(height: 343, occluded: []) == nil)
        // With the lower camera and a keyboard, the part above both.
        #expect(DeckLayout.freeSpan(height: 300, occluded: [581..<663]) == nil && DeckLayout.freeSpan(height: 400, occluded: [581..<663]) == 12..<388)
        let full = ToolbarContents(desktopLength: 400, pinnedCount: 12, hasPaste: true, isTransferring: true)
        #expect(ToolbarPlan.leastLength(for: full) <= 320)
    }

    @Test func invalidFractionsCentreTheStrip() {
        #expect(ControlStripPosition(edge: .top, fraction: .nan) == ControlStripPosition(edge: .top))
    }

    @Test func draggingPastACornerStopsAtTheSafeArea() {
        let strip = layout(.bottom, in: phone, collapsed: true)
        let translation = CGSize(width: -700, height: 500)
        let centre = strip.centre(translation: translation)
        #expect(centre.x == phone.minX + strip.frame.width / 2)
        #expect(centre.y == phone.maxY - strip.frame.height / 2)
        #expect(strip.drop(at: CGPoint(x: 20, y: 800), translation: translation).fraction == 0)
    }

    @Test func aShortKeyboardGapFitsTheHandleButTurnsTheOpenStrip() {
        let gap = CGRect(x: 70, y: 8, width: 500, height: 120)
        let strip = layout(.right, in: gap)
        #expect(strip.edge == .bottom)
        #expect(gap.contains(strip.frame))
        let handle = layout(.right, in: gap, collapsed: true)
        #expect(handle.edge == .right)
        #expect(handle.frame.size == CGSize(width: 44, height: 88))
    }

    @Test(arguments: [true, false])
    func collapseLeavesAKeyboardOnlyWhenInputIsAllowed(_ acceptsInput: Bool) {
        let contents = ToolbarContents(pageCount: acceptsInput ? 2 : 0)
        #expect(layout(.bottom, in: bounds, collapsed: true, contents: contents).frame.width == (acceptsInput ? 88 : 44))
    }

    @Test func aPanelOpensOnThePicturesSideAndStaysOnScreen() {
        let area = CGRect(x: 8, y: 8, width: 600, height: 600)
        let size = CGSize(width: 200, height: 80)
        func centre(_ edge: DisplayEdge, _ anchor: CGRect) -> CGPoint { layout(edge, in: area).panelCentre(beside: anchor, size: size) }
        #expect(centre(.bottom, CGRect(x: 280, y: 564, width: 52, height: 44)) == CGPoint(x: 306, y: 514))
        #expect(centre(.top, CGRect(x: 280, y: 8, width: 52, height: 44)) == CGPoint(x: 306, y: 102))
        // On a side edge it is beside the zone, not over the title.
        #expect(centre(.right, CGRect(x: 564, y: 280, width: 44, height: 52)) == CGPoint(x: 454, y: 306))
        #expect(centre(.left, CGRect(x: 8, y: 280, width: 44, height: 52)) == CGPoint(x: 162, y: 306))
        #expect(centre(.bottom, CGRect(x: 20, y: 564, width: 52, height: 44)).x == 108)
        #expect(centre(.right, CGRect(x: 564, y: 10, width: 44, height: 52)).y == 48)
    }
}
