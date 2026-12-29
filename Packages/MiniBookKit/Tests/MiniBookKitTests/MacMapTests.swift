// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopInteraction
import RemoteDesktopSimulated
import RemoteDesktopTransport
import Synchronization
import Testing
@testable import MiniBookKit

/// A build without the undocumented calls passes these tests too, but for those of the calls.
private let mapsEverySpace = MacSpacesScript.source != nil

@Suite struct MacMapReadingTests {
    /// Two desktops with a full-screen app between them, shaped as macOS 27.3 answered.
    private static let laptop = #"{"id":"D0","name":"Built-in","isBuiltIn":false,"frame":[0,0,1512,982]}"#
    private static let windows = """
    {"id":17,"app":"com.apple.finder","frame":[564,243,920,436],"isOnScreen":true},\
    {"id":21,"app":"com.apple.Safari","frame":[60,70,980.5,760],"isOnScreen":true},\
    {"id":22,"app":"com.apple.Safari","frame":[0,0,1512,30],"isOnScreen":true},\
    {"id":31,"app":"com.apple.Chess","frame":[0,0,1512,982],"isOnScreen":false},\
    {"id":41,"app":"com.apple.TextEdit","frame":[251,119,673,439],"isOnScreen":false},\
    {"id":42,"app":"com.apple.TextEdit","frame":[0,482,500,500],"isOnScreen":false}
    """
    private static let spaces = #"[{"display":"D0","current":1,"all":[{"id":1,"kind":0,"windows":[21,17,22,9]},{"id":27,"kind":4,"windows":[31]},{"id":26,"kind":0,"windows":[41]},{"id":30,"kind":0,"windows":[]}]}]"#

    private static func answer(
        displays: String = laptop, windows: String = windows, spaces: String = spaces, isMoving: Bool = false, canStep: Bool = true
    ) -> Data {
        Data(#"{"displays":[\#(displays)],"spaces":\#(spaces),"windows":[\#(windows)],"isMoving":\#(isMoving),"canStep":\#(canStep),"followsApps":true}"#.utf8)
    }

    private static func map(_ answer: Data) throws -> MacMap {
        guard case .map(let map) = MacMap.reading(from: answer) else { throw TransportError.closed }
        return map
    }

    @Test func everySpaceIsReadInTheMacsOrderWithItsWindowsFrontToBack() throws {
        let map = try Self.map(Self.answer())
        #expect(map.showsEverySpace && map.canStep && map.displays.map(\.name) == ["Built-in"])
        let display = try #require(map.displays.first)
        #expect(display.current == 1 && display.size == ViewSize(width: 1512, height: 982))
        // A full-screen app has a Space but no number.
        #expect(display.spaces.map(\.kind) == [.desktop(1), .fullScreen, .desktop(2), .desktop(3)])
        // Neither the menu bar's window nor one the list says nothing of.
        #expect(display.spaces.map { $0.windows.map(\.id) } == [[21, 17], [31], [41], []])
        #expect(display.spaces[0].windows[0].frame == ViewRect(x: 60, y: 70, width: 980.5, height: 760))
    }

    /// A window in the Dock is still on its Space as far as some macOS may tell.
    @Test func onTheSpaceOnScreenOnlyWindowsOnScreenAreShown() throws {
        let map = try Self.map(Self.answer(windows: Self.windows.replacing(#""frame":[564,243,920,436],"isOnScreen":true"#, with: #""frame":[564,243,920,436],"isOnScreen":false"#)))
        #expect(map.displays[0].spaces[0].windows.map(\.id) == [21])
    }

    /// Each display has its own Spaces, but desktops are numbered over all of them, and a window is
    /// where it is on its own display.
    @Test func displaysHaveTheirOwnSpaces() throws {
        let map = try Self.map(Self.answer(
            displays: Self.laptop + #",{"id":"D1","name":"Studio Display","isBuiltIn":false,"frame":[1512,-200,2560,1440]}"#,
            windows: #"{"id":1,"app":"com.apple.mail","frame":[1612,-100,800,600],"isOnScreen":true},{"id":2,"app":"com.apple.Safari","frame":[10,30,800,600],"isOnScreen":true}"#,
            spaces: #"[{"display":"D0","current":1,"all":[{"id":1,"kind":0,"windows":[2]},{"id":2,"kind":0,"windows":[]}]},{"display":"D1","current":3,"all":[{"id":3,"kind":0,"windows":[1]}]}]"#
        ))
        #expect(map.displays.flatMap(\.spaces).map(\.kind) == [.desktop(1), .desktop(2), .desktop(3)])
        #expect(map.displays[1].spaces[0].windows[0].frame == ViewRect(x: 100, y: 100, width: 800, height: 600))
        #expect(map.isCurrent(1) && map.isCurrent(3) && !map.isCurrent(2))
    }

    /// With “Displays have separate Spaces” off, there is one row for all displays, by another name.
    @Test func displaysThatShareTheirSpacesAreOne() throws {
        let map = try Self.map(Self.answer(
            displays: Self.laptop + #",{"id":"D1","name":"Studio Display","isBuiltIn":false,"frame":[-2560,0,2560,1440]}"#,
            spaces: Self.spaces.replacing(#""display":"D0""#, with: #""display":"Main""#)
        ))
        #expect(map.displays.count == 1 && map.displays[0].size == ViewSize(width: 4072, height: 1440))
        #expect(map.displays[0].spaces[0].windows[0].frame.x == 2620)
    }

    @Test func aWindowOnEveryDesktopIsOnEachOfThem() throws {
        let map = try Self.map(Self.answer(spaces: #"[{"display":"D0","current":1,"all":[{"id":1,"kind":0,"windows":[17]},{"id":2,"kind":0,"windows":[17]}]}]"#))
        #expect(map.displays[0].spaces.map { $0.windows.map(\.id) } == [[17], [17]])
    }

    /// Mid-slide, windows of two Spaces are on screen, and in Mission Control none is where it seems.
    @Test func aLookWhileWindowsMoveSaysNothing() {
        #expect(MacMap.reading(from: Self.answer(isMoving: true)) == .moving)
        #expect(MacMap.reading(from: Self.answer(windows: Self.windows.replacing(#""frame":[251,119,673,439],"isOnScreen":false"#, with: #""frame":[251,119,673,439],"isOnScreen":true"#))) == .moving)
    }

    /// Whatever a later macOS makes of the Spaces, what is on screen is still shown.
    @Test(arguments: [
        "null", "[]", #""none""#, #"[{"display":"D0"}]"#,
        // On a display nobody has, among others.
        #"[{"display":"D0","current":1,"all":[{"id":1,"kind":0,"windows":[]}]},{"display":"D9","current":2,"all":[{"id":2,"kind":0,"windows":[]}]}]"#,
        // On none of its Spaces, a kind not known, and two that are one.
        #"[{"display":"D0","current":9,"all":[{"id":1,"kind":0,"windows":[]}]}]"#,
        #"[{"display":"D0","current":1,"all":[{"id":1,"kind":7,"windows":[]}]}]"#,
        #"[{"display":"D0","current":1,"all":[{"id":1,"kind":0,"windows":[]},{"id":1,"kind":0,"windows":[]}]}]"#,
        #"[{"display":"D0","current":1,"all":[{"id":1,"kind":0,"windows":[17,21,17]}]}]"#,
        #"[{"display":"D0","current":1,"all":[{"id":1,"kind":0,"windows":[\#((1000...2000).map(String.init).joined(separator: ","))]}]}]"#,
    ])
    func spacesThatDoNotAddUpLeaveWhatIsOnScreen(spaces: String) throws {
        let map = try Self.map(Self.answer(spaces: spaces))
        #expect(!map.showsEverySpace && map.displays.count == 1)
        #expect(map.displays[0].spaces.map(\.kind) == [.shown] && map.isCurrent(map.displays[0].spaces[0].id))
        #expect(map.displays[0].spaces[0].windows.map(\.id) == [17, 21])
        #expect(map.elsewhere == ["com.apple.Chess", "com.apple.TextEdit"])
    }

    @Test(arguments: ["", "{}", "sh: osascript: command not found", "null", #"{"displays":[],"windows":[],"isMoving":false,"canStep":true,"followsApps":true}"#])
    func anythingElseIsNoUse(output: String) {
        #expect(MacMap.reading(from: Data(output.utf8)) == .unusable)
    }

    @Test func framesNoDesktopHasAreNoUse() {
        #expect(MacMap.reading(from: Self.answer(displays: #"{"id":"D0","name":"","isBuiltIn":false,"frame":[0,0,0,982]}"#)) == .unusable)
        #expect(MacMap.reading(from: Self.answer(displays: #"{"id":"D0","name":"","isBuiltIn":false,"frame":[0,0,1512]}"#)) == .unusable)
        #expect(MacMap.reading(from: Self.answer(displays: #"{"id":"D0","name":"","isBuiltIn":false,"frame":[0,0,1e12,982]}"#)) == .unusable)
        #expect(MacMap.reading(from: Self.answer(displays: "\(Self.laptop),\(Self.laptop)")) == .unusable)
        // Its name goes back into a script.
        #expect(MacMap.reading(from: Self.answer(displays: #"{"id":"\"; reboot","name":"","isBuiltIn":false,"frame":[0,0,1512,982]}"#)) == .unusable)
    }

    /// The identifiers are another machine's to write, and go back into a command line.
    @Test func windowsOfAppsThatCouldLeaveTheirQuotesAreLeftOut() throws {
        let map = try Self.map(Self.answer(windows: Self.windows.replacing("com.apple.Safari", with: #"x\"; reboot; echo \""#)))
        #expect(map.displays[0].spaces[0].windows.map(\.id) == [17])
    }

    @Test func aWindowToldOfTwiceIsOne() throws {
        let twice = Self.windows + #",{"id":17,"app":"com.apple.mail","frame":[0,0,500,400],"isOnScreen":true}"#
        for spaces in [Self.spaces, "null"] {
            #expect(try Self.map(Self.answer(windows: twice, spaces: spaces)).displays[0].spaces[0].windows.map(\.id).sorted() == [17, 21])
        }
    }

    @Test func noWindowsIsAnAnswer() throws {
        let map = try Self.map(Self.answer(windows: "", spaces: #"[{"display":"D0","current":1,"all":[{"id":1,"kind":0,"windows":[]}]}]"#))
        #expect(map.showsEverySpace && map.displays[0].spaces[0].windows.isEmpty)
    }

    // MARK: Ways there

    @Test func aSpaceIsStepsAwayAndAnAppOnlyThereIsOneSlideAway() throws {
        let map = try Self.map(Self.answer()), display = map.displays[0]
        #expect(map.route(to: 1) == .here && map.route(to: 1, for: "com.apple.finder") == .here)
        #expect(map.route(to: 26) == .steps(2, on: display) && map.route(to: 99) == nil)
        #expect(map.route(to: 26, for: "com.apple.TextEdit") == .app("com.apple.TextEdit"))
        var later = map
        later.displays[0].current = 30
        #expect(later.route(to: 1) == .steps(-3, on: later.displays[0]))
        // Its windows are on the Space on screen too, and it would stay there.
        later.displays[0].spaces[3].windows = [MacMap.Window(id: 50, app: "com.apple.TextEdit", frame: .zero)]
        #expect(later.route(to: 26, for: "com.apple.TextEdit") == .steps(-1, on: later.displays[0]))
        later.followsApps = false
        #expect(later.route(to: 27, for: "com.apple.Chess") == .steps(-2, on: later.displays[0]))
    }

    /// With the Mac's shortcuts turned off, an app that is only on a Space still leads there.
    @Test func withoutTheShortcutsAnAppLeadsThereOrNothingDoes() throws {
        var map = try Self.map(Self.answer(canStep: false))
        #expect(map.route(to: 27) == .app("com.apple.Chess") && map.route(to: 26) == .app("com.apple.TextEdit"))
        #expect(map.route(to: 30) == nil && map.route(to: 1) == .here)
        map.followsApps = false
        #expect(map.route(to: 27) == nil)
    }
}

/// Which of the Mac's displays the session shows, and what turns the map to the Space on it.
@MainActor @Suite struct MacMapFollowingTests {
    private typealias Frame = (x: Int, y: Int, width: Int, height: Int)

    private static func map(_ frames: Frame...) -> MacMap {
        let displays = frames.enumerated().map { index, frame in
            #"{"id":"D\#(index)","name":"","isBuiltIn":false,"frame":[\#(frame.x),\#(frame.y),\#(frame.width),\#(frame.height)]}"#
        }
        let answer = #"{"displays":[\#(displays.joined(separator: ","))],"windows":[],"isMoving":false,"canStep":true,"followsApps":true}"#
        guard case .map(let map) = MacMap.reading(from: Data(answer.utf8)) else { fatalError("no map") }
        return map
    }

    /// Displays in pixels, with their pixels for each point.
    private static func layout(_ displays: (frame: Frame, scale: Double)...) -> DesktopLayout {
        DesktopLayout(generation: 1, displays: displays.enumerated().map { index, display in
            RemoteDisplay(
                id: DisplayID(UInt32(index + 40)), name: "", kind: .physical,
                frameInDesktop: PixelRect(x: display.frame.x, y: display.frame.y, width: display.frame.width, height: display.frame.height), scale: display.scale
            )
        })
    }

    private static func matches(_ map: MacMap, _ layout: DesktopLayout) -> [String?] {
        layout.displays.map { map.display(shownAs: $0.id, in: layout)?.id }
    }

    @Test func displaysAreToldApartBySize() {
        let map = Self.map((0, 0, 1512, 982), (1512, -200, 2560, 1440))
        #expect(Self.matches(map, Self.layout(((0, 0, 3024, 1964), 2), ((3024, 0, 2560, 1440), 1))) == ["D0", "D1"])
        // In the session's own order, and one of them half a point short.
        #expect(Self.matches(map, Self.layout(((3024, 0, 2560, 1440), 1), ((0, 0, 3023, 1964), 2))) == ["D1", "D0"])
        // Each a stream of its own.
        #expect(Self.matches(map, Self.layout(((0, 0, 2560, 1440), 1), ((0, 0, 3024, 1964), 2))) == ["D1", "D0"])
        // Only one is shown.
        #expect(Self.matches(map, Self.layout(((0, 0, 5120, 2880), 2))) == ["D1"])
    }

    @Test func displaysOfOneSizeAreToldApartByWhereTheyAre() {
        let beside = Self.map((0, 0, 1920, 1080), (-1920, 0, 1920, 1080), (1920, 100, 1920, 1080))
        #expect(Self.matches(beside, Self.layout(((1920, 0, 1920, 1080), 1), ((0, 0, 1920, 1080), 1), ((3840, 100, 1920, 1080), 1))) == ["D0", "D1", "D2"])
        let above = Self.map((0, 0, 1920, 1080), (300, -1080, 1920, 1080))
        #expect(Self.matches(above, Self.layout(((0, 1080, 1920, 1080), 1), ((300, 0, 1920, 1080), 1))) == ["D0", "D1"])
    }

    @Test func displaysThatCouldBeAnotherAreNone() {
        let twins = Self.map((0, 0, 1920, 1080), (1920, 0, 1920, 1080))
        // One of two alike, in streams without a place, and arranged another way since.
        #expect(Self.matches(twins, Self.layout(((0, 0, 1920, 1080), 1))) == [nil])
        #expect(Self.matches(twins, Self.layout(((0, 0, 1920, 1080), 1), ((0, 0, 1920, 1080), 1))) == [nil, nil])
        #expect(Self.matches(twins, Self.layout(((0, 0, 1920, 1080), 1), ((0, 1080, 1920, 1080), 1))) == [nil, nil])
        // One picture of both, as plain VNC has it, and a size the Mac does not have.
        #expect(Self.matches(twins, Self.layout(((0, 0, 3840, 1080), 1))) == [nil])
        #expect(Self.matches(twins, Self.layout(((0, 0, 1280, 800), 1), ((1280, 0, 1920, 1080), 1))) == [nil, nil])
        #expect(twins.display(shownAs: DisplayID(1), in: Self.layout(((0, 0, 1920, 1080), 1))) == nil)
    }

    /// The one shown here, and with another on a monitor or in a window beside it the one with the pointer.
    @Test func theMapFollowsTheDisplayThePersonIsOn() async throws {
        var scenario = fastScenario(.twoDisplays)
        scenario.playsTone = false
        let model = try await Fixture([scenario]).connectedModel()
        defer { model.disconnect() }
        let map = Self.map((0, 0, 320, 200), (320, 0, 480, 270)), displays = model.layout.displays
        func followed() -> String { model.followedDisplay(on: map).id }
        #expect(followed() == "D0")
        model.selectDisplay(displays[1].id)
        #expect(followed() == "D1")
        // The monitor's picture is the only one.
        model.externalScreenChanged(ExternalScreen(size: ViewSize(width: 1920, height: 1080), scale: 1), preferredMode: .externalOnly)
        #expect(followed() == "D1")
        model.setExternalDisplayMode(.dual)
        #expect(model.externalDisplay?.id == displays[0].id && followed() == "D1")
        // The pointer is not on the monitor before that shows its new display.
        model.uiState.pointerDisplay = displays[0].id
        #expect(model.pointerDisplay?.id == displays[1].id && followed() == "D1")
        try await waitUntil {
            model.uiState.pointerDisplay = displays[0].id
            return model.pointerDisplay?.id == displays[0].id
        }
        #expect(followed() == "D0")
        model.externalScreenDisconnected()
        #expect(followed() == "D1")
        // Not one the Mac tells of: the first, as before there was one to follow.
        #expect(model.followedDisplay(on: Self.map((0, 0, 800, 270), (800, 0, 300, 200))).id == "D0")
    }

    @Test func theSimulatedSessionShowsTheDisplaysTheMacTellsOf() async throws {
        let setup = try #require(ScenarioCatalog.setup(named: "mac-spaces-displays")), scripted = try #require(setup.mac)
        let command = MacCommand.map(everySpace: true).commandLine
        guard case .map(let map) = MacMap.reading(from: scripted.run(command)) else { throw CancellationError() }
        let model = try await Fixture(setup.scenarios).connectedModel()
        defer { model.disconnect() }
        #expect(model.layout.displays.map { map.display(shownAs: $0.id, in: model.layout)?.id } == ["D0", "D1"])
    }

    @Test func thePageTurnsToTheSpaceOnScreenButNotUnderAFinger() {
        let size = ViewSize(width: 361, height: 200)
        func paging(_ space: Int, _ page: Int, spaces: Int = 8, in size: ViewSize = size) -> MacMapPaging {
            MacMapPaging(space: space, layout: MacMapLayout(spaces: spaces, aspect: 1.6, in: size), page: page)
        }
        let here = paging(1, 0)
        func turn(_ new: MacMapPaging, isScrolling: Bool = false, isTurnedByHand: Bool = false) -> MacMapPaging.Turn? {
            new.turn(from: here, isScrolling: isScrolling, isTurnedByHand: isTurnedByHand)
        }
        let more = paging(1, 0, spaces: 20), other = paging(1, 0, in: ViewSize(width: 700, height: 100))
        #expect(turn(here) == .now(isAnimated: false) && turn(paging(8, 1)) == .now(isAnimated: true))
        #expect(turn(paging(8, 1), isScrolling: true) == nil)
        #expect(turn(paging(8, 1), isTurnedByHand: true) == .now(isAnimated: true))
        // One more Space is no reason either, but pages of another size are.
        #expect(here.layout.pages != more.layout.pages)
        #expect(turn(more, isScrolling: true) == nil && turn(more, isTurnedByHand: true) == nil && turn(more) == .now(isAnimated: false))
        #expect(turn(other, isScrolling: true) == .afterScrolling && turn(other, isTurnedByHand: true) == .now(isAnimated: false))
    }
}

@Suite struct MacMapScriptTests {
    @Test func theScriptsAreOneArgumentForAnyShell() {
        for command in [MacCommand.map(everySpace: true), .map(everySpace: false), .point("37D8832A-2D66-02CA-B9F7-8F30A301B230")] {
            #expect(command.commandLine.hasPrefix("exec sh -c '") && command.commandLine.hasSuffix("'"))
            #expect(command.commandLine.count { $0 == "'" } == 2)
        }
    }

    /// What is shown without them must not need them.
    @Test func undocumentedCallsAreOnlyInTheScriptForEverySpace() {
        let documented = MacMap.script(everySpace: false)
        for name in ["PrivateFrameworks", "CGSMain", "CGSCopy", "SLS"] { #expect(!documented.contains(name)) }
        #expect(MacMap.script(everySpace: true).contains("PrivateFrameworks") == mapsEverySpace)
    }

    @MainActor @Test func aScriptThatHangsEndsBeforeItIsGivenUp() {
        #expect(.seconds(MacMap.alarm) < MacDesk.patience)
        for command in [MacCommand.map(everySpace: false), .point("D1"), .steps] {
            #expect(command.commandLine.contains("$.alarm(\(MacMap.alarm));"))
        }
    }

    #if os(macOS)
    /// Reads them as JavaScript, without running them.
    @Test(arguments: [MacCommand.map(everySpace: true), .map(everySpace: false), .point("D1")]) func theScriptsAreJavaScript(command: MacCommand) throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "map-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appending(path: "script.js")
        let script = try #require(command.commandLine.split(separator: "<<\"END\"\n").last?.split(separator: "\nEND").first)
        try Data(script.utf8).write(to: source)
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/osacompile")
        process.arguments = ["-l", "JavaScript", "-o", folder.appending(path: "script.scpt").path, source.path]
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
    }
    #endif
}

@MainActor
@Suite(.timeLimit(.minutes(10))) struct MacMapDeskTests {
    private struct Shell: SSHSessionHandle {
        var server = Endpoint(host: "mac", port: 22)
        var answer: @Sendable (String) async throws -> Data
        func makeTunnel(to peer: Endpoint, hostFromServer: String) -> any TransportProvider { SimulatedTransport(peer: peer, isTunnelled: true) }
        func makeFileTransfer() -> any FileTransfer { fatalError("not used") }
        func run(_ command: String) async throws -> Data { try await answer(command) }
        func close() async {}
    }

    /// A page looks only once unless something is asked for, and the Mac has all the time the test gives it to
    /// answer. Every other wait is over soon.
    private static let wait: @Sendable (Duration) -> StillClock.Wait = { [interval = MacDesk.interval, limits = [MacDesk.patience, MacDesk.iconPatience]] in
        $0 == interval ? .endless : limits.contains($0) ? .held : .passes
    }

    /// Four Spaces: Safari and Mail on the first, Music full screen on the second, Xcode and another
    /// window of Safari on the third, and nothing on the fourth.
    private static func mac() -> ScriptedMac.Mac {
        var mac = ScriptedMac.Mac()
        mac.displays[0].spaces += [
            .init(id: 2, isFullScreen: true, windows: [.init(id: 21, app: "com.apple.Music", frame: (0, 0, 1512, 982))]),
            .init(id: 3, windows: [.init(id: 31, app: "com.apple.dt.Xcode"), .init(id: 32, app: "com.apple.Safari")]),
            .init(id: 4),
        ]
        return mac
    }

    private func desk(
        _ scripted: ScriptedMac, isWatched: Bool = true, looksOnce: Bool = true, clock: any AppClock = StillClock(wait), answer: (@Sendable (String) async throws -> Data)? = nil
    ) async -> MacDesk {
        let desk = MacDesk(clock: clock)
        desk.connect(Shell(answer: answer ?? { scripted.run($0) }))
        press(on: desk) { scripted.press($0) }
        _ = await desk.look()
        guard isWatched else { return desk }
        desk.beginWatching()
        // A test's own look would join the page's first one, begun before what the test changes.
        if looksOnce, let clock = clock as? StillClock { try? await waitUntil { clock.hasBegun(MacDesk.interval) } }
        return desk
    }

    /// As a session does, which tells the desk of each key it sends.
    private func press(on desk: MacDesk, _ body: @escaping (MacSpaceStep) -> Void) {
        desk.pressArrow = { [weak desk] step in
            body(step)
            desk?.stepped()
        }
    }

    private nonisolated static func isMap(_ command: String) -> Bool { command.contains("CGWindowListCopyWindowInfo") }

    @Test func spacesAreAskedForOnlyWhileWatched() async throws {
        let scripted = ScriptedMac(Self.mac())
        let desk = await desk(scripted, isWatched: false, clock: StillClock { [interval = MacDesk.interval, wait = Self.wait] in $0 == interval ? .passes : wait($0) })
        await desk.lookAtMap()
        #expect(!scripted.current.asked.contains(where: Self.isMap) && desk.map == nil && !desk.hasMapReply)
        desk.beginWatching()
        try await waitUntil { scripted.current.asked.count(where: Self.isMap) > 2 }
        desk.endWatching()
        #expect(desk.map?.showsEverySpace == mapsEverySpace && desk.hasMapReply)
        // One asked for just before may still be on its way.
        try await settle()
        let asked = scripted.current.asked.count
        try await settle()
        #expect(scripted.current.asked.count == asked)
    }

    @Test(.enabled(if: mapsEverySpace)) func aSpaceIsGoneToWithTheMacsOwnKeys() async throws {
        let scripted = ScriptedMac(Self.mac())
        let desk = await desk(scripted)
        await desk.lookAtMap()
        desk.go(to: 4)
        // Shown at once.
        #expect(desk.destination == 4)
        try await waitUntil { desk.destination == nil }
        #expect(scripted.current.displays[0].current == 4 && desk.map?.isCurrent(4) == true)
        desk.go(to: 1)
        try await waitUntil { desk.destination == nil }
        #expect(scripted.current.displays[0].current == 1 && !scripted.current.asked.contains { $0.contains("open -b") || $0.contains("CGWarp") })
    }

    @Test(.enabled(if: mapsEverySpace)) func aWindowsAppIsBroughtForwardOnItsSpace() async throws {
        let scripted = ScriptedMac(Self.mac())
        let desk = await desk(scripted)
        await desk.lookAtMap()
        // Only there: the Mac goes by itself.
        desk.go(to: 2, bringing: "com.apple.Music")
        try await waitUntil { desk.destination == nil }
        #expect(scripted.current.displays[0].current == 2 && scripted.current.front == "com.apple.Music")
        // On two Spaces: there first.
        desk.go(to: 3, bringing: "com.apple.Safari")
        try await waitUntil { desk.destination == nil && scripted.current.front == "com.apple.Safari" }
        #expect(scripted.current.displays[0].current == 3)
        // Already there.
        desk.go(to: 3, bringing: "com.apple.dt.Xcode")
        #expect(desk.destination == nil && desk.state?.frontApp == "com.apple.dt.Xcode")
    }

    /// The Mac's own setting puts Spaces in the order they were used.
    @Test(.enabled(if: mapsEverySpace)) func spacesReorderedMeanwhileAreFoundAgain() async throws {
        let scripted = ScriptedMac(Self.mac())
        let desk = await desk(scripted)
        await desk.lookAtMap()
        scripted.change { $0.displays[0].spaces.swapAt(1, 3) }
        desk.go(to: 4)
        try await waitUntil { desk.destination == nil }
        #expect(scripted.current.displays[0].current == 4 && desk.map?.displays[0].spaces.map(\.id) == [1, 4, 3, 2])
    }

    @Test(.enabled(if: mapsEverySpace)) func aSecondTapOnTheWayGoesThereInstead() async throws {
        let scripted = ScriptedMac(Self.mac())
        let desk = await desk(scripted)
        await desk.lookAtMap()
        desk.go(to: 4)
        try await waitUntil { scripted.current.displays[0].current > 1 }
        desk.go(to: 2)
        try await waitUntil { desk.destination == nil }
        #expect(scripted.current.displays[0].current == 2)
    }

    /// The keys act on the display with the pointer.
    @Test(.enabled(if: mapsEverySpace)) func theOtherDisplaysSpacesNeedThePointerThere() async throws {
        var mac = Self.mac()
        mac.displays.append(.init(id: "D1", name: "Studio Display", frame: (-2560, 0, 2560, 1440), spaces: [.init(id: 8), .init(id: 9)], current: 8))
        let scripted = ScriptedMac(mac)
        let desk = await desk(scripted)
        await desk.lookAtMap()
        desk.go(to: 9)
        try await waitUntil { desk.destination == nil }
        #expect(scripted.current.displays.map(\.current) == [1, 9] && scripted.current.pointer == 1)
        // Moved back by hand since: found out before the keys are pressed.
        scripted.change { $0.pointer = 0 }
        desk.go(to: 8)
        try await waitUntil { desk.destination == nil }
        #expect(scripted.current.displays.map(\.current) == [1, 8])
        // Arranged differently since the map was seen: it is still the same display.
        scripted.change {
            $0.pointer = 0
            let frame = $0.displays[0].frame
            $0.displays[0].frame = $0.displays[1].frame
            $0.displays[1].frame = frame
        }
        desk.go(to: 9)
        try await waitUntil { desk.destination == nil }
        #expect(scripted.current.displays.map(\.current) == [1, 9])
        // A pointer that will not go leaves every display alone.
        scripted.change {
            $0.pointer = 0
            $0.holdsPointer = true
        }
        desk.go(to: 8)
        try await waitUntil { desk.destination == nil }
        #expect(scripted.current.displays.map(\.current) == [1, 9])
    }

    /// The Mac of ``mac()`` with Spaces 8, 9 and 10 on a second display.
    private static func twoDisplays() -> ScriptedMac.Mac {
        var mac = mac()
        mac.displays.append(.init(
            id: "D1", name: "Studio Display", frame: (1512, 0, 2560, 1440), spaces: [.init(id: 8), .init(id: 9), .init(id: 10)], current: 8
        ))
        return mac
    }

    /// Holds up the pointer on its way to the second display.
    private final class PointerGate: Sendable {
        private let state = Mutex((isHeld: true, waiting: 0))
        var hasBegun: Bool { state.withLock { $0.waiting > 0 } }
        func open() { state.withLock { $0.isHeld = false } }
        func close() { state.withLock { $0.isHeld = true } }
        func pass(_ command: String) async throws {
            guard isPointing(command), command.contains(#"screen.id === "D1""#) else { return }
            state.withLock { $0.waiting += 1 }
            while state.withLock({ $0.isHeld }) { try await Task.sleep(for: .milliseconds(5)) }
        }
    }

    private nonisolated static func isPointing(_ command: String) -> Bool { command.contains("CGWarpMouseCursorPosition") }

    /// A desk on its way to Space 9 with the pointer held up, what it has pressed since, by the display that
    /// had the pointer, and how often it said that a Space was not reached.
    @MainActor private final class Trip {
        let scripted: ScriptedMac, clock: StillClock, gate = PointerGate()
        var desk: MacDesk!
        var pressed: [Int] = [], notReached = 0
        init(_ scripted: ScriptedMac, clock: StillClock) { (self.scripted, self.clock) = (scripted, clock) }
    }

    private func trip(pointerArrives: Bool = true) async throws -> Trip {
        let scripted = ScriptedMac(Self.twoDisplays())
        let trip = Trip(scripted, clock: StillClock(Self.wait)), gate = trip.gate
        let desk = await desk(scripted, clock: trip.clock) { command in
            try await gate.pass(command)
            return !pointerArrives && Self.isPointing(command) && command.contains(#"screen.id === "D1""#) ? Data() : scripted.run(command)
        }
        trip.desk = desk
        await desk.lookAtMap()
        press(on: desk) { [weak trip] step in
            trip?.pressed.append(scripted.current.pointer)
            scripted.press(step)
        }
        desk.onNotReached = { [weak trip] in trip?.notReached += 1 }
        desk.go(to: 9)
        try await waitUntil { gate.hasBegun }
        return trip
    }

    /// Without a step for the Space tapped first, and also where the pointer did not get there.
    @Test(.enabled(if: mapsEverySpace), arguments: [true, false]) func aTapWhileThePointerIsOnItsWayGoesThereInstead(pointerArrives: Bool) async throws {
        let trip = try await trip(pointerArrives: pointerArrives), desk = trip.desk!
        desk.go(to: 3)
        #expect(desk.destination == 3)
        trip.gate.open()
        try await waitUntil { desk.destination == nil }
        #expect(trip.scripted.current.displays.map(\.current) == [3, 8] && trip.pressed == [0, 0] && trip.notReached == 0)
    }

    @Test(.enabled(if: mapsEverySpace)) func theLastOfManyTapsCounts() async throws {
        let trip = try await trip(), desk = trip.desk!
        for space in [3, 10, 4, 9] { desk.go(to: space) }
        trip.gate.open()
        try await waitUntil { desk.destination == nil }
        #expect(trip.scripted.current.displays.map(\.current) == [1, 9] && trip.pressed == [1])
        // Turned back on the way, before the rest of the keys for the one before.
        var steps: [MacSpaceStep] = []
        press(on: desk) { step in
            trip.scripted.press(step)
            steps.append(step)
            if steps.count == 1 { desk.go(to: 1) }
        }
        desk.go(to: 4)
        try await waitUntil { desk.destination == nil }
        #expect(trip.scripted.current.displays.map(\.current) == [1, 9] && steps == [.next, .previous])
    }

    /// Tapped again after another, with only some of its keys pressed so far.
    @Test(.enabled(if: mapsEverySpace)) func aSpaceTappedAgainAfterAnotherIsStillGoneTo() async throws {
        let scripted = ScriptedMac(Self.mac()), isTurnedBack = Mutex(false)
        var target: MacDesk?
        let tapAgain: @MainActor @Sendable () -> Void = { target?.go(to: 4) }
        let desk = await desk(scripted) { command in
            if Self.isMap(command), isTurnedBack.withLock({ defer { $0 = false }; return $0 }) { await tapAgain() }
            return scripted.run(command)
        }
        target = desk
        await desk.lookAtMap()
        var presses = 0
        press(on: desk) { step in
            scripted.press(step)
            presses += 1
            guard presses == 1 else { return }
            desk.go(to: 1)
            isTurnedBack.withLock { $0 = true }
        }
        desk.go(to: 4)
        try await waitUntil { desk.destination == nil }
        #expect(scripted.current.displays[0].current == 4 && presses == 3)
    }

    @Test(.enabled(if: mapsEverySpace)) func aPointerThatDoesNotGetThereIsToldOf() async throws {
        let trip = try await trip(pointerArrives: false), desk = trip.desk!
        trip.gate.open()
        try await waitUntil { desk.destination == nil }
        #expect(trip.scripted.current.displays.map(\.current) == [1, 8] && trip.pressed.isEmpty && trip.notReached == 1)
        desk.go(to: 3)
        try await waitUntil { desk.destination == nil }
        #expect(trip.scripted.current.displays[0].current == 3 && trip.notReached == 1)
    }

    /// Asleep by itself, or cut off without a word. What it does once it wakes comes too late.
    @Test(.enabled(if: mapsEverySpace)) func aMacThatNeverAnswersIsGivenUp() async throws {
        let trip = try await trip(), desk = trip.desk!
        #expect(desk.destination == 9 && trip.notReached == 0)
        try await trip.clock.runOut(MacDesk.patience)
        try await waitUntil { desk.destination == nil }
        #expect(trip.notReached == 1)
        trip.gate.open()
        try await settle()
        #expect(trip.scripted.current.displays.map(\.current) == [1, 8] && trip.pressed.isEmpty)
    }

    /// Nor where nothing says where it is, as with Mission Control open all the while.
    @Test(.enabled(if: mapsEverySpace)) func aMacThatDoesNotSayWhereItIsIsToldOf() async throws {
        let scripted = ScriptedMac(Self.mac())
        let desk = await desk(scripted)
        await desk.lookAtMap()
        var notReached = 0
        desk.onNotReached = { notReached += 1 }
        scripted.change { $0.isInMissionControl = true }
        desk.go(to: 3)
        try await waitUntil { desk.destination == nil }
        #expect(notReached == 1 && scripted.current.displays[0].current == 1)
    }

    enum Ending: CaseIterable { case disconnected, reconnected, background, sleep, otherApp, ownArrow }

    @Test(.enabled(if: mapsEverySpace), arguments: Ending.allCases) func nothingIsPressedAfterTheWayEnded(by ending: Ending) async throws {
        let trip = try await trip(), desk = trip.desk!, scripted = trip.scripted
        switch ending {
        case .disconnected: desk.connect(nil)
        case .reconnected: desk.connect(Shell { scripted.run($0) })
        case .background:
            desk.setPaused(true)
            desk.setPaused(false)
        case .sleep: await desk.sleep {}
        case .otherApp: desk.activate("com.apple.Safari")
        case .ownArrow: desk.personActed(goesElsewhere: true)
        }
        #expect(desk.destination == nil)
        trip.gate.open()
        try await settle()
        #expect(scripted.current.displays.map(\.current) == [1, 8] && trip.pressed.isEmpty && trip.notReached == 0)
    }

    /// Closed to see it happen.
    @Test(.enabled(if: mapsEverySpace), arguments: [true, false]) func whatThePersonDoesNextLeavesATapThatWasJustMade(isClosed: Bool) async throws {
        let trip = try await trip(), desk = trip.desk!
        if isClosed { desk.endWatching() } else { desk.personActed() }
        #expect(desk.destination == 9)
        trip.gate.open()
        try await waitUntil { desk.destination == nil }
        #expect(trip.scripted.current.displays.map(\.current) == [1, 9] && trip.pressed == [1] && trip.notReached == 0)
    }

    /// The page is closed, or something else is being done on the Mac, for so long that nobody expects it.
    @Test(.enabled(if: mapsEverySpace), arguments: [true, false]) func aSpaceIsNotGoneToLongAfter(isClosed: Bool) async throws {
        let trip = try await trip(), desk = trip.desk!
        // An app that has windows on both displays would take the Mac there too.
        desk.go(to: 9, bringing: "com.apple.mail")
        if isClosed { desk.endWatching() } else { desk.personActed() }
        trip.clock.advance(by: (isClosed ? MacDesk.closedPatience : MacDesk.busyPatience) + .milliseconds(500))
        trip.gate.open()
        try await waitUntil { desk.destination == nil }
        try await settle()
        #expect(trip.scripted.current.displays.map(\.current) == [1, 8] && trip.pressed.isEmpty && trip.notReached == 1)
        #expect(!trip.scripted.current.asked.contains { $0.contains("open -b") })
    }

    /// Halfway there, with the page closed and the pointer moved away.
    @Test(.enabled(if: mapsEverySpace)) func theRestOfTheWayIsNotGoneLongAfterEither() async throws {
        let scripted = ScriptedMac(Self.twoDisplays()), gate = PointerGate(), clock = StillClock(Self.wait)
        gate.open()
        let desk = await desk(scripted, clock: clock) { command in
            try await gate.pass(command)
            return scripted.run(command)
        }
        await desk.lookAtMap()
        var presses = 0
        press(on: desk) { step in
            presses += 1
            scripted.press(step)
            gate.close()
            desk.endWatching()
            desk.pointerMoved(on: "D0")
        }
        desk.go(to: 10)
        try await waitUntil { presses == 1 }
        clock.advance(by: MacDesk.closedPatience + .milliseconds(500))
        gate.open()
        try await waitUntil { desk.destination == nil }
        #expect(presses == 1 && scripted.current.displays.map(\.current) == [1, 9])
    }

    /// The app of the window tapped has another where the Mac is, so that only keys lead there. They took long,
    /// with the person at the Mac already.
    @Test(.enabled(if: mapsEverySpace)) func anAppIsBroughtForwardOnceItsSpaceIsReachedHoweverLate() async throws {
        let scripted = ScriptedMac(Self.mac()), clock = StillClock(Self.wait)
        let desk = await desk(scripted, clock: clock)
        await desk.lookAtMap()
        var notReached = 0
        desk.onNotReached = { notReached += 1 }
        press(on: desk) { step in
            scripted.press(step)
            desk.personActed()
            // Longer than the patience for that.
            clock.advance(by: MacDesk.busyPatience)
        }
        desk.go(to: 3, bringing: "com.apple.Safari")
        try await waitUntil { desk.destination == nil && scripted.current.front == "com.apple.Safari" }
        #expect(scripted.current.displays[0].current == 3 && notReached == 0)
    }

    /// A paste on its way would have them reach the Mac later, also with the trip over by then.
    @Test(.enabled(if: mapsEverySpace), arguments: [true, false]) func keysWaitForAPaste(isEnded: Bool) async throws {
        let scripted = ScriptedMac(Self.mac())
        let desk = await desk(scripted)
        await desk.lookAtMap()
        var asked = 0, presses = 0
        // Held up the first two times it asks, and the trip ends during the wait after the second.
        desk.areKeysHeldUp = {
            asked += 1
            guard asked <= 2 else { return false }
            #expect(presses == 0 && desk.destination == 3)
            if asked == 2, isEnded { desk.endTrip() }
            return true
        }
        press(on: desk) { step in
            presses += 1
            scripted.press(step)
        }
        desk.go(to: 3)
        try await waitUntil { asked >= 2 && desk.destination == nil }
        try await settle()
        #expect(scripted.current.displays[0].current == (isEnded ? 1 : 3) && presses == (isEnded ? 0 : 2))
    }

    /// One that begins between two of them, with the Mac too slow to have followed the first: it is not pressed again.
    @Test(.enabled(if: mapsEverySpace)) func aPasteOnTheWayDoublesNoStep() async throws {
        let scripted = ScriptedMac(Self.mac())
        let desk = await desk(scripted)
        await desk.lookAtMap()
        var held = 0, presses = 0
        desk.areKeysHeldUp = {
            guard presses == 1, held < 2 else { return false }
            held += 1
            return true
        }
        press(on: desk) { step in
            presses += 1
            guard presses > 1 else { return }
            if presses == 2 { scripted.press(step) }
            scripted.press(step)
        }
        desk.go(to: 3)
        try await waitUntil { desk.destination == nil }
        #expect(held == 2 && presses == 2 && scripted.current.displays[0].current == 3)
    }

    /// A trip that ended left the pointer on its way to the other display.
    @Test(.enabled(if: mapsEverySpace)) func anEarlierTripDoesNotTakeThePointerAway() async throws {
        let trip = try await trip(), desk = trip.desk!
        desk.endTrip()
        desk.go(to: 3)
        try await settle()
        #expect(trip.pressed.isEmpty && desk.destination == 3)
        trip.gate.open()
        try await waitUntil { desk.destination == nil }
        #expect(trip.scripted.current.displays.map(\.current) == [3, 8] && trip.pressed == [0, 0])
    }

    /// The keys moved another display's Spaces. A Mac that is only slow is seen to get there with the next look.
    @Test(.enabled(if: mapsEverySpace)) func aMacThatEndsUpSomewhereElseIsToldOf() async throws {
        let scripted = ScriptedMac(Self.twoDisplays()), isSlow = Mutex(false)
        let desk = await desk(scripted) { command in
            let answer = scripted.run(command)
            if Self.isMap(command), isSlow.withLock({ defer { $0 = false }; return $0 }) { scripted.press(.next) }
            return answer
        }
        await desk.lookAtMap()
        var notReached = 0
        desk.onNotReached = { notReached += 1 }
        press(on: desk) { step in
            scripted.change { $0.pointer = 0 }
            scripted.press(step)
        }
        desk.go(to: 9)
        try await waitUntil { desk.destination == nil }
        #expect(scripted.current.displays.map(\.current) == [2, 8] && notReached == 1)
        press(on: desk) { _ in isSlow.withLock { $0 = true } }
        desk.go(to: 9)
        try await waitUntil { desk.destination == nil }
        #expect(scripted.current.displays.map(\.current) == [2, 9] && notReached == 1)
    }

    /// The keys would move the Spaces of the display it was moved to.
    @Test(.enabled(if: mapsEverySpace), arguments: ["D0", "D1", nil]) func aPointerMovedOnTheWayIsPutBack(to display: String?) async throws {
        let trip = try await trip(), desk = trip.desk!, scripted = trip.scripted
        press(on: desk) { step in
            trip.pressed.append(scripted.current.pointer)
            scripted.press(step)
            guard trip.pressed.count == 1 else { return }
            if display != "D1" { scripted.change { $0.pointer = 0 } }
            desk.pointerMoved(on: display)
        }
        desk.go(to: 10)
        trip.gate.open()
        try await waitUntil { desk.destination == nil }
        #expect(scripted.current.displays.map(\.current) == [1, 10] && trip.pressed == [1, 1])
        // Once for each of the two Spaces tapped, and again only where it was moved away.
        #expect(scripted.current.asked.count(where: Self.isPointing) == (display == "D1" ? 2 : 3))
    }

    @Test(.enabled(if: mapsEverySpace)) func aPointerThatIsNeverLeftThereIsNotFoughtOver() async throws {
        let scripted = ScriptedMac(Self.twoDisplays()), moves = Mutex(0)
        var target: MacDesk?
        let move: @MainActor @Sendable () -> Void = { target?.pointerMoved(on: "D0") }
        let desk = await desk(scripted) { command in
            let answer = scripted.run(command)
            if Self.isPointing(command) {
                moves.withLock { $0 += 1 }
                await move()
            }
            return answer
        }
        target = desk
        await desk.lookAtMap()
        var notReached = 0
        desk.onNotReached = { notReached += 1 }
        desk.go(to: 9)
        try await waitUntil { desk.destination == nil }
        #expect(moves.withLock { $0 } == MacDesk.mostPointings && notReached == 1 && scripted.current.displays.map(\.current) == [1, 8])
    }

    /// The app in front stays behind with its Space, though it may have a window on the next.
    @Test(.enabled(if: mapsEverySpace)) func theAppInFrontIsForgottenOnTheWay() async throws {
        let scripted = ScriptedMac(Self.mac())
        let desk = await desk(scripted)
        await desk.lookAtMap()
        #expect(await desk.look() && desk.state?.frontApp == "com.apple.Safari")
        desk.go(to: 3, bringing: "com.apple.Safari")
        try await waitUntil { scripted.current.displays[0].current > 1 }
        #expect(desk.state?.frontApp == nil)
        try await waitUntil { desk.destination == nil && scripted.current.front == "com.apple.Safari" }
        #expect(scripted.current.displays[0].current == 3)
        // In the fallback too, where a step leads is not known.
        desk.stepped()
        #expect(desk.state?.frontApp == nil)
    }

    /// Spaces slide one after another, long after the last key. Until then the old app may be in front.
    @Test func theAppInFrontIsNotAskedForUntilEverySlideIsOver() async throws {
        let scripted = ScriptedMac(Self.mac()), clock = StillClock { [interval = MacDesk.interval] in $0 == interval ? .endless : .held }
        let desk = await desk(scripted, clock: clock)
        defer { desk.endWatching() }
        #expect(await desk.look() && desk.state?.frontApp == "com.apple.Safari")
        for _ in 0..<3 { desk.stepped() }
        // The page waits for all three before it looks by itself.
        let wait = MacDesk.settleDelay + MacDesk.slideDelay * 3
        try await waitUntil { clock.hasBegun(wait) }
        #expect(await desk.look() && desk.state?.frontApp == nil)
        clock.advance(by: MacDesk.settleDelay + MacDesk.slideDelay)
        #expect(await desk.look() && desk.state?.frontApp == nil)
        clock.advance(by: MacDesk.slideDelay * 3)
        try await waitUntil { desk.state?.frontApp == "com.apple.Safari" }
    }

    /// What the Mac saw during a slide is no newer for coming after it.
    @Test func anAnswerFromDuringASlideNamesNoAppInFront() async throws {
        let scripted = ScriptedMac(Self.mac()), clock = StillClock(), isHeldUp = Mutex(true), wasAsked = Mutex(false)
        let desk = MacDesk(clock: clock)
        desk.connect(Shell { command in
            wasAsked.withLock { $0 = true }
            while isHeldUp.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }
            return scripted.run(command)
        })
        desk.stepped()
        desk.beginWatching()
        defer { desk.endWatching() }
        let look = Task { await desk.look() }
        try await waitUntil(timeout: .seconds(30)) { wasAsked.withLock { $0 } }
        clock.advance(by: MacDesk.slideDelay * 2)
        isHeldUp.withLock { $0 = false }
        #expect(await look.value && desk.state?.apps.isEmpty == false && desk.state?.frontApp == nil)
        #expect(await desk.look() && desk.state?.frontApp == "com.apple.Safari")
    }

    /// A slow Mac still has the old app in front once the slides should be over.
    @Test(.enabled(if: mapsEverySpace)) func theAppInFrontIsForgottenAgainOnArrival() async throws {
        let scripted = ScriptedMac(Self.mac()), isHeldUp = Mutex(false)
        // The Spaces are not looked at again until the Mac has come to rest.
        let clock = StillClock { [moving = MacDesk.movingDelay, wait = Self.wait] in $0 == moving ? .held : wait($0) }
        let desk = await desk(scripted, clock: clock) { command in
            while command.contains("lsappinfo"), isHeldUp.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }
            return scripted.run(command)
        }
        await desk.lookAtMap()
        press(on: desk) { _ in scripted.change { $0.isInMissionControl = true } }
        desk.go(to: 2)
        try await waitUntil { scripted.current.isInMissionControl && desk.state?.frontApp == "com.apple.Safari" }
        #expect(desk.destination == 2)
        isHeldUp.withLock { $0 = true }
        scripted.press(.next)
        scripted.change { $0.isInMissionControl = false }
        // A look begun while it still moved leads to one more.
        try await waitUntil {
            if clock.waits(for: MacDesk.movingDelay) > 0 { clock.advance(by: MacDesk.movingDelay) }
            return desk.destination == nil
        }
        #expect(desk.map?.isCurrent(2) == true && desk.state?.frontApp == nil)
        isHeldUp.withLock { $0 = false }
        try await waitUntil { desk.state?.frontApp == "com.apple.Music" }
    }

    /// Someone at the Mac, or a key from elsewhere, moved it since the map was seen.
    @Test(.enabled(if: mapsEverySpace)) func theCardShownAsHereStillLeadsThere() async throws {
        let scripted = ScriptedMac(Self.mac())
        let desk = await desk(scripted)
        await desk.lookAtMap()
        scripted.change { $0.displays[0].current = 3 }
        #expect(desk.map?.isCurrent(1) == true)
        desk.go(to: 1)
        try await waitUntil { desk.destination == nil }
        #expect(scripted.current.displays[0].current == 1)
        // One of its windows too, though its app has another where the Mac has gone.
        scripted.change { $0.displays[0].current = 3 }
        desk.go(to: 1, bringing: "com.apple.Safari")
        try await waitUntil { desk.destination == nil }
        #expect(scripted.current.displays[0].current == 1)
        // Where it is here, nothing happens, and the app in front is still known.
        try await waitUntil { desk.state?.frontApp == "com.apple.Safari" }
        desk.go(to: 1)
        try await waitUntil { desk.destination == nil }
        #expect(scripted.current.displays[0].current == 1 && desk.state?.frontApp == "com.apple.Safari")
    }

    /// Where the Mac is unsure to be is no place to press more keys from: they would go too far.
    @Test(.enabled(if: mapsEverySpace), arguments: [true, false]) func anArrivalThatCannotBeSeenIsNotTriedAgain(isMoving: Bool) async throws {
        let scripted = ScriptedMac(Self.mac()), presses = Mutex(0)
        let desk = await desk(scripted)
        await desk.lookAtMap()
        press(on: desk) { step in
            scripted.press(step)
            presses.withLock { $0 += 1 }
            scripted.change { if isMoving { $0.isInMissionControl = true } else { $0.tellsEverySpace = false } }
        }
        desk.go(to: 2)
        try await waitUntil { desk.destination == nil }
        #expect(presses.withLock { $0 } == 1 && scripted.current.displays[0].current == 2)
    }

    /// Closed to see the Mac's screen: the way there is finished, and nothing asked.
    @Test(.enabled(if: mapsEverySpace)) func closingThePageOnTheWayFinishesItWithoutLooking() async throws {
        let scripted = ScriptedMac(Self.mac())
        let desk = await desk(scripted)
        func looks() -> [String] { scripted.current.asked.filter { Self.isMap($0) || $0.contains("lsappinfo list") } }
        // The page's own first look at both, which would otherwise still be on its way.
        try await waitUntil { looks().count == 3 }
        try await waitUntil { desk.map != nil }
        desk.go(to: 4)
        try await waitUntil { scripted.current.displays[0].current > 1 }
        desk.endWatching()
        let before = looks().count
        try await waitUntil { desk.destination == nil }
        #expect(scripted.current.displays[0].current == 4)
        #expect(looks().count == before)
    }

    /// The page closes with the look that would show the arrival still on its way, and the Mac somewhere else.
    @Test(.enabled(if: mapsEverySpace)) func nothingMoreIsPressedOnceThePageIsClosed() async throws {
        let scripted = ScriptedMac(Self.mac()), isHeldUp = Mutex(false), held = Mutex(0)
        let desk = await desk(scripted) { command in
            let answer = scripted.run(command)
            if Self.isMap(command), isHeldUp.withLock({ $0 }) {
                held.withLock { $0 += 1 }
                while isHeldUp.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }
            }
            return answer
        }
        await desk.lookAtMap()
        var presses = 0
        press(on: desk) { _ in
            presses += 1
            isHeldUp.withLock { $0 = true }
        }
        desk.go(to: 2)
        try await waitUntil { held.withLock { $0 } > 0 }
        scripted.change { $0.displays[0].current = 3 }
        desk.endWatching()
        isHeldUp.withLock { $0 = false }
        try await waitUntil { desk.destination == nil }
        #expect(presses == 1)
    }

    /// Tapped and closed at once to see it happen, with the Mac no longer where the map shows it.
    @Test(.enabled(if: mapsEverySpace)) func aTapJustBeforeThePageClosesStartsFromWhereTheMacIs() async throws {
        let scripted = ScriptedMac(Self.mac())
        let desk = await desk(scripted)
        await desk.lookAtMap()
        desk.pressArrow?(.next)
        desk.go(to: 3)
        desk.endWatching()
        try await waitUntil { desk.destination == nil }
        #expect(scripted.current.displays[0].current == 3)
    }

    /// With Mission Control open there is nowhere to start from, and nobody to wait for it.
    @Test(.enabled(if: mapsEverySpace)) func aClosedPageAsksAMovingMacOnlyOnce() async throws {
        let scripted = ScriptedMac(Self.mac())
        let desk = await desk(scripted)
        try await waitUntil { desk.map != nil }
        #expect(scripted.current.asked.count(where: Self.isMap) == 1)
        scripted.change { $0.isInMissionControl = true }
        desk.go(to: 3)
        desk.endWatching()
        try await waitUntil { desk.destination == nil }
        #expect(scripted.current.asked.count(where: Self.isMap) == 2 && scripted.current.displays[0].current == 1)
    }

    /// Someone at the Mac goes to another Space while an answer from before is still on its way.
    @Test(.enabled(if: mapsEverySpace)) func aTapDoesNotGoByAnEarlierLook() async throws {
        let scripted = ScriptedMac(Self.mac()), isHeldUp = Mutex(false), held = Mutex(0)
        let desk = await desk(scripted) { command in
            let answer = scripted.run(command)
            if Self.isMap(command), isHeldUp.withLock({ $0 }) {
                held.withLock { $0 += 1 }
                while isHeldUp.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }
            }
            return answer
        }
        await desk.lookAtMap()
        isHeldUp.withLock { $0 = true }
        let early = Task { await desk.lookAtMap() }
        try await waitUntil { held.withLock { $0 } > 0 }
        scripted.change { $0.displays[0].current = 2 }
        desk.go(to: 3)
        isHeldUp.withLock { $0 = false }
        _ = await early.value
        try await waitUntil { desk.destination == nil }
        #expect(scripted.current.displays[0].current == 3)
    }

    /// The first trip ended with the app in the background while the look both wait for was on its way.
    @Test(.enabled(if: mapsEverySpace)) func aTripThatEndedPressesNothingForTheNext() async throws {
        let scripted = ScriptedMac(Self.mac()), isHeldUp = Mutex(false), held = Mutex(0)
        let desk = await desk(scripted) { command in
            let answer = scripted.run(command)
            if Self.isMap(command), isHeldUp.withLock({ $0 }) {
                held.withLock { $0 += 1 }
                while isHeldUp.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }
            }
            return answer
        }
        await desk.lookAtMap()
        var presses = 0
        press(on: desk) { step in
            presses += 1
            scripted.press(step)
        }
        isHeldUp.withLock { $0 = true }
        desk.go(to: 2)
        try await waitUntil { held.withLock { $0 } > 0 }
        desk.setPaused(true)
        desk.setPaused(false)
        desk.go(to: 2)
        try await settle()
        isHeldUp.withLock { $0 = false }
        try await waitUntil { desk.destination == nil }
        #expect(presses == 1 && scripted.current.displays[0].current == 2)
    }

    @Test(.enabled(if: mapsEverySpace)) func leavingTheAppOrPuttingTheMacToSleepEndsTheWay() async throws {
        let scripted = ScriptedMac(Self.mac())
        let desk = await desk(scripted)
        await desk.lookAtMap()
        desk.go(to: 4)
        desk.setPaused(true)
        #expect(desk.destination == nil)
        desk.setPaused(false)
        try await waitUntil { desk.map != nil }
        desk.go(to: 4)
        await desk.sleep {}
        #expect(desk.destination == nil && scripted.current.isAsleep)
    }

    /// Nothing of the last connection's Mac is left to tap.
    @Test func anotherConnectionStartsWithoutAMap() async throws {
        let scripted = ScriptedMac(Self.mac())
        let desk = await desk(scripted)
        await desk.lookAtMap()
        #expect(desk.map != nil)
        desk.connect(Shell { Self.isMap($0) ? Data() : scripted.run($0) })
        #expect(desk.map == nil && !desk.hasMapReply)
        _ = await desk.look()
        await desk.lookAtMap()
        #expect(desk.map == nil && desk.state != nil)
    }

    /// The Mac's shortcuts are off, and no app leads there.
    @Test(.enabled(if: mapsEverySpace)) func aSpaceWithoutAWayThereSaysSo() async throws {
        var mac = Self.mac()
        mac.canStep = false
        let scripted = ScriptedMac(mac)
        let desk = await desk(scripted)
        await desk.lookAtMap()
        var noWays = 0
        desk.onNoWay = { noWays += 1 }
        desk.go(to: 4)
        try await waitUntil { desk.destination == nil }
        #expect(noWays == 1)
        // Xcode is only there; Safari is here too, and would stay.
        desk.go(to: 3)
        try await waitUntil { desk.destination == nil }
        #expect(noWays == 1 && scripted.current.displays[0].current == 3 && scripted.current.front == "com.apple.dt.Xcode")
        // Turned off since the map was seen. Safari would come forward here instead.
        await desk.lookAtMap()
        #expect(desk.map?.isCurrent(3) == true)
        scripted.change { $0.followsApps = false }
        desk.go(to: 1, bringing: "com.apple.Safari")
        try await waitUntil { desk.destination == nil }
        #expect(noWays == 2 && scripted.current.front == "com.apple.dt.Xcode")
    }

    /// Through a tunnel to the Mac the page is there without Show Apps: what it has seen counts, but the Mac
    /// is not asked for more.
    @Test(.enabled(if: mapsEverySpace)) func whatThePageHasSeenOfTheShortcutsNeedsNoAsking() async throws {
        var mac = Self.mac()
        mac.canStep = false
        let scripted = ScriptedMac(mac)
        let desk = await desk(scripted, isWatched: false)
        #expect(await !desk.shouldExplainSteps(mayAsk: false))
        desk.beginWatching()
        await desk.lookAtMap()
        #expect(await desk.shouldExplainSteps(mayAsk: false))
        desk.stepsExplained()
        #expect(await !desk.shouldExplainSteps(mayAsk: false))
        #expect(!scripted.current.asked.contains(MacCommand.steps.commandLine))
    }

    @Test(.enabled(if: mapsEverySpace)) func aSpaceThatCannotBeReachedIsGivenUp() async throws {
        let scripted = ScriptedMac(Self.mac())
        let desk = await desk(scripted)
        await desk.lookAtMap()
        var presses = 0
        press(on: desk) { _ in presses += 1 }
        desk.go(to: 4)
        #expect(desk.destination == 4)
        try await waitUntil { desk.destination == nil }
        // Keys that are only late would go too far if they were sent again.
        #expect(desk.map?.isCurrent(1) == true && presses == 3)
    }

    /// The card of what is on screen has nowhere to go.
    @Test func withoutEverySpaceTheCardIsHereAlready() async throws {
        var mac = Self.mac()
        mac.tellsEverySpace = false
        let scripted = ScriptedMac(mac)
        let desk = await desk(scripted)
        // The first answers in a row are waited for.
        for _ in 0..<MacDesk.mapAttempts { await desk.lookAtMap() }
        var notReached = 0
        desk.onNotReached = { notReached += 1 }
        let space = try #require(desk.map?.displays[0].spaces[0].id)
        #expect(desk.map?.showsEverySpace == false)
        desk.go(to: space)
        #expect(desk.destination == nil)
        desk.go(to: space, bringing: "com.apple.mail")
        #expect(desk.destination == nil && desk.state?.frontApp == "com.apple.mail")
        try await waitUntil { scripted.current.front == "com.apple.mail" }
        #expect(notReached == 0)
    }

    /// The first backup: the calls are gone, or fail.
    @Test func withoutEverySpaceWhatIsOnScreenIsShown() async throws {
        var mac = Self.mac()
        mac.tellsEverySpace = false
        let scripted = ScriptedMac(mac)
        let desk = await desk(scripted)
        await desk.lookAtMap()
        #expect(desk.map?.showsEverySpace == false && desk.map?.elsewhere == ["com.apple.Music", "com.apple.dt.Xcode"])
        #expect(desk.map?.displays[0].spaces[0].windows.map(\.id) == [11, 12])
    }

    /// They crash or hang the script they are in: another without them is asked for, and after a few
    /// times only that one.
    @Test(.enabled(if: mapsEverySpace)) func aScriptThatFailsIsReplacedByTheOneWithoutThem() async throws {
        let scripted = ScriptedMac(Self.mac()), failures = Mutex(0), isBroken = Mutex(true)
        let answer: @Sendable (String) async throws -> Data = { command in
            guard let source = MacSpacesScript.source, command.contains(source), isBroken.withLock({ $0 }) else { return scripted.run(command) }
            failures.withLock { $0 += 1 }
            return Data()
        }
        let desk = await desk(scripted, answer: answer)
        for _ in 0..<5 {
            await desk.lookAtMap()
            #expect(desk.map?.showsEverySpace == false && desk.state != nil)
        }
        #expect(failures.withLock { $0 } == MacDesk.mapAttempts)
        // The page opened again finds out again.
        desk.endWatching()
        isBroken.withLock { $0 = false }
        desk.beginWatching()
        await desk.lookAtMap()
        #expect(desk.map?.showsEverySpace == true)
    }

    @Test(.enabled(if: mapsEverySpace)) func oneBadAnswerKeepsEverySpace() async throws {
        let scripted = ScriptedMac(Self.mac())
        let desk = await desk(scripted)
        await desk.lookAtMap()
        scripted.change { $0.tellsEverySpace = false }
        await desk.lookAtMap()
        #expect(desk.map?.showsEverySpace == true)
        await desk.lookAtMap()
        #expect(desk.map?.showsEverySpace == false)
    }

    /// The second backup: the apps are still there, and nothing says that anything went wrong.
    @Test func withoutAnyAnswerTheAppsAreLeft() async throws {
        let scripted = ScriptedMac(Self.mac())
        let desk = await desk(scripted) { command in
            if Self.isMap(command) { throw TransportError.tunnel(detail: "channel refused") }
            return scripted.run(command)
        }
        await desk.lookAtMap()
        #expect(desk.map == nil && desk.hasMapReply && desk.state?.apps.count == 7)
        #expect(await desk.look())
    }

    /// Nor does a Mac that never answers hold up the apps, or seem to be gone.
    @Test func spacesThatNeverComeHoldUpNothing() async throws {
        let scripted = ScriptedMac(Self.mac()), losses = Mutex(0), clock = StillClock(Self.wait), asked = Mutex(0)
        let desk = await desk(scripted, looksOnce: false, clock: clock) { command in
            if Self.isMap(command) {
                asked.withLock { $0 += 1 }
                return try await neverAnswer()
            }
            return scripted.run(command)
        }
        desk.onConnectionLost = { _, _ in losses.withLock { $0 += 1 } }
        defer { desk.endWatching() }
        // Every Space, and then only what documented calls tell.
        for attempt in mapsEverySpace ? 1...2 : 1...1 {
            try await waitUntil { asked.withLock { $0 } == attempt }
            #expect(!desk.hasMapReply)
            try await clock.runOut(MacDesk.patience)
        }
        try await waitUntil { desk.hasMapReply }
        #expect(await desk.look() && desk.state != nil && desk.map == nil && losses.withLock { $0 } == 0)
    }

    @Test func missionControlLeavesTheMapAsItWas() async throws {
        let scripted = ScriptedMac(Self.mac())
        let desk = await desk(scripted)
        await desk.lookAtMap()
        let before = desk.map
        scripted.change {
            $0.isInMissionControl = true
            $0.displays[0].spaces[0].windows[0].frame = (400, 300, 90, 70)
        }
        for _ in 0..<5 { #expect(await desk.lookAtMap() == .moving) }
        #expect(desk.map == before && before != nil)
        scripted.change { $0.isInMissionControl = false }
        await desk.lookAtMap()
        #expect(desk.map != before && desk.map?.showsEverySpace == mapsEverySpace)
    }

    @Test func aMinimizedWindowIsOnNoSpace() async throws {
        var mac = Self.mac()
        mac.displays[0].spaces[0].windows[1].isMinimized = true
        let desk = await desk(ScriptedMac(mac))
        await desk.lookAtMap()
        #expect(desk.map?.displays[0].spaces[0].windows.map(\.app) == ["com.apple.Safari"])
    }
}
