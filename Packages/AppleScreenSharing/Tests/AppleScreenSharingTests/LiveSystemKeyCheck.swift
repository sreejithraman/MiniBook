// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

@testable import AppleScreenSharing
import ARDProtocol
import CoreImage
import CoreVideo
import Foundation
import RemoteDesktopCore
import Testing

/// Which of a MacBook's top-row keys a Mac acts on when they come through Screen Sharing, and in
/// which form: Apple's own keysyms, X11's media keysyms, a Mac keyboard's key codes, or a shortcut.
/// The More menu's actions, performed as the app performs them, come last.
///
/// It changes the test Mac's screen, volume and brightness for a moment, so it runs only when asked:
///
///     MINIBOOK_SYSTEM_KEY_CHECK=1 Scripts/with-test-host.sh Scripts/test.sh --live --filter LiveSystemKeyCheck
///
/// Each key is sent on its own, from a still screen, and the screen is put back before the next.
/// A key "acts" when the picture changes, or for the volume and brightness keys when that setting
/// does (read over SSH, then restored and read back; without a reading, as where a Mac reports no
/// display brightness, they are not sent). A picture never shows the backlight.
/// Pictures before and after, and a table, go to `MINIBOOK_SYSTEM_KEY_RESULTS` (a temporary folder
/// if unset). They show the Mac's screen: keep them private.
@Suite(.serialized, .timeLimit(.minutes(30)), .enabled(if: LiveHost.isConfigured && LiveHost.environment["MINIBOOK_SYSTEM_KEY_CHECK"] == "1"))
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
        /// Volume and brightness keys are judged by the setting, the others by the picture.
        var watches: Setting?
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

        init(key: String, form: Form, watches: Setting? = nil, undo: [InputEvent] = Self.escape, toggles: Bool = false, expected: Bool? = nil, needsKeyCodes: Bool = false) {
            self.key = key
            self.form = form
            self.watches = watches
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
        var change: Double
        /// The most it changed on the way: an effect undone at once shows only here.
        var peak: Double
        /// For a press sent as a separate down and up: the most it changed after the down alone.
        var changeAfterDown: Double?
        /// For a volume or brightness key: the setting before and after, `nil` after where it could
        /// not be read.
        var setting: (before: Reading, after: Reading?)?
        var restored: Bool
        /// Why it was not sent at all, as a key code without sealed input; `nil` when it was.
        var notSent: String?

        /// `nil` where it cannot be told: not sent, or the setting could not be read again.
        var acted: Bool? {
            guard notSent == nil else { return nil }
            if let setting { return setting.after.map { $0.differs(from: setting.before) } }
            return max(change, peak) > LiveSystemKeyCheck.visibleChange
        }
    }

    /// What the screen did after a key: its last frame once still for `quiet` (or `limit` passed),
    /// and the most any frame on the way differed from `reference`. A Mac sends no frame while
    /// nothing changes, so a screen that stays still is `showing`, the frame last seen. After a
    /// key, `expectsChange` waits out the limit for the first frame: a busy Mac's can come seconds
    /// late, and would pass for a key that did nothing.
    static func watch(_ frames: FrameMailbox, from reference: DisplayFrame, showing: DisplayFrame? = nil, expectsChange: Bool = false, menuBar: Bool = false, quiet: Duration, limit: Duration) async -> (last: DisplayFrame, peak: Double) {
        let deadline = ContinuousClock.now + limit
        var last = showing ?? reference, peak = 0.0
        var wait = expectsChange ? limit : quiet
        var measured = ContinuousClock.now - .seconds(1)
        while ContinuousClock.now < deadline {
            guard let next = await LiveAppleScreenSharingTests.frame(from: frames, within: wait) else { break }
            last = next
            wait = quiet
            // A few looks a second are enough to catch something drawn; every frame is too slow.
            if ContinuousClock.now - measured >= .milliseconds(150) {
                peak = max(peak, change(reference, next, menuBar: menuBar))
                measured = .now
            }
        }
        return (last, max(peak, change(reference, last, menuBar: menuBar)))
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
            Probe(key: "Mission Control", form: .keysym(0x1008_fd02)),
            Probe(key: "Mission Control", form: .keyCode(160)),
            Probe(key: "Mission Control", form: .events("the app's Mission Control key", [.key(KeyEvent(key: .missionControl, phase: .down)), .key(KeyEvent(key: .missionControl, phase: .up))]), expected: true),
            Probe(key: "App windows", form: .keysym(0x1008_fd03)),
            Probe(key: "Launchpad", form: .keysym(0x1008_fd00)),
            Probe(key: "Launchpad", form: .keyCode(131)),
            Probe(key: "Show Desktop", form: .keysym(0x1008_fd01), undo: [], toggles: true),
            Probe(key: "Spotlight", form: .events("⌘Space", spotlight), expected: true),
            Probe(key: "Spotlight", form: .keyCode(177)),
            Probe(key: "Dictation", form: .keyCode(176)),
            Probe(key: "Dictation", form: .events("the app's Dictation key", [.key(KeyEvent(key: .dictation, phase: .down)), .key(KeyEvent(key: .dictation, phase: .up))]), expected: true, needsKeyCodes: true),
            Probe(key: "Do Not Disturb", form: .keyCode(178), undo: [], toggles: true),
            Probe(key: "Do Not Disturb", form: .events("the app's Do Not Disturb key", [.key(KeyEvent(key: .doNotDisturb, phase: .down)), .key(KeyEvent(key: .doNotDisturb, phase: .up))]), undo: [], toggles: true, expected: true, needsKeyCodes: true),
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
            Probe(key: "F3 (control)", form: .events("F3", [.key(KeyEvent(key: .f3, phase: .down)), .key(KeyEvent(key: .f3, phase: .up))]), expected: false),
            // More's actions. App Exposé and Show Desktop need a window open on the Mac.
            Probe(key: "Mission Control", form: .action(.missionControl), expected: true),
            Probe(key: "App Exposé", form: .action(.appExpose), expected: true),
            Probe(key: "Show Desktop", form: .action(.showDesktop), undo: [], toggles: true, expected: true),
        ]
    }()

    @Test func eachSystemKey() async throws {
        let results = URL(fileURLWithPath: LiveHost.environment["MINIBOOK_SYSTEM_KEY_RESULTS"]
            ?? FileManager.default.temporaryDirectory.appending(path: "minibook-system-keys-\(UUID().uuidString)").path)
        // MINIBOOK_SYSTEM_KEYS ("1,3") checks only those rows of the table.
        let rows = try #require(Self.rows(LiveHost.environment["MINIBOOK_SYSTEM_KEYS"]), "MINIBOOK_SYSTEM_KEYS lists rows 1–\(Self.probes.count), such as 1,3")
        // MINIBOOK_SYSTEM_KEY_MODE=high-performance checks them on a virtual display instead.
        let isHighPerformance = LiveHost.environment["MINIBOOK_SYSTEM_KEY_MODE"] == "high-performance"
        let request = isHighPerformance
            ? LiveHost.request(.require(.highPerformance), displays: LiveHost.smallDisplay)
            : LiveHost.request(.require(.standard))
        try FileManager.default.createDirectory(at: results, withIntermediateDirectories: true)

        var outcomes: [Result] = []
        for (index, probe) in Self.probes.enumerated() where rows.contains(index + 1) {
            // Each key in a session of its own: in one long session what a key left open, and the
            // pictures of a busy host, run on into the next key's.
            let session = try await Self.connect(request, retries: isHighPerformance && index + 1 != rows.min() ? 5 : 0)
            let core = try #require((session as? ARDSession)?.core)
            let display = try #require(session.layout.displays.first)
            let frames = session.frames(for: display.id)
            let save = { try Self.table(outcomes).write(to: results.appending(path: "results.md"), atomically: true, encoding: .utf8) }
            // Say why a key was not sent rather than report one that did nothing.
            func skip(_ reason: String, original: Reading? = nil, putBack: Bool = true) async throws {
                await session.disconnect()
                outcomes.append(Result(row: index + 1, probe: probe, change: 0, peak: 0, restored: putBack, notSent: "not sent: \(reason)"))
                try Self.finish(putBack: putBack, original: original, save: save)
            }
            if probe.needsKeyCodes, !session.info.takesMacKeyCodes {
                try await skip("no sealed input")
                continue
            }
            // A Mac discards input for a moment after a login.
            try await Task.sleep(for: .seconds(3))
            // The first frame is the whole screen; after it, frames come only with changes.
            let first = try #require(await LiveAppleScreenSharingTests.frame(from: frames, within: .seconds(10)))
            let before = await Self.watch(frames, from: first, quiet: .seconds(1), limit: .seconds(10)).last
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
            var changeAfterDown: Double?
            var peak = 0.0
            var afterDown = before
            switch probe.form {
            case .events(_, let events):
                for event in events { session.input.send(event) }
            case .action(let action):
                try await #require(session.capabilities.remoteActions.value).perform(action)
            case .keysym, .keyCode:
                core.deliverRawInput([Self.message(probe.form, isDown: true, core: core)].compactMap { $0 })
                // Down alone first: a Mac that acts on the down and again on the up shows it here.
                let down = await Self.watch(frames, from: before, menuBar: probe.showsInMenuBar, quiet: .milliseconds(1500), limit: .seconds(5))
                changeAfterDown = down.peak
                peak = down.peak
                afterDown = down.last
                core.deliverRawInput([Self.message(probe.form, isDown: false, core: core)].compactMap { $0 })
            }
            let (after, upPeak) = await Self.watch(frames, from: before, showing: afterDown, expectsChange: true, menuBar: probe.showsInMenuBar, quiet: .milliseconds(2500), limit: .seconds(8))
            peak = max(peak, upPeak)
            let settingAfter = probe.watches?.read()

            // MINIBOOK_SYSTEM_KEY_UNDO=0 leaves what the keys did, to set a toggle back by hand.
            let undoes = LiveHost.environment["MINIBOOK_SYSTEM_KEY_UNDO"] != "0"
            if undoes {
                for event in probe.undo {
                    session.input.send(event)
                    // Each key after the last has had time to act.
                    if case .key(let key) = event, key.phase == .up { try await Task.sleep(for: .milliseconds(700)) }
                }
            }
            if undoes, probe.toggles, Self.change(before, after, menuBar: probe.showsInMenuBar) > Self.visibleChange {
                if case .events(_, let events) = probe.form {
                    for event in events { session.input.send(event) }
                } else if case .action(let action) = probe.form {
                    try await session.capabilities.remoteActions.value?.perform(action)
                } else {
                    core.deliverRawInput([Self.message(probe.form, isDown: true, core: core), Self.message(probe.form, isDown: false, core: core)].compactMap { $0 })
                }
            }
            var restored: Bool
            if let watches = probe.watches, let original {
                // Only this key's change is put back, and read back to show it was.
                restored = Self.settle(original, read: watches.read, write: { $0.write() }) != nil
            } else {
                let back = await Self.watch(frames, from: after, expectsChange: true, quiet: .seconds(1), limit: .seconds(10)).last
                restored = Self.change(before, back, menuBar: probe.showsInMenuBar) <= Self.visibleChange
            }
            await session.disconnect()
            outcomes.append(Result(
                row: index + 1,
                probe: probe,
                change: Self.change(before, after, menuBar: probe.showsInMenuBar),
                peak: peak,
                changeAfterDown: changeAfterDown,
                setting: settingBefore.map { ($0, settingAfter) },
                restored: restored
            ))
            try Self.finish(putBack: restored, original: original, save: save)
            // After the Mac is put back, so a failed write leaves nothing on.
            let name = String(format: "%02d", index + 1) + "-" + probe.key.lowercased().replacing(/[^a-z0-9]+/, with: "-")
            try Self.writePNG(before, to: results.appending(path: "\(name)-before.png"))
            try Self.writePNG(after, to: results.appending(path: "\(name)-after.png"))
        }

        print("System keys (pictures and table in \(results.path)):\n\(Self.table(outcomes))")
        // The row's keys must act, sent as the app sends them, and a key that does nothing must not.
        // Keys not sent, or whose effect could not be read, are in the table and not judged.
        for outcome in outcomes {
            guard let expected = outcome.probe.expected, let acted = outcome.acted else { continue }
            #expect(acted == expected, "row \(outcome.row): \(outcome.probe.key), \(outcome.probe.form)")
        }
        // For a picture, "put back" is in the table, not expected: a window that becomes active, or a
        // closing animation still on its way, counts as left changed. The pictures show what stayed.
    }

    /// A Mac refuses a High Performance session for a while after the one before it ended.
    static func connect(_ request: ConnectionRequest, retries: Int) async throws -> any RemoteSession {
        for _ in 0..<retries {
            if let session = try? await AppleScreenSharingBackend().connect(request) { return session }
            try await Task.sleep(for: .seconds(10))
        }
        return try await AppleScreenSharingBackend().connect(request)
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
    static func message(_ form: Form, isDown: Bool, core: ARDSessionCore) -> Data? {
        let keysym: UInt32
        var keyCode: UInt16?
        switch form {
        case .keysym(let value): keysym = value
        case .keyCode(let code): keysym = 0; keyCode = code
        case .events, .action: return nil
        }
        guard let cipher = core.inputCipher else {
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

    /// A setting this check changed is not back as it was.
    struct NotPutBack: Error, CustomStringConvertible {
        var original: Reading
        var description: String { "Set it back by hand: it was \(original)" }
    }

    /// Ends one key: saves the table, as it goes so that a run cut short keeps what it found. Where a
    /// setting is not back, that is the error whether or not the table is saved, and the run stops
    /// rather than take what this key left for the next one's original.
    static func finish(putBack: Bool, original: Reading?, save: () throws -> Void) throws {
        if let original, !putBack {
            try? save()
            throw NotPutBack(original: original)
        }
        try save()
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

    private static func shell(_ command: String) -> String? {
        guard let path = LiveHost.environment["MINIBOOK_MAC_SHELL"] else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = [command]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        // A shell that hangs (an SSH prompt, a host gone) gives no reading rather than stopping the run.
        let deadline = Date().addingTimeInterval(20)
        while process.isRunning, Date() < deadline { usleep(100_000) }
        guard !process.isRunning else {
            process.terminate()
            return nil
        }
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return process.terminationStatus == 0 ? text : nil
    }

    // MARK: Evidence

    /// The mean change of each colour component in the tile of a 16 × 12 grid that changed most,
    /// below the menu bar, whose clock ticks: a HUD fills a tile where it is a speck of the screen.
    /// `menuBar` looks there too.
    static func change(_ first: DisplayFrame, _ second: DisplayFrame, menuBar: Bool) -> Double {
        let width = first.pixelSize.width, height = first.pixelSize.height
        guard second.pixelSize == first.pixelSize else { return .infinity }
        let a = LiveAppleScreenSharingTests.colours(of: first), b = LiveAppleScreenSharingTests.colours(of: second)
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
            "| # | Key | Sent as | Acts on the Mac | Screen change, still | Most on the way | After the down alone | Setting before → after | Put back |",
            "|---|---|---|---|---|---|---|---|---|",
        ]
        for result in results {
            let down = result.changeAfterDown.map { String(format: "%.1f", $0) } ?? "–"
            let setting = result.setting.map { "\($0.before) → \($0.after.map(String.init(describing:)) ?? "unknown")" } ?? "–"
            let acted = result.notSent ?? result.acted.map { $0 ? "yes" : "no" } ?? "unknown"
            // A key not sent has nothing measured.
            let measured = result.notSent == nil
            let change = measured ? String(format: "%.1f", result.change) : "–"
            let peak = measured ? String(format: "%.1f", result.peak) : "–"
            let restored = measured ? (result.restored ? "yes" : "no") : "–"
            lines.append("| \(result.row) | \(result.probe.key) | \(result.probe.form) | \(acted) | \(change) | \(peak) | \(down) | \(setting) | \(restored) |")
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

/// The live check's own reading of what it is given, without a Mac.
@Suite struct LiveSystemKeyCheckInputTests {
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

    @Test func aSettingNotPutBackIsTheErrorEvenWhenTheTableCannotBeSaved() throws {
        struct DiskFull: Error {}
        var saves = 0
        let error = #expect(throws: LiveSystemKeyCheck.NotPutBack.self) {
            try LiveSystemKeyCheck.finish(putBack: false, original: .brightness(0.8)) { saves += 1; throw DiskFull() }
        }
        #expect(error?.description == "Set it back by hand: it was 0.8000")
        #expect(saves == 1, "the table is still tried")
        #expect(throws: DiskFull.self) {
            try LiveSystemKeyCheck.finish(putBack: true, original: .brightness(0.8)) { throw DiskFull() }
        }
        // A picture left changed is only recorded.
        try LiveSystemKeyCheck.finish(putBack: false, original: nil) { saves += 1 }
        #expect(saves == 2)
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
        let result = LiveSystemKeyCheck.Result(row: 11, probe: probe, change: 0, peak: 0, restored: true, notSent: "not sent: no sealed input")
        #expect(result.acted == nil)
        let row = LiveSystemKeyCheck.table([result]).split(separator: "\n").last.map(String.init)
        #expect(row == "| 11 | Dictation | the app's Dictation key | not sent: no sealed input | – | – | – | – | – |")
    }
}
