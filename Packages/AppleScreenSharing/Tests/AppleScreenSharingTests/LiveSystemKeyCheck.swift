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
///
/// It changes the test Mac's screen and its volume for a moment, so it runs only when asked:
///
///     MINIBOOK_SYSTEM_KEY_CHECK=1 Scripts/with-test-host.sh Scripts/test.sh --live --filter LiveSystemKeyCheck
///
/// Each key is sent on its own, from a still screen, and the screen is put back before the next.
/// A key "acts" when the picture changes, or for the volume keys when the Mac's volume does
/// (read over SSH, then restored). Pictures before and after, and a table, go to
/// `MINIBOOK_SYSTEM_KEY_RESULTS` (a temporary folder if unset). They show the Mac's screen: keep
/// them private.
@Suite(.serialized, .enabled(if: LiveHost.isConfigured && LiveHost.environment["MINIBOOK_SYSTEM_KEY_CHECK"] == "1"))
struct LiveSystemKeyCheck {
    /// How one key goes on the wire.
    enum Form: CustomStringConvertible {
        /// A keysym, mapped by the Mac (Apple's `0x1008FDxx` or X11's `0x1008FFxx`).
        case keysym(UInt32)
        /// A Mac keyboard's virtual key code, which the Mac posts as it is (flags `03`).
        case keyCode(UInt16)
        /// Events as the app sends them, named.
        case events(String, [InputEvent])

        var description: String {
            switch self {
            case .keysym(let keysym): String(format: "keysym 0x%08X", keysym)
            case .keyCode(let code): "key code \(code)"
            case .events(let name, _): name
            }
        }
    }

    struct Probe {
        var key: String
        var form: Form
        /// Volume keys are judged by the volume, the others by the picture.
        var watchesVolume = false
        /// Sent after the key to close what it opened, before the screen is checked again.
        var undo: [InputEvent] = Self.escape
        /// Pressed again, when it acted, to turn back what it turned on (Show Desktop, Do Not Disturb).
        var toggles = false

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
        var volume: (before: String, after: String)?
        var restored: Bool
        /// `false`: not sent at all, as a key code without sealed input.
        var sent = true

        var acted: Bool {
            if let volume { return volume.before != volume.after }
            return max(change, peak) > LiveSystemKeyCheck.visibleChange
        }
    }

    /// What the screen did after a key: its last frame once still for `quiet` (or `limit` passed),
    /// and the most any frame on the way differed from `reference`. A Mac sends no frame while
    /// nothing changes, so a screen that stays still is `showing`, the frame last seen.
    static func watch(_ frames: FrameMailbox, from reference: DisplayFrame, showing: DisplayFrame? = nil, quiet: Duration, limit: Duration) async -> (last: DisplayFrame, peak: Double) {
        let deadline = ContinuousClock.now + limit
        var last = showing ?? reference, peak = 0.0
        var measured = ContinuousClock.now - .seconds(1)
        while ContinuousClock.now < deadline {
            guard let next = await LiveAppleScreenSharingTests.frame(from: frames, within: quiet) else { break }
            last = next
            // A few looks a second are enough to catch something drawn; every frame is too slow.
            if ContinuousClock.now - measured >= .milliseconds(150) {
                peak = max(peak, change(reference, next))
                measured = .now
            }
        }
        return (last, max(peak, change(reference, last)))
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
            Probe(key: "Mission Control", form: .events("the app's Mission Control key", [.key(KeyEvent(key: .missionControl, phase: .down)), .key(KeyEvent(key: .missionControl, phase: .up))])),
            Probe(key: "App windows", form: .keysym(0x1008_fd03)),
            Probe(key: "Launchpad", form: .keysym(0x1008_fd00)),
            Probe(key: "Launchpad", form: .keyCode(131)),
            Probe(key: "Show Desktop", form: .keysym(0x1008_fd01), undo: [], toggles: true),
            Probe(key: "Spotlight", form: .events("⌘Space", spotlight)),
            Probe(key: "Spotlight", form: .keyCode(177)),
            Probe(key: "Dictation", form: .keyCode(176)),
            Probe(key: "Dictation", form: .events("the app's Dictation key", [.key(KeyEvent(key: .dictation, phase: .down)), .key(KeyEvent(key: .dictation, phase: .up))])),
            Probe(key: "Do Not Disturb", form: .keyCode(178), undo: [], toggles: true),
            Probe(key: "Do Not Disturb", form: .events("the app's Do Not Disturb key", [.key(KeyEvent(key: .doNotDisturb, phase: .down)), .key(KeyEvent(key: .doNotDisturb, phase: .up))]), undo: [], toggles: true),
            Probe(key: "Brightness down", form: .keysym(0x1008_ff03), undo: []),
            Probe(key: "Brightness down", form: .keyCode(145), undo: []),
            Probe(key: "Brightness up", form: .keysym(0x1008_ff02), undo: []),
            Probe(key: "Brightness up", form: .keyCode(144), undo: []),
            Probe(key: "Play/Pause", form: .keysym(0x1008_ff14), undo: []),
            Probe(key: "Next track", form: .keysym(0x1008_ff17), undo: []),
            Probe(key: "Previous track", form: .keysym(0x1008_ff16), undo: []),
            Probe(key: "Mute", form: .keysym(0x1008_ff12), watchesVolume: true, undo: []),
            Probe(key: "Mute", form: .keyCode(74), watchesVolume: true, undo: []),
            Probe(key: "Volume down", form: .keysym(0x1008_ff11), watchesVolume: true, undo: []),
            Probe(key: "Volume down", form: .keyCode(73), watchesVolume: true, undo: []),
            Probe(key: "Volume up", form: .keysym(0x1008_ff13), watchesVolume: true, undo: []),
            Probe(key: "Volume up", form: .keyCode(72), watchesVolume: true, undo: []),
            // Nothing is bound to F3 by default: what a key that does nothing measures.
            Probe(key: "F3 (control)", form: .events("F3", [.key(KeyEvent(key: .f3, phase: .down)), .key(KeyEvent(key: .f3, phase: .up))])),
        ]
    }()

    @Test func eachSystemKey() async throws {
        let results = URL(fileURLWithPath: LiveHost.environment["MINIBOOK_SYSTEM_KEY_RESULTS"]
            ?? FileManager.default.temporaryDirectory.appending(path: "minibook-system-keys-\(UUID().uuidString)").path)
        try FileManager.default.createDirectory(at: results, withIntermediateDirectories: true)
        let volume = Self.volume()

        var outcomes: [Result] = []
        // MINIBOOK_SYSTEM_KEYS ("1,3") checks only those rows of the table.
        let only = Set((LiveHost.environment["MINIBOOK_SYSTEM_KEYS"] ?? "").split(separator: ",").compactMap { Int($0) })
        for (index, probe) in Self.probes.enumerated() where only.isEmpty || only.contains(index + 1) {
            // Each key in a session of its own: in one long session what a key left open, and the
            // pictures of a busy host, run on into the next key's.
            let session = try await AppleScreenSharingBackend().connect(LiveHost.request(.require(.standard)))
            let core = try #require((session as? ARDSession)?.core)
            let display = try #require(session.layout.displays.first)
            let frames = session.frames(for: display.id)
            if case .keyCode = probe.form, core.inputCipher == nil {
                // Only sealed input carries a key code: say so rather than report a key that did nothing.
                await session.disconnect()
                outcomes.append(Result(row: index + 1, probe: probe, change: 0, peak: 0, restored: true, sent: false))
                continue
            }
            // A Mac discards input for a moment after a login.
            try await Task.sleep(for: .seconds(3))
            // The first frame is the whole screen; after it, frames come only with changes.
            let first = try #require(await LiveAppleScreenSharingTests.frame(from: frames, within: .seconds(10)))
            let before = await Self.watch(frames, from: first, quiet: .seconds(1), limit: .seconds(10)).last
            let volumeBefore = probe.watchesVolume ? Self.volume() : nil
            var changeAfterDown: Double?
            var peak = 0.0
            var afterDown = before
            switch probe.form {
            case .events(_, let events):
                for event in events { session.input.send(event) }
            case .keysym, .keyCode:
                core.deliverRawInput([Self.message(probe.form, isDown: true, core: core)].compactMap { $0 })
                // Down alone first: a Mac that acts on the down and again on the up shows it here.
                let down = await Self.watch(frames, from: before, quiet: .milliseconds(1500), limit: .seconds(5))
                changeAfterDown = down.peak
                peak = down.peak
                afterDown = down.last
                core.deliverRawInput([Self.message(probe.form, isDown: false, core: core)].compactMap { $0 })
            }
            let (after, upPeak) = await Self.watch(frames, from: before, showing: afterDown, quiet: .milliseconds(2500), limit: .seconds(8))
            peak = max(peak, upPeak)
            let volumeAfter = probe.watchesVolume ? Self.volume() : nil
            let name = String(format: "%02d", index + 1) + "-" + probe.key.lowercased().replacing(/[^a-z0-9]+/, with: "-")
            try Self.writePNG(before, to: results.appending(path: "\(name)-before.png"))
            try Self.writePNG(after, to: results.appending(path: "\(name)-after.png"))

            // MINIBOOK_SYSTEM_KEY_UNDO=0 leaves what the keys did, to set a toggle back by hand.
            let undoes = LiveHost.environment["MINIBOOK_SYSTEM_KEY_UNDO"] != "0"
            if undoes {
                for event in probe.undo {
                    session.input.send(event)
                    // Each key after the last has had time to act.
                    if case .key(let key) = event, key.phase == .up { try await Task.sleep(for: .milliseconds(700)) }
                }
            }
            if undoes, probe.toggles, Self.change(before, after) > Self.visibleChange {
                if case .events(_, let events) = probe.form {
                    for event in events { session.input.send(event) }
                } else {
                    core.deliverRawInput([Self.message(probe.form, isDown: true, core: core), Self.message(probe.form, isDown: false, core: core)].compactMap { $0 })
                }
            }
            if probe.watchesVolume, let volume { Self.setVolume(volume) }
            let back = await Self.watch(frames, from: after, quiet: .seconds(1), limit: .seconds(10)).last
            await session.disconnect()
            outcomes.append(Result(
                row: index + 1,
                probe: probe,
                change: Self.change(before, after),
                peak: peak,
                changeAfterDown: changeAfterDown,
                volume: volumeBefore.map { ($0, volumeAfter ?? "?") },
                restored: Self.change(before, back) <= Self.visibleChange
            ))
            // Written as it goes, so a run cut short keeps what it found.
            try Self.table(outcomes).write(to: results.appending(path: "results.md"), atomically: true, encoding: .utf8)
        }
        if let volume { Self.setVolume(volume) }

        let table = Self.table(outcomes)
        try table.write(to: results.appending(path: "results.md"), atomically: true, encoding: .utf8)
        print("System keys (pictures and table in \(results.path)):\n\(table)")
        // The row's keys must act, sent as the app sends them.
        #expect(outcomes.first { $0.probe.form.description == "the app's Mission Control key" }?.acted != false)
        #expect(outcomes.first { $0.probe.form.description == "⌘Space" }?.acted != false)
        #expect(outcomes.first { $0.probe.form.description == "the app's Do Not Disturb key" }?.acted != false)
        #expect(outcomes.first { $0.probe.form.description == "the app's Dictation key" }?.acted != false)
        #expect(outcomes.first { $0.probe.key == "F3 (control)" }?.acted != true, "a key that does nothing changes nothing")
        // "Put back" is in the table, not expected: a window that becomes active, or the pointer
        // over a menu bar item, counts as left changed. The pictures show what stayed.
    }

    // MARK: Wire

    /// A key event as Screen Sharing.app sends one: encrypted, with the key code when there is one.
    static func message(_ form: Form, isDown: Bool, core: ARDSessionCore) -> Data? {
        let keysym: UInt32
        var keyCode: UInt16?
        switch form {
        case .keysym(let value): keysym = value
        case .keyCode(let code): keysym = 0; keyCode = code
        case .events: return nil
        }
        guard let cipher = core.inputCipher else {
            // Without encrypted input there is no key code on the wire.
            return keyCode == nil ? ClientMessage.keyEvent(keysym: keysym, isDown: isDown) : nil
        }
        let block = EncryptedInputEvent.keyBlock(keysym: keysym, isDown: isDown, elapsedMicroseconds: 0, keyCode: keyCode)
        return cipher.message(flags: keyCode == nil ? EncryptedInputEvent.plainFlags : EncryptedInputEvent.keyCodeFlags, block: block)
    }

    // MARK: The Mac

    /// The output volume and mute state, over SSH; `nil` without a shell to the Mac.
    static func volume() -> String? {
        shell("osascript -e 'set s to get volume settings' -e 'return (output volume of s as text) & \" \" & (output muted of s as text)'")
    }

    static func setVolume(_ setting: String) {
        let parts = setting.split(separator: " ")
        guard parts.count == 2, let level = Int(parts[0]) else { return }
        _ = shell("osascript -e 'set volume output volume \(level)' -e 'set volume output muted \(parts[1] == "true")'")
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
        process.waitUntilExit()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return process.terminationStatus == 0 ? text : nil
    }

    // MARK: Evidence

    /// The mean change of each colour component in the tile of a 16 × 12 grid that changed most,
    /// below the menu bar, whose clock ticks: a HUD fills a tile where it is a speck of the screen.
    static func change(_ first: DisplayFrame, _ second: DisplayFrame) -> Double {
        let width = first.pixelSize.width, height = first.pixelSize.height
        guard second.pixelSize == first.pixelSize else { return .infinity }
        let a = LiveAppleScreenSharingTests.colours(of: first), b = LiveAppleScreenSharingTests.colours(of: second)
        let top = height / 25
        let tileWidth = max(1, width / 16), tileHeight = max(1, (height - top) / 12)
        var most = 0.0
        // The menu bar in smaller tiles, for a status item such as Do Not Disturb's moon, but not
        // the clock at its right end.
        let barTile = max(1, width / 32)
        for x in stride(from: 0, to: width * 92 / 100 - barTile, by: barTile) {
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
            "| # | Key | Sent as | Acts on the Mac | Screen change, still | Most on the way | After the down alone | Volume before → after | Put back |",
            "|---|---|---|---|---|---|---|---|---|",
        ]
        for result in results {
            let down = result.changeAfterDown.map { String(format: "%.1f", $0) } ?? "–"
            let volume = result.volume.map { "\($0.before) → \($0.after)" } ?? "–"
            lines.append("| \(result.row) | \(result.probe.key) | \(result.probe.form) | \(!result.sent ? "not sent: no sealed input" : result.acted ? "yes" : "no") | \(String(format: "%.1f", result.change)) | \(String(format: "%.1f", result.peak)) | \(down) | \(volume) | \(result.restored ? "yes" : "no") |")
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
