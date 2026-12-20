// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0
// Modified 2026-12-13 for MiniBook.

import Foundation
import Testing
@testable import MiniBookKit

@Suite struct ControlStripLayoutTests {
    private let bounds = CGRect(x: 18, y: 80, width: 560, height: 320)

    private func layout(_ edge: DisplayEdge, in area: CGRect, collapsed: Bool = false,
                        transferring: Bool = false, available: Set<ControlStripAction> = [.zoom, .files],
                        pages: Int = 2) -> ControlStripLayout {
        ControlStripLayout(bounds: area, position: ControlStripPosition(edge: edge), collapsed: collapsed,
                           acceptsInput: true, windowed: false, transferring: transferring, availableActions: available, pages: pages)
    }

    @Test(arguments: DisplayEdge.allCases)
    func snapsToTheNearestEdgeAndRotates(_ edge: DisplayEdge) {
        let strip = layout(edge, in: bounds)
        let point = CGPoint(x: strip.frame.midX, y: strip.frame.midY)
        let other = layout(strip.vertical ? .bottom : .left, in: bounds)
        #expect(other.drop(at: point, translation: .zero) == ControlStripPosition(edge: edge))
        #expect(bounds.contains(strip.frame))
        #expect(strip.vertical == (edge == .left || edge == .right))
        #expect(strip.actions.inline.contains(.zoom))
    }

    @Test func promotesEachAvailableCommandOnceAtItsExactFit() {
        let all = Set(ControlStripAction.allCases)
        let steps: [(CGFloat, ControlStripAction)] = [
            (404, .files), (448, .mute), (492, .displays), (536, .quality),
        ]
        var expected: Set<ControlStripAction> = [.zoom]
        for (width, action) in steps {
            let smaller = CGRect(x: 0, y: 0, width: width - 1, height: 600)
            #expect(layout(.top, in: smaller, available: all).actions.inline == expected)
            expected.insert(action)
            let area = CGRect(x: 0, y: 0, width: width, height: width)
            for edge in DisplayEdge.allCases {
                let strip = layout(edge, in: area, available: all)
                #expect(strip.actions.inline == expected)
                #expect(strip.actions.overflow == all.subtracting(expected))
                #expect(strip.actions.groupSpacing == 0)
                #expect((strip.vertical ? strip.frame.height : strip.frame.width) == width)
            }
        }
    }

    @Test(arguments: DisplayEdge.allCases)
    func groupGapsShrinkBeforeButtonsMoveIntoMore(_ edge: DisplayEdge) {
        for (length, gap) in [(404, 0), (414, 5), (420, 8), (456, 8)] {
            let area = CGRect(x: 0, y: 0, width: length, height: length)
            let strip = layout(edge, in: area)
            #expect(strip.actions.inline == [.zoom, .files])
            #expect(strip.actions.groupSpacing == CGFloat(gap))
            #expect(strip.lengthWithoutSpacing == 404)
            #expect((strip.vertical ? strip.frame.height : strip.frame.width) == CGFloat(404 + 2 * gap))
        }
    }

    /// The buttons narrow to 36 points for it, also with the map of workspaces in the switch.
    @Test(arguments: [(295, 2), (296, 2), (331, 3), (332, 3), (359, 3), (386, 3)])
    func zoomStaysOnAPhonesToolbar(_ length: Int, pages: Int) {
        let area = CGRect(x: 0, y: 0, width: length, height: length)
        let strip = layout(.bottom, in: area, pages: pages)
        #expect(strip.actions.inline.contains(.zoom) == (length >= 224 + 36 * pages))
        #expect(strip.actions.overflow.contains(.zoom) == (length < 224 + 36 * pages))
        #expect(area.contains(strip.frame))
    }

    @Test func aPracticeSessionGetsFilesInTheSpaceOfThePasteControl() {
        let area = CGRect(x: 8, y: 10, width: 360, height: 524)
        let strip = ControlStripLayout(bounds: area, position: .init(edge: .bottom), collapsed: false,
                                       acceptsInput: true, windowed: false, transferring: false,
                                       availableActions: [.zoom, .files], allowsPaste: false)
        #expect(strip.actions.inline == [.zoom, .files])
        #expect(area.contains(strip.frame))
        #expect(layout(.bottom, in: area).actions.overflow == [.files])
    }

    @Test func noEmptyViewGroupInACompactWindow() {
        let strip = ControlStripLayout(bounds: CGRect(x: 0, y: 0, width: 300, height: 600),
                                       position: ControlStripPosition(edge: .bottom), collapsed: false,
                                       acceptsInput: true, windowed: true, transferring: false,
                                       availableActions: [.files])
        #expect(!strip.actions.hasViewControls)
        #expect(strip.frame.width == strip.lengthWithoutSpacing + 8)
    }

    @Test func unavailableCommandsTakeNoSpaceAndProgressReplacesFiles() {
        let area = CGRect(x: 0, y: 0, width: 448, height: 500)
        let available: Set<ControlStripAction> = [.zoom, .files, .quality]
        let regular = layout(.bottom, in: area, available: available)
        #expect(regular.actions.inline == available)
        let active = layout(.bottom, in: area, transferring: true, available: available)
        #expect(active.actions.inline == [.zoom, .quality])
        #expect(active.actions.overflow.isEmpty)
        #expect(active.frame == regular.frame)
        let collapsed = layout(.bottom, in: area, collapsed: true, transferring: true, available: available)
        #expect(collapsed.actions.inline.isEmpty)
        #expect(collapsed.frame.width == 132)
    }

    @Test func laptopReservesTheConnectionAndInputSwitches() {
        let available: Set<ControlStripAction> = [.zoom, .files, .displays]
        let compact = ControlStripActions.laptop(width: 539, available: available, acceptsInput: true, transferring: false)
        #expect(compact.inline == [.zoom])
        let snug = ControlStripActions.laptop(width: 594, available: available, acceptsInput: true, transferring: false)
        #expect(snug.inline == available)
        #expect(snug.groupSpacing == 4)
        let wide = ControlStripActions.laptop(width: 614, available: available, acceptsInput: true, transferring: false)
        #expect(wide.inline == available)
        #expect(wide.groupSpacing == 8)
        // A third page in the switch takes 48 points more.
        for (width, expected) in [(587.0, compact), (642, snug), (662, wide)] {
            let paged = ControlStripActions.laptop(width: width, available: available, acceptsInput: true, transferring: false, pages: 3)
            #expect(paged.inline == expected.inline && paged.groupSpacing == expected.groupSpacing)
        }
        let active = ControlStripActions.laptop(width: 614, available: available, acceptsInput: true, transferring: true)
        #expect(active.inline == [.zoom])
        #expect(active.overflow == [.displays])
    }

    @Test func aFoldLimitsTheRestingRowButIsNeverASnapEdge() {
        let stage = CGRect(x: 8, y: 8, width: 784, height: 584)
        for collapsed in [true, false] {
            let strip = ControlStripLayout(bounds: stage, position: ControlStripPosition(edge: .bottom), collapsed: collapsed,
                                           acceptsInput: true, windowed: false, transferring: false, availableActions: [.zoom],
                                           rowStart: 414)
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
                                       acceptsInput: true, windowed: false, transferring: false, availableActions: [],
                                       systemColumn: column)
        #expect(column.contains(strip.frame))
        let drop = strip.drop(at: CGPoint(x: 22, y: 120), translation: CGSize(width: 0, height: -120))
        #expect(drop == ControlStripPosition(edge: .left, fraction: 0))
    }

    @Test func invalidFractionsCentreTheStrip() {
        #expect(ControlStripPosition(edge: .top, fraction: .nan) == ControlStripPosition(edge: .top))
    }

    @Test func draggingPastACornerStopsAtTheSafeArea() {
        let strip = layout(.bottom, in: bounds)
        let translation = CGSize(width: -700, height: 500)
        let centre = strip.centre(translation: translation)
        #expect(centre.x == bounds.minX + strip.frame.width / 2)
        #expect(centre.y == bounds.maxY - strip.frame.height / 2)
        #expect(strip.drop(at: CGPoint(x: 50, y: 400), translation: translation).fraction == 0)
    }

    @Test func aShortKeyboardGapFitsTheHandleButTurnsTheOpenStrip() {
        let gap = CGRect(x: 70, y: 8, width: 500, height: 120)
        let strip = layout(.right, in: gap)
        #expect(strip.edge == .bottom)
        #expect(gap.contains(strip.frame))
        let handle = layout(.right, in: gap, collapsed: true)
        #expect(handle.edge == .right)
        #expect(handle.actions.groupSpacing == 0)
        #expect(handle.frame.size == CGSize(width: 44, height: 88))
    }

    @Test(arguments: [true, false])
    func collapseLeavesAKeyboardOnlyWhenInputIsAllowed(_ acceptsInput: Bool) {
        let strip = ControlStripLayout(bounds: bounds, position: .init(edge: .bottom), collapsed: true,
                                       acceptsInput: acceptsInput, windowed: false, transferring: false,
                                       availableActions: [.zoom, .files])
        #expect(strip.frame.width == (acceptsInput ? 88 : 44))
        #expect(strip.collapseLabelWidth == 0)
    }

    @Test func collapseLabelOnlyUsesSpareHorizontalSpace() {
        #expect(layout(.bottom, in: bounds).collapseLabelWidth == 60)
        #expect(layout(.right, in: bounds).collapseLabelWidth == 0)
        let phone = CGRect(x: 8, y: 8, width: 386, height: 800)
        #expect(layout(.top, in: phone).collapseLabelWidth == 0)
    }
}
