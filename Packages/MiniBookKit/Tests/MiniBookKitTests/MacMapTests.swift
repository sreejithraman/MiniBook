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

    /// Runs ten times as fast, but looks only once unless something is asked for.
    private struct FastClock: AppClock {
        var interval: Duration = .seconds(600)
        var now: Date { Date() }
        var uptime: Double { ProcessInfo.processInfo.systemUptime * 10 }
        func sleep(for duration: Duration) async throws {
            try await Task.sleep(for: (duration == MacDesk.interval ? interval : duration) / 10)
        }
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
        _ scripted: ScriptedMac, isWatched: Bool = true, clock: any AppClock = FastClock(), answer: (@Sendable (String) async throws -> Data)? = nil
    ) async -> MacDesk {
        let desk = MacDesk(clock: clock)
        desk.connect(Shell(answer: answer ?? { scripted.run($0) }))
        press(on: desk) { scripted.press($0) }
        _ = await desk.look()
        if isWatched { desk.beginWatching() }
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
        let desk = await desk(scripted, isWatched: false, clock: FastClock(interval: .milliseconds(200)))
        await desk.lookAtMap()
        #expect(!scripted.current.asked.contains(where: Self.isMap) && desk.map == nil && !desk.hasMapReply)
        desk.beginWatching()
        try await waitUntil { scripted.current.asked.count(where: Self.isMap) > 2 }
        desk.endWatching()
        #expect(desk.map?.showsEverySpace == mapsEverySpace && desk.hasMapReply)
        try await Task.sleep(for: .milliseconds(100))
        let asked = scripted.current.asked.count
        try await Task.sleep(for: .milliseconds(300))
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
        let scripted = ScriptedMac(Self.mac()), clock = StillClock()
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

    /// Moves only when it is told to, and never on to the next of the looks a page takes by itself.
    private final class StillClock: AppClock {
        private let state = Mutex((seconds: 100.0, sleeps: [Double]()))
        var now: Date { Date() }
        var uptime: Double { state.withLock { $0.seconds } }
        func advance(by duration: Duration) { state.withLock { $0.seconds += duration / .seconds(1) } }
        func hasBegun(_ duration: Duration) -> Bool {
            state.withLock { $0.sleeps.contains { abs($0 - duration / .seconds(1)) < 0.001 } }
        }

        func sleep(for duration: Duration) async throws {
            let seconds = duration / .seconds(1), isNextLook = await duration == MacDesk.interval
            let end = state.withLock { state in
                state.sleeps.append(seconds)
                return isNextLook ? .infinity : state.seconds + seconds
            }
            while uptime < end { try await Task.sleep(for: .milliseconds(2)) }
        }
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
        let desk = await desk(scripted) { command in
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
        try await waitUntil { desk.destination == nil }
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
        try await Task.sleep(for: .milliseconds(20))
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
        let desk = await desk(scripted)
        #expect(await !desk.shouldExplainSteps(mayAsk: false))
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
        let scripted = ScriptedMac(Self.mac()), losses = Mutex(0)
        let desk = await desk(scripted) { command in
            if Self.isMap(command) { try await Task.sleep(for: .seconds(60)) }
            return scripted.run(command)
        }
        desk.onConnectionLost = { _, _ in losses.withLock { $0 += 1 } }
        defer { desk.endWatching() }
        try await waitUntil(timeout: .seconds(30)) { desk.hasMapReply }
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
