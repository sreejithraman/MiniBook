// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import CoreGraphics
import CoreText
import Foundation
import ImageIO
import Observation
import RemoteDesktopCore
public import RemoteDesktopInteraction
import Synchronization

/// The apps running on a Mac and its battery, at one moment, as the Mac's own tools tell them over SSH.
public struct MacState: Sendable, Hashable {
    public struct App: Sendable, Hashable, Identifiable {
        /// The bundle identifier, which commands name the app by.
        public var id: String
        public var name: String
        /// Running with none of its windows on screen, as ⌘H leaves it.
        public var isHidden = false

        public init(id: String, name: String, isHidden: Bool = false) {
            self.id = id
            self.name = name
            self.isHidden = isHidden
        }

        /// The Finder is always running, and the Dock offers no Quit for it either.
        public var canQuit: Bool { id != MacCommand.finder }
    }

    public struct Battery: Sendable, Hashable {
        /// From 0 to 100.
        public var percent: Int
        public var isCharging: Bool
        /// On a power adapter, charging or not.
        public var isOnPower: Bool
    }

    /// The apps that have a place in the Dock and the app switcher, in the order they were opened. They
    /// stay where they are while others come and go, so that a finger finds them again.
    public var apps: [App]
    /// The one in front, whose menus are in the menu bar. `nil` while the Mac says none is.
    public var frontApp: App.ID?
    /// `nil` on a Mac without one.
    public var battery: Battery?

    public init(apps: [App], frontApp: App.ID? = nil, battery: Battery? = nil) {
        self.apps = apps
        self.frontApp = frontApp
        self.battery = battery
    }

    /// The app in front, as far as the last look and what was asked since can tell.
    public var front: App? { frontApp.flatMap { id in apps.first { $0.id == id } } }
}

/// What is asked of a Mac over SSH, and how its answer reads. Only tools that need no permission in
/// System Settings › Privacy & Security are used: `lsappinfo`, `open`, `pmset`, and `osascript` for
/// AppKit's running applications and icons, which ask for nothing either.
enum MacCommand: Sendable, Hashable {
    /// Anything that changes what is running is followed by a look at it, in one round trip.
    case look
    /// To the front, opening it first if it has quit meanwhile. A hidden app is shown again.
    case activate(MacState.App.ID)
    case hide(MacState.App.ID)
    /// As its Quit command would, so that an app with unsaved work asks about it on the Mac.
    case quit(MacState.App.ID)
    /// Puts the Mac to sleep, which ends the session soon after. Nothing is looked at afterwards.
    case sleep
    /// The apps' icons, as PNG files ``iconSide`` pixels square.
    case icons([MacState.App.ID])

    static let finder = "com.apple.finder"
    /// Big enough for the largest tile on a 3× screen.
    static let iconSide = 120
    /// The most icons asked for at once. Each is about 20 kB in its base64 form, and an answer may be
    /// no longer than 1 MiB.
    static let iconsPerRequest = 12
    /// More than anyone keeps open; the rest are left out rather than overflow the page.
    static let mostApps = 100

    private static let appsMarker = "minibook-apps"
    private static let batteryMarker = "minibook-battery"

    /// A command line for any login shell that takes a quoted argument over several lines, as all do but
    /// `csh` and `tcsh`. Bundle identifiers go into it, so only those made of the
    /// characters bundle identifiers may have are ever asked about (``isBundleID(_:)``).
    var commandLine: String {
        var script = ""
        switch self {
        case .look:
            break
        case .activate(let id):
            script += "open -b \"\(id)\" >/dev/null 2>&1\n" + Self.settle
        case .hide(let id):
            script += Self.eachRunning(id, "hide") + Self.settle
        case .quit(let id):
            script += Self.eachRunning(id, "terminate") + Self.settle
        case .sleep:
            return "exec sh -c 'pmset sleepnow >/dev/null 2>&1'"
        case .icons(let ids):
            return "exec sh -c '\(Self.iconScript(ids))'"
        }
        script += """
        printf "\(Self.appsMarker)\\n"; lsappinfo list 2>/dev/null
        printf "\(Self.batteryMarker)\\n"; pmset -g batt 2>/dev/null
        """
        return "exec sh -c '\(script)'"
    }

    /// The Mac brings an app forward, hides it or quits it after the command has returned. Looking at
    /// once would see it as it was, and undo on screen what was asked.
    private static let settle = "sleep 0.3\n"

    /// Sends every running copy of an app an `NSRunningApplication` message.
    private static func eachRunning(_ id: MacState.App.ID, _ message: String) -> String {
        """
        osascript -l JavaScript >/dev/null 2>&1 <<"END"
        ObjC.import("AppKit");
        var apps = $.NSRunningApplication.runningApplicationsWithBundleIdentifier("\(id)");
        for (var i = 0; i < apps.count; i++) apps.objectAtIndex(i).\(message);
        END

        """
    }

    /// Prints a line of the bundle identifier, a tab and the base64 of a PNG for each app the Mac
    /// still knows. The icon is the Finder's, which needs no window server to draw.
    private static func iconScript(_ ids: [MacState.App.ID]) -> String {
        let list = ids.filter(isBundleID).map { "\"\($0)\"" }.joined(separator: ", ")
        return """
        osascript -l JavaScript 2>/dev/null <<"END"
        ObjC.import("AppKit");
        var side = \(iconSide), lines = [];
        [\(list)].forEach(function (id) { try {
            var url = $.NSWorkspace.sharedWorkspace.URLForApplicationWithBundleIdentifier(id);
            if (url.isNil()) return;
            var icon = $.NSWorkspace.sharedWorkspace.iconForFile(url.path);
            var rep = $.NSBitmapImageRep.alloc.initWithBitmapDataPlanesPixelsWidePixelsHighBitsPerSampleSamplesPerPixelHasAlphaIsPlanarColorSpaceNameBytesPerRowBitsPerPixel(null, side, side, 8, 4, true, false, "NSDeviceRGBColorSpace", 0, 0);
            $.NSGraphicsContext.saveGraphicsState;
            $.NSGraphicsContext.setCurrentContext($.NSGraphicsContext.graphicsContextWithBitmapImageRep(rep));
            icon.drawInRectFromRectOperationFraction($.NSMakeRect(0, 0, side, side), $.NSZeroRect, $.NSCompositingOperationSourceOver, 1);
            $.NSGraphicsContext.restoreGraphicsState;
            var png = rep.representationUsingTypeProperties($.NSBitmapImageFileTypePNG, $({}));
            if (!png.isNil()) lines.push(id + "\\t" + png.base64EncodedStringWithOptions(0).js);
        } catch (error) {} });
        lines.join("\\n");
        END
        """
    }

    /// What a bundle identifier may be made of: letters, digits, hyphens, underscores and full stops.
    /// Anything else could end the quotes it goes into.
    static func isBundleID(_ text: String) -> Bool {
        (1...255).contains(text.utf8.count) && text.first != "-"
            && text.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "." || $0 == "-" || $0 == "_") }
    }

    // MARK: Answers

    /// `nil` when the answer is not a Mac's: no `lsappinfo` there, or it has no desktop to tell of,
    /// as before anybody has logged in at the Mac.
    static func state(from output: Data) -> MacState? {
        let text = String(decoding: output, as: UTF8.self)
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        guard let appsStart = lines.firstIndex(where: { $0 == appsMarker }) else { return nil }
        let batteryStart = lines[appsStart...].firstIndex { $0 == batteryMarker } ?? lines.endIndex
        let (apps, front, sawAny) = Self.apps(in: lines[(appsStart + 1)..<batteryStart])
        // A Mac always has its login window and Finder running for whoever is at its screen.
        guard sawAny, !apps.isEmpty else { return nil }
        let battery = batteryStart < lines.endIndex ? Self.battery(in: lines[(batteryStart + 1)...]) : nil
        return MacState(apps: apps, frontApp: front, battery: battery)
    }

    /// One app, as `lsappinfo list` describes it over several lines.
    private struct Entry {
        var name: String
        var markers: Substring
        var bundleID: String?
        var type: String?
    }

    /// The apps in `lsappinfo list`'s answer, whether it listed any app at all, and the one in front.
    ///
    ///      1) "Finder" ASN:0x0-0x1d51a4fd: (in front)
    ///         bundleID="com.apple.finder"
    ///         bundle path="/System/Library/CoreServices/Finder.app"
    ///         pid = 18284 type="Foreground" flavor=3 Version="26.2" fileType="FNDR" creator="MACS" Arch=ARM64
    private static func apps(in lines: ArraySlice<Substring>) -> ([MacState.App], MacState.App.ID?, Bool) {
        var entries: [Entry] = []
        for line in lines {
            if let header = line.wholeMatch(of: /\s*\d+\) "(.*)" ASN:0x[0-9a-fA-F]+-0x[0-9a-fA-F]+:(.*)/) {
                entries.append(Entry(name: String(header.1), markers: header.2))
            } else if let id = line.wholeMatch(of: /\s*bundleID="(.*)"\s*/) {
                if !entries.isEmpty { entries[entries.count - 1].bundleID = String(id.1) }
            } else if let type = line.firstMatch(of: /^\s*pid = \d+ .*\btype="([A-Za-z]+)"/) {
                if !entries.isEmpty { entries[entries.count - 1].type = String(type.1) }
            }
        }
        var apps: [MacState.App] = [], front: MacState.App.ID?
        for entry in entries where entry.type == "Foreground" {
            let name = entry.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let id = entry.bundleID, isBundleID(id), !name.isEmpty else { continue }
            let isFront = entry.markers.contains("(in front)")
            if isFront { front = id }
            // Two copies of one app are one to `open -b`. It is hidden only if all of them are.
            let isHidden = entry.markers.contains("(hidden)")
            if let index = apps.firstIndex(where: { $0.id == id }) {
                apps[index].isHidden = apps[index].isHidden && isHidden
            } else if apps.count < mostApps {
                apps.append(MacState.App(id: id, name: String(name.prefix(80)), isHidden: isHidden))
            }
        }
        if let front, let index = apps.firstIndex(where: { $0.id == front }) { apps[index].isHidden = false }
        return (apps, front, !entries.isEmpty)
    }

    ///     Now drawing from 'Battery Power'
    ///      -InternalBattery-0 (id=25493603)	82%; discharging; 4:12 remaining present: true
    private static func battery(in lines: ArraySlice<Substring>) -> MacState.Battery? {
        let isOnPower = lines.contains { $0.contains("'AC Power'") }
        for line in lines where line.contains("InternalBattery") {
            guard let match = line.firstMatch(of: /\t(\d{1,3})%; ([a-zA-Z ]+);/), let percent = Int(match.1) else { continue }
            let state = match.2.lowercased()
            return MacState.Battery(
                percent: min(percent, 100),
                isCharging: state == "charging" || state == "finishing charge",
                isOnPower: isOnPower || state != "discharging"
            )
        }
        return nil
    }

    /// The icons in an answer to ``icons(_:)``, as PNG files, for the apps asked about only. A small
    /// file can still say it is huge, so one bigger than an icon is never drawn.
    static func icons(from output: Data, asked: Set<MacState.App.ID>) -> [MacState.App.ID: Data] {
        var icons: [MacState.App.ID: Data] = [:]
        for line in String(decoding: output, as: UTF8.self).split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "\t", maxSplits: 1)
            guard parts.count == 2, asked.contains(String(parts[0])), parts[1].utf8.count <= 128 * 1024,
                  let png = Data(base64Encoded: String(parts[1])), png.starts(with: [0x89, 0x50, 0x4E, 0x47]),
                  let size = pixelSize(of: png), size.width <= 4 * iconSide, size.height <= 4 * iconSide else { continue }
            icons[String(parts[0])] = png
        }
        return icons
    }

    /// What the file says its picture measures, without drawing it.
    private static func pixelSize(of png: Data) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(png as CFData, nil), CGImageSourceGetCount(source) == 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        return (width, height)
    }
}

/// The keys behind the Apps page, for a Mac that cannot be asked over SSH. They act on the app in
/// front, whichever that is.
public enum MacShortcut: Sendable, CaseIterable {
    case appSwitcher
    case hide
    case quit
    case spotlight
    case missionControl

    public var shortcut: Shortcut {
        switch self {
        case .appSwitcher:
            Shortcut(id: "mac.appSwitcher", title: String(localized: "Switch Apps", bundle: #bundle), category: .system, modifiers: .leftCommand, key: .tab)
        case .hide:
            Shortcut(id: "mac.hide", title: String(localized: "Hide App", bundle: #bundle), category: .windows, modifiers: .leftCommand, key: .h)
        case .quit:
            Shortcut(id: "mac.quit", title: String(localized: "Quit App", bundle: #bundle), category: .windows, modifiers: .leftCommand, key: .q)
        case .spotlight:
            Shortcut(id: "mac.spotlight", title: String(localized: "Spotlight", bundle: #bundle), category: .system, modifiers: .leftCommand, key: .space)
        case .missionControl:
            Shortcut(id: "mac.missionControl", title: String(localized: "Mission Control", bundle: #bundle), category: .system, modifiers: .leftControl, key: .upArrow)
        }
    }
}

/// Watches and controls the apps of a Mac, over an SSH connection to it that belongs to somebody else.
///
/// It looks only while something shows what it finds: every ``interval``, and at once after anything
/// that changes what is running. The icons of the apps it finds are fetched once and kept for as long
/// as the desk is.
@MainActor
@Observable
public final class MacDesk {
    /// Why the connection may be of no more use.
    enum Loss: Sendable {
        case closed
        /// It may have ended unnoticed, and has not answered since.
        case silent
    }

    /// What is running; `nil` without a connection, before the first answer, and when the answers
    /// stop making sense.
    public private(set) var state: MacState?

    /// The apps' icons as PNG files, by bundle identifier. Kept across connections: an app's icon
    /// rarely changes while it runs.
    public private(set) var icons: [MacState.App.ID: Data] = [:]

    /// The connection has answered at least once, with what is running or with something else, so
    /// that a ``state`` of `nil` is the Mac's answer and no longer a wait for one.
    public private(set) var hasReplied = false

    /// The Mac was asked to sleep, and has not since shown that it is awake: it is not asked again,
    /// and a connection it drops is not dialled again, which would wake it. Outlasts the connection
    /// it was asked on, which goes quiet with the Mac.
    public private(set) var isGoingToSleep = false
    @ObservationIgnored private var sleepWait: Task<Void, Never>?
    /// A Mac still connected this long after it was asked to sleep did not, or was woken.
    static let sleepLimit: Duration = .seconds(60)

    /// Called each time asking what is running shows that the connection may be gone, with whether a
    /// Mac ever answered on it. Asking goes on until there is another, or none.
    @ObservationIgnored var onConnectionLost: ((Loss, Bool) -> Void)?

    @ObservationIgnored private let clock: any AppClock
    @ObservationIgnored private var line: Line?
    /// How many views show the apps. Folding the device replaces one deck with another, and the one
    /// going away may be the last to say so.
    @ObservationIgnored private var watchers = 0
    @ObservationIgnored private var isPaused = false
    @ObservationIgnored private var watch: Task<Void, Never>?
    static let interval: Duration = .seconds(2)
    /// This long without an answer, a request is given up.
    static let patience: Duration = .seconds(8)
    /// Drawing icons starts AppKit on the Mac, which a busy one can take a while over.
    static let iconPatience: Duration = .seconds(20)
    /// Icons that did not come are asked for this many times on one connection: a Mac whose answer is
    /// always too big, say, is not asked forever.
    static let iconAttempts = 3
    /// How long an app takes to come forward, hide or quit after it was asked to.
    static let settleDelay: Duration = .milliseconds(400)

    /// One connection and what is known of it. Work left over from one that was replaced touches only
    /// its own.
    @MainActor private final class Line {
        let shell: any SSHSessionHandle
        /// The look under way, which everybody who wants one shares.
        var look: Task<Void, Never>?
        /// The last of the changes on their way. Each waits for the one before: commands sent
        /// together may run in any order.
        var change: Task<Void, Never>?
        /// How many changes were asked for, so that an answer from before one cannot undo it on screen.
        var changes = 0
        /// Commands given up that have not ended.
        var overdue = 0
        /// The connection may have ended without a word since the last answer.
        var isSuspect = false
        /// A Mac has answered.
        var hasAnswered = false
        /// The last answer made no sense. One can be bad luck.
        var isDoubtful = false
        /// Icons asked for on this connection, whether or not they came.
        var iconsAsked: Set<MacState.App.ID> = []
        var iconFetch: Task<Void, Never>?
        /// Requests for icons that got no answer.
        var iconFailures = 0

        init(_ shell: any SSHSessionHandle) { self.shell = shell }
    }

    init(clock: any AppClock) {
        self.clock = clock
    }

    func connect(_ shell: (any SSHSessionHandle)?) {
        line?.iconFetch?.cancel()
        line = shell.map { Line($0) }
        state = nil
        hasReplied = false
        restart()
    }

    /// The app was away, or the session had to reconnect: whatever ended that may have ended the
    /// connection too.
    func suspectConnection() {
        line?.isSuspect = true
    }

    /// A view that shows the apps appeared. Balance with ``endWatching()``.
    public func beginWatching() {
        watchers += 1
        if watchers == 1 { restart() }
    }

    public func endWatching() {
        watchers -= 1
        if watchers == 0 { restart() }
    }

    /// Nothing is asked while the app is in the background.
    func setPaused(_ paused: Bool) {
        guard isPaused != paused else { return }
        isPaused = paused
        restart()
        if isGoingToSleep { waitForSleep() }
    }

    /// Brings an app to the front. Shown at once: over a slow connection the answer is too late to
    /// feel like a button.
    func activate(_ app: MacState.App.ID) {
        guard MacCommand.isBundleID(app), state != nil else { return }
        state?.frontApp = app
        if let index = state?.apps.firstIndex(where: { $0.id == app }) { state?.apps[index].isHidden = false }
        request(.activate(app))
        changeSent()
    }

    func hide(_ app: MacState.App.ID) {
        guard MacCommand.isBundleID(app), let index = state?.apps.firstIndex(where: { $0.id == app }) else { return }
        state?.apps[index].isHidden = true
        // Another comes forward, and only the Mac knows which.
        if state?.frontApp == app { state?.frontApp = nil }
        request(.hide(app))
        changeSent()
    }

    /// Asks an app to quit. It goes from the list once it has: one with unsaved work asks on the Mac first.
    func quit(_ app: MacState.App.ID) {
        guard MacCommand.isBundleID(app), state?.apps.first(where: { $0.id == app })?.canQuit == true else { return }
        request(.quit(app))
        changeSent()
    }

    /// Puts the Mac to sleep. Its screen goes dark and the session ends soon after.
    func sleep() {
        guard state != nil, !isGoingToSleep else { return }
        isGoingToSleep = true
        waitForSleep()
        // Its answer is nothing, and nothing changes on screen until the session ends.
        request(.sleep)
    }

    /// The Mac was not asked after all, is still up, or the user wants it back.
    func forgetSleep() {
        sleepWait?.cancel()
        sleepWait = nil
        isGoingToSleep = false
    }

    /// Only time in the foreground counts: in the background nothing notices that the Mac has gone.
    private func waitForSleep() {
        sleepWait?.cancel()
        sleepWait = nil
        guard !isPaused else { return }
        let clock = clock
        sleepWait = Task { [weak self] in
            try? await clock.sleep(for: Self.sleepLimit)
            if !Task.isCancelled { self?.forgetSleep() }
        }
    }

    /// A shortcut that may have changed what is running was sent, or a change was asked for whose
    /// effect takes a moment.
    func changeSent() {
        restart(after: Self.settleDelay)
    }

    /// Looks once, or waits for the look under way, and says whether there is a Mac to see.
    func look() async -> Bool {
        guard let line else { return false }
        let look = line.look ?? Task {
            while let change = line.change { await change.value }
            await ask(.look, on: line, after: line.changes)
            line.look = nil
        }
        line.look = look
        await look.value
        return state != nil
    }

    private var isWatched: Bool { watchers > 0 && !isPaused }

    private func restart(after delay: Duration? = nil) {
        watch?.cancel()
        watch = nil
        guard line != nil, isWatched else { return }
        let clock = clock
        watch = Task { [weak self] in
            if let delay {
                try? await clock.sleep(for: delay)
                guard !Task.isCancelled else { return }
                // One begun before the change may not show what it did.
                await self?.line?.look?.value
            }
            while !Task.isCancelled {
                guard await self?.look() != nil else { return }
                try? await clock.sleep(for: Self.interval)
            }
        }
    }

    private func request(_ command: MacCommand) {
        guard let line else { return }
        line.changes += 1
        let number = line.changes, before = line.change
        line.change = Task {
            await before?.value
            await ask(command, on: line, after: number)
            if line.changes == number { line.change = nil }
        }
    }

    /// Asks, and shows the answer unless something has changed since `changes`.
    private func ask(_ command: MacCommand, on line: Line, after changes: Int) async {
        if command == .sleep {
            // Without an answer it may have fallen asleep before it could give one.
            guard line === self.line, line.overdue == 0 else { return forgetSleep() }
            if case .refused = await reply(to: command, on: line) { forgetSleep() }
            return
        }
        guard line === self.line else { return }
        let reply = await reply(to: command, on: line)
        guard line === self.line, line.changes == changes else { return }
        if !hasReplied { hasReplied = true }
        switch reply {
        case .output(let output):
            if let found = MacCommand.state(from: output) {
                line.hasAnswered = true
                line.isDoubtful = false
                line.isSuspect = false
                if state != found { state = found }
                fetchIcons(for: found, on: line)
            } else {
                if line.isDoubtful { state = nil }
                line.isDoubtful = true
            }
        case .refused:
            if line.isDoubtful { state = nil }
            line.isDoubtful = true
        case .none(let loss):
            state = nil
            // Nobody misses what is not on screen. Whoever looks next finds out again.
            if isWatched, loss == .closed || line.isSuspect { onConnectionLost?(loss, line.hasAnswered) }
        }
    }

    /// Asks for the icons of the apps that have none yet, a few at a time, one request after another.
    private func fetchIcons(for state: MacState, on line: Line) {
        guard line.iconFetch == nil, line.iconFailures < Self.iconAttempts else { return }
        let missing = state.apps.map(\.id).filter { icons[$0] == nil && !line.iconsAsked.contains($0) }
        guard !missing.isEmpty else { return }
        line.iconFetch = Task { [weak self] in
            var isComplete = true
            for batch in stride(from: 0, to: missing.count, by: MacCommand.iconsPerRequest).map({ Array(missing[$0..<min($0 + MacCommand.iconsPerRequest, missing.count)]) }) {
                guard let self, line === self.line, !Task.isCancelled else { return }
                // Not asked while a look is overdue: after the next one that comes.
                guard line.overdue == 0 else {
                    isComplete = false
                    break
                }
                let reply = await self.reply(to: .icons(batch), on: line)
                guard line === self.line else { return }
                guard case .output(let output) = reply else {
                    // Asked for again after the next look, a few times.
                    line.iconFailures += 1
                    isComplete = false
                    break
                }
                // An app the Mac has no icon for is not asked about again.
                line.iconsAsked.formUnion(batch)
                self.icons.merge(MacCommand.icons(from: output, asked: Set(batch))) { _, new in new }
            }
            line.iconFetch = nil
            // Apps opened while the icons were on their way.
            if isComplete, let self, line === self.line, let state = self.state { self.fetchIcons(for: state, on: line) }
        }
    }

    private enum Reply: Sendable {
        case output(Data)
        /// None because just this command could not be run.
        case refused
        case none(Loss)
    }

    /// Never waits longer than ``patience``, even for a command that ignores being cancelled. Icons,
    /// slow to draw and asked for one batch at a time, have ``iconPatience`` and hold up nothing else.
    private func reply(to command: MacCommand, on line: Line) async -> Reply {
        // Another would only wait behind it.
        guard line.overdue == 0 else { return .none(.silent) }
        let isIcons = if case .icons = command { true } else { false }
        let (replies, reply) = AsyncStream<Reply>.makeStream()
        let clock = clock
        let asking = Task {
            do {
                reply.yield(.output(try await line.shell.run(command.commandLine)))
            } catch TransportError.closed {
                reply.yield(.none(.closed))
            } catch {
                reply.yield(.refused)
            }
        }
        let waiting = Task {
            try await clock.sleep(for: isIcons ? Self.iconPatience : Self.patience)
            reply.yield(.none(.silent))
            guard !isIcons else { return }
            line.overdue += 1
            await asking.value
            line.overdue -= 1
        }
        defer {
            asking.cancel()
            waiting.cancel()
        }
        for await reply in replies { return reply }
        return .refused
    }
}

/// A Mac that exists only in memory, for tests and the simulated environment. It answers
/// ``MacCommand``s as `lsappinfo`, `open`, `pmset` and `osascript` would, and notes what it was asked.
final class ScriptedMac: Sendable {
    struct App: Sendable {
        var id: String
        var name: String
        var isHidden = false
        /// The colour of its made-up icon, as red, green and blue from 0 to 1.
        var color: (Double, Double, Double) = (0.4, 0.5, 0.6)
    }

    struct Mac: Sendable {
        var apps = [
            App(id: "com.apple.finder", name: "Finder", color: (0.16, 0.52, 0.95)),
            App(id: "com.apple.Safari", name: "Safari", color: (0.1, 0.6, 0.9)),
            App(id: "com.apple.mail", name: "Mail", color: (0.25, 0.55, 1)),
            App(id: "com.apple.dt.Xcode", name: "Xcode", color: (0.15, 0.4, 0.85)),
            App(id: "com.apple.Music", name: "Music", color: (0.98, 0.25, 0.35)),
            App(id: "com.apple.MobileSMS", name: "Messages", color: (0.2, 0.8, 0.35)),
            App(id: "com.apple.Notes", name: "Notes", isHidden: true, color: (0.98, 0.8, 0.2)),
        ]
        var front: String? = "com.apple.Safari"
        /// Percent, and whether it is charging. `nil` for a Mac without a battery.
        var battery: (percent: Int, isCharging: Bool)? = (82, false)
        var isAsleep = false
        /// Every command line run, in order.
        var asked: [String] = []
    }

    /// Apps `open -b` can open that are not running.
    static let installed = [App(id: "com.apple.Terminal", name: "Terminal", color: (0.2, 0.2, 0.22))]

    private let mac: Mutex<Mac>

    init(_ mac: Mac = Mac()) {
        self.mac = Mutex(mac)
    }

    var current: Mac { mac.withLock { $0 } }

    func run(_ command: String) -> Data {
        mac.withLock { mac in
            mac.asked.append(command)
            // Its SSH server goes quiet with the rest of it.
            if mac.isAsleep { return Data() }
            if command.contains("pmset sleepnow") {
                mac.isAsleep = true
                return Data()
            }
            if command.contains("URLForApplicationWithBundleIdentifier") {
                return Self.icons(asked: command, of: mac.apps + Self.installed)
            }
            Self.follow(command, on: &mac)
            return Data(Self.answer(for: mac).utf8)
        }
    }

    private static func follow(_ command: String, on mac: inout Mac) {
        if let match = command.firstMatch(of: /open -b "([^"]+)"/) {
            let id = String(match.1)
            if !mac.apps.contains(where: { $0.id == id }), let app = installed.first(where: { $0.id == id }) { mac.apps.append(app) }
            guard let index = mac.apps.firstIndex(where: { $0.id == id }) else { return }
            mac.apps[index].isHidden = false
            mac.front = id
        } else if let match = command.firstMatch(of: /runningApplicationsWithBundleIdentifier\("([^"]+)"\);\n.*\.(hide|terminate);/) {
            let id = String(match.1)
            guard let index = mac.apps.firstIndex(where: { $0.id == id }) else { return }
            if match.2 == "hide" {
                mac.apps[index].isHidden = true
            } else {
                mac.apps.remove(at: index)
            }
            if mac.front == id { mac.front = mac.apps.first { !$0.isHidden }?.id }
        }
    }

    private static func answer(for mac: Mac) -> String {
        var text = "minibook-apps\n"
        // Not an app of the Dock's: it is left out.
        text += """
         1) "loginwindow" ASN:0x0-0x1001: 
            bundleID="com.apple.loginwindow"
            bundle path="/System/Library/CoreServices/loginwindow.app"
            pid = 100 type="UIElement" flavor=3 Version="1" fileType="APPL" creator="lgnw" Arch=ARM64 

        """
        for (index, app) in mac.apps.enumerated() {
            let markers = (app.id == mac.front ? " (in front)" : "") + (app.isHidden ? " (hidden)" : "")
            text += """
             \(index + 2)) "\(app.name)" ASN:0x0-0x\(String(0x2000 + index, radix: 16)):\(markers) 
                bundleID="\(app.id)"
                bundle path="/Applications/\(app.name).app"
                executable path="/Applications/\(app.name).app/Contents/MacOS/\(app.name)"
                pid = \(500 + index) type="Foreground" flavor=3 Version="1.0" fileType="APPL" creator="????" Arch=ARM64 

            """
        }
        text += "minibook-battery\n"
        if let battery = mac.battery {
            text += "Now drawing from '\(battery.isCharging ? "AC Power" : "Battery Power")'\n"
            text += " -InternalBattery-0 (id=1234)\t\(battery.percent)%; \(battery.isCharging ? "charging" : "discharging"); 3:10 remaining present: true\n"
        } else {
            text += "Now drawing from 'AC Power'\n"
        }
        return text
    }

    private static func icons(asked command: String, of apps: [App]) -> Data {
        let ids = command.matches(of: /"([A-Za-z0-9.-]+)"/).map { String($0.1) }
        let lines = apps.filter { ids.contains($0.id) }.compactMap { app in
            icon(for: app).map { "\(app.id)\t\($0.base64EncodedString())" }
        }
        return Data(lines.joined(separator: "\n").utf8)
    }

    /// A rounded square of the app's colour with its initial, as a PNG file.
    private static func icon(for app: App) -> Data? {
        let side = MacCommand.iconSide
        guard let context = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        let inset = CGFloat(side) * 0.1
        let square = CGRect(x: 0, y: 0, width: side, height: side).insetBy(dx: inset, dy: inset)
        context.addPath(CGPath(roundedRect: square, cornerWidth: square.width * 0.225, cornerHeight: square.width * 0.225, transform: nil))
        context.setFillColor(CGColor(srgbRed: app.color.0, green: app.color.1, blue: app.color.2, alpha: 1))
        context.fillPath()
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, square.height * 0.55, nil)
        let text = NSAttributedString(string: String(app.name.prefix(1)), attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1),
        ])
        let line = CTLineCreateWithAttributedString(text)
        let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        context.textPosition = CGPoint(x: square.midX - bounds.midX, y: square.midY - bounds.midY)
        CTLineDraw(line, context)
        guard let image = context.makeImage() else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}

extension WorkspaceMapLayout {
    /// The height of the Apps page's apps above its keys in a deck this tall: the map's, or none
    /// where only the keys and the trackpad fit. `nil` where not even those do.
    public static func appsHeight(inDeckOf height: Double) -> Double? {
        cardsHeight(inDeckOf: height) ?? (height >= actionsHeight + minimumTrackpad + 2 * rowSpacing ? 0 : nil)
    }
}
