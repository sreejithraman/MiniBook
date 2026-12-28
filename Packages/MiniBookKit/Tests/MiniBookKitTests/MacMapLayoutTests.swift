// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

import RemoteDesktopInteraction
import Testing
@testable import MiniBookKit

@Suite struct MacMapLayoutTests {
    /// An upright iPhone's map, above one row of apps.
    private static let phone = ViewSize(width: 377, height: 158)

    @Test func aFewSpacesAreAllInView() {
        let four = MacMapLayout(spaces: 4, aspect: 1.54, in: Self.phone)
        #expect(four.columns == 2 && four.pages == 1 && four.card.height == 76)
        let one = MacMapLayout(spaces: 1, aspect: 1.54, in: Self.phone)
        #expect(one.columns == 1 && one.pages == 1 && one.card.height == 158 && one.card.width <= 158 * 1.8)
        #expect(MacMapLayout(spaces: 6, aspect: 1.54, in: Self.phone).pages == 1)
        // An iPad's panel has room for more.
        #expect(MacMapLayout(spaces: 8, aspect: 1.54, in: ViewSize(width: 404, height: 420)).pages == 1)
    }

    @Test func manySpacesAreOnPagesOfWholeRows() {
        let eight = MacMapLayout(spaces: 8, aspect: 1.54, in: Self.phone)
        #expect(eight.columns == 3 && eight.rows == 2 && eight.pages == 2)
        #expect(eight.rows(ofPage: 0, spaces: 8) == [0..<3, 3..<6] && eight.rows(ofPage: 1, spaces: 8) == [6..<8])
        #expect((0..<8).map(eight.page) == [0, 0, 0, 0, 0, 0, 1, 1])
        // On a folded iPhone Duo, one row.
        let short = MacMapLayout(spaces: 8, aspect: 1.54, in: ViewSize(width: 377, height: 90))
        #expect(short.columns == 3 && short.rows == 1 && short.pages == 3)
        // As wide with a hundred.
        #expect(MacMapLayout(spaces: 100, aspect: 1.54, in: Self.phone).card == eight.card)
    }

    @Test(arguments: [1, 2, 3, 5, 7, 8, 16, 40], [ViewSize(width: 377, height: 158), ViewSize(width: 351, height: 74), ViewSize(width: 300, height: 110), ViewSize(width: 640, height: 130), ViewSize(width: 404, height: 420), ViewSize(width: 800, height: 260), ViewSize(width: 359, height: 357), ViewSize(width: 351, height: 300), ViewSize(width: 304, height: 258)])
    func cardsFitAndAreNeverTooSmall(count: Int, size: ViewSize) {
        for aspect in [0.6, 1.54, 3.5] {
            let layout = MacMapLayout(spaces: count, aspect: aspect, in: size)
            let row = layout.card.width * Double(layout.columns) + MacMapLayout.spacing * Double(layout.columns - 1)
            #expect(layout.card.height * Double(layout.rows) + MacMapLayout.rowSpacing * Double(layout.rows - 1) <= size.height + 0.01)
            #expect(layout.card.width >= MacMapLayout.minimumCard.width && layout.card.height >= MacMapLayout.minimumCard.height)
            // The edge of the next page's first card is in view, and only that.
            if layout.pages == 1 {
                #expect(layout.pageWidth == size.width && row <= size.width + 0.01)
            } else {
                let next = size.width - layout.pageWidth - MacMapLayout.spacing
                #expect(abs(layout.pageWidth - row) < 0.01 && next > MacMapLayout.peek - 0.01 && next < layout.card.width)
            }
            // Each is on one page, in order.
            #expect((0..<layout.pages).flatMap { layout.rows(ofPage: $0, spaces: count) }.flatMap(Array.init) == Array(0..<count))
            for page in 0..<layout.pages { #expect(layout.rows(ofPage: page, spaces: count).joined().allSatisfy { layout.page(of: $0) == page }) }
        }
    }

    /// Two rows of them are enough where only two fit beside each other, and three where more do.
    @Test(arguments: [(304.0, 182.0), (327, 258), (328, 276), (359, 276)]) func aPointLessIsTooLowForTheirWindows(width: Double, height: Double) {
        func card(_ size: ViewSize) -> ViewSize { MacMapLayout(spaces: 12, aspect: 1.54, in: size).card }
        #expect(card(.init(width: width, height: height)).height >= 88)
        let smaller = height == 258 ? ViewSize(width: width + 1, height: height) : ViewSize(width: width, height: height - 1)
        #expect(card(smaller).height < 88)
    }

    @Test func aLowMapKeepsMoreSpacesInView() {
        let twelve = MacMapLayout(spaces: 12, aspect: 1.54, in: ViewSize(width: 800, height: 260))
        #expect(twelve.pages == 1 && twelve.rows == 3 && twelve.card.height < 88)
    }

    @Test func thePageLeavesATrackpad() {
        #expect(MacMapLayout.height(inDeckOf: 281) == nil)
        for deck in stride(from: 282.0, through: 900, by: 7) {
            let page = MacMapLayout.height(inDeckOf: deck).map { $0 + 50 }
            #expect(page != nil && deck - page! - 6 >= 96)
        }
    }

    /// The whole page of the smallest iPhone, and of the same with Display Zoom. Two windows side by side can each be
    /// tapped above the Space's own foot, however many Spaces there are.
    @Test(arguments: [2, 4, 5, 6, 7, 8, 9, 10, 12, 16, 40], [(ViewSize(width: 359, height: 357), 9), (ViewSize(width: 304, height: 258), 4)])
    func aMapWithRoomHasCardsWhoseWindowsCanBeTapped(count: Int, map: (size: ViewSize, most: Int)) {
        for aspect in [0.6, 1.54, 3.5] {
            let layout = MacMapLayout(spaces: count, aspect: aspect, in: map.size)
            let windows = [ViewRect(x: 0, y: 40, width: 900, height: 900), ViewRect(x: 920, y: 90, width: 400, height: 500)]
            let targets = MacMapLayout.targets(for: windows, on: Self.display, in: layout.card)
            #expect(targets.origins.count == 2 && targets.more == nil, "\(layout)")
            check(targets, in: layout.card)
            #expect(layout.pages == (count + map.most - 1) / map.most, "they are all in view while they fit")
            #expect((0..<layout.pages).flatMap { layout.rows(ofPage: $0, spaces: count) }.joined().elementsEqual(0..<count))
        }
    }

    // MARK: Targets

    private static let display = ViewSize(width: 1512, height: 982)

    @Test func everyWindowOfABigCardHasATargetOfItsOwn() {
        let windows = [ViewRect(x: 60, y: 70, width: 980, height: 760), ViewRect(x: 700, y: 180, width: 760, height: 640), ViewRect(x: 1020, y: 520, width: 440, height: 400)]
        let card = ViewSize(width: 240, height: 158)
        let targets = MacMapLayout.targets(for: windows, on: Self.display, in: card)
        #expect(targets.origins.count == 3 && targets.more == nil)
        check(targets, in: card)
        // The leftmost window's is the leftmost.
        #expect(targets.origins[0].x < targets.origins[1].x && targets.origins[0].x < targets.origins[2].x)
    }

    @Test func windowsInOneHeapStillHaveTheirOwnTargetsAndTheRestAButton() {
        let windows = Array(repeating: ViewRect(x: 500, y: 300, width: 500, height: 400), count: 40)
        for card in [ViewSize(width: 240, height: 158), ViewSize(width: 137, height: 90), ViewSize(width: 400, height: 260)] {
            let targets = MacMapLayout.targets(for: windows, on: Self.display, in: card)
            #expect(targets.more != nil && targets.origins.count < 40)
            check(targets, in: card)
        }
    }

    @Test func aSmallCardIsAllTheSpaces() {
        #expect(MacMapLayout.targets(for: [ViewRect(x: 0, y: 0, width: 500, height: 400)], on: Self.display, in: ViewSize(width: 137, height: 76)) == .init())
        #expect(MacMapLayout.targets(for: [], on: Self.display, in: ViewSize(width: 240, height: 158)) == .init())
    }

    private func check(_ targets: MacMapLayout.Targets, in card: ViewSize) {
        let side = MacMapLayout.target, all = targets.origins + (targets.more.map { [$0] } ?? [])
        for (index, origin) in all.enumerated() {
            #expect(origin.x >= -0.01 && origin.x + side <= card.width + 0.01)
            // The foot is the Space's.
            #expect(origin.y >= -0.01 && origin.y + side <= card.height - side + 0.01)
            for other in all.dropFirst(index + 1) { #expect(abs(origin.x - other.x) >= side - 0.01 || abs(origin.y - other.y) >= side - 0.01) }
        }
    }
}
