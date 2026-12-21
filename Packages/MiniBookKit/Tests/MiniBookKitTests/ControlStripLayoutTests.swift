// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0
// Modified 2026-12-13 for MiniBook.

import Foundation
import Testing
@testable import MiniBookKit

@Suite struct ControlStripLayoutTests {
    private let bounds = CGRect(x: 18, y: 80, width: 560, height: 320)
    private let phone = CGRect(x: 8, y: 8, width: 386, height: 800)
    /// Six pinned keys, as on a Mac.
    private let mac = ToolbarContents(computerLength: 150, desktopLength: 118, pinnedCount: 6)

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
        #expect(strip.plan.showsZoom)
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

    @Test func aPhonesBarIsOnlyAsLongAsItsButtonsAndCanBePlacedAlongTheEdge() {
        let bar = layout(.bottom, in: phone)
        #expect(!bar.isSplit && bar.frame.width == 351 && bar.frame.midX == phone.midX)
        #expect(layout(.bottom, in: phone, fraction: 0).frame.minX == phone.minX)
        #expect(bar.drop(at: CGPoint(x: 100, y: 780), translation: CGSize(width: -100, height: 0)) == .init(edge: .bottom, fraction: 0))
        // Narrower than its buttons it takes all there is, and they narrow.
        #expect(layout(.bottom, in: CGRect(x: 0, y: 0, width: 330, height: 600)).frame.width == 330)
    }

    /// A button at the end of an island is as near the next edge as its own.
    @Test func aSmallMoveInACornerKeepsIslandsOnTheirEdge() {
        let area = CGRect(x: 8, y: 8, width: 1000, height: 700)
        let strip = layout(.bottom, in: area)
        let corner = CGPoint(x: area.maxX - 10, y: area.maxY - 30)
        #expect(strip.drop(at: corner, translation: CGSize(width: 9, height: -9)) == .init(edge: .bottom))
        #expect(strip.drop(at: CGPoint(x: corner.x, y: area.maxY - 122), translation: CGSize(width: 0, height: -100)) == .init(edge: .right))
        // Not even a long way along the edge leaves it.
        #expect(strip.drop(at: CGPoint(x: area.minX + 5, y: area.maxY - 22), translation: CGSize(width: -900, height: 0)) == .init(edge: .bottom))
    }

    @Test func islandsFollowTheFinger() {
        let strip = layout(.bottom, in: CGRect(x: 8, y: 8, width: 1000, height: 700))
        let centre = strip.centre(translation: CGSize(width: -40, height: -300))
        #expect(centre == CGPoint(x: strip.frame.midX - 40, y: strip.frame.midY - 300))
    }

    @Test func aTransferTakesAButtonInTheHandle() {
        var contents = mac
        contents.isTransferring = true
        #expect(layout(.bottom, in: bounds, collapsed: true, contents: contents).frame.width == 132)
        #expect(layout(.bottom, in: phone, contents: contents).plan.showsZoom)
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
            #expect(drop == ControlStripPosition(edge: .top, fraction: 0))
        }
    }

    @Test func aShortSystemColumnDoesNotMoveTheTopSnapEdge() {
        let column = CGRect(x: 0, y: 140, width: 44, height: 200)
        let strip = ControlStripLayout(bounds: bounds, position: ControlStripPosition(edge: .left), collapsed: true,
                                       contents: mac, systemColumn: column)
        #expect(column.contains(strip.frame))
        let drop = strip.drop(at: CGPoint(x: 22, y: 120), translation: CGSize(width: 0, height: -120))
        #expect(drop == ControlStripPosition(edge: .left, fraction: 0))
    }

    /// The folded Duo's column starts below its clock.
    @Test func theToolbarStaysInTheSystemColumn() {
        let area = CGRect(x: 8, y: 98, width: 366, height: 540)
        let column = CGRect(x: 402, y: 166, width: 44, height: 470)
        let standard = layout(.right, in: area)
        #expect(standard.fits(columnOf: column.height) && !standard.fits(columnOf: 200))
        #expect(layout(.right, in: area, collapsed: true).fits(columnOf: 88))
        let strip = ControlStripLayout(bounds: area, position: .init(edge: .right), collapsed: false, contents: mac, systemColumn: column)
        #expect(strip.frame == column && strip.isSplit && strip.plan.showsKeys)
    }

    @Test func invalidFractionsCentreTheStrip() {
        #expect(ControlStripPosition(edge: .top, fraction: .nan) == ControlStripPosition(edge: .top))
    }

    @Test func draggingPastACornerStopsAtTheSafeArea() {
        let strip = layout(.bottom, in: phone)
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
        let contents = ToolbarContents(computerLength: 150, pageCount: acceptsInput ? 2 : 0)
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
