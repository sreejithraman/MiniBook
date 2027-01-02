// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopInteraction
import Synchronization
import Testing
@testable import MiniBookKit

/// Answers as `hyprctl` writes them, with each window where a layout of Hyprland's puts it.
@Suite struct WorkspaceTilesTests {
    /// Room for windows 190 by 105 points, 5 from the sides and 30 from the top.
    private let card = ViewSize(width: 200, height: 140)
    private static let monitor = #"{"id":0,"name":"DP-1","focused":true,"activeWorkspace":{"id":1,"name":"1"},"x":0,"y":0,"width":1920,"height":1080,"scale":1.0,"transform":0,"reserved":[0,26,0,0]}"#

    private func client(_ address: String, _ at: (Int, Int)?, _ size: (Int, Int)?, workspace: Int = 1, monitor: Int = 0, floating: Bool = false, _ more: String = "") -> String {
        let frame = at.flatMap { at in size.map { #""at":[\#(at.0),\#(at.1)],"size":[\#($0.0),\#($0.1)],"# } } ?? ""
        return #"{"address":"\#(address)","mapped":true,\#(frame)"workspace":{"id":\#(workspace),"name":"\#(workspace)"},"floating":\#(floating),"monitor":\#(monitor),"class":"app\#(address)","title":"t"\#(more)}"#
    }

    private func state(_ clients: [String], monitors: [String] = [monitor], focused: String = "0xa") throws -> HyprlandState {
        try #require(HyprlandCommand.state(from: answer(clients, monitors: monitors, focused: focused)))
    }

    private func answer(_ clients: [String], monitors: [String] = [monitor], focused: String = "0xa") -> Data {
        Data(#"{"clients":[\#(clients.joined(separator: ","))],"monitors":[\#(monitors.joined(separator: ","))],"window":{"address":"\#(focused)"}}"#.utf8)
    }

    private func tiles(_ state: HyprlandState, workspace: Int = 1, in card: ViewSize? = nil) -> WorkspaceTiles {
        WorkspaceTiles(for: state.windows[workspace] ?? [], focused: state.focusedWindow, in: card ?? self.card)
    }

    /// Its share of the room for windows: from the left, from the top, of the width and of the height.
    private func share(_ id: String, _ tiles: WorkspaceTiles, in card: ViewSize? = nil) throws -> [Double] {
        let frame = try #require(tiles.tiles.first { $0.id == id }).frame, card = card ?? self.card
        let width = card.width - 10, height = card.height - 35
        return [(frame.x - 5) / width, (frame.y - 30) / height, frame.width / width, frame.height / height]
    }

    private func isNear(_ share: [Double], _ expected: [Double]) -> Bool {
        zip(share, expected).allSatisfy { abs($0 - $1) < 0.04 }
    }

    // MARK: Layouts

    @Test func dwindleKeepsEachWindowsPlaceAndShare() throws {
        let tiles = tiles(try state([client("0xa", (10, 36), (1180, 1034)), client("0xb", (1200, 36), (710, 512)), client("0xc", (1200, 558), (710, 512))]))
        #expect(tiles.tiles.map(\.id) == ["0xa", "0xb", "0xc"] && tiles.more == nil && tiles.rest.isEmpty && tiles.continues.isEmpty)
        #expect(isNear(try share("0xa", tiles), [0, 0, 0.62, 1]))
        #expect(isNear(try share("0xb", tiles), [0.62, 0, 0.38, 0.5]))
        #expect(isNear(try share("0xc", tiles), [0.62, 0.5, 0.38, 0.5]))
    }

    @Test func masterHasItsWindowBesideTheStack() throws {
        let stack = (0..<3).map { client("0xb\($0)", (1066, 36 + $0 * 348), (844, 338)) }
        let tiles = tiles(try state([client("0xa", (10, 36), (1046, 1034))] + stack))
        #expect(isNear(try share("0xa", tiles), [0, 0, 0.55, 1]))
        for index in 0..<3 { #expect(isNear(try share("0xb\(index)", tiles), [0.55, Double(index) / 3, 0.45, 1.0 / 3])) }
    }

    /// A column half in view ends at the card's edge, and one out of view has no tile but is counted.
    @Test func scrollingGoesOnPastTheCard() throws {
        let tiles = tiles(try state([
            client("0xa", (-940, 36), (940, 1034)), client("0xb", (10, 36), (940, 1034)), client("0xc", (960, 36), (480, 1034)), client("0xd", (1450, 36), (940, 1034)),
            client("0xe", (2400, 36), (940, 1034)),
        ], focused: "0xb"))
        #expect(tiles.tiles.map(\.id) == ["0xb", "0xc", "0xd"] && tiles.rest.map(\.id) == ["0xa", "0xe"] && tiles.more != nil)
        #expect(tiles.continues == [.left, .right])
        let last = try #require(tiles.tiles.last)
        #expect(last.cut == [.right] && last.frame.maxX == card.width)
        #expect(tiles.tiles.dropLast().allSatisfy { $0.cut.isEmpty })
        #expect(isNear(try share("0xb", tiles), [0, 0, 0.5, 1]))
    }

    /// Hyprland lists its windows from the bottom up, and not in the order they are read in.
    @Test func floatingWindowsLieOverTiledOnesInTheirOrder() throws {
        let state = try state([
            client("0xc", (700, 300), (800, 500), floating: true), client("0xa", (10, 36), (1900, 1034)), client("0xb", (400, 200), (800, 500), floating: true),
            client("0xd", (300, 100), (400, 300), floating: true, #","pinned":true"#), client("0xe", (200, 150), (400, 300), floating: true),
        ])
        let tiles = tiles(state)
        #expect(tiles.tiles.map(\.id) == ["0xa", "0xe", "0xd", "0xb", "0xc"])
        #expect(tiles.tiles.sorted { $0.level < $1.level }.map(\.id) == ["0xa", "0xc", "0xb", "0xe", "0xd"])
        #expect(isNear(try share("0xb", tiles), [0.21, 0.165, 0.42, 0.475]))
        // Where two overlap, a tap is for the one in view.
        #expect(tiles.window(at: ViewPoint(x: 5 + 190 * 950 / 1920, y: 30 + 105 * 500 / 1054))?.id == "0xb")
    }

    @Test func tabsShareOneTileWithACount() throws {
        let group = #","grouped":["0xa","0xb","0xc"]"#
        let clients = [client("0xa", (10, 36), (940, 1034), group + #","acceptsInput":false,"focusHistoryID":1"#), client("0xb", (10, 36), (940, 1034), group + #","acceptsInput":true,"focusHistoryID":3"#),
                       client("0xc", (10, 36), (940, 1034), group + #","acceptsInput":false,"focusHistoryID":2"#), client("0xd", (960, 36), (950, 1034), #","grouped":["0xd"]"#)]
        var shown = try state(clients, focused: "0xd")
        let grouped = tiles(shown)
        #expect(grouped.tiles.map(\.id) == ["0xb", "0xd"] && grouped.tiles.map(\.tabs) == [3, 1] && grouped.rest.isEmpty)
        #expect(shown.windows[1]?.count == 4)
        // Chosen from the list, a tab comes to the front at once.
        shown.focusedWindow = "0xc"
        #expect(tiles(shown).tiles.map(\.id) == ["0xc", "0xd"])
        // They move together.
        shown.move("0xc", to: 4)
        #expect(shown.windows[1]?.map(\.id) == ["0xd"] && shown.windows[4]?.count == 3 && shown.focusedWindow == nil)
        #expect(tiles(shown, workspace: 4).tiles.isEmpty && tiles(shown, workspace: 4).rest.count == 3)
        // Behind a full-screen window no tab takes input: the last one used was in view.
        let blocked = try state(clients.map { $0.replacing(#""acceptsInput":true"#, with: #""acceptsInput":false"#) }, focused: "0xd")
        #expect(tiles(blocked).tiles.map(\.id) == ["0xa", "0xd"])
    }

    @Test(arguments: [1, 2]) func aFullScreenWindowFillsTheCardUnderItsNumber(mode: Int) throws {
        let tiles = tiles(try state([
            client("0xb", (10, 36), (940, 1034)), client("0xa", mode == 2 ? (0, 0) : (10, 36), mode == 2 ? (1920, 1080) : (1900, 1034), #","fullscreen":\#(mode)"#),
            client("0xc", (100, 100), (400, 300), floating: true, #","allowedOverFullscreen":false"#), client("0xd", (900, 100), (400, 300), floating: true, #","allowedOverFullscreen":true"#),
        ]))
        #expect(tiles.tiles.map(\.id) == ["0xa", "0xd"] && tiles.rest.map(\.id) == ["0xb", "0xc"] && tiles.more != nil)
        let full = try share("0xa", tiles)
        #expect(full == [0, 0, 1, 1])
        #expect(tiles.tiles.map(\.level) == [0, 1])
        #expect(tiles.window(at: ViewPoint(x: 20, y: 15)) == nil)
    }

    /// A scrolling layout can move on from its full-screen window.
    @Test func aFullScreenWindowOutOfViewHidesNothing() throws {
        let tiles = tiles(try state([client("0xb", (-1920, 0), (1920, 1080), #","fullscreen":2"#), client("0xa", (10, 36), (940, 1034))]))
        #expect(tiles.tiles.map(\.id) == ["0xa"] && tiles.rest.map(\.id) == ["0xb"] && tiles.continues == [.left])
        // Half of it in view: cut at that side alone, though it is over the desktop's bar.
        let half = self.tiles(try state([client("0xb", (-960, 0), (1920, 1080), #","fullscreen":2"#), client("0xa", (970, 36), (940, 1034))]))
        #expect(half.tiles.first { $0.id == "0xb" }?.cut == [.left] && half.continues == [.left])
    }

    // MARK: Monitors

    /// The second is to the left of the first, above it, twice as dense, on its side and with its bar at the left.
    @Test func eachWindowIsMeasuredByItsOwnMonitor() throws {
        let second = #"{"id":3,"name":"DP-2","focused":false,"activeWorkspace":{"id":2,"name":"2"},"x":-1080,"y":-500,"width":3840,"height":2160,"scale":2.0,"transform":1,"reserved":[80,0,0,0]}"#
        let state = try state([
            client("0xa", (970, 36), (940, 1034)), client("0xb", (-1000, -500), (1000, 960), workspace: 2, monitor: 3), client("0xc", (-1000, 460), (1000, 960), workspace: 2, monitor: 3),
        ], monitors: [Self.monitor, second])
        #expect(isNear(try share("0xa", tiles(state)), [0.5, 0, 0.5, 1]))
        #expect(isNear(try share("0xb", tiles(state, workspace: 2)), [0, 0, 1, 0.5]))
        #expect(isNear(try share("0xc", tiles(state, workspace: 2)), [0, 0.5, 1, 0.5]))
    }

    @Test(arguments: [(1.5, 0, 1280.0, 720.0), (1, 1, 1080, 1920), (1.25, 3, 864, 1536), (2, 2, 960, 540)])
    func scaleAndRotationAreCountedIn(scale: Double, transform: Int, width: Double, height: Double) throws {
        let monitor = Self.monitor.replacing(#""scale":1.0,"transform":0"#, with: #""scale":\#(scale),"transform":\#(transform)"#)
        let left = (Int(width / 4), Int(height)), right = (Int(width * 3 / 4), Int(height) - 26)
        let tiles = tiles(try state([client("0xa", (0, 26), (left.0, left.1 - 26)), client("0xb", (left.0, 26), right)], monitors: [monitor]))
        #expect(isNear(try share("0xa", tiles), [0, 0, 0.25, 1]))
        #expect(isNear(try share("0xb", tiles), [0.25, 0, 0.75, 1]))
        #expect(tiles.tiles.allSatisfy { $0.cut.isEmpty })
    }

    @Test func aWindowPartlyOffTheMonitorEndsAtTheCardsEdge() throws {
        let tiles = tiles(try state([client("0xa", (-400, 600), (800, 800), floating: true)]))
        let tile = try #require(tiles.tiles.first)
        #expect(tile.cut == [.left, .bottom] && tile.frame.x == 0 && tile.frame.maxY == card.height)
        // As far from what would be beside it as any tile.
        let end = 5 + 190.0 * 400 / 1920
        #expect(tile.frame.maxX < end && tile.frame.maxX > end - WorkspaceMapLayout.tileSpacing)
        // Nothing scrolls there, and a window never covers the card's number.
        #expect(tiles.continues.isEmpty)
        let above = self.tiles(try state([client("0xa", (100, -300), (800, 800), floating: true)]))
        #expect(above.tiles.first?.frame.y == 30 && above.tiles.first?.cut == [.top])
    }

    // MARK: Without a frame

    private typealias Shell = HyprlandDeskTests.Shell

    /// Its tile and the button for the others are apart, and every window is on one of them.
    private func expectAll(_ tiles: WorkspaceTiles, of windows: [HyprlandState.Window], in card: ViewSize, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(Set(tiles.tiles.map(\.id) + tiles.rest.map(\.id)) == Set(windows.map(\.id)), sourceLocation: sourceLocation)
        // Without room beside the number they are in the list of the held card alone.
        guard let more = tiles.more else { return #expect(tiles.rest.isEmpty || !tiles.tiles.isEmpty, sourceLocation: sourceLocation) }
        #expect(min(more.width, more.height) >= 24 && more.minX >= 0 && more.maxX <= card.width && more.maxY <= card.height, "\(more)", sourceLocation: sourceLocation)
        for tile in tiles.tiles {
            let isApart = tile.target.maxX <= more.minX + 0.01 || tile.target.minX >= more.maxX - 0.01 || tile.target.maxY <= more.minY + 0.01 || tile.target.minY >= more.maxY - 0.01
            #expect(isApart, "\(tile.target) and \(more)", sourceLocation: sourceLocation)
        }
    }

    /// A missing or impossible frame, and a monitor that is not there or has no size: through the same way as an answer over SSH.
    @MainActor @Test(arguments: ["missing", "empty", "no such monitor", "a monitor without a size"])
    func aWindowWithoutAPlaceIsInTheListAndTheKnownOnesStay(why: String) async throws {
        let second = #"{"id":3,"name":"DP-2","focused":false,"activeWorkspace":{"id":2,"name":"2"},"x":1920,"y":0,"width":0,"height":1080,"scale":1.0}"#
        let lost = switch why {
        case "missing": client("0xb", nil, nil)
        case "empty": client("0xb", (1420, 36), (0, 512))
        case "no such monitor": client("0xb", (1420, 36), (490, 512), monitor: 7)
        default: client("0xb", (1420, 36), (490, 512), monitor: 3)
        }
        let known = [client("0xa", (10, 36), (1400, 1034)), client("0xc", (1420, 558), (490, 512))]
        let other = [client("0xd", (10, 36), (1400, 1034), workspace: 2), client("0xe", (1420, 36), (490, 1034), workspace: 2)]
        let output = answer(known + [lost] + other, monitors: [Self.monitor, second])
        let desk = HyprlandDesk(clock: TurnClock())
        desk.connect(Shell { _ in output })
        #expect(await desk.look())
        let found = try #require(desk.state), whole = try state(known + other)
        #expect(found.windows[1]?.count == 3 && found.windows[1]?.first { $0.id == "0xb" }?.place == nil)
        let tiles = tiles(found)
        #expect(tiles.tiles == self.tiles(whole).tiles && tiles.rest.map(\.id) == ["0xb"])
        // The stacking in an answer counts the lost one too, so only what is drawn and tapped is the same.
        func drawn(_ tiles: WorkspaceTiles) -> [WorkspaceTiles.Tile] {
            tiles.tiles.map { tile in
                var tile = tile
                tile.window.place = nil
                return tile
            }
        }
        #expect(drawn(self.tiles(found, workspace: 2)) == drawn(self.tiles(whole, workspace: 2)) && self.tiles(found, workspace: 2).rest.isEmpty)
        expectAll(tiles, of: found.windows[1] ?? [], in: card)
    }

    /// Nothing is made up for them. The list is there on the narrowest card too, whatever else its header has.
    @Test(arguments: [ViewSize(width: 200, height: 140), ViewSize(width: 94, height: 85), ViewSize(width: 64, height: 79), ViewSize(width: 44, height: 71)], [0.0, 44, 400])
    func withoutAnyPlaceThereIsOnlyTheList(card: ViewSize, headerReserve: Double) throws {
        func tiles(_ clients: [String]) throws -> (WorkspaceTiles, [HyprlandState.Window]) {
            let windows = try state(clients).windows[1] ?? []
            return (WorkspaceTiles(for: windows, focused: "0xa", in: card, headerReserve: headerReserve), windows)
        }
        let (none, lost) = try tiles([client("0xa", nil, nil), client("0xb", nil, nil), client("0xc", nil, nil)])
        #expect(none.tiles.isEmpty && none.rest.count == 3 && none.continues.isEmpty)
        expectAll(none, of: lost, in: card)
        // Together with what is out of view, in one list.
        let (some, all) = try tiles([client("0xa", (10, 36), (940, 1034)), client("0xb", (2400, 36), (940, 1034)), client("0xc", nil, nil)])
        #expect(some.tiles.map(\.id) == ["0xa"] && Set(some.rest.map(\.id)) == ["0xb", "0xc"])
        #expect((some.more != nil) == (card.width - WorkspaceMapLayout.numberWidth - headerReserve >= 28))
        expectAll(some, of: all, in: card)
    }

    /// Nothing known moves or changes size while a place is missing, with room for the button beside the number or without.
    @Test(arguments: [ViewSize(width: 200, height: 140), ViewSize(width: 94, height: 85), ViewSize(width: 64, height: 79)], [0.0, 44, 400])
    func knownTilesStayWhileAPlaceIsMissing(card: ViewSize, headerReserve: Double) throws {
        let known = [client("0xa", (10, 36), (940, 1034)), client("0xb", (960, 36), (950, 512))]
        func tiles(_ third: String) throws -> WorkspaceTiles {
            let windows = try state(known + [third]).windows[1] ?? []
            let tiles = WorkspaceTiles(for: windows, focused: "0xa", in: card, headerReserve: headerReserve)
            expectAll(tiles, of: windows, in: card)
            return tiles
        }
        let before = try tiles(client("0xc", (960, 558), (950, 512))), during = try tiles(client("0xc", nil, nil))
        let after = try tiles(client("0xc", (960, 558), (950, 512)))
        #expect(before == after && before.tiles.count == 3 && before.rest.isEmpty)
        #expect(during.tiles.map(\.frame) == before.tiles.prefix(2).map(\.frame) && during.rest.map(\.id) == ["0xc"])
        #expect((during.more != nil) == (card.width - WorkspaceMapLayout.numberWidth - headerReserve >= 28))
    }

    /// Ten workspaces in use, on the narrowest maps, beside the button for the windows put away wherever that is.
    @Test(arguments: [ViewSize(width: 366, height: 150), ViewSize(width: 294, height: 150), ViewSize(width: 294, height: 214)], 1...7)
    func everyWindowOfACrowdedMapHasATileOrIsInTheList(size: ViewSize, count: Int) throws {
        let frame = WorkspaceMapLayout(workspaces: Array(1...10), current: 10, in: size).cards[9].frame
        var card = ViewSize(width: frame.width, height: frame.height)
        let place = WorkspaceMapLayout.awayPlace(in: card, windows: count)
        if place == .bottom { card.height -= WorkspaceMapLayout.headerHeight }
        // A row of columns that goes on past the screen.
        let windows = try state((0..<count).map { client("0xa\($0)", (10 + $0 * 480, 36), (470, 1034)) }).windows[1] ?? []
        let tiles = WorkspaceTiles(for: windows, focused: nil, in: card, headerReserve: place == .bottom ? 0 : card.width)
        expectAll(tiles, of: windows, in: card)
        #expect(tiles.tiles.count == min(count, 4) && tiles.continues == (count > 4 ? [.right] : []))
        #expect(tiles.tiles.allSatisfy { $0.frame.minY >= 30 && $0.frame.maxY <= card.height && $0.frame.minX >= 0 && $0.frame.maxX <= card.width })
    }

    /// Until the desktop says where a layout has put it, a window that moved is in the list. The others stay where they were.
    @MainActor @Test(arguments: [2, 3, 4]) func aMovedWindowHasNoTileUntilTheDesktopSaysWhereItIs(workspace: Int) async throws {
        let here = client("0xa", (10, 36), (940, 1034)), beside = client("0xb", (960, 36), (950, 1034))
        let there = [client("0xc", (10, 36), (1900, 1034), workspace: 2), client("0xd", (100, 100), (500, 400), workspace: 3, floating: true)]
        // Where the target's layout really puts it, which for the empty one scrolls.
        let moved = client("0xb", (10, 36), (760, 1034), workspace: workspace)
        let before = answer([here, beside] + there), after = answer([here, moved] + there), (gate, opener) = AsyncStream<Void>.makeStream()
        let desk = HyprlandDesk(clock: TurnClock())
        desk.connect(Shell { command in
            guard command.contains("dispatch") else { return before }
            for await _ in gate { break }
            return after
        })
        #expect(await desk.look())
        let first = try #require(desk.state)
        desk.move("0xb", to: workspace, on: first)
        let meanwhile = try #require(desk.state), target = tiles(meanwhile, workspace: workspace)
        #expect(target.rest.map(\.id) == ["0xb"] && target.tiles == tiles(first, workspace: workspace).tiles)
        #expect(tiles(meanwhile).tiles.map(\.frame) == tiles(first).tiles.prefix(1).map(\.frame))
        expectAll(target, of: meanwhile.windows[workspace] ?? [], in: card)
        opener.finish()
        try await waitUntil(timeout: .seconds(10)) { desk.state?.windows[workspace]?.contains { $0.id == "0xb" && $0.place != nil } == true }
        let settled = try #require(desk.state)
        #expect(tiles(settled, workspace: workspace).rest.isEmpty)
        #expect(isNear(try share("0xb", tiles(settled, workspace: workspace)), [0, 0, 0.4, 1]))
    }

    /// Brought back from off every screen, or from where it was put away.
    @Test(arguments: [true, false]) func aWindowBroughtBackHasNoTileUntilTheDesktopSaysWhereItIs(isHidden: Bool) throws {
        let here = client("0xa", (10, 36), (1900, 1034))
        let away = isHidden ? client("0xb", (10, 36), (1900, 1034)).replacing(#"{"id":1,"name":"1"}"#, with: #"{"name":"special:minimized"}"#)
            : client("0xb", (-9000, 0), (550, 151), floating: true)
        var state = try state([here, away])
        let before = tiles(state)
        #expect(before.tiles.map(\.id) == ["0xa"] && before.rest.isEmpty)
        if isHidden { state.unhide("0xb") } else { state.bring("0xb") }
        #expect(state.focusedWindow == "0xb" && tiles(state).rest.map(\.id) == ["0xb"] && tiles(state).tiles == before.tiles)
        let after = tiles(try self.state([here, client("0xb", (600, 400), (550, 151), floating: true)], focused: "0xb"))
        #expect(after.rest.isEmpty && after.tiles.map(\.id) == ["0xa", "0xb"])
    }

    /// Nothing that only says where a window is takes the windows along when it reads otherwise.
    @Test(arguments: [#","fullscreen":true,"grouped":0,"pinned":1"#, #","focusHistoryID":"x","hidden":null"#]) func oddDetailsLoseNoWindow(more: String) throws {
        let state = try state([client("0xa", (10, 36), (1900, 1034), more)])
        #expect(tiles(state).tiles.map(\.id) == ["0xa"])
    }

    @Test func aWindowFarFromEveryMonitorHasNoTile() throws {
        let far = tiles(try state([client("0xa", (.max, .min), (100, 100)), client("0xb", (10, 36), (100, 100))]))
        #expect(far.tiles.map(\.id) == ["0xb"] && far.rest.map(\.id) == ["0xa"])
    }

    // MARK: Fingers

    /// Every point of a small tile is its own or the workspace's, and never another window's.
    private func expectNoOtherWindow(on id: String, _ tiles: WorkspaceTiles, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let tile = try #require(tiles.tiles.first { $0.id == id }, sourceLocation: sourceLocation)
        for column in 0...10 {
            for row in 0...10 {
                let point = ViewPoint(x: tile.frame.x + tile.frame.width * Double(column) / 10, y: tile.frame.y + tile.frame.height * Double(row) / 10)
                let hit = tiles.window(at: point)?.id
                #expect(hit == (tile.canBeTapped ? id : nil), "\(point)", sourceLocation: sourceLocation)
            }
        }
    }

    /// Six above each other are too low for a finger: a tap goes to the workspace, and the list has them.
    @Test(arguments: [(2, true), (3, true), (4, true), (6, false), (7, false)]) func smallTilesAboveEachOtherAreNeverTakenForAnother(count: Int, canBeTapped: Bool) throws {
        let height = 1034 / count
        let state = try state((0..<count).map { client("0xb\($0)", (1210, 36 + $0 * height), (700, height - 10)) } + [client("0xa", (10, 36), (1190, 1034))])
        let tiles = tiles(state)
        for index in 0..<count {
            #expect(tiles.tiles.first { $0.id == "0xb\(index)" }?.canBeTapped == canBeTapped)
            try expectNoOtherWindow(on: "0xb\(index)", tiles)
        }
        #expect(tiles.window(at: ViewPoint(x: 40, y: 80))?.id == "0xa" && state.windows[1]?.count == count + 1)
    }

    @Test func aSmallFloatingWindowIsNeverTakenForTheOneUnderIt() throws {
        func tiles(_ side: Int, in card: ViewSize) throws -> WorkspaceTiles {
            self.tiles(try state([client("0xa", (10, 36), (1900, 1034)), client("0xb", (900, 500), (side, side), floating: true)]), in: card)
        }
        // With room around it, it has a whole finger's worth of the large one.
        let roomy = try tiles(120, in: card), small = try #require(roomy.tiles.first { $0.id == "0xb" })
        #expect(small.frame.width < 20 && small.target.width >= 43.9 && small.target.height >= 43.9 && small.canBeTapped)
        try expectNoOtherWindow(on: "0xb", roomy)
        // Just inside the boundary it is the small one's, and just outside the large one's.
        #expect(roomy.window(at: ViewPoint(x: small.target.minX + 0.1, y: small.target.midY))?.id == "0xb")
        #expect(roomy.window(at: ViewPoint(x: small.target.minX - 0.1, y: small.target.midY))?.id == "0xa")
        // Between two others there is no room for it: then it is the workspace's, and so is its very edge.
        let tight = self.tiles(try state([
            client("0xa", (10, 36), (1900, 250)), client("0xb", (10, 296), (1900, 60)), client("0xc", (10, 366), (1900, 250)), client("0xd", (900, 306), (40, 40), floating: true),
        ]))
        #expect(tight.tiles.filter { !$0.canBeTapped }.map(\.id) == ["0xb", "0xd"])
        for id in ["0xb", "0xd"] { try expectNoOtherWindow(on: id, tight) }
    }

    /// On a card as low as an iPhone's, two above each other can't both have 44 points. Each has all there is, at least 24.
    @Test func lowCardsHaveEveryWindowOfAnOrdinaryLayoutWithinReach() throws {
        let card = ViewSize(width: 180, height: 85)
        let tiles = self.tiles(try state([client("0xa", (10, 36), (940, 1034)), client("0xb", (960, 36), (950, 512)), client("0xc", (960, 558), (950, 512))]), in: card)
        #expect(tiles.tiles.allSatisfy { $0.canBeTapped })
        for id in ["0xb", "0xc"] {
            let tile = try #require(tiles.tiles.first { $0.id == id })
            #expect((24..<44).contains(tile.target.height))
            try expectNoOtherWindow(on: id, tiles)
        }
    }

    /// However wide, a low tile has nothing to spare for a narrow one beside it.
    @Test func aLowWideTileGivesNothingToItsNeighbour() throws {
        let tiles = tiles(try state([client("0xa", (10, 36), (1000, 260)), client("0xb", (1020, 36), (250, 260)), client("0xc", (10, 306), (1900, 764))]))
        for id in ["0xa", "0xb"] { try expectNoOtherWindow(on: id, tiles) }
    }

    /// What is in view of a small tile is its own or the workspace's, also where windows overlap.
    @Test func overlappingWindowsAreNeverTakenForEachOther() throws {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<200 {
            let clients = (0..<6).map { index in
                client("0xb\(index)", (.random(in: 0...1700, using: &random), .random(in: 26...1000, using: &random)),
                       (.random(in: 40...900, using: &random), .random(in: 40...600, using: &random)), floating: true)
            } + [client("0xa", (10, 36), (1400, 1034)), client("0xc", (1420, 36), (490, 800)), client("0xd", (1420, 846), (490, 224))]
            let tiles = tiles(try state(clients))
            for tile in tiles.tiles where min(tile.frame.width, tile.frame.height) < 44 {
                for column in 1..<6 {
                    for row in 1..<6 {
                        let point = ViewPoint(x: tile.frame.x + tile.frame.width * Double(column) / 6, y: tile.frame.y + tile.frame.height * Double(row) / 6)
                        guard tiles.tiles.filter({ $0.frame.contains(point) }).max(by: { $0.level < $1.level })?.id == tile.id else { continue }
                        let hit = tiles.window(at: point)?.id
                        #expect(hit == nil || hit == tile.id, "\(clients)")
                    }
                }
            }
        }
    }

    /// Wherever they are, no target reaches onto a small tile of another window.
    @Test func noTargetReachesOntoAnothersSmallTile() throws {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<300 {
            let clients = (0..<6).map { index in
                client("0xb\(index)", (.random(in: 0...1500, using: &random), .random(in: 26...900, using: &random)),
                       (.random(in: 40...900, using: &random), .random(in: 40...600, using: &random)), floating: true)
            }
            let tiles = tiles(try state(clients))
            for small in tiles.tiles where min(small.frame.width, small.frame.height) < 44 {
                for other in tiles.tiles where other.id != small.id && other.target != other.frame {
                    let point = small.frame.center
                    #expect(!other.target.contains(point) || other.frame.contains(point), "\(clients)")
                }
            }
        }
    }

    /// Side by side in a crowded layout, the simulated desktop's own.
    @Test func theSimulatedDesktopHasItsWindowsWhereItsLayoutsPutThem() throws {
        var desk = ScriptedHyprland.Desk()
        desk.clients += [.init(address: "0xa3", app: "foot", title: "", workspace: 1)]
        let state = try #require(HyprlandCommand.state(from: ScriptedHyprland(desk).run(HyprlandCommand.look.commandLine)))
        let tiles = tiles(state)
        #expect(isNear(try share("0xa1", tiles), [0, 0, 0.5, 1]))
        #expect(isNear(try share("0xa3", tiles), [0.5, 0.5, 0.5, 0.5]))
        #expect(state.windows[2]?.allSatisfy { $0.place?.isFloating == true } == true)
    }

    @Test func aCoveredFloatCannotTakeTheWindowBehindIt() throws {
        let map = tiles(try state([
            client("0xa", (10, 36), (1900, 1034)), client("0xb", (600, 400), (120, 120), floating: true),
            client("0xc", (580, 380), (600, 600), floating: true),
        ]))
        #expect(map.window(at: ViewPoint(x: 55, y: 60))?.id == "0xa")
        #expect(map.tiles.map(\.id) == ["0xa", "0xc"])
        #expect(map.rest.map(\.id) == ["0xb"])
    }

    @Test func twoFloatsCanCoverAnotherTogether() throws {
        let map = tiles(try state([
            client("0xa", (600, 400), (200, 120), floating: true),
            client("0xb", (670, 380), (320, 600), floating: true),
            client("0xc", (380, 380), (390, 600), floating: true),
        ]))
        #expect(map.rest.map(\.id) == ["0xa"])
        #expect(map.tiles.map(\.id) == ["0xc", "0xb"])
        #expect(map.window(at: ViewPoint(x: 77, y: 80))?.id == "0xc")
    }

    @Test func aCornerOverlapLeavesRoomToGrowAwayFromItsNeighbour() throws {
        let map = tiles(try state([client("0xa", (400, 226), (400, 500), floating: true), client("0xb", (700, 626), (120, 120), floating: true)]))
        let upper = try #require(map.tiles.first { $0.id == "0xb" })
        #expect(abs(upper.target.width - 44) < 0.0001 && abs(upper.target.height - 44) < 0.0001, "\(upper.target)")
        #expect(upper.target.minX == upper.frame.minX && upper.target.minY == upper.frame.minY)
        #expect(map.window(at: upper.frame.center)?.id == "0xb")
    }

    private let pair = #","grouped":["0xa","0xb"]"#

    @Test func aMissingFrontTabDoesNotRevealTheHiddenTab() throws {
        let back = client("0xb", (10, 36), (940, 1034), pair + #","hidden":true"#)
        let lost = try state([client("0xa", nil, nil, pair), back], focused: "0xd")
        #expect(tiles(lost).tiles.isEmpty)
        #expect(tiles(lost).rest == lost.windows[1])
        let restored = tiles(try state([client("0xa", (10, 36), (940, 1034), pair), back], focused: "0xd"))
        #expect(restored.tiles.map(\.id) == ["0xa"] && restored.tiles.first?.tabs == 2 && restored.rest.isEmpty)
    }

    @Test(arguments: [false, true]) func theListHasEveryTabWhenTheGroupIsOutOfView(covered: Bool) throws {
        let at = (covered ? 10 : -960, 36)
        var clients = ["0xa", "0xb"].map { client($0, at, (940, 1034), pair) }
        if covered { clients.append(client("0xc", (0, 0), (1920, 1080), #","fullscreen":2"#)) }
        let state = try state(clients)
        let map = tiles(state)
        #expect(map.rest.map(\.id) == state.windows[1]?.filter { $0.id != "0xc" }.map(\.id))
        #expect(map.more != nil && map.tiles.count == (covered ? 1 : 0))
    }

    @Test func aPartlyScrolledFullScreenWindowLeavesItsNeighbourInView() throws {
        let map = tiles(try state([client("0xa", (-288, 0), (1920, 1080), #","fullscreen":2"#), client("0xb", (1642, 36), (940, 1034))]))
        #expect(map.tiles.map(\.id) == ["0xa", "0xb"] && map.rest.isEmpty)
        #expect(map.continues == [.left, .right] && map.tiles.first?.cut == [.left])
    }

    @MainActor @Test(arguments: [true, false]) func consecutiveMovesKeepEveryTabUntilTheReply(missingSibling: Bool) async throws {
        let before = answer([client("0xa", (10, 36), (940, 1034), pair), client("0xb", (10, 36), missingSibling ? nil : (940, 1034), pair)], focused: "0xb")
        let after = answer(["0xa", "0xb"].map { client($0, (10, 36), (1900, 1034), workspace: 5, pair) }, focused: "0xa")
        let (gate, opener) = AsyncStream<Void>.makeStream()
        defer { opener.finish() }
        let desk = HyprlandDesk(clock: TurnClock())
        desk.connect(Shell { command in
            guard command.contains("dispatch") else { return before }
            for await _ in gate { break }
            return after
        })
        #expect(await desk.look())
        for destination in [4, 5] {
            let shown = try #require(desk.state)
            desk.move("0xa", to: destination, on: shown)
            let pending = try #require(desk.state)
            #expect(pending.focusedWindow == nil)
            let map = tiles(pending, workspace: destination)
            #expect(map.tiles.isEmpty && Set(map.rest.map(\.id)) == ["0xa", "0xb"])
        }
        opener.finish()
        try await waitUntil { desk.state?.focusedWindow == "0xa" }
        let settled = tiles(try #require(desk.state), workspace: 5)
        #expect(settled.tiles.map(\.id) == ["0xa"] && settled.tiles.first?.tabs == 2)
    }

    @MainActor @Test func aScriptedMoveSettlesWithBothTabsAndFocusLeftBehind() async throws {
        var fixture = ScriptedHyprland.Desk()
        fixture.clients += ["0xa3", "0xa4"].map { .init(address: $0, app: "foot", title: "", workspace: 1, group: "tabs") }
        fixture.focused = "0xa4"
        let scripted = ScriptedHyprland(fixture)
        let desk = HyprlandDesk(clock: TurnClock())
        desk.connect(Shell { scripted.run($0) })
        #expect(await desk.look())
        let first = try #require(desk.state)
        desk.move("0xa3", to: 5, on: first)
        #expect(await desk.look())
        let settled = try #require(desk.state)
        #expect(settled.focusedWindow == "0xa1" && settled.windows[1]?.map(\.id) == ["0xa1", "0xa2"])
        #expect(settled.windows[5]?.map(\.id) == ["0xa3", "0xa4"])
        #expect(tiles(settled, workspace: 5).tiles.map(\.tabs) == [2])
    }

    @MainActor @Test func theSameDeskFollowsChangesToPlacementAlone() async throws {
        let desk = HyprlandDesk(clock: TurnClock())
        let reply = Mutex(Data())
        desk.connect(Shell { _ in reply.withLock { $0 } })
        func refresh(_ x: Int?, floating: Bool) async throws -> WorkspaceTiles {
            let data = answer([client("0xa", x.map { ($0, 36) }, (940, 1034), floating: floating)])
            reply.withLock { $0 = data }
            #expect(await desk.look())
            return tiles(try #require(desk.state))
        }
        let initial = try await refresh(10, floating: false), moved = try await refresh(960, floating: false)
        #expect(initial.tiles.first?.frame != moved.tiles.first?.frame)
        let floated = try await refresh(960, floating: true)
        #expect(floated.tiles.first?.isFloating == true && floated.tiles.first?.frame == moved.tiles.first?.frame)
        let lost = try await refresh(nil, floating: true)
        #expect(lost.tiles.isEmpty && lost.rest.map(\.id) == ["0xa"])
        let restored = try await refresh(960, floating: true)
        #expect(restored == floated)
    }

    @Test func aTallMapReservesTheAwayButtonBeforeSelectingAnEmptyWorkspace() throws {
        func map(_ current: Int) -> WorkspaceMapLayout {
            WorkspaceMapLayout(workspaces: Array(1...5), current: current, empty: [2, 3, 4, 5], in: ViewSize(width: 304, height: 420))
        }
        let first = map(1)
        for current in 2...5 {
            let next = map(current)
            #expect(first.cards == next.cards)
            let card = try #require(next.cards.first { $0.workspace == current })
            #expect(WorkspaceMapLayout.awayPlace(in: card.frame.size, windows: 0) == .header)
            #expect(next.dropTarget(at: card.frame.center) == current)
        }
    }

    @Test(arguments: [ViewSize(width: 78, height: 90), ViewSize(width: 104, height: 100), ViewSize(width: 130, height: 100),
                      ViewSize(width: 58, height: 120), ViewSize(width: 58, height: 71)], [false, true])
    func theNumberLayoutAndAwayButtonLeaveTheWindowReachable(size: ViewSize, away: Bool) throws {
        let windows = try state([client("0xa", (10, 36), (1900, 1034)), client("0xb", nil, nil)]).windows[1] ?? []
        let place = away ? WorkspaceMapLayout.awayPlace(in: size, windows: windows.count) : nil
        let reserved = place == .header ? WorkspaceMapLayout.awayWidth : place == .tightHeader ? size.width : 0
        let sign = WorkspaceMapLayout.hasRoomForLayout(in: size.width, windows: windows.count, headerReserve: reserved)
        let number = WorkspaceMapLayout.numberWidth + (sign ? WorkspaceMapLayout.layoutWidth : 0)
        var card = size
        if place == .bottom { card.height -= WorkspaceMapLayout.headerHeight }
        let map = WorkspaceTiles(for: windows, focused: nil, in: card, headerReserve: reserved, numberWidth: number)
        expectAll(map, of: windows, in: card)
        let target = try #require(map.tiles.first).target
        #expect(target.minY >= 30 && target.maxY <= card.height && map.tiles.first?.canBeTapped == true)
        #expect(map.rest.map(\.id) == ["0xb"])
        if let more = map.more {
            #expect(more.minX >= number && more.maxX <= size.width - reserved && more.maxY <= target.minY)
        } else {
            #expect(size.width - number - reserved < 28)
        }
    }

    @Test func theOnlyListButtonCanUseThePaddingOnANarrowCard() throws {
        let map = WorkspaceMapLayout(workspaces: Array(1...17), current: 6, empty: Set(1...5), in: ViewSize(width: 294, height: 214))
        let card = try #require(map.cards.first { $0.workspace == 6 }).frame.size
        let missing = try state([client("0xa", nil, nil)])
        let layout = tiles(missing, in: card)
        expectAll(layout, of: missing.windows[1] ?? [], in: card)
        #expect(layout.more != nil)
        let narrower = tiles(missing, in: ViewSize(width: 23, height: 80))
        #expect(narrower.more == nil && narrower.rest.map(\.id) == ["0xa"])
    }

    @Test(arguments: [10, 20]) func theGapBetweenTilesDoesNotRevealACoveredWindow(overlap: Int) throws {
        let map = tiles(try state([
            client("0xa", (10, 36), (1900, 1034)), client("0xb", (600, 400), (200, 120), floating: true),
            client("0xc", (700 - overlap / 2, 380), (600, 600), floating: true),
            client("0xd", (100, 380), (600 + overlap / 2, 600), floating: true),
        ]))
        #expect(map.tiles.map(\.id) == ["0xa", "0xd", "0xc"])
        #expect(map.rest.map(\.id) == ["0xb"] && map.more != nil)
        for point in [ViewPoint(x: 55, y: 60), ViewPoint(x: 74, y: 55)] {
            #expect(map.window(at: point)?.id == "0xa")
        }
    }

    @Test(arguments: [(1.5, 0, 1280, 694), (1.25, 3, 864, 1510), (2, 2, 960, 514)])
    func maximizationKeepsTheSameLogicalGaps(scale: Double, transform: Int, width: Int, height: Int) throws {
        let monitor = Self.monitor.replacing(#""scale":1.0,"transform":0"#, with: #""scale":\#(scale),"transform":\#(transform)"#)
        let map = tiles(try state([
            client("0xb", (10, 36), (width / 2 - 20, height - 20)),
            client("0xa", (10, 36), (width - 20, height - 20), #","fullscreen":1"#),
            client("0xc", (100, 100), (400, 300), floating: true, #","allowedOverFullscreen":false"#),
        ], monitors: [monitor]))
        #expect(map.tiles.map(\.id) == ["0xa"] && map.rest.map(\.id) == ["0xb", "0xc"])
        #expect(map.window(at: ViewPoint(x: 60, y: 65))?.id == "0xa")
        #expect(try share("0xa", map) == [0, 0, 1, 1])
    }

    @Test(arguments: [false, true]) func aLargeNeighbourKeepsItsLastTouchableArea(mirrored: Bool) throws {
        let map = tiles(try state([client("0xa", (640, 243), (640, 620), floating: true),
                                   client("0xb", (mirrored ? 800 : 1000, 493), (120, 120), floating: true)]))
        let lower = try #require(map.tiles.first { $0.id == "0xa" })
        let upper = try #require(map.tiles.first { $0.id == "0xb" })
        #expect(map.window(at: ViewPoint(x: 100, y: 82.5))?.id == "0xa")
        #expect(map.window(at: upper.frame.center)?.id == "0xb")
        #expect(upper.target.width >= 43.99 && upper.target.height >= 43.99)
        let free = mirrored ? lower.frame.maxX - upper.target.maxX : upper.target.minX - lower.frame.minX
        #expect(free >= 24)
    }

    @Test func aShortFullViewKeepsRowsThatFitAlongsideTheCurrentEmptyCard() throws {
        let occupied = [1, 4, 7, 8, 9, 10]
        var state = try state(occupied.flatMap { workspace in
            (0..<3).map { column in
                client("0xa\(workspace)\(column)", (10 + column * 640, 36), (620, 1034), workspace: workspace)
            }
        })
        state.currentWorkspace = 6
        let layout = WorkspaceMapLayout(workspaces: state.shownWorkspaces, current: 6, empty: [2, 3, 5, 6], in: ViewSize(width: 304, height: 420))
        #expect(layout.cards.map(\.workspace) == Array(1...10))
        for card in layout.cards {
            #expect(card.frame.maxY <= 420 && layout.dropTarget(at: card.frame.center) == card.workspace)
            if occupied.contains(card.workspace) {
                #expect(card.frame.width >= 122 && card.frame.height >= 79)
                let map = tiles(state, workspace: card.workspace, in: card.frame.size)
                #expect(map.tiles.count == 3 && map.tiles.allSatisfy(\.canBeTapped))
            }
        }
    }
}
