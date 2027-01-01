// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

import RemoteDesktopInteraction
import Testing
@testable import MiniBookKit

@Suite struct MacMapLayoutTests {
    /// An upright iPhone's row of them.
    private static let phone = ViewSize(width: 377, height: 88)

    @Test func aFewSpacesAreAllInView() {
        let three = MacMapLayout(spaces: 3, in: Self.phone)
        #expect(three.columns == 3 && three.pages == 1 && three.card.height == 88 && three.card.width > 120)
        let one = MacMapLayout(spaces: 1, in: Self.phone)
        #expect(one.columns == 1 && one.pages == 1 && one.card.height == 88 && one.card.width <= 88 * 1.8)
        // An iPad's panel is wide enough for more.
        #expect(MacMapLayout(spaces: 6, in: ViewSize(width: 800, height: 88)).pages == 1)
    }

    /// However many there are, and however tall the map.
    @Test(arguments: [1, 2, 3, 5, 7, 8, 16, 40], [ViewSize(width: 377, height: 88), ViewSize(width: 449, height: 88), ViewSize(width: 304, height: 46), ViewSize(width: 640, height: 88), ViewSize(width: 800, height: 260), ViewSize(width: 404, height: 420)])
    func theyAreAlwaysInOneRow(count: Int, size: ViewSize) {
        let layout = MacMapLayout(spaces: count, in: size)
        let row = layout.card.width * Double(layout.columns) + MacMapLayout.spacing * Double(layout.columns - 1)
        #expect(layout.card.height <= size.height && layout.card.height >= 44)
        #expect(layout.card.width >= 82)
        // The edge of the next page's first card is in view, and only that.
        if layout.pages == 1 {
            #expect(layout.columns == count && layout.pageWidth == size.width && row <= size.width + 0.01)
        } else {
            let next = size.width - layout.pageWidth - MacMapLayout.spacing
            #expect(abs(layout.pageWidth - row) < 0.01 && next > MacMapLayout.peek - 0.01)
        }
        // Each is on one page, in order.
        #expect((0..<layout.pages).flatMap { layout.places(onPage: $0, spaces: count) } == Array(0..<count))
        for page in 0..<layout.pages { #expect(layout.places(onPage: page, spaces: count).allSatisfy { layout.page(of: $0) == page }) }
    }

    /// The trackpad has what the row leaves, or the apps with their names where there is room for those.
    @Test func theTrackpadHasTheRest() throws {
        #expect(MacMapLayout.height(inDeckOf: 195) == nil)
        for deck in stride(from: 196.0, through: 1100, by: 7) {
            let height = try #require(MacMapLayout.height(inDeckOf: deck)), apps = MacMapLayout.appsHeight(of: height)
            #expect(height >= 44 && deck - height - 50 - 6 >= 96 - 0.01)
            #expect(apps == 0 && height <= 88 || apps >= 206 && apps <= 234 && abs(height - apps - 6 - 88) < 0.01, "\(deck)")
        }
        #expect(MacMapLayout.height(inDeckOf: 240) == 88 && MacMapLayout.height(inDeckOf: 560) == 88)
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
