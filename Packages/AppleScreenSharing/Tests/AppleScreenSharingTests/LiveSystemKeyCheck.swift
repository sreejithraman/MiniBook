// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

@testable import AppleScreenSharing
import ARDProtocol
import CoreImage
import CoreVideo
import Foundation
import RemoteDesktopCore
import Testing
import VNCBackend

/// Which of a MacBook's top-row keys a Mac acts on when they come through Screen Sharing, and in
/// which form: Apple's own keysyms, X11's media keysyms, a Mac keyboard's key codes, or a shortcut.
/// The More menu's actions, performed as the app performs them, come last.
///
/// It changes the test Mac's screen, volume and brightness for a moment, so it runs only when asked:
///
///     MINIBOOK_SYSTEM_KEY_CHECK=1 Scripts/with-test-host.sh Scripts/test.sh --live --filter LiveSystemKeyCheck
///
/// Each key is sent on its own, from a still screen, and the screen is put back before the next.
/// Whether it "acts" is read from the Mac over SSH where the Mac tells: its volume or brightness (then
/// restored and read back; without a reading, as where a Mac reports no display brightness, those
/// keys are not sent), the windows on its screen, or Do Not Disturb. Otherwise the picture tells,
/// once it is still again.
/// Pictures before and after, and a table, go to `MINIBOOK_SYSTEM_KEY_RESULTS` (a temporary folder
/// if unset). They show the Mac's screen: keep them private.
@Suite(.serialized, .timeLimit(.minutes(60)), .enabled(if: LiveHost.isConfigured && LiveHost.environment["MINIBOOK_SYSTEM_KEY_CHECK"] == "1"))
struct LiveSystemKeyCheck {
    /// How one key goes on the wire.
    enum Form: CustomStringConvertible {
        /// A keysym, mapped by the Mac (Apple's `0x1008FDxx` or X11's `0x1008FFxx`).
        case keysym(UInt32)
        /// A Mac keyboard's virtual key code, which the Mac posts as it is (flags `03`).
        case keyCode(UInt16)
        /// Events as the app sends them, named.
        case events(String, [InputEvent])
        /// An action of the More menu, as the app performs it.
        case action(RemoteAction)

        var description: String {
            switch self {
            case .keysym(let keysym): String(format: "keysym 0x%08X", keysym)
            case .keyCode(let code): "key code \(code)"
            case .events(let name, _): name
            case .action: "the app's action"
            }
        }
    }

    struct Probe {
        var key: String
        var form: Form
        /// Volume and brightness keys are judged by the setting, and put back by writing it.
        var watches: Setting?
        /// What else on the Mac tells that the key acted; without it, or a reading, the picture does.
        var shows: State.Kind?
        /// Sent after the key to close what it opened, before the screen is checked again.
        var undo: [InputEvent] = Self.escape
        /// Pressed again, when it acted, to turn back what it turned on (Show Desktop, Do Not Disturb).
        var toggles = false
        /// Whether it must act (`true`), must not (`false`), or is only recorded (`nil`).
        var expected: Bool?
        /// It goes as a Mac keyboard's key code, which only sealed input carries.
        var needsKeyCodes = false
        /// It shows only in the menu bar. For the other keys the bar isn't judged: Screen Sharing's
        /// own icons there change for a while after a login.
        var showsInMenuBar: Bool { key == "Do Not Disturb" }

        init(key: String, form: Form, watches: Setting? = nil, shows: State.Kind? = nil, undo: [InputEvent] = Self.escape, toggles: Bool = false, expected: Bool? = nil, needsKeyCodes: Bool = false) {
            self.key = key
            self.form = form
            self.watches = watches
            self.shows = shows
            self.undo = undo
            self.toggles = toggles
            self.expected = expected
            if case .keyCode = form { self.needsKeyCodes = true } else { self.needsKeyCodes = needsKeyCodes }
        }

        /// Twice: Escape takes the Applications panel (macOS 27) to Spotlight's search, and that away.
        static let escape = Array(repeating: [InputEvent.key(KeyEvent(key: .escape, phase: .down)), .key(KeyEvent(key: .escape, phase: .up))], count: 2).flatMap { $0 }
    }

    struct Result {
        var row: Int
        var probe: Probe
        /// The most changed part of the screen once it is still again, 0–255.
        var change = 0.0
        /// The most it changed on the way: an effect undone at once shows only here.
        var peak = 0.0
        /// For a press sent as a separate down and up: the most it changed after the down alone.
        var changeAfterDown: Double?
        /// Whether the screen was still before the key, and again after it. Without the first a change
        /// may not be the key's, and without the second no change may only be a late one.
        var wasStill = (before: true, after: true)
        /// For a volume or brightness key: the setting before and after, `nil` after where it could
        /// not be read.
        var setting: (before: Reading, after: Reading?)?
        /// For a key the Mac's state tells of: that state before and after; `nil` when it could not be
        /// read both times.
        var state: (before: State, after: State)?
        var restored: Bool
        /// With `MINIBOOK_SYSTEM_KEY_UNDO=0`: the state as the key left it, and once the session ended.
        var disconnect: (before: State, after: State)?
        /// Why it was not sent at all, as a key code without sealed input; `nil` when it was.
        var notSent: String?

        /// `nil` where it cannot be told: not sent, the setting could not be read again, or a picture
        /// that never came to rest.
        var acted: Bool? {
            guard notSent == nil else { return nil }
            if let setting { return setting.after.map { $0.differs(from: setting.before) } }
            if let state { return state.after != state.before }
            guard wasStill.before else { return nil }
            if max(change, peak) > LiveSystemKeyCheck.visibleChange { return true }
            return wasStill.after ? false : nil
        }

        /// What `acted` was read from.
        var judgedBy: String {
            if notSent != nil { "–" } else if setting != nil { "the setting" } else { state?.before.kind.description ?? "the picture" }
        }
    }

    /// What was found, saved as it goes, so that a run cut short keeps what it has.
    struct Log {
        let file: URL
        private(set) var results: [Result] = []

        init(folder: URL) throws {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            file = folder.appending(path: "results.md")
        }

        /// The one place a key's row, sent or not, goes into the table. Where the setting a key changed
        /// is not back as it was (`original`), that is the error whether or not the table is saved,
        /// and the run stops rather than take what this key left for the next one's original.
        mutating func add(_ result: Result, original: Reading? = nil) throws {
            results.append(result)
            let saved = Swift.Result { try LiveSystemKeyCheck.table(results).write(to: file, atomically: true, encoding: .utf8) }
            if let original, !result.restored { throw NotPutBack(original: original) }
            try saved.get()
        }
    }

    /// Decides when a screen has come to rest, from a few looks at it.
    struct Settling {
        /// What the screen showed before.
        let reference: Picture
        /// How long nothing may move.
        var quiet: Duration
        var limit: Duration
        /// Waits out the limit for something visible: a busy Mac's first frame after a key can come
        /// seconds late, and a slow fade pauses while there is still little to see.
        var expectsChange: Bool
        var menuBar: Bool
        private(set) var last: Picture
        /// The most any look differed from the reference.
        private(set) var peak = 0.0
        /// When the quiet began, and until when it is known to have lasted.
        private var lastMove = Duration.zero
        private var lastSeen = Duration.zero
        /// The last look that counted as a move. Later ones are compared with it, so that a fade too
        /// slow to show between two looks still adds up.
        private var moved: Picture

        init(from reference: Picture, showing: Picture? = nil, expectsChange: Bool = false, menuBar: Bool = false, quiet: Duration, limit: Duration) {
            self.reference = reference
            self.quiet = quiet
            self.limit = limit
            self.expectsChange = expectsChange
            self.menuBar = menuBar
            last = showing ?? reference
            moved = last
        }

        /// Comparing can take longer than `quiet` on a busy host. What the screen does meanwhile only
        /// shows at the next look, so an unmoved picture tells of the time it was taken, no later.
        mutating func look(at frame: DisplayFrame, clock: () -> Duration) {
            lastSeen = clock()
            last = Picture(frame)
            peak = max(peak, change(reference, last, menuBar: menuBar))
            // A blinking caret stays under 3.
            guard change(moved, last, menuBar: menuBar) > 3 else { return }
            moved = last
            lastMove = clock()
        }

        /// No frame came until `time`.
        mutating func nothingCame(until time: Duration) { lastSeen = time }

        /// When to stop if nothing more comes.
        var end: Duration { expectsChange && peak <= visibleChange ? limit : min(limit, lastMove + quiet) }

        var isStill: Bool { lastSeen - lastMove >= quiet }

        func isDone(at time: Duration) -> Bool { time >= limit || isStill && lastSeen >= end }
    }

    /// A frame with the colours of every second pixel each way, read once to be compared more than
    /// once: whole frames of a large screen take seconds in a debug build.
    struct Picture {
        var frame: DisplayFrame
        var width: Int
        var height: Int
        var colours: [UInt8] = []

        init(_ frame: DisplayFrame) {
            self.frame = frame
            width = frame.pixelSize.width / 2
            height = frame.pixelSize.height / 2
            colours.reserveCapacity(width * height * 3)
            frame.surface.withUnsafeBuffer { buffer in
                CVPixelBufferLockBaseAddress(buffer, .readOnly)
                defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
                let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
                let stride = CVPixelBufferGetBytesPerRow(buffer)
                for y in 0..<height {
                    for x in 0..<width {
                        let pixel = base + y * 2 * stride + x * 8
                        colours.append(pixel[0])
                        colours.append(pixel[1])
                        colours.append(pixel[2])
                    }
                }
            }
        }
    }

    /// What the screen did: its last picture once still (or `limit` passed), the most any on the way
    /// differed from `reference`, and whether it did come to rest. A Mac sends no frame while nothing
    /// changes, so a screen that stays still is `showing`, the picture last seen.
    static func watch(_ frames: FrameMailbox, from reference: Picture, showing: Picture? = nil, expectsChange: Bool = false, menuBar: Bool = false, quiet: Duration, limit: Duration) async -> (last: Picture, peak: Double, isStill: Bool) {
        let start = ContinuousClock.now
        var settling = Settling(from: reference, showing: showing, expectsChange: expectsChange, menuBar: menuBar, quiet: quiet, limit: limit)
        while !settling.isDone(at: ContinuousClock.now - start) {
            // At least a moment, for a frame that came while the last was compared.
            let left = max(settling.end - (ContinuousClock.now - start), .milliseconds(50))
            guard let frame = await LiveAppleScreenSharingTests.frame(from: frames, within: left) else {
                settling.nothingCame(until: ContinuousClock.now - start)
                break
            }
            settling.look(at: frame) { ContinuousClock.now - start }
            // A few looks a second are enough to catch something drawn; every frame is too slow.
            try? await Task.sleep(for: .milliseconds(150))
        }
        return (settling.last, settling.peak, settling.isStill)
    }

    /// A change above this is something drawn: Mission Control, a panel or a HUD. On a macOS 27.3
    /// VM what the keys drew measured 27 (Do Not Disturb's moon) to 170 (App Exposé), and a window
    /// becoming active, which an Escape or a closed panel causes, up to 11.
    static let visibleChange = 15.0

    static let probes: [Probe] = {
        let spotlight = [InputEvent.key(KeyEvent(key: .leftCommand, phase: .down)),
                         .key(KeyEvent(key: .space, modifiers: .leftCommand, phase: .down)),
                         .key(KeyEvent(key: .space, modifiers: .leftCommand, phase: .up)),
                         .key(KeyEvent(key: .leftCommand, phase: .up))]
        return [
            Probe(key: "Mission Control", form: .keysym(0x1008_fd02), shows: .panels),
            Probe(key: "Mission Control", form: .keyCode(160), shows: .panels),
            Probe(key: "Mission Control", form: .events("the app's Mission Control key", [.key(KeyEvent(key: .missionControl, phase: .down)), .key(KeyEvent(key: .missionControl, phase: .up))]), shows: .panels, expected: true),
            Probe(key: "App windows", form: .keysym(0x1008_fd03), shows: .panels),
            Probe(key: "Launchpad", form: .keysym(0x1008_fd00), shows: .panels),
            Probe(key: "Launchpad", form: .keyCode(131), shows: .panels),
            Probe(key: "Show Desktop", form: .keysym(0x1008_fd01), shows: .windows, undo: [], toggles: true),
            Probe(key: "Spotlight", form: .events("⌘Space", spotlight), shows: .panels, expected: true),
            Probe(key: "Spotlight", form: .keyCode(177), shows: .panels),
            Probe(key: "Dictation", form: .keyCode(176)),
            Probe(key: "Dictation", form: .events("the app's Dictation key", [.key(KeyEvent(key: .dictation, phase: .down)), .key(KeyEvent(key: .dictation, phase: .up))]), expected: true, needsKeyCodes: true),
            Probe(key: "Do Not Disturb", form: .keyCode(178), shows: .doNotDisturb, undo: [], toggles: true),
            Probe(key: "Do Not Disturb", form: .events("the app's Do Not Disturb key", [.key(KeyEvent(key: .doNotDisturb, phase: .down)), .key(KeyEvent(key: .doNotDisturb, phase: .up))]), shows: .doNotDisturb, undo: [], toggles: true, expected: true, needsKeyCodes: true),
            Probe(key: "Brightness down", form: .keysym(0x1008_ff03), watches: .brightness, undo: []),
            Probe(key: "Brightness down", form: .keyCode(145), watches: .brightness, undo: []),
            Probe(key: "Brightness down", form: .events("the app's Brightness Down key", [.key(KeyEvent(key: .brightnessDown, phase: .down)), .key(KeyEvent(key: .brightnessDown, phase: .up))]), watches: .brightness, undo: [], expected: true, needsKeyCodes: true),
            Probe(key: "Brightness up", form: .keysym(0x1008_ff02), watches: .brightness, undo: []),
            Probe(key: "Brightness up", form: .keyCode(144), watches: .brightness, undo: []),
            Probe(key: "Brightness up", form: .events("the app's Brightness Up key", [.key(KeyEvent(key: .brightnessUp, phase: .down)), .key(KeyEvent(key: .brightnessUp, phase: .up))]), watches: .brightness, undo: [], expected: true, needsKeyCodes: true),
            Probe(key: "Play/Pause", form: .keysym(0x1008_ff14), undo: []),
            Probe(key: "Next track", form: .keysym(0x1008_ff17), undo: []),
            Probe(key: "Previous track", form: .keysym(0x1008_ff16), undo: []),
            Probe(key: "Mute", form: .keysym(0x1008_ff12), watches: .volume, undo: []),
            Probe(key: "Mute", form: .keyCode(74), watches: .volume, undo: []),
            Probe(key: "Volume down", form: .keysym(0x1008_ff11), watches: .volume, undo: []),
            Probe(key: "Volume down", form: .keyCode(73), watches: .volume, undo: []),
            Probe(key: "Volume up", form: .keysym(0x1008_ff13), watches: .volume, undo: []),
            Probe(key: "Volume up", form: .keyCode(72), watches: .volume, undo: []),
            // Nothing is bound to F3 by default: what a key that does nothing measures.
            Probe(key: "F3 (control)", form: .events("F3", [.key(KeyEvent(key: .f3, phase: .down)), .key(KeyEvent(key: .f3, phase: .up))]), shows: .panels, expected: false),
            // More's actions. App Exposé and Show Desktop need a window open on the Mac.
            Probe(key: "Mission Control", form: .action(.missionControl), shows: .panels, expected: true),
            Probe(key: "App Exposé", form: .action(.appExpose), shows: .panels, expected: true),
            Probe(key: "Show Desktop", form: .action(.showDesktop), shows: .windows, undo: [], toggles: true, expected: true),
            Probe(key: "Applications", form: .action(.launchpad), shows: .panels, expected: true),
        ]
    }()

    /// How to reach the Mac: `MINIBOOK_SYSTEM_KEY_MODE`.
    enum Mode: String {
        case standard
        /// On a virtual display.
        case highPerformance = "high-performance"
        /// As a plain VNC server, which takes only the keys the app sends there.
        case vnc

        var backend: any RemoteDesktopBackend { self == .vnc ? VNCBackend() : AppleScreenSharingBackend() }

        var request: ConnectionRequest {
            switch self {
            case .standard: LiveHost.request(.require(.standard))
            case .highPerformance: LiveHost.request(.require(.highPerformance), displays: LiveHost.smallDisplay)
            case .vnc: LiveHost.request(.automatic)
            }
        }
    }

    @Test func eachSystemKey() async throws {
        let results = URL(fileURLWithPath: LiveHost.environment["MINIBOOK_SYSTEM_KEY_RESULTS"]
            ?? FileManager.default.temporaryDirectory.appending(path: "minibook-system-keys-\(UUID().uuidString)").path)
        // MINIBOOK_SYSTEM_KEYS ("1,3") checks only those rows of the table.
        let rows = try #require(Self.rows(LiveHost.environment["MINIBOOK_SYSTEM_KEYS"]), "MINIBOOK_SYSTEM_KEYS lists rows 1–\(Self.probes.count), such as 1,3")
        let mode = try #require(Mode(rawValue: LiveHost.environment["MINIBOOK_SYSTEM_KEY_MODE"] ?? "standard"), "MINIBOOK_SYSTEM_KEY_MODE is standard, high-performance or vnc")
        // MINIBOOK_SYSTEM_KEY_UNDO=0 leaves what the keys did, to set a toggle back by hand, or to see
        // what the end of the session does to it.
        let undoes = LiveHost.environment["MINIBOOK_SYSTEM_KEY_UNDO"] != "0"
        try #require(undoes || rows.count == 1, "MINIBOOK_SYSTEM_KEY_UNDO=0 takes one row in MINIBOOK_SYSTEM_KEYS: what it leaves would be the next one's start")
        var log = try Log(folder: results)

        for (index, probe) in Self.probes.enumerated() where rows.contains(index + 1) {
            // A connection made within milliseconds of the last one's end can be closed with it.
            if index + 1 != rows.min() { try await Task.sleep(for: .seconds(1)) }
            // Each key in a session of its own: in one long session what a key left open, and the
            // pictures of a busy host, run on into the next key's.
            let session = try await Self.connect(mode, retries: mode == .highPerformance && index + 1 != rows.min() ? 5 : 0)
            let core = (session as? ARDSession)?.core
            let display = try #require(session.layout.displays.first)
            let frames = session.frames(for: display.id)
            // Say why a key was not sent rather than report one that did nothing.
            func skip(_ reason: String, original: Reading? = nil, putBack: Bool = true) async throws {
                await session.disconnect()
                try log.add(Result(row: index + 1, probe: probe, restored: putBack, notSent: "not sent: \(reason)"), original: original)
            }
            if probe.needsKeyCodes, !session.info.takesMacKeyCodes {
                try await skip("no sealed input")
                continue
            }
            if case .keysym = probe.form, core == nil {
                try await skip("a raw keysym needs Apple's protocol")
                continue
            }
            if case .action = probe.form, session.capabilities.remoteActions.value == nil {
                try await skip("the session offers no actions")
                continue
            }
            func steady() async -> State? {
                guard let shows = probe.shows else { return nil }
                return await Self.steady(limit: .seconds(10), read: shows.read)
            }
            /// The Mac's state once it is no longer `state`, or as it still is after `limit`.
            func changed(from state: State?, limit: Duration) async -> State? {
                guard let state, let shows = probe.shows else { return nil }
                return await Self.poll(until: { $0 != state }, limit: limit, read: shows.read)
            }
            // A Mac discards input for a moment after a login.
            try await Task.sleep(for: .seconds(3))
            // The first frame is the whole screen; after it, frames come only with changes.
            let first = Picture(try #require(await LiveAppleScreenSharingTests.frame(from: frames, within: .seconds(10))))
            // Two readings alike: windows can still be finding their places after a login.
            let stateBefore = await steady()
            let (before, _, wasStill) = await Self.watch(frames, from: first, menuBar: probe.showsInMenuBar, quiet: .seconds(1), limit: .seconds(20))
            // Read just before the key goes, so that nothing else's change counts as the key's.
            let original = probe.watches?.read()
            var settingBefore = original
            if let watches = probe.watches {
                guard let original else {
                    try await skip("the setting cannot be read")
                    continue
                }
                // From half brightness, so that a step either way has room to show.
                if case .brightness = original {
                    settingBefore = Self.settle(.brightness(0.5), read: watches.read, write: { $0.write() })
                    if settingBefore == nil {
                        let putBack = Self.settle(original, read: watches.read, write: { $0.write() }) != nil
                        try await skip("the setting cannot be changed", original: original, putBack: putBack)
                        continue
                    }
                }
            }
            func press() async throws {
                switch probe.form {
                case .events(_, let events): for event in events { session.input.send(event) }
                case .action(let action): try await session.capabilities.remoteActions.value?.perform(action)
                case .keysym, .keyCode: core?.deliverRawInput([true, false].compactMap { Self.message(probe.form, isDown: $0, core: core) })
                }
            }
            var changeAfterDown: Double?
            var stateSeen: State?
            var peak = 0.0
            var afterDown = before
            switch probe.form {
            case .events, .action:
                try await press()
            case .keysym, .keyCode:
                core?.deliverRawInput([Self.message(probe.form, isDown: true, core: core)].compactMap { $0 })
                // Down alone first: a Mac that acts on the down and again on the up shows it here.
                stateSeen = await changed(from: stateBefore, limit: .seconds(5))
                let down = await Self.watch(frames, from: before, menuBar: probe.showsInMenuBar, quiet: .milliseconds(1500), limit: .seconds(5))
                changeAfterDown = down.peak
                peak = down.peak
                afterDown = down.last
                core?.deliverRawInput([Self.message(probe.form, isDown: false, core: core)].compactMap { $0 })
            }
            if stateSeen == nil || stateSeen == stateBefore { stateSeen = await changed(from: stateBefore, limit: .seconds(10)) }
            // Only a key the picture judges is worth the long wait for a late or slow change.
            let limit: Duration = probe.watches == nil && stateBefore == nil ? .seconds(20) : .seconds(8)
            let (after, upPeak, isStill) = await Self.watch(frames, from: before, showing: afterDown, expectsChange: true, menuBar: probe.showsInMenuBar, quiet: .milliseconds(2500), limit: limit)
            peak = max(peak, upPeak)
            let settingAfter = probe.watches?.read()
            // Once the screen is still, so that it is what the key left, not a step on the way.
            let stateAfter = stateBefore == nil ? nil : await steady()

            var result = Result(
                row: index + 1,
                probe: probe,
                change: Self.change(before, after, menuBar: probe.showsInMenuBar),
                peak: peak,
                changeAfterDown: changeAfterDown,
                wasStill: (wasStill, isStill),
                setting: settingBefore.map { ($0, settingAfter) },
                // What the key did counts even where it was undone at once, as the down's by the up.
                state: stateBefore.flatMap { before in (stateSeen == before ? stateAfter : stateSeen ?? stateAfter).map { (before, $0) } },
                restored: false
            )
            if undoes {
                for event in probe.undo {
                    session.input.send(event)
                    // Each key after the last has had time to act.
                    if case .key(let key) = event, key.phase == .up { try await Task.sleep(for: .milliseconds(700)) }
                }
                let isLeftOn = if let stateBefore, let stateAfter { stateAfter != stateBefore } else { result.change > Self.visibleChange }
                if probe.toggles, isLeftOn { try await press() }
            }
            if let watches = probe.watches, let original {
                // Only this key's change is put back, and read back to show it was.
                result.restored = Self.settle(original, read: watches.read, write: { $0.write() }) != nil
            } else if let stateBefore, let shows = probe.shows {
                result.restored = await Self.poll(until: { $0 == stateBefore }, limit: undoes ? .seconds(10) : .zero, read: shows.read) == stateBefore
            } else {
                let back = await Self.watch(frames, from: after, expectsChange: true, menuBar: probe.showsInMenuBar, quiet: .seconds(1), limit: .seconds(10)).last
                result.restored = Self.change(before, back, menuBar: probe.showsInMenuBar) <= Self.visibleChange
            }
            await session.disconnect()
            if !undoes, let stateAfter {
                _ = await changed(from: stateAfter, limit: .seconds(5))
                result.disconnect = await steady().map { (stateAfter, $0) }
            }
            try log.add(result, original: original)
            // After the Mac is put back, so a failed write leaves nothing on.
            let name = String(format: "%02d", index + 1) + "-" + probe.key.lowercased().replacing(/[^a-z0-9]+/, with: "-")
            try Self.writePNG(before.frame, to: results.appending(path: "\(name)-before.png"))
            try Self.writePNG(after.frame, to: results.appending(path: "\(name)-after.png"))
        }

        print("System keys (pictures and table in \(results.path)):\n\(Self.table(log.results))")
        // The row's keys must act, sent as the app sends them, and a key that does nothing must not.
        // Keys not sent are in the table and not judged. A key that was sent has to give an answer.
        for outcome in log.results where outcome.notSent == nil {
            guard let expected = outcome.probe.expected else { continue }
            #expect(outcome.acted == expected, "row \(outcome.row): \(outcome.probe.key), \(outcome.probe.form), judged by \(outcome.judgedBy)")
        }
        // Whether the screen was "put back" is in the table, not expected: a closing animation still on
        // its way counts as left changed. The pictures show what stayed.
    }

    /// Reads until `isDone` with the reading, or `limit` passed. Returns the last reading there was.
    static func poll(until isDone: (State) -> Bool, limit: Duration, read: () -> State?) async -> State? {
        let deadline = ContinuousClock.now + limit
        var last: State?
        while true {
            if let now = read() {
                last = now
                if isDone(now) { return now }
            }
            guard ContinuousClock.now < deadline else { return last }
            try? await Task.sleep(for: .milliseconds(300))
        }
    }

    /// The reading once two in a row are alike; `nil` when that takes longer than `limit`, or when
    /// there is no reading.
    static func steady(limit: Duration, read: () -> State?) async -> State? {
        let deadline = ContinuousClock.now + limit
        var last: State?
        var failures = 0
        while true {
            if let now = read() {
                if now == last { return now }
                last = now
            } else {
                failures += 1
                // A shell can fail once.
                if failures == 2 { return nil }
            }
            guard ContinuousClock.now < deadline else { return nil }
            try? await Task.sleep(for: .milliseconds(300))
        }
    }

    /// A Mac refuses a High Performance session for a while after the one before it ended.
    static func connect(_ mode: Mode, retries: Int) async throws -> any RemoteSession {
        for _ in 0..<retries {
            if let session = try? await mode.backend.connect(mode.request) { return session }
            try await Task.sleep(for: .seconds(10))
        }
        return try await mode.backend.connect(mode.request)
    }

    /// The rows `MINIBOOK_SYSTEM_KEYS` asks for, all of them when it is unset or empty; `nil` when it
    /// lists anything but rows of the table.
    static func rows(_ selection: String?) -> Set<Int>? {
        let all = Set(1...probes.count)
        guard let selection, !selection.trimmingCharacters(in: .whitespaces).isEmpty else { return all }
        var rows: Set<Int> = []
        for part in selection.split(separator: ",", omittingEmptySubsequences: false) {
            guard let row = Int(part.trimmingCharacters(in: .whitespaces)), all.contains(row) else { return nil }
            rows.insert(row)
        }
        return rows
    }

    // MARK: Wire

    /// A key event as Screen Sharing.app sends one: encrypted, with the key code when there is one.
    static func message(_ form: Form, isDown: Bool, core: ARDSessionCore?) -> Data? {
        let keysym: UInt32
        var keyCode: UInt16?
        switch form {
        case .keysym(let value): keysym = value
        case .keyCode(let code): keysym = 0; keyCode = code
        case .events, .action: return nil
        }
        guard let cipher = core?.inputCipher else {
            // Without encrypted input there is no key code on the wire.
            return keyCode == nil ? ClientMessage.keyEvent(keysym: keysym, isDown: isDown) : nil
        }
        let block = EncryptedInputEvent.keyBlock(keysym: keysym, isDown: isDown, elapsedMicroseconds: 0, keyCode: keyCode)
        return cipher.message(flags: keyCode == nil ? EncryptedInputEvent.plainFlags : EncryptedInputEvent.keyCodeFlags, block: block)
    }

    // MARK: The Mac

    /// The Mac's output volume, 0–100, and whether it is muted.
    struct Volume: Equatable, CustomStringConvertible {
        var level: Int
        var muted: Bool

        /// A reading as `volume()` asks for it, "50 false"; `nil` for anything else.
        init?(reading: String) {
            let parts = reading.split(separator: " ")
            guard parts.count == 2, let level = Int(parts[0]), (0...100).contains(level),
                  let muted = ["true": true, "false": false][String(parts[1])] else { return nil }
            self.level = level
            self.muted = muted
        }

        var description: String { "\(level)\(muted ? ", muted" : "")" }
    }

    /// Something a key changes that no picture of the screen shows, read over SSH.
    enum Setting {
        case volume, brightness

        /// `nil` without a shell to the Mac, or where it gives no reading.
        func read() -> Reading? {
            switch self {
            case .volume:
                shell("osascript -e 'set s to get volume settings' -e 'return (output volume of s as text) & \" \" & (output muted of s as text)'")
                    .flatMap(Volume.init(reading:)).map(Reading.volume)
            case .brightness:
                shell(Self.brightnessScript("var level = Ref(); $.DisplayServicesGetBrightness($.CGMainDisplayID(), level) == 0 ? level[0].toFixed(4) : \"\""))
                    .flatMap(Double.init).flatMap { (0...1).contains($0) ? Reading.brightness($0) : nil }
            }
        }

        /// The main display's brightness has no public command: this is what the Mac's own
        /// brightness control calls.
        static func brightnessScript(_ body: String) -> String {
            "osascript -l JavaScript -e 'ObjC.import(\"CoreGraphics\"); "
                + "$.NSBundle.bundleWithPath(\"/System/Library/PrivateFrameworks/DisplayServices.framework\").load; "
                + "ObjC.bindFunction(\"DisplayServicesGetBrightness\", [\"int\", [\"unsigned int\", \"float *\"]]); "
                + "ObjC.bindFunction(\"DisplayServicesSetBrightness\", [\"int\", [\"unsigned int\", \"float\"]]); \(body)'"
        }
    }

    enum Reading: CustomStringConvertible {
        case volume(Volume)
        /// 0–1. A press of a brightness key is a sixteenth.
        case brightness(Double)

        /// Brightness drifts a little by itself where it follows the room's light.
        func differs(from other: Reading) -> Bool {
            switch (self, other) {
            case (.volume(let a), .volume(let b)): a != b
            case (.brightness(let a), .brightness(let b)): abs(a - b) > 0.03
            default: true
            }
        }

        func write() {
            switch self {
            case .volume(let volume):
                _ = shell("osascript -e 'set volume output volume \(volume.level)' -e 'set volume output muted \(volume.muted)'")
            case .brightness(let level):
                _ = shell(Setting.brightnessScript("$.DisplayServicesSetBrightness($.CGMainDisplayID(), \(level))"))
            }
        }

        var description: String {
            switch self {
            case .volume(let volume): "\(volume)"
            case .brightness(let level): String(format: "%.4f", level)
            }
        }
    }

    /// What the Mac itself says of the things a key opens or turns on, read over SSH.
    enum State: Equatable, CustomStringConvertible {
        case windows(Windows)
        case doNotDisturb(Bool)

        /// The windows on the screen. Which of them is active, or in front, isn't in it: a window
        /// becoming active is not a key's doing.
        struct Windows: Equatable, Decodable {
            /// The layers of the windows of the Dock and, since macOS 27, WindowManager, which Mission
            /// Control and App Exposé add to.
            var dock: [Int]
            /// The same for Spotlight and the Applications panel, which have none while closed. Both are
            /// Siri's (`com.apple.campo`) since macOS 27.
            var spotlight: [Int]
            /// The apps' own windows, by number: x, y, width and height. Only for Show Desktop, which
            /// moves them; an app opening one is no other key's doing.
            var apps: [String: [Double]]?
        }

        enum Kind: CustomStringConvertible {
            /// The Dock's and Spotlight's windows, and those with the apps' own.
            case panels, windows
            case doNotDisturb

            /// `nil` without a shell to the Mac, or where it gives no reading.
            func read() -> State? {
                switch self {
                case .panels: shell(Self.windowsScript).flatMap { State(windows: $0, apps: false) }
                case .windows: shell(Self.windowsScript).flatMap { State(windows: $0, apps: true) }
                case .doNotDisturb: shell("cat \"$HOME/Library/DoNotDisturb/DB/Assertions.json\"").flatMap(State.init(assertions:))
                }
            }

            /// Only documented calls, and no titles, which would need a permission. It fails where it
            /// can't tell whose a window is, and ends itself if it hangs.
            static let windowsScript = """
            osascript -l JavaScript -e 'ObjC.import("AppKit"); ObjC.import("CoreGraphics");
            ObjC.bindFunction("alarm", ["unsigned int", ["unsigned int"]]); $.alarm(15);
            if (Number($.NSRunningApplication.runningApplicationsWithBundleIdentifier("com.apple.dock").count) === 0) throw new Error("no Dock");
            var found = {dock: [], spotlight: [], apps: {}};
            ObjC.deepUnwrap(ObjC.castRefToObject($.CGWindowListCopyWindowInfo($.kCGWindowListOptionOnScreenOnly, 0))).forEach(function (window) {
                var app = $.NSRunningApplication.runningApplicationWithProcessIdentifier(window.kCGWindowOwnerPID);
                var id = app.isNil() ? "" : ObjC.unwrap(app.bundleIdentifier), layer = window.kCGWindowLayer, bounds = window.kCGWindowBounds;
                if (id === "com.apple.dock" || id === "com.apple.WindowManager") found.dock.push(layer);
                else if (id === "com.apple.Spotlight" || id === "com.apple.apps.launcher" || id === "com.apple.campo") found.spotlight.push(layer);
                else if (layer === 0) found.apps[window.kCGWindowNumber] = [bounds.X, bounds.Y, bounds.Width, bounds.Height];
            });
            found.dock.sort(); found.spotlight.sort();
            JSON.stringify(found);'
            """

            var description: String {
                switch self {
                case .panels: "the Dock and Spotlight"
                case .windows: "the Mac's windows"
                case .doNotDisturb: "Do Not Disturb"
                }
            }
        }

        var kind: Kind {
            switch self {
            case .windows(let windows): windows.apps == nil ? .panels : .windows
            case .doNotDisturb: .doNotDisturb
            }
        }

        init?(windows reading: String, apps: Bool) {
            guard var windows = try? JSONDecoder().decode(Windows.self, from: Data(reading.utf8)), windows.apps != nil else { return nil }
            if !apps { windows.apps = nil }
            self = .windows(windows)
        }

        /// The Mac's own record of what turned a Focus on. Reading it over SSH needs full disk access
        /// for remote users; without it there is no reading.
        init?(assertions reading: String) {
            struct Store: Decodable {
                struct Item: Decodable {
                    struct Record: Decodable {}
                    var storeAssertionRecords: [Record]?
                }
                var data: [Item]
            }
            guard let store = try? JSONDecoder().decode(Store.self, from: Data(reading.utf8)), !store.data.isEmpty else { return nil }
            self = .doNotDisturb(store.data.contains { $0.storeAssertionRecords?.isEmpty == false })
        }

        var description: String {
            switch self {
            case .windows(let windows): "Dock \(windows.dock.count), Spotlight \(windows.spotlight.count)" + (windows.apps.map { ", apps \($0.count)" } ?? "")
            case .doNotDisturb(let isOn): isOn ? "on" : "off"
            }
        }
    }

    /// A setting this check changed is not back as it was.
    struct NotPutBack: Error, CustomStringConvertible {
        var original: Reading
        var description: String { "Set it back by hand: it was \(original)" }
    }

    /// Writes `wanted` until it reads back, a few times over: a shell can fail once. Returns the
    /// reading that confirmed it, `nil` if none did.
    static func settle(_ wanted: Reading, read: () -> Reading?, write: (Reading) -> Void) -> Reading? {
        for _ in 0..<3 {
            write(wanted)
            if let now = read(), !now.differs(from: wanted) { return now }
        }
        return nil
    }

    static func shell(_ command: String, through path: String? = LiveHost.environment["MINIBOOK_MAC_SHELL"], patience: TimeInterval = 20) -> String? {
        guard let path else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = [command]
        // To a file: a pipe stays open while anything the shell started has it, and holds only so much.
        let file = FileManager.default.temporaryDirectory.appending(path: "minibook-reading-\(UUID().uuidString)")
        FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600])
        defer { try? FileManager.default.removeItem(at: file) }
        process.standardOutput = FileHandle(forWritingAtPath: file.path)
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        // A shell that hangs (an SSH prompt, a host gone) gives no reading rather than stopping the run.
        let deadline = Date().addingTimeInterval(patience)
        while process.isRunning, Date() < deadline { usleep(50_000) }
        guard !process.isRunning else {
            process.terminate()
            return nil
        }
        guard process.terminationStatus == 0 else { return nil }
        return try? String(contentsOf: file, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Evidence

    /// The mean change of each colour component in the tile of a 16 × 12 grid that changed most,
    /// below the menu bar, whose clock ticks: a HUD fills a tile where it is a speck of the screen.
    /// `menuBar` looks there too.
    static func change(_ first: Picture, _ second: Picture, menuBar: Bool) -> Double {
        let width = first.width, height = first.height
        guard second.frame.pixelSize == first.frame.pixelSize else { return .infinity }
        let a = first.colours, b = second.colours
        let top = height / 25
        let tileWidth = max(1, width / 16), tileHeight = max(1, (height - top) / 12)
        var most = 0.0
        // The menu bar in smaller tiles, for a status item such as Do Not Disturb's moon, but not
        // the clock at its right end.
        let barTile = max(1, width / 32)
        for x in stride(from: 0, to: menuBar ? width * 92 / 100 - barTile : 0, by: barTile) {
            most = max(most, LiveAppleScreenSharingTests.difference(a, b, in: (x: x..<x + barTile, y: 0..<top), width: width))
        }
        for row in 0..<12 {
            for column in 0..<16 {
                let x = column * tileWidth, y = top + row * tileHeight
                let tile = (x: x..<min(width, x + tileWidth), y: y..<min(height, y + tileHeight))
                most = max(most, LiveAppleScreenSharingTests.difference(a, b, in: tile, width: width))
            }
        }
        return most
    }

    static func writePNG(_ frame: DisplayFrame, to url: URL) throws {
        try frame.surface.withUnsafeBuffer { buffer in
            let image = CIImage(cvPixelBuffer: buffer)
            try CIContext().writePNGRepresentation(of: image, to: url, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        }
    }

    static func table(_ results: [Result]) -> String {
        var lines = [
            "| # | Key | Sent as | Acts on the Mac | Judged by | Before → after | Put back | After the session | Screen change, still | Most on the way | After the down alone |",
            "|---|---|---|---|---|---|---|---|---|---|---|",
        ]
        for result in results {
            let down = result.changeAfterDown.map { String(format: "%.1f", $0) } ?? "–"
            let reading = if let setting = result.setting {
                "\(setting.before) → \(setting.after.map(String.init(describing:)) ?? "unknown")"
            } else {
                result.state.map { "\($0.before) → \($0.after)" } ?? "–"
            }
            let acted = result.notSent ?? result.acted.map { $0 ? "yes" : "no" } ?? "unknown"
            // A key not sent has nothing measured.
            let measured = result.notSent == nil
            let change = measured ? String(format: "%.1f", result.change) : "–"
            let peak = measured ? String(format: "%.1f", result.peak) : "–"
            let restored = measured ? (result.restored ? "yes" : "no") : "–"
            let end = result.disconnect.map { left, now in
                now == left ? "as the key left it" : now == result.state?.before ? "as before the key" : "\(now)"
            } ?? "–"
            lines.append("| \(result.row) | \(result.probe.key) | \(result.probe.form) | \(acted) | \(result.judgedBy) | \(reading) | \(restored) | \(end) | \(change) | \(peak) | \(down) |")
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

/// The live check's own reading of what it is given, without a Mac.
@Suite struct LiveSystemKeyCheckInputTests {
    typealias Result = LiveSystemKeyCheck.Result
    typealias State = LiveSystemKeyCheck.State

    @Test func aVolumeReadingIsALevelAndAMuteStateOrNothing() {
        let unmuted = LiveSystemKeyCheck.Volume(reading: "50 false")
        #expect(unmuted?.level == 50)
        #expect(unmuted?.muted == false)
        let muted = LiveSystemKeyCheck.Volume(reading: "0 true")
        #expect(muted?.level == 0)
        #expect(muted?.muted == true)
        #expect(LiveSystemKeyCheck.Volume(reading: "100 false")?.level == 100)
        for reading in ["", "50", "50 maybe", "loud false", "101 false", "Last login: today\n50 false"] {
            #expect(LiveSystemKeyCheck.Volume(reading: reading) == nil, "\(reading)")
        }
    }

    /// A setting counts as set only once it reads back so, whichever of the two failed before that.
    @Test func aSettingIsTriedAgainUntilItReadsBackAndIsNeverAssumed() {
        typealias Reading = LiveSystemKeyCheck.Reading
        let original = Reading.brightness(0.8)
        var level = 0.0, writes = 0, reads = 0
        let settled = LiveSystemKeyCheck.settle(original, read: {
            reads += 1
            return reads == 1 ? nil : .brightness(level)
        }, write: { _ in
            writes += 1
            if writes == 3 { level = 0.8 }
        })
        #expect(settled?.description == "0.8000")
        #expect(writes == 3)
        #expect(LiveSystemKeyCheck.settle(original, read: { .brightness(0) }, write: { _ in }) == nil, "the write never takes")
        #expect(LiveSystemKeyCheck.settle(original, read: { nil }, write: { _ in }) == nil, "it never reads back")
    }

    @Test func everyKeySentOrNotIsSavedInTheTableAsItEnds() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "minibook-key-log-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        var log = try LiveSystemKeyCheck.Log(folder: folder)
        func saved() throws -> [String] {
            try String(contentsOf: folder.appending(path: "results.md"), encoding: .utf8).split(separator: "\n").dropFirst(2).map(String.init)
        }
        let probes = LiveSystemKeyCheck.probes
        try log.add(Result(row: 3, probe: probes[2], change: 40, peak: 40, restored: true))
        #expect(try saved().count == 1)
        try log.add(Result(row: 11, probe: probes[10], restored: true, notSent: "not sent: no sealed input"))
        // A picture left changed is only recorded.
        try log.add(Result(row: 12, probe: probes[11], restored: false))
        #expect(try saved().map { String($0.prefix(5)) } == ["| 3 |", "| 11 ", "| 12 "])
        #expect(try saved()[1].contains("not sent: no sealed input"))
        #expect(log.results.map(\.row) == [3, 11, 12])
    }

    @Test func aSettingNotPutBackIsTheErrorEvenWhenTheTableCannotBeSaved() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "minibook-key-log-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        var log = try LiveSystemKeyCheck.Log(folder: folder)
        let probe = LiveSystemKeyCheck.probes[14]
        let left = Result(row: 15, probe: probe, restored: false)
        let error = #expect(throws: LiveSystemKeyCheck.NotPutBack.self) { try log.add(left, original: .brightness(0.8)) }
        #expect(error?.description == "Set it back by hand: it was 0.8000")
        #expect(try String(contentsOf: log.file, encoding: .utf8).contains("| 15 |"), "the table is saved all the same")
        try FileManager.default.removeItem(at: folder)
        #expect(throws: LiveSystemKeyCheck.NotPutBack.self) { try log.add(left, original: .brightness(0.8)) }
        #expect(throws: CocoaError.self) { try log.add(Result(row: 16, probe: probe, restored: true), original: .brightness(0.8)) }
    }

    // MARK: Judging

    private static let desktop = #"{"dock": [20], "spotlight": [], "apps": {"41": [0, 30, 800, 600], "7": [100, 90, 640, 480]}}"#

    /// A slow fade can stay under what a picture shows, and a window becoming active can pass it.
    @Test func theMacsOwnStateOutweighsThePicture() throws {
        let closed = try #require(State(windows: Self.desktop, apps: true))
        let open = try #require(State(windows: Self.desktop.replacing("[]", with: "[23]"), apps: true))
        let spotlight = LiveSystemKeyCheck.probes[7]
        var result = Result(row: 8, probe: spotlight, change: 6, peak: 9, state: (closed, open), restored: true)
        #expect(result.acted == true, "a fade too slow for the picture")
        result.state = (closed, closed)
        result.change = 40
        result.peak = 40
        #expect(result.acted == false, "another window became active")
        #expect(result.judgedBy == "the Mac's windows")
        result.state = nil
        #expect(result.acted == true, "without a reading the picture tells")
        #expect(result.judgedBy == "the picture")
    }

    @Test func theTableSaysWhatTheEndOfTheSessionDidToWhatAKeyLeft() throws {
        let closed = try #require(State(windows: Self.desktop, apps: true))
        let open = try #require(State(windows: Self.desktop.replacing("[20]", with: "[18, 20]"), apps: true))
        func row(_ after: State) -> String {
            LiveSystemKeyCheck.table([Result(row: 3, probe: LiveSystemKeyCheck.probes[2], state: (closed, open), restored: false, disconnect: (open, after))])
        }
        #expect(row(open).contains("| Dock 1, Spotlight 0, apps 2 → Dock 2, Spotlight 0, apps 2 | no | as the key left it |"))
        #expect(row(closed).contains("| no | as before the key |"))
    }

    @Test func aPictureThatNeverCameToRestTellsNothingItCannot() {
        let probe = LiveSystemKeyCheck.probes[10]
        func acted(_ change: Double, before: Bool, after: Bool) -> Bool? {
            Result(row: 11, probe: probe, change: change, peak: change, wasStill: (before, after), restored: true).acted
        }
        #expect(acted(40, before: true, after: true) == true)
        #expect(acted(40, before: true, after: false) == true)
        #expect(acted(3, before: true, after: true) == false)
        #expect(acted(3, before: true, after: false) == nil)
        #expect(acted(40, before: false, after: true) == nil, "it may not be the key's change")
    }

    @Test func theWindowsReadingChangesWithWhatAKeyOpensOrMovesOnly() throws {
        let closed = try #require(State(windows: Self.desktop, apps: true))
        #expect(State(windows: #"{"spotlight": [], "apps": {"7": [100, 90, 640, 480], "41": [0, 30, 800, 600]}, "dock": [20]}"#, apps: true) == closed, "another order")
        #expect(State(windows: Self.desktop.replacing("[20]", with: "[18, 20]"), apps: true) != closed, "Mission Control")
        #expect(State(windows: Self.desktop.replacing("[0, 30,", with: "[-795, 30,"), apps: true) != closed, "Show Desktop")
        #expect(closed.description == "Dock 1, Spotlight 0, apps 2")
        let panels = State(windows: Self.desktop, apps: false)
        #expect(State(windows: Self.desktop.replacing("[0, 30,", with: "[-795, 30,"), apps: false) == panels, "an app's window, for any other key")
        #expect(State(windows: Self.desktop.replacing("[20]", with: "[18, 20]"), apps: false) != panels)
        #expect(panels?.description == "Dock 1, Spotlight 0")
        for reading in ["", "null", "{}", "execution error"] { #expect(State(windows: reading, apps: false) == nil, "\(reading)") }
    }

    @Test func doNotDisturbIsOnWhileTheMacRecordsWhatTurnedItOn() {
        #expect(State(assertions: #"{"data": [{"storeAssertionRecords": [{"assertionUUID": "A"}], "storeInvalidationRecords": []}], "header": {"version": 1}}"#) == .doNotDisturb(true))
        #expect(State(assertions: #"{"data": [{"storeInvalidationRecords": [{"a": 1}]}]}"#) == .doNotDisturb(false))
        #expect(State(assertions: #"{"data": [{"storeAssertionRecords": []}]}"#) == .doNotDisturb(false))
        for reading in ["", "{}", #"{"data": []}"#, "Operation not permitted"] { #expect(State(assertions: reading) == nil, "\(reading)") }
    }

    @Test func theStateIsReadAgainUntilItIsWhatWasWaitedFor() async {
        var readings: [State?] = [.doNotDisturb(false), nil, .doNotDisturb(true), .doNotDisturb(false)]
        let state = await LiveSystemKeyCheck.poll(until: { $0 == .doNotDisturb(true) }, limit: .seconds(60)) { readings.removeFirst() }
        #expect(state == .doNotDisturb(true))
        #expect(readings.count == 1)
        #expect(await LiveSystemKeyCheck.poll(until: { _ in false }, limit: .zero) { .doNotDisturb(false) } == .doNotDisturb(false), "the last reading at the limit")
        #expect(await LiveSystemKeyCheck.poll(until: { _ in true }, limit: .zero) { nil } == nil)
    }

    @Test func aStateCountsOnceItReadsTheSameTwice() async {
        func steady(_ readings: [State?], limit: Duration = .seconds(60)) async -> State? {
            var left = readings
            return await LiveSystemKeyCheck.steady(limit: limit) { left.removeFirst() }
        }
        #expect(await steady([.doNotDisturb(false), .doNotDisturb(true), nil, .doNotDisturb(true)]) == .doNotDisturb(true))
        #expect(await steady([nil, nil]) == nil, "no shell to the Mac")
        #expect(await steady([.doNotDisturb(false)], limit: .zero) == nil, "never settled")
    }

    // MARK: Settling

    @Test func aSlowFadeIsWaitedForUntilItShowsAndRests() {
        var settling = LiveSystemKeyCheck.Settling(from: Self.picture(0), expectsChange: true, quiet: .seconds(2), limit: .seconds(20))
        #expect(settling.end == .seconds(20), "a first frame can be late")
        settling.look(at: Self.frame(6)) { .seconds(1) }
        #expect(settling.end == .seconds(20), "a pause with little to see is not the end")
        settling.look(at: Self.frame(40)) { .seconds(7) }
        #expect(settling.end == .seconds(9))
        settling.look(at: Self.frame(41)) { .seconds(8) }
        #expect(settling.end == .seconds(9), "a caret's blink")
        #expect(!settling.isDone(at: .seconds(8)))
        settling.nothingCame(until: .seconds(9))
        #expect(settling.isStill && settling.isDone(at: .seconds(9)))
        #expect(settling.peak == 41)
    }

    @Test func aFadeOfStepsTooSmallToCountStillAddsUp() {
        var settling = LiveSystemKeyCheck.Settling(from: Self.picture(0), quiet: .seconds(4), limit: .seconds(60))
        for level in UInt8(1)...30 { settling.look(at: Self.frame(level)) { .seconds(Int(level)) } }
        #expect(settling.end == .seconds(32), "every fourth step counts, the last at 28")
    }

    @Test func aScreenThatKeepsMovingEndsAtTheLimitAndIsNotStill() {
        var settling = LiveSystemKeyCheck.Settling(from: Self.picture(0), quiet: .seconds(2), limit: .seconds(5))
        for second in 1...4 { settling.look(at: Self.frame(second.isMultiple(of: 2) ? 0 : 8)) { .seconds(second) } }
        #expect(settling.end == .seconds(5))
        #expect(settling.isDone(at: .seconds(5)) && !settling.isStill)
    }

    /// On a busy host one look can take longer than the quiet it waits for.
    @Test func timeSpentComparingIsNotQuiet() {
        var settling = LiveSystemKeyCheck.Settling(from: Self.picture(0), expectsChange: false, quiet: .seconds(1), limit: .seconds(20))
        func look(_ level: UInt8, from start: Int, to end: Int) {
            var times = [Duration.seconds(start), .seconds(end)]
            settling.look(at: Self.frame(level)) { times.removeFirst() }
        }
        look(40, from: 0, to: 3)
        #expect(settling.end == .seconds(4), "a move")
        look(40, from: 3, to: 6)
        #expect(!settling.isDone(at: .seconds(6)), "unmoved at 3, but nobody has looked since")
        look(41, from: 6, to: 9)
        #expect(settling.isStill && settling.isDone(at: .seconds(9)), "still unmoved at 6, a caret or not")
    }

    @Test func aCaretThatNeverStopsBlinkingIsNoMovement() async {
        let frames = FrameMailbox()
        let caret = Task {
            var isOn = false
            while (try? await Task.sleep(for: .milliseconds(20))) != nil {
                isOn.toggle()
                frames.publish(Self.frame(isOn ? 42 : 40))
            }
        }
        let seen = await LiveSystemKeyCheck.watch(frames, from: Self.picture(40), quiet: .milliseconds(500), limit: .seconds(600))
        caret.cancel()
        #expect(seen.isStill)
    }

    @Test func watchingEndsOnceWhatTheKeyDrewIsStill() async {
        let frames = FrameMailbox()
        frames.publish(Self.frame(40))
        let seen = await LiveSystemKeyCheck.watch(frames, from: Self.picture(0), expectsChange: true, quiet: .milliseconds(200), limit: .seconds(600))
        #expect(seen.peak == 40)
        #expect(seen.isStill)
        #expect(LiveSystemKeyCheck.change(Self.picture(40), seen.last, menuBar: true) == 0)
    }

    @Test func aLongAnswerFromTheMacIsReadWholeAndAHungOneGivenUp() throws {
        let shell = FileManager.default.temporaryDirectory.appending(path: "minibook-shell-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: shell) }
        try "#!/bin/sh\nexec sh -c \"$1\"\n".write(to: shell, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: shell.path)
        #expect(LiveSystemKeyCheck.shell("head -c 300000 /dev/zero | tr '\\0' x", through: shell.path)?.count == 300_000)
        #expect(LiveSystemKeyCheck.shell("echo no; exit 1", through: shell.path) == nil)
        #expect(LiveSystemKeyCheck.shell("exec sleep 30", through: shell.path, patience: 0.2) == nil)
        let start = ContinuousClock.now
        #expect(LiveSystemKeyCheck.shell("sleep 30; true", through: shell.path, patience: 0.2) == nil)
        #expect(ContinuousClock.now - start < .seconds(25), "what it started is not waited for")
        #expect(LiveSystemKeyCheck.shell("echo", through: nil) == nil)
    }

    private static func picture(_ level: UInt8) -> LiveSystemKeyCheck.Picture { .init(frame(level)) }

    private static func frame(_ level: UInt8) -> DisplayFrame {
        var buffer: CVPixelBuffer!
        CVPixelBufferCreate(nil, 64, 50, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        CVPixelBufferLockBaseAddress(buffer, [])
        memset(CVPixelBufferGetBaseAddress(buffer)!, Int32(level), CVPixelBufferGetDataSize(buffer))
        CVPixelBufferUnlockBaseAddress(buffer, [])
        let size = PixelSize(width: 64, height: 50)
        return DisplayFrame(display: DisplayID(1), surface: .adopting(buffer), pixelSize: size, damage: .full(size), layoutGeneration: 0)
    }

    @Test func theRowListNamesRowsOfTheTableOrIsRefused() {
        let all = Set(1...LiveSystemKeyCheck.probes.count)
        #expect(LiveSystemKeyCheck.rows(nil) == all)
        #expect(LiveSystemKeyCheck.rows(" ") == all)
        #expect(LiveSystemKeyCheck.rows("1, 3") == [1, 3])
        for selection in ["0", "\(all.count + 1)", "1,,3", "one", "1;3"] {
            #expect(LiveSystemKeyCheck.rows(selection) == nil, "\(selection)")
        }
    }

    @Test func aKeyNotSentIsInTheTableWithItsReasonAndNothingMeasured() {
        #expect(LiveSystemKeyCheck.Reading.brightness(0.4375).differs(from: .brightness(0.5)), "one step")
        #expect(!LiveSystemKeyCheck.Reading.brightness(0.49).differs(from: .brightness(0.5)), "drift")
        let probe = LiveSystemKeyCheck.probes[10]
        #expect(probe.needsKeyCodes, "the app's Dictation key")
        let result = Result(row: 11, probe: probe, restored: true, notSent: "not sent: no sealed input")
        #expect(result.acted == nil)
        let row = LiveSystemKeyCheck.table([result]).split(separator: "\n").last.map(String.init)
        #expect(row == "| 11 | Dictation | the app's Dictation key | not sent: no sealed input | – | – | – | – | – | – | – |")
    }
}
