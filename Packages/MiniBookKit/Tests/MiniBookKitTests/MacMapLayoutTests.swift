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
        #expect(four.columns == 2 && !four.scrolls && four.card.height == 76)
        let one = MacMapLayout(spaces: 1, aspect: 1.54, in: Self.phone)
        #expect(one.columns == 1 && !one.scrolls && one.card.height == 158 && one.card.width <= 158 * 1.8)
    }

    @Test func manySpacesScrollRatherThanShrink() {
        let eight = MacMapLayout(spaces: 8, aspect: 1.54, in: Self.phone)
        #expect(eight.columns == 3 && eight.scrolls)
        // As wide as before with a hundred.
        #expect(MacMapLayout(spaces: 100, aspect: 1.54, in: Self.phone) == eight)
        // An iPad's panel has room for them.
        #expect(!MacMapLayout(spaces: 8, aspect: 1.54, in: ViewSize(width: 404, height: 420)).scrolls)
    }

    @Test(arguments: [1, 2, 3, 5, 8, 16, 40], [ViewSize(width: 377, height: 158), ViewSize(width: 300, height: 110), ViewSize(width: 640, height: 130), ViewSize(width: 404, height: 420), ViewSize(width: 800, height: 260)])
    func cardsFitAndAreNeverTooSmall(count: Int, size: ViewSize) {
        for aspect in [0.6, 1.54, 3.5] {
            let layout = MacMapLayout(spaces: count, aspect: aspect, in: size)
            let rows = (count + layout.columns - 1) / layout.columns
            #expect(layout.card.width * Double(layout.columns) + MacMapLayout.spacing * Double(layout.columns - 1) <= size.width + 0.01)
            #expect(layout.card.width >= MacMapLayout.minimumCard.width && layout.card.height >= MacMapLayout.minimumCard.height)
            if !layout.scrolls { #expect(layout.card.height * Double(rows) + MacMapLayout.rowSpacing * Double(rows - 1) <= size.height + 0.01) }
        }
    }

    @Test func thePageLeavesATrackpad() {
        #expect(MacMapLayout.height(inDeckOf: 281) == nil)
        for deck in stride(from: 282.0, through: 900, by: 7) {
            let page = MacMapLayout.height(inDeckOf: deck).map { $0 + 50 }
            #expect(page != nil && deck - page! - 6 >= 96)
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
