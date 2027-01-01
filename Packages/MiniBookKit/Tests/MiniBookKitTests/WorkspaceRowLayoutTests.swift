// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import RemoteDesktopInteraction
import Testing
@testable import MiniBookKit

/// The row's width beside esc and three buttons, on an open iPhone Duo upright and sideways and on an 11 and a 13-inch iPad.
@Suite struct WorkspaceRowLayoutTests {
    static let widths = [455.0, 737, 620, 818, 1162]

    @Test(arguments: widths) func fiveFillTheRowWithTheCurrentOneTheWidest(width: Double) {
        for current in 0..<5 {
            let row = WorkspaceRowLayout(width: width, count: 5, currentIndex: current)
            #expect(!row.scrolls && row.offsetOfCurrent == nil)
            #expect(abs(row.current + 4 * row.other + 4 * WorkspaceRowLayout.spacing - width) < 0.01)
            #expect(row.other >= 70 && row.current >= row.other * 1.5)
        }
        let unknown = WorkspaceRowLayout(width: width, count: 5, currentIndex: nil)
        #expect(!unknown.scrolls && abs(5 * unknown.other + 4 * WorkspaceRowLayout.spacing - width) < 0.01)
    }

    @Test(arguments: widths) func eightGetNarrowerAndStillFit(width: Double) {
        let five = WorkspaceRowLayout(width: width, count: 5, currentIndex: 3), eight = WorkspaceRowLayout(width: width, count: 8, currentIndex: 3)
        #expect(!eight.scrolls && eight.other >= 44 && eight.other < five.other && eight.current >= 112)
        #expect(abs(eight.current + 7 * eight.other + 7 * WorkspaceRowLayout.spacing - width) < 0.01)
    }

    @Test func tenScrollOnlyWhereTheyDoNotFit() {
        #expect(Self.widths.map { WorkspaceRowLayout(width: $0, count: 10, currentIndex: 3).scrolls } == [true, false, false, false, false])
    }

    /// Wherever the row comes to rest, no button is narrower than a finger, an edge with more behind it cuts one, and
    /// the current one is whole.
    @Test(arguments: [455.0, 300, 233, 179, 160], [10, 13]) func partOfTheNextOneAlwaysShows(width: Double, count: Int) throws {
        for (current, windows) in ([nil] + (0..<count).map(Optional.some)).flatMap({ [($0, 1), ($0, 2)] }) {
            let row = WorkspaceRowLayout(width: width, count: count, currentIndex: current, windows: windows)
            #expect(row.scrolls && row.other >= 44)
            var edges: [Range<Double>] = [], x = 0.0
            for index in 0..<count {
                let own = index == current ? row.current : row.other
                edges.append(x..<x + own)
                x += own + WorkspaceRowLayout.spacing
            }
            #expect(abs(x - WorkspaceRowLayout.spacing - width - row.end) < 0.01)
            func isCut(at place: Double) -> Bool { edges.contains { $0.lowerBound + 6 < place && place < $0.upperBound - 6 } }
            for offset in stride(from: -20, through: row.end + 20, by: 7) {
                let rest = row.rest(near: offset)
                #expect((0...row.end).contains(rest) && row.rest(near: rest) == rest)
                #expect(rest == 0 || isCut(at: rest), "\(rest) of \(row.end)")
                #expect(rest == row.end || isCut(at: rest + width), "\(rest) of \(row.end)")
            }
            guard let current else { continue }
            let offset = try #require(row.offsetOfCurrent)
            #expect(offset <= edges[current].lowerBound + 0.01 && edges[current].upperBound <= offset + width + 0.01)
            #expect(abs(row.rest(near: offset) - offset) < 0.01)
        }
    }

    /// The trackpad beside the desktop has room for little more than the current one, and still for the numbers next to it.
    @Test(arguments: [160.0, 179, 233]) func aNarrowRowShowsTheNumbersBesideTheCurrentOne(width: Double) throws {
        for count in [5, 10] {
            let row = WorkspaceRowLayout(width: width, count: count, currentIndex: 2), offset = try #require(row.offsetOfCurrent)
            let start = 2 * (row.other + WorkspaceRowLayout.spacing)
            let (before, after) = (start - WorkspaceRowLayout.spacing - offset, offset + width - start - row.current - WorkspaceRowLayout.spacing)
            #expect(row.current >= 92 && min(before, after) >= row.other / 2 + 7, "\(before) \(after)")
        }
    }

    /// Each window's button and the menu are wide enough for a finger, or there is only the menu.
    @Test(arguments: [140.0, 145, 160, 179, 233, 300, 455, 737, 1162], [5, 8, 10]) func theCurrentOnesButtonsFit(width: Double, count: Int) {
        for windows in 1...6 {
            let row = WorkspaceRowLayout(width: width, count: count, currentIndex: 2, windows: windows)
            let buttons = WorkspaceRowLayout.windowButtons(for: windows, in: row.current)
            #expect((0...windows).contains(buttons) && (windows > 1 || buttons == 1))
            guard windows > 1 else { continue }
            let room = row.current - WorkspaceRowLayout.label - 6 - (buttons < windows ? WorkspaceRowLayout.more : 0)
            if buttons > 0 { #expect(room / Double(buttons) >= 44, "\(windows) windows in \(row.current)") } else {
                #expect(row.current - WorkspaceRowLayout.label - 6 >= 44)
            }
        }
        // A trackpad of 300 pt with the row's buttons beside it.
        #expect(WorkspaceRowLayout.windowButtons(for: 3, in: 108) == 0 && WorkspaceRowLayout.windowButtons(for: 3, in: 121) == 0)
        #expect(WorkspaceRowLayout.windowButtons(for: 3, in: 122) == 1 && WorkspaceRowLayout.windowButtons(for: 3, in: 140) == 1)
        #expect(WorkspaceRowLayout.windowButtons(for: 2, in: 173) == 1 && WorkspaceRowLayout.windowButtons(for: 2, in: 174) == 2)
    }

    /// The room between the row and the keys comes from the keys, which keep their rows and their trackpad.
    @Test(arguments: [(653.0, 300.0), (935, 300), (1008, 380), (1350, 380)]) func theGapCostsNoRowOfKeys(width: Double, height: Double) {
        let above = Double(SessionLayout.appRow), more = WorkspaceRowLayout.gapBelow - (above - 44)
        for docked in [false, true] {
            let before = DeckLayout(in: ViewSize(width: width, height: height - above), docked: docked, functionRow: false)
            let after = DeckLayout(in: ViewSize(width: width, height: height - above - more), docked: docked, functionRow: false)
            #expect(before.keyboard == after.keyboard && before.trackpadRegions.count == after.trackpadRegions.count)
            #expect(zip(before.keyFrames, after.keyFrames).allSatisfy { $0.frame.height - $1.frame.height <= more / 4 })
        }
    }
}
