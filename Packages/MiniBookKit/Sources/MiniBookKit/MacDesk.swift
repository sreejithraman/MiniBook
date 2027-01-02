// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import CoreGraphics
import CoreText
import Foundation
import ImageIO
import Observation
import RemoteDesktopCore
public import RemoteDesktopInteraction
import RemoteDesktopSimulated
import Synchronization

/// The apps running on a Mac and its battery, at one moment, as the Mac's own tools tell them over SSH.
public struct MacState: Sendable, Hashable {
    public struct App: Sendable, Hashable, Identifiable {
        /// The bundle identifier, which commands name the app by.
        public var id: String
        public var name: String
        /// Running with none of its windows on screen, as ⌘H leaves it.
        public var isHidden = false
        /// `nil` where the Mac tells none that makes sense. It is the Mac's own text, and only tells
        /// whether a saved icon is still the app's.
        var version: String?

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
    /// The accent colour chosen in System Settings.
    var accent: DesktopColor?

    public init(apps: [App], frontApp: App.ID? = nil, battery: Battery? = nil) {
        self.apps = apps
        self.frontApp = frontApp
        self.battery = battery
    }

    /// The app in front, as far as the last look and what was asked since can tell.
    public var front: App? { frontApp.flatMap { id in apps.first { $0.id == id } } }
}

/// What is asked of a Mac over SSH, and how its answer reads. Only tools that need no permission in
/// System Settings › Privacy & Security are used: `lsappinfo`, `open`, `pmset`, `defaults`, and `osascript` for
/// AppKit's running applications and icons and the window server's list of windows, which ask for
/// nothing either. ``console`` reads the I/O Registry.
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
    /// The Spaces, or only what documented calls tell of them. The apps are looked at apart from
    /// this, which more can go wrong with.
    case map(everySpace: Bool)
    /// Puts the pointer on a display, wherever that is now, unless it is there already, and answers
    /// ``there`` once it is. Never once it has been given up, when another display may have been asked for.
    case point(MacMap.Display.ID)
    /// Whether Control-Left and Control-Right move between Spaces (``MacMap/canStep``). Only that setting is
    /// read, and nothing of the Spaces themselves.
    case steps
    /// Who is at the Mac's screen, and whether it is locked (``MacConsole``).
    case console
    /// The answer to ``console`` and right after it the one to ``look``, in one round trip.
    case consoleAndLook

    static let finder = "com.apple.finder"
    /// Big enough for the largest tile on a 3× screen.
    static let iconSide = 120
    /// The most icons asked for at once. Each is about 20 kB in its base64 form, and an answer may be
    /// no longer than 1 MiB.
    static let iconsPerRequest = 12
    /// More than anyone keeps open; the rest are left out rather than overflow the page.
    static let mostApps = 100

    private static let accentMarker = "minibook-accent"
    private static let appsMarker = "minibook-apps"
    private static let batteryMarker = "minibook-battery"
    static let there = "minibook-there"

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
            return "exec sh -c 'pmset sleepnow >/dev/null 2>&1 || echo \(Self.turnedDown)'"
        case .icons(let ids):
            return "exec sh -c '\(Self.iconScript(ids))'"
        case .map(let everySpace):
            return "exec sh -c '\(Self.javaScript(MacMap.script(everySpace: everySpace)))'"
        case .console:
            return "exec sh -c '\(Self.consoleUsers)'"
        case .consoleAndLook:
            script += Self.consoleUsers + "\n"
        case .point(let display):
            return "exec sh -c '\(Self.javaScript("""
            ObjC.bindFunction("alarm", ["unsigned int", ["unsigned int"]]);
            $.alarm(\(MacMap.alarm));
            \(MacMap.screens)
            var display = screens().filter(function (screen) { return screen.id === "\(display)"; })[0], frame = display && display.frame;
            function isThere() {
                var point = $.CGEventGetLocation($.CGEventCreate(null));
                return point.x >= frame[0] && point.x < frame[0] + frame[2] && point.y >= frame[1] && point.y < frame[1] + frame[3];
            }
            if (frame && !isThere()) $.CGWarpMouseCursorPosition({ x: frame[0] + frame[2] / 2, y: frame[1] + frame[3] / 2 });
            frame && isThere() ? "\(Self.there)" : "";
            """))'"
        case .steps:
            return "exec sh -c '\(Self.javaScript("""
            ObjC.bindFunction("alarm", ["unsigned int", ["unsigned int"]]);
            $.alarm(\(MacMap.alarm));
            var canStep = null;
            try {
            \(MacSpacesScript.steps ?? "")
            } catch (error) { canStep = null; }
            JSON.stringify(canStep);
            """))'"
        }
        script += """
        printf "\(Self.accentMarker)\\n"; defaults read -g AppleAccentColor 2>/dev/null
        printf "\(Self.appsMarker)\\n"; lsappinfo list 2>/dev/null
        printf "\(Self.batteryMarker)\\n"; pmset -g batt 2>/dev/null
        """
        return "exec sh -c '\(script)'"
    }

    private static let consoleUsers = "ioreg -n Root -d1 -a 2>/dev/null | plutil -extract IOConsoleUsers xml1 -o - -"

    /// The Mac brings an app forward, hides it or quits it after the command has returned. Looking at
    /// once would see it as it was, and undo on screen what was asked.
    private static let settle = "sleep 0.3\n"
    /// What a Mac that won't go to sleep answers. The exit status doesn't reach here.
    static let turnedDown = "refused"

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

    private static func javaScript(_ script: String) -> String {
        """
        osascript -l JavaScript 2>/dev/null <<"END"
        \(script)
        END
        """
    }

    /// Prints a line of the bundle identifier, a tab and the base64 of a PNG for each app the Mac
    /// still knows. The icon is the Finder's, which needs no window server to draw.
    private static func iconScript(_ ids: [MacState.App.ID]) -> String {
        let list = ids.filter(isBundleID).map { "\"\($0)\"" }.joined(separator: ", ")
        return javaScript("""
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
        """)
    }

    /// What a bundle identifier may be made of: letters, digits, hyphens, underscores and full stops.
    /// Anything else could end the quotes it goes into.
    static func isBundleID(_ text: String) -> Bool {
        (1...255).contains(text.utf8.count) && text.first != "-"
            && text.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "." || $0 == "-" || $0 == "_") }
    }

    private static func isVersion(_ text: some StringProtocol) -> Bool {
        (1...64).contains(text.utf8.count) && text.utf8.allSatisfy { (0x20...0x7E).contains($0) }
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
        var state = MacState(apps: apps, frontApp: front, battery: battery)
        if let accent = lines[..<appsStart].lastIndex(where: { $0 == accentMarker }) {
            state.accent = lines[(accent + 1)..<appsStart].first.flatMap { Int($0) }.flatMap(DesktopColor.init(macAccent:))
        }
        return state
    }

    /// The console's part of the answer to ``consoleAndLook``.
    static func consoleUsers(from output: Data) -> Data {
        output.firstRange(of: Data(accentMarker.utf8)).map { Data(output[..<$0.lowerBound]) } ?? output
    }

    /// The answer to ``steps``. `nil` unless it is a clear one.
    static func canStep(from output: Data) -> Bool? {
        Bool(String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// One app, as `lsappinfo list` describes it over several lines.
    private struct Entry {
        var name: String
        var markers: Substring
        var bundleID: String?
        var type: String?
        var version: String?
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
                guard !entries.isEmpty else { continue }
                entries[entries.count - 1].type = String(type.1)
                if let version = line.firstMatch(of: /\sVersion="([^"]*)"/), isVersion(version.1) {
                    entries[entries.count - 1].version = String(version.1)
                }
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
                var app = MacState.App(id: id, name: String(name.prefix(80)), isHidden: isHidden)
                app.version = entry.version
                apps.append(app)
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
/// as the desk is, and for a saved Mac also on this device (``savedIcons``).
@MainActor
@Observable
public final class MacDesk: Desk {
    /// What is running; `nil` without a connection, before the first answer, and when the answers
    /// stop making sense.
    public private(set) var state: MacState? {
        didSet {
            if (oldValue == nil) != (state == nil) || oldValue?.frontApp != state?.frontApp { onQuitTargetChange?() }
            if state == nil { map = nil }
            if let app = state?.frontApp { lastFront = app }
        }
    }

    @ObservationIgnored var onQuitTargetChange: (() -> Void)?
    @ObservationIgnored var onFocusChange: (() -> Void)?
    @ObservationIgnored private var lastFront: MacState.App.ID? {
        didSet { if let oldValue, oldValue != lastFront { onFocusChange?() } }
    }
    @ObservationIgnored private var lastConsole: MacConsole.Answer? {
        didSet {
            guard let lastConsole else { return }
            if lastConsole.lock != .asking && lastConsole.lock != .field || oldValue != nil && oldValue != lastConsole { onFocusChange?() }
        }
    }

    /// When ``state`` was asked for, and when the person last did something on the Mac.
    @ObservationIgnored private var asked = -Double.infinity
    @ObservationIgnored private var acted = -Double.infinity

    /// How often the front app in ``state`` has stopped being known: with a ⌘Tab, and as the apps go off
    /// screen or come back. A look that began before says nothing of the time after.
    @ObservationIgnored private var lapses = 0

    /// The apps' icons as PNG files, by bundle identifier. Kept across connections: an app's icon
    /// rarely changes while it runs.
    public private(set) var icons: [MacState.App.ID: Data] = [:]

    /// Those of ``icons`` that were kept from an earlier session and are to be fetched again.
    @ObservationIgnored private var outdatedIcons: Set<MacState.App.ID> = []

    /// Where the icons are kept between sessions, while they may be.
    @ObservationIgnored var savedIcons: (() -> AppIconStore.Shelf?)?

    /// The Mac's Spaces, or as much as it tells of them. `nil` before the first answer, and where it
    /// tells nothing, which leaves ``state``.
    public private(set) var map: MacMap? {
        didSet {
            // The same app can be in front on two Spaces. Losing the map also loses that distinction.
            guard let oldValue else { return }
            if oldValue.displays.contains(where: { old in
                map?.displays.first { $0.id == old.id }?.current != old.current
            }) { onQuitTargetChange?() }
        }
    }

    /// Whether ``map`` has been asked for, so that `nil` is the answer and no longer a wait for one.
    public private(set) var hasMapReply = false

    /// The Space being gone to, until the Mac shows it or nothing more can be done to get there.
    public private(set) var destination: MacMap.Space.ID?

    /// Presses Control-Left or Control-Right in the session, which alone can press keys on the Mac.
    @ObservationIgnored var pressArrow: ((MacSpaceStep) -> Void)?

    /// Whether a key pressed now would be held up behind a paste, and reach the Mac only after that.
    @ObservationIgnored var areKeysHeldUp: (() -> Bool)?

    /// Called where a Space was asked for that the Mac's settings leave no way to.
    @ObservationIgnored var onNoWay: (() -> Void)?

    /// Called where a Space was asked for that the Mac did not get to: it did not say where it is, its pointer
    /// did not go to the Space's display, it is somewhere else after the keys, or that took too long.
    @ObservationIgnored var onNotReached: (() -> Void)?

    /// The connection has answered at least once, with what is running or with something else, so
    /// that a ``state`` of `nil` is the Mac's answer and no longer a wait for one.
    public private(set) var hasReplied = false

    /// The Mac is being put to sleep. It is asked nothing else meanwhile, which could wake it.
    public private(set) var isGoingToSleep = false

    /// Called only once the request has a target, before changing even the local selection.
    @ObservationIgnored var beforeWindowChange: (() -> Bool)?
    @ObservationIgnored var onConnectionLost: ((DeskLoss, Bool) -> Void)?
    @ObservationIgnored var onAccent: ((DesktopColor?) -> Void)?

    @ObservationIgnored private let clock: any AppClock
    @ObservationIgnored private var line: Line?
    /// How many views show the apps. Folding the device replaces one deck with another, and the one
    /// going away may be the last to say so.
    @ObservationIgnored private var watchers = 0
    /// The ``AppClock/uptime`` when a view last stopped showing them.
    @ObservationIgnored private var closedAt = 0.0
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
    /// Every Space is asked for until this many answers in a row were of no use, and from then on
    /// only what documented calls tell.
    static let mapAttempts = 3
    /// Between presses of Control-Left and Control-Right, longer than ``Shortcut/holdDuration``.
    static let stepGap: Duration = .milliseconds(120)
    /// How long the slide to the next Space takes.
    static let slideDelay: Duration = .milliseconds(450)
    /// The most slides waited for. A held key repeats faster than Spaces slide, and past the last one.
    static let mostSlides = 8.0
    /// Before looking again at windows that were moving.
    static let movingDelay: Duration = .milliseconds(250)
    /// How long after the page is closed a Space or app tapped on it may still be gone to.
    static let closedPatience: Duration = .seconds(5)
    /// How long after a tap its Space may still be gone to once the person did something else on the Mac.
    static let busyPatience: Duration = .seconds(2)
    /// How often the pointer is put on one display on the way to a Space, where it is moved away meanwhile.
    static let mostPointings = 3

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
        /// The look at the Spaces under way, with what came of it: `nil` where something was asked of
        /// the Mac meanwhile.
        var mapLook: Task<MacMap.Reading?, Never>?
        /// The pointer on its way to a display, whoever asked for that, with whether it got there.
        var pointing: Task<Bool, Never>?
        /// How often something was asked for that can move windows, or must not go by an earlier look.
        var moves = 0
        /// The ``AppClock/uptime`` by which the slides that keys have started are over.
        var slidesEnd = 0.0
        /// Answers of no use in a row, to every Space and to what documented calls tell.
        var mapFailures = 0, shownFailures = 0

        init(_ shell: any SSHSessionHandle) { self.shell = shell }
    }

    init(clock: any AppClock) {
        self.clock = clock
    }

    func connect(_ shell: (any SSHSessionHandle)?) {
        line?.iconFetch?.cancel()
        line = shell.map { Line($0) }
        connection = line.map { _ in UUID() }
        state = nil
        hasReplied = false
        hasMapReply = false
        endTrip()
        restart()
    }

    func suspectConnection() {
        line?.isSuspect = true
    }

    /// A view that shows the apps appeared. Balance with ``endWatching()``.
    public func beginWatching() {
        watchers += 1
        if watchers == 1 { watchingChanged() }
    }

    public func endWatching() {
        watchers -= 1
        closedAt = clock.uptime
        if watchers == 0 { watchingChanged() }
    }

    func setPaused(_ paused: Bool) {
        guard isPaused != paused else { return }
        isPaused = paused
        // Its keys would go nowhere.
        if paused { endTrip() }
        watchingChanged()
    }

    private func watchingChanged() {
        lapse()
        // Whoever opens the page again may find the Mac in a better state.
        if isWatched { line?.mapFailures = 0 }
        restart()
    }

    /// Brings an app to the front. Shown at once: over a slow connection the answer is too late to
    /// feel like a button.
    func activate(_ app: MacState.App.ID) {
        if bringForward(app) { endTrip() }
    }

    @discardableResult
    private func bringForward(_ app: MacState.App.ID) -> Bool {
        guard MacCommand.isBundleID(app), state != nil, beforeWindowChange?() != false else { return false }
        state?.frontApp = app
        if let index = state?.apps.firstIndex(where: { $0.id == app }) { state?.apps[index].isHidden = false }
        request(.activate(app))
        changeSent()
        return true
    }

    func hide(_ app: MacState.App.ID) {
        guard MacCommand.isBundleID(app), let index = state?.apps.firstIndex(where: { $0.id == app }) else { return }
        guard beforeWindowChange?() != false else { return }
        state?.apps[index].isHidden = true
        // Another comes forward, and only the Mac knows which.
        if state?.frontApp == app { state?.frontApp = nil }
        request(.hide(app))
        changeSent()
    }

    /// Asks an app to quit. It goes from the list once it has: one with unsaved work asks on the Mac first.
    func quit(_ app: MacState.App.ID) {
        guard MacCommand.isBundleID(app), state?.apps.first(where: { $0.id == app })?.canQuit == true else { return }
        guard beforeWindowChange?() != false else { return }
        request(.quit(app))
        changeSent()
    }

    /// Puts the Mac to sleep, after the changes on their way, and calls `asleep` at once if it was asked
    /// to. One that gives no answer was: it can fall asleep before it does. A connection that had already
    /// ended gives none either, so it has to answer something else first. Calls `failed` where the Mac turned
    /// it down or could not be asked over a connection that still works.
    func sleep(then asleep: () -> Void, orElse failed: () -> Void = {}) async {
        guard state != nil, !isGoingToSleep, let line else { return }
        isGoingToSleep = true
        endTrip()
        defer { isGoingToSleep = false }
        guard await isReady(line) else { return }
        if case .none(let loss) = await reply(to: .look, on: line) {
            if line === self.line { lost(line, loss) }
            return
        }
        // More may have been asked for, or got stuck, meanwhile.
        guard await isReady(line) else { return }
        switch await reply(to: .sleep, on: line) {
        case .refused: failed()
        case .output(let output) where String(decoding: output, as: UTF8.self).contains(MacCommand.turnedDown): failed()
        case .output, .none: asleep()
        }
    }

    /// Whether the Mac's screen is locked, with `user`'s session on it, asked just now. `nil` without a clear
    /// answer within `patience`. Waits for nothing else that was asked.
    /// - Parameter byAccountName: See ``MacConsole/lock(for:byAccountName:from:)``.
    func screenLock(for user: String, byAccountName: Bool = false, within patience: Duration = MacDesk.patience) async -> ScreenLock? {
        await console(for: user, byAccountName: byAccountName, within: patience)?.lock
    }

    /// The same, with the process whose password field is open.
    func console(for user: String, byAccountName: Bool = false, within patience: Duration = MacDesk.patience) async -> MacConsole.Answer? {
        guard let line, !isGoingToSleep, case .output(let output) = await reply(to: .console, on: line, within: patience),
              line === self.line
        else { return nil }
        let answer = MacConsole.answer(for: user, byAccountName: byAccountName, from: output)
        if let answer { lastConsole = answer }
        return answer
    }

    /// The same and the app in front, in one answer. Waits for what MiniBook has on its way there, but not longer than
    /// `patience` in all, and goes on only while it `isWanted`. Either is `nil` without a clear answer.
    func consoleAndFront(for user: String, within patience: Duration, while isWanted: () -> Bool) async -> (console: MacConsole.Answer?, app: MacState.App.ID?) {
        guard let line else { return (nil, nil) }
        let end = clock.uptime + patience / .seconds(1)
        var left: Duration { .seconds(end - clock.uptime) }
        func isOn() -> Bool { line === self.line && !isPaused && !isGoingToSleep && !Task.isCancelled && isWanted() && left > .zero }
        while isOn() {
            if !isChangingApps {
                let moves = line.moves
                guard case .output(let output) = await reply(to: .consoleAndLook, on: line, within: left), isOn() else { break }
                if line.moves == moves, !isChangingApps {
                    let answer = (console: MacConsole.answer(for: user, from: MacCommand.consoleUsers(from: output)), app: MacCommand.state(from: output)?.frontApp)
                    if let app = answer.app { lastFront = app }
                    if let console = answer.console { lastConsole = console }
                    return answer
                }
            }
            try? await clock.sleep(for: min(Self.movingDelay, max(left, .zero)))
        }
        return (nil, nil)
    }

    /// Waits for the changes on their way, and says whether another request would still be sent.
    private func isReady(_ line: Line) async -> Bool {
        while let change = line.change { await change.value }
        return line === self.line && state != nil && line.overdue == 0
    }

    /// A shortcut that may have changed what is running was sent, or a change was asked for whose
    /// effect takes a moment.
    func changeSent() {
        acted = clock.uptime
        guard let line else { return }
        line.moves += 1
        restart(after: Self.settleDelay + .seconds(max(0, line.slidesEnd - clock.uptime)))
    }

    /// ⌘Tab was sent, and only the Mac knows which app that brought to the front.
    func switchedApps() {
        lapse()
        changeSent()
    }

    /// Control-Left or Control-Right was sent, and only the Mac knows which app is in front on the
    /// Space that brings on screen. Several sent quickly slide one after another.
    func stepped() {
        if let line {
            let now = clock.uptime, slide = Self.slideDelay / .seconds(1)
            line.slidesEnd = min(max(line.slidesEnd, now) + slide, now + Self.mostSlides * slide)
        }
        switchedApps()
    }

    /// The person clicked, scrolled or typed on the Mac. A Space they tapped just before is still gone to, but
    /// not much later, when it would take away what they are at. Control-Left, Control-Right or ⌘Tab of their
    /// own takes its place.
    func personActed(goesElsewhere: Bool = false) {
        acted = clock.uptime
        // Also called for the keys pressed on the way, and for what a paste held up from before the tap.
        guard !isPressing, sending.map({ !$0.isPressing && $0.taps == taps }) ?? true else { return }
        if goesElsewhere { endTrip() } else { hasActed = true }
    }

    /// When input was given. A paste may send it only later, when nothing else tells it from what came after a tap,
    /// or from the keys pressed on the way to a Space.
    struct Moment {
        fileprivate let taps: Int, isPressing: Bool
    }

    var moment: Moment { Moment(taps: taps, isPressing: isPressing) }

    /// Sends input that was given at `moment`.
    func sending(from moment: Moment, _ send: () -> Void) {
        let before = sending
        sending = moment
        defer { sending = before }
        send()
    }

    /// The person moved the pointer, on a display of the Mac's or on one not known to be.
    func pointerMoved(on display: @autoclosure () -> MacMap.Display.ID?) {
        if let pointedDisplay, display() != pointedDisplay { strays += 1 }
    }

    /// The app in front as last shown, unless the person has done something on the Mac about then or since.
    var shownFront: MacState.App.ID? { asked > acted + Self.settleDelay / .seconds(1) ? state?.frontApp : nil }

    private func lapse() {
        state?.frontApp = nil
        lapses += 1
    }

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
                _ = await self?.line?.mapLook?.value
            }
            while !Task.isCancelled {
                guard await self?.look() != nil else { return }
                // One after the other, so that a slow Mac is not asked for both at once.
                if !Task.isCancelled { _ = await self?.lookAtMap() }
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
        guard line === self.line, !isGoingToSleep || command != .look else { return }
        let lapses = lapses, asked = clock.uptime
        let reply = await reply(to: command, on: line)
        guard line === self.line, line.changes == changes else { return }
        if !hasReplied { hasReplied = true }
        switch reply {
        case .output(let output):
            if var found = MacCommand.state(from: output) {
                if !isWatched || lapses != self.lapses || asked < line.slidesEnd { found.frontApp = nil }
                line.hasAnswered = true
                line.isDoubtful = false
                line.isSuspect = false
                if state != found { state = found }
                self.asked = asked
                onAccent?(found.accent)
                fetchIcons(for: found, on: line)
            } else {
                if line.isDoubtful { state = nil }
                line.isDoubtful = true
            }
        case .refused:
            if line.isDoubtful { state = nil }
            line.isDoubtful = true
        case .none(let loss):
            lost(line, loss)
        }
    }

    private func lost(_ line: Line, _ loss: DeskLoss) {
        state = nil
        // Nobody misses what is not on screen. Whoever looks next finds out again.
        if isWatched, loss == .closed || line.isSuspect { onConnectionLost?(loss, line.hasAnswered) }
    }

    // MARK: The front window

    /// The app in front and the windows on screen, as the Mac tells them now.
    struct Front: Sendable {
        var app: MacState.App.ID
        var map: MacMap
    }

    /// The connection there is to ask over. Another after a reconnect.
    private(set) var connection: UUID?

    /// Asks over the connection there is, whether or not a view shows the apps, and changes nothing that one would
    /// show. Waits for what is on its way there and for windows to come to rest, but not longer than `patience` in
    /// all, and goes on only while it `isWanted`. `nil` without a clear answer: what was known before is no answer.
    func front(within patience: Duration, while isWanted: () -> Bool) async -> Front? {
        guard let line else { return nil }
        let end = clock.uptime + patience / .seconds(1)
        var left: Duration { .seconds(end - clock.uptime) }
        func isOn() -> Bool { line === self.line && !isPaused && !isGoingToSleep && !Task.isCancelled && isWanted() && left > .zero }
        while isOn() {
            if !isChangingApps {
                let moves = line.moves
                guard case .output(let apps) = await reply(to: .look, on: line, within: left, isExtra: true), isOn(),
                      let app = MacCommand.state(from: apps)?.frontApp,
                      // Documented calls tell it all, and each display's own.
                      case .output(let windows) = await reply(to: .map(everySpace: false), on: line, within: left), isOn() else { return nil }
                if line.moves == moves, !isChangingApps {
                    switch MacMap.reading(from: windows) {
                    case .map(let map):
                        lastFront = app
                        return Front(app: app, map: map)
                    case .unusable: return nil
                    case .moving: break
                    }
                }
            }
            try? await clock.sleep(for: min(Self.movingDelay, max(left, .zero)))
        }
        return nil
    }

    // MARK: Spaces

    /// Looks at the Spaces once while a view shows them or a tap on one needs it, or waits for the look under way.
    @discardableResult func lookAtMap() async -> MacMap.Reading? {
        guard let line, state != nil else { return nil }
        let look = line.mapLook ?? Task {
            while let change = line.change { await change.value }
            let reading = await readMap(on: line)
            line.mapLook = nil
            return reading
        }
        line.mapLook = look
        return await look.value
    }

    private func readMap(on line: Line) async -> MacMap.Reading? {
        let moves = line.moves
        /// `nil` where the answer, or none, says nothing of the script.
        func read(everySpace: Bool) async -> MacMap.Reading? {
            guard line === self.line, line.overdue == 0, !isGoingToSleep, isWatched || isFindingWay else { return nil }
            let reply = await reply(to: .map(everySpace: everySpace), on: line)
            guard line === self.line, line.moves == moves, isWatched || isFindingWay else { return nil }
            return switch reply {
            case .output(let output): MacMap.reading(from: output)
            case .none(.closed): nil
            case .none(.silent), .refused: .unusable
            }
        }
        if MacSpacesScript.source != nil, line.mapFailures < Self.mapAttempts {
            guard let reading = await read(everySpace: true) else { return nil }
            switch reading {
            case .map(let found) where found.showsEverySpace:
                line.mapFailures = 0
                show(found)
                return reading
            case .moving:
                hasMapReply = true
                return reading
            case .map, .unusable:
                line.mapFailures += 1
                // One can be bad luck.
                if map?.showsEverySpace == true, line.mapFailures == 1 { return reading }
                if case .map(let found) = reading {
                    show(found)
                    return reading
                }
            }
        }
        guard let reading = await read(everySpace: false) else { return nil }
        switch reading {
        case .map(let found):
            line.shownFailures = 0
            show(found)
        case .moving:
            hasMapReply = true
        case .unusable:
            line.shownFailures += 1
            if line.shownFailures > 1 { map = nil }
            hasMapReply = true
        }
        return reading
    }

    /// The last answer to whether Control-Left and Control-Right move between Spaces, until somebody was
    /// told that they do not.
    @ObservationIgnored private var canStep: Bool?
    /// A Mac that gave no clear answer is not asked again.
    @ObservationIgnored private var hasAskedAboutSteps = false

    /// Whether to tell the person that the Mac's shortcuts for the Space beside this one are off: they pressed
    /// one with a button named after it. Goes by what the page has seen, and only without that asks the Mac, if
    /// it `mayAsk`. `false` where it is not known, or the Mac's apps are no longer shown.
    func shouldExplainSteps(mayAsk: Bool) async -> Bool {
        guard let line else { return false }
        if canStep == nil, mayAsk, MacSpacesScript.steps != nil, !hasAskedAboutSteps, line.overdue == 0, !isGoingToSleep {
            hasAskedAboutSteps = true
            guard case .output(let output) = await reply(to: .steps, on: line), line === self.line else { return false }
            canStep = MacCommand.canStep(from: output)
        }
        return canStep == false
    }

    /// The person was told that the shortcuts are off, and may turn them on: what was known no longer holds.
    func stepsExplained() {
        canStep = nil
        hasAskedAboutSteps = false
    }

    private func show(_ found: MacMap) {
        canStep = found.canStep
        if map != found { map = found }
        if !hasMapReply { hasMapReply = true }
    }

    @ObservationIgnored private var trip: Task<Void, Never>?
    /// The app to bring to the front at the ``destination``.
    @ObservationIgnored private var passenger: MacState.App.ID?
    /// The ``destination`` was tapped, and where the Mac is now has not been found out since.
    @ObservationIgnored private var isFindingWay = false
    /// How often a Space was tapped.
    @ObservationIgnored private var taps = 0
    /// The ``AppClock/uptime`` when one last was.
    @ObservationIgnored private var tappedAt = 0.0
    /// The person has done something else on the Mac since.
    @ObservationIgnored private var hasActed = false
    /// An arrow is being pressed on the way to the ``destination``.
    @ObservationIgnored private var isPressing = false
    /// Of the input being sent, where a paste held it up.
    @ObservationIgnored private var sending: Moment?
    /// The display the pointer has to be on for the arrows on the way to the ``destination``, on a Mac with several.
    @ObservationIgnored private var pointedDisplay: MacMap.Display.ID?
    /// How often the person moved the pointer while it had to be there, other than on that display.
    @ObservationIgnored private var strays = 0

    /// Goes to a Space, and brings an app to the front there. A tap on another Space meanwhile goes
    /// there instead.
    func go(to space: MacMap.Space.ID, bringing app: MacState.App.ID? = nil) {
        guard let line, let map, map.display(of: space) != nil else { return }
        guard map.showsEverySpace else {
            // The only ones shown are on screen.
            if let app { activate(app) }
            return
        }
        // No need to know where the Mac is now: this leads there from anywhere.
        if trip == nil, let app, map.isCurrent(space), map.leads(app, to: space) {
            bringForward(app)
            return
        }
        // Control-arrows travel in order with the other keys. Bringing an app forward uses SSH.
        switch map.route(to: space, for: app) {
        case nil: break
        case .steps, .here:
            if app != nil, beforeWindowChange?() == false { return }
        case .app:
            guard beforeWindowChange?() != false else { return }
        }
        destination = space
        passenger = app
        isFindingWay = true
        taps += 1
        (tappedAt, hasActed) = (clock.uptime, false)
        // A look already on its way may have seen the Mac somewhere else.
        line.moves += 1
        guard trip == nil else { return }
        trip = Task { [weak self] in await self?.travel(on: line) }
    }

    /// Whether a Space is on its display's screen, or will be when the way there ends.
    public func isShown(_ space: MacMap.Space.ID, on display: MacMap.Display) -> Bool {
        guard let destination, display.spaces.contains(where: { $0.id == destination }) else { return display.current == space }
        return space == destination
    }

    /// Finds out where the Mac is, presses the keys that lead from there to the ``destination``, and
    /// waits until it has come to rest. They are pressed once for each Space tapped: a Mac that is
    /// somewhere else after that is slow, or being used, and more keys could go too far. Where another is
    /// tapped on the way no more are pressed for the one before.
    ///
    /// Where the page is closed meanwhile to see where they lead, that much is still done, and no more.
    private func travel(on line: Line) async {
        /// The app brought forward last, unless keys were pressed since.
        var brought: MacState.App.ID?
        /// The Space that all was done for that can be.
        var tried: MacMap.Space.ID?
        var hasPressed = false, isGivenUp = false, hasLookedAgain = false
        while !isGivenUp {
            let tap = taps
            guard let map = await settledMap(on: line) else {
                guard !Task.isCancelled else { return }
                // Only the look before this tap came to nothing.
                if taps != tap { continue }
                isGivenUp = destination != tried
                break
            }
            guard !Task.isCancelled, let space = destination else { return }
            if space == tried {
                guard !map.isCurrent(space) else { break }
                guard hasLookedAgain else {
                    // A slow one may be about to.
                    hasLookedAgain = true
                    try? await clock.sleep(for: Self.slideDelay)
                    continue
                }
                isGivenUp = true
                break
            }
            hasLookedAgain = false
            isFindingWay = false
            guard let route = map.route(to: space, for: passenger) else {
                // Unless it is gone: then its app may be somewhere else.
                if map.display(of: space) != nil {
                    passenger = nil
                    onNoWay?()
                }
                break
            }
            if route == .here, passenger == nil || !isTooLate { break }
            guard !isTooLate else {
                isGivenUp = true
                break
            }
            switch route {
            case .here: break
            case .app(let app):
                guard bringForward(app) else { return endTrip() }
                brought = app
                tried = space
            case .steps(let count, let display):
                tried = nil
                switch await press(count, to: space, pointingOn: map.displays.count > 1 ? display.id : nil, on: line, hasPressed: &hasPressed) {
                case .done: tried = space
                case .overtaken: break
                case .failed: isGivenUp = true
                case .ended: return
                }
                if hasPressed { brought = nil }
            }
        }
        guard !Task.isCancelled else { return }
        // With the Mac on its Space the app takes it nowhere, however long that took.
        let app = isGivenUp && isTooLate ? nil : passenger
        endTrip()
        if isGivenUp { onNotReached?() }
        // Even where the Space could not be reached: the app takes the Mac to its windows.
        if let app, app != brought { bringForward(app) } else if brought == nil, hasPressed { switchedApps() }
    }

    /// The Space last tapped would come as a surprise by now: the person is done with the page.
    private var isTooLate: Bool {
        !isWatched && clock.uptime - closedAt > Self.closedPatience / .seconds(1)
            || hasActed && clock.uptime - tappedAt > Self.busyPatience / .seconds(1)
    }

    private enum Pressing {
        case done
        /// Another Space is the ``destination`` now, or the Mac may be on another than the way began at.
        case overtaken
        case failed
        /// The trip has ended.
        case ended
    }

    /// Presses the arrow `count` times, or the other for less than none, with the pointer on a display: the
    /// Mac moves the Spaces of the one that has it. It is put there again where the person moves it away.
    private func press(
        _ count: Int, to space: MacMap.Space.ID, pointingOn display: MacMap.Display.ID?, on line: Line, hasPressed: inout Bool
    ) async -> Pressing {
        pointedDisplay = display
        defer { if !Task.isCancelled { pointedDisplay = nil } }
        /// The value of ``strays`` with the pointer still there.
        var pointed: Int?, pointings = 0
        let began = clock.uptime
        /// The line's `moves` with only the arrows pressed here since the way was found.
        var moves = line.moves
        for index in 0..<abs(count) {
            var wasHeldUp = false
            while true {
                var isReady = true
                if areKeysHeldUp?() == true {
                    // Behind a paste they could come after the trip has ended.
                    wasHeldUp = true
                    try? await clock.sleep(for: Self.stepGap)
                    isReady = clock.uptime - began < Self.patience / .seconds(1)
                } else if wasHeldUp, index == 0 || line.moves != moves {
                    // What the paste held up from before the tap came first, and can have taken the Mac to another
                    // Space. After an arrow of its own only if it did: a slow Mac would be given that one twice.
                    if line.moves != moves { try? await clock.sleep(for: Self.settleDelay) }
                    guard !Task.isCancelled else { return .ended }
                    // Also with the page closed meanwhile.
                    isFindingWay = true
                    return .overtaken
                } else if let display, pointed != strays {
                    guard pointings < Self.mostPointings else { return .failed }
                    pointings += 1
                    let before = strays
                    isReady = await point(to: display, on: line)
                    pointed = before
                } else {
                    break
                }
                guard !Task.isCancelled else { return .ended }
                guard destination == space else { return .overtaken }
                guard isReady, !isTooLate else { return .failed }
            }
            isPressing = true
            pressArrow?(count < 0 ? .previous : .next)
            isPressing = false
            moves = line.moves
            hasPressed = true
            try? await clock.sleep(for: Self.stepGap)
            guard !Task.isCancelled else { return .ended }
            guard destination == space || index == abs(count) - 1 else { return .overtaken }
        }
        return .done
    }

    /// Puts the pointer on a display, after it has gone where it was last asked to, also by a trip that has
    /// ended since: that could still take it away again.
    private func point(to display: MacMap.Display.ID, on line: Line) async -> Bool {
        while let pointing = line.pointing { _ = await pointing.value }
        guard !Task.isCancelled else { return false }
        let pointing = Task {
            defer { line.pointing = nil }
            guard case .output(let output) = await reply(to: .point(display), on: line) else { return false }
            return String(decoding: output, as: UTF8.self).contains(MacCommand.there)
        }
        line.pointing = pointing
        return await pointing.value
    }

    /// The Mac's Spaces once no slide is on its way, if it tells of them.
    private func settledMap(on line: Line) async -> MacMap? {
        for _ in 0..<8 {
            let slides = line.slidesEnd - clock.uptime
            if slides > 0 { try? await clock.sleep(for: .seconds(slides)) }
            guard !Task.isCancelled, isWatched || isFindingWay else { return nil }
            switch await lookAtMap() {
            case .map(let found): return found.showsEverySpace ? found : nil
            case .unusable: return nil
            // Keys pressed much later, with the page gone, would come as a surprise.
            case .moving where !isWatched: return nil
            case .moving, nil: try? await clock.sleep(for: Self.movingDelay)
            }
        }
        return nil
    }

    /// Presses no more keys on the way to a Space.
    func endTrip() {
        trip?.cancel()
        trip = nil
        destination = nil
        passenger = nil
        isFindingWay = false
        pointedDisplay = nil
    }

    /// Another app is about to be in front, because of a Space or an app chosen here or an arrow pressed.
    var isChangingApps: Bool { destination != nil || line.map { $0.change != nil || clock.uptime < $0.slidesEnd } ?? false }

    // MARK: Icons

    func forgetIcons() {
        icons = [:]
        outdatedIcons = []
    }

    /// Shows the saved icons of the apps that have none yet, and asks for the others, a few at a time,
    /// one request after another. An app without a version could have changed since the last connection.
    private func fetchIcons(for state: MacState, on line: Line) {
        guard line.iconFetch == nil, line.iconFailures < Self.iconAttempts else { return }
        let wanted = state.apps.filter {
            (icons[$0.id] == nil || outdatedIcons.contains($0.id) || $0.version == nil) && !line.iconsAsked.contains($0.id)
        }
        guard !wanted.isEmpty else { return }
        let unseen = wanted.filter { icons[$0.id] == nil }, now = clock.now
        line.iconFetch = Task { [weak self] in
            var missing = wanted
            if !unseen.isEmpty, let saved = await self?.savedIcons?()?.icons(of: unseen, now: now) {
                guard let self, line === self.line else { return }
                self.icons.merge(saved.mapValues(\.png)) { seen, _ in seen }
                self.outdatedIcons.formUnion(saved.filter(\.value.isOutdated).keys)
                missing.removeAll { saved[$0.id]?.isOutdated == false }
            }
            var isComplete = true
            for batch in stride(from: 0, to: missing.count, by: MacCommand.iconsPerRequest).map({ Array(missing[$0..<min($0 + MacCommand.iconsPerRequest, missing.count)]) }) {
                guard let self, line === self.line, !Task.isCancelled else { return }
                // Not asked while a look is overdue: after the next one that comes.
                guard line.overdue == 0, !self.isGoingToSleep else {
                    isComplete = false
                    break
                }
                let asked = batch.map(\.id)
                let reply = await self.reply(to: .icons(asked), on: line)
                guard line === self.line else { return }
                guard case .output(let output) = reply else {
                    // Asked for again after the next look, a few times.
                    line.iconFailures += 1
                    isComplete = false
                    break
                }
                // An app the Mac has no icon for is not asked about again.
                line.iconsAsked.formUnion(asked)
                let found = MacCommand.icons(from: output, asked: Set(asked))
                self.icons.merge(found) { _, new in new }
                self.outdatedIcons.subtract(asked)
                self.savedIcons?()?.keep(found, of: batch)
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
        case none(DeskLoss)
    }

    /// Never waits longer than ``patience``, even for a command that ignores being cancelled. Icons,
    /// slow to draw and asked for one batch at a time, have ``iconPatience``. They and the Spaces hold
    /// up nothing else, and neither does one that is `isExtra`.
    private func reply(to command: MacCommand, on line: Line, within patience: Duration = MacDesk.patience, isExtra: Bool = false) async -> Reply {
        // Another would only wait behind it.
        guard line.overdue == 0 else { return .none(.silent) }
        let isIcons = if case .icons = command { true } else { false }
        let holdsUpNothing = switch command {
        case .icons, .map, .point, .steps, .console, .consoleAndLook: true
        default: isExtra
        }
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
            try await clock.sleep(for: isIcons ? Self.iconPatience : patience)
            reply.yield(.none(.silent))
            guard !holdsUpNothing else { return }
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

extension ScriptedMac.Mac {
    private static let safari = "com.apple.Safari", mail = "com.apple.mail", xcode = "com.apple.dt.Xcode", music = "com.apple.Music"
    private static let messages = "com.apple.MobileSMS", finder = "com.apple.finder"

    static var fourSpaces: Self {
        var mac = Self()
        mac.displays[0].spaces += [
            .init(id: 2, isFullScreen: true, windows: [.init(id: 21, app: music, frame: (0, 0, 1512, 982))]),
            .init(id: 3, windows: [.init(id: 31, app: xcode, frame: (0, 40, 1060, 900)), .init(id: 32, app: finder, frame: (1040, 90, 440, 620))]),
            .init(id: 4),
        ]
        return mac
    }

    /// With one that has more windows than its card has room for.
    static var eightSpaces: Self {
        var mac = fourSpaces
        mac.displays[0].spaces += [
            .init(id: 5, windows: [
                .init(id: 51, app: messages, frame: (420, 60, 900, 640)), .init(id: 52, app: finder, frame: (60, 80, 620, 420)),
                .init(id: 53, app: safari, frame: (740, 380, 720, 540)), .init(id: 54, app: mail, frame: (90, 540, 420, 380)),
                .init(id: 55, app: xcode, frame: (380, 420, 640, 500)), .init(id: 56, app: finder, frame: (1040, 90, 440, 330)),
                .init(id: 57, app: safari, frame: (1000, 620, 480, 320)),
            ]),
            .init(id: 6, windows: [.init(id: 61, app: messages, frame: (90, 120, 720, 560))]),
            .init(id: 7),
            .init(id: 8, windows: [.init(id: 81, app: finder, frame: (200, 120, 1100, 760))]),
        ]
        return mac
    }

    static var twoDisplays: Self {
        var mac = fourSpaces
        mac.displays.append(.init(
            id: "D1", name: "Studio Display", frame: (1512, -200, 2560, 1440),
            spaces: [
                .init(id: 5, windows: [.init(id: 51, app: xcode, frame: (40, 60, 1500, 1320)), .init(id: 52, app: messages, frame: (1640, 740, 820, 600))]),
                .init(id: 6, windows: [.init(id: 61, app: finder, frame: (300, 200, 1700, 1000))]),
                .init(id: 7),
                .init(id: 8, windows: [.init(id: 81, app: messages, frame: (500, 180, 1200, 900))]),
            ],
            current: 5
        ))
        return mac
    }
}

/// A Mac that exists only in memory, for tests and the simulated environment. It answers
/// ``MacCommand``s as `lsappinfo`, `open`, `pmset` and `osascript` would, and notes what it was asked.
final class ScriptedMac: Sendable {
    struct App: Sendable {
        var id: String
        var name: String
        var isHidden = false
        var version: String? = "1.0"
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
        /// The accent colour's number. `nil` for Multicolor.
        var accent: Int?
        var isAsleep = false
        /// Whose session is on the Mac's screen, and whether it is locked.
        var user = "demo", fullName: String?, isLocked = false
        /// Whether a password field is open: the lock screen's, or an app's.
        /// The lock screen's opens by itself unless this says otherwise.
        var asksForPassword: Bool?
        /// The process whose password field that is.
        var fieldOwner = 168
        /// A second session, and the process whose password field is open there.
        var behind: (user: String, fieldOwner: Int?)?
        /// The Spaces of each display, and the windows on them.
        var displays = [Display()]
        /// Which display the pointer is on.
        var pointer = 0
        /// The pointer stays where it is.
        var holdsPointer = false
        /// Control-Left and Control-Right move between Spaces, and apps in front bring theirs.
        var canStep = true, followsApps = true
        var isInMissionControl = false
        /// What the undocumented calls answer: nothing, once a macOS has changed them.
        var tellsEverySpace = true
        /// Every command line run, in order.
        var asked: [String] = []
    }

    struct Display: Sendable {
        var id = "D0"
        var name = "Built-in Retina Display"
        var frame = (x: 0.0, y: 0.0, width: 1512.0, height: 982.0)
        var spaces = [Space(id: 1, windows: [Window(id: 11, app: "com.apple.Safari"), Window(id: 12, app: "com.apple.mail", frame: (700, 180, 760, 640))])]
        var current = 1
    }

    struct Space: Sendable {
        var id: Int
        var isFullScreen = false
        /// Front to back.
        var windows: [Window] = []
    }

    struct Window: Sendable {
        var id: Int
        var app: String
        var frame = (60.0, 70.0, 980.0, 760.0)
        var isMinimized = false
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
            if command == MacCommand.console.commandLine || command == MacCommand.consoleAndLook.commandLine {
                var session: [String: Any] = ["kCGSSessionOnConsoleKey": true, "kCGSessionLoginDoneKey": true, "kCGSSessionUserNameKey": mac.user]
                session["kCGSessionLongUserNameKey"] = mac.fullName
                if mac.isLocked { session["CGSSessionScreenIsLocked"] = true }
                if mac.asksForPassword ?? mac.isLocked { session["kCGSSessionSecureInputPID"] = mac.fieldOwner }
                var sessions = [session]
                if let behind = mac.behind {
                    var other: [String: Any] = ["kCGSSessionOnConsoleKey": false, "kCGSessionLoginDoneKey": true, "kCGSSessionUserNameKey": behind.user]
                    other["kCGSSessionSecureInputPID"] = behind.fieldOwner
                    sessions.append(other)
                }
                let console = (try? PropertyListSerialization.data(fromPropertyList: sessions, format: .xml, options: 0)) ?? Data()
                return command == MacCommand.console.commandLine ? console : console + Data(Self.answer(for: mac).utf8)
            }
            if command.contains("CGWindowListCopyWindowInfo") {
                let everySpace = MacSpacesScript.source.map(command.contains) ?? false
                return Self.map(of: mac, everySpace: everySpace && mac.tellsEverySpace)
            }
            if command == MacCommand.steps.commandLine { return Data("\(mac.canStep)\n".utf8) }
            if mac.holdsPointer, command.contains("CGWarpMouseCursorPosition") { return Data() }
            if command.contains("CGWarpMouseCursorPosition") {
                guard let index = mac.displays.firstIndex(where: { command.contains("screen.id === \"\($0.id)\"") }) else { return Data() }
                mac.pointer = index
                return Data(MacCommand.there.utf8)
            }
            if command.contains("URLForApplicationWithBundleIdentifier") {
                return Self.icons(asked: command, of: mac.apps + Self.installed)
            }
            Self.follow(command, on: &mac)
            return Data(Self.answer(for: mac).utf8)
        }
    }

    /// Control-Left or Control-Right was pressed in the session.
    func press(_ step: MacSpaceStep) {
        mac.withLock { mac in
            guard mac.canStep, !mac.isAsleep, mac.displays.indices.contains(mac.pointer) else { return }
            let display = mac.displays[mac.pointer]
            guard let here = display.spaces.firstIndex(where: { $0.id == display.current }) else { return }
            let there = here + (step == .next ? 1 : -1)
            guard display.spaces.indices.contains(there) else { return }
            mac.displays[mac.pointer].current = display.spaces[there].id
            if let front = display.spaces[there].windows.first(where: { !$0.isMinimized }) { mac.front = front.app }
        }
    }

    /// Follows Control-Left and Control-Right in a simulated session.
    func play(on session: SimulatedSession) {
        Task { [weak session, self] in
            var seen = 0
            while true {
                try? await Task.sleep(for: .milliseconds(100))
                // Held only for a moment at a time, so one let go of ends this too.
                guard let session, !session.state.isDisconnected else { return }
                let input = session.receivedInput
                for case .key(let key) in input.dropFirst(seen) where key.phase == .down && key.modifiers.hasControl {
                    if key.key == .leftArrow { press(.previous) } else if key.key == .rightArrow { press(.next) }
                }
                seen = input.count
            }
        }
    }

    func change(_ body: @Sendable (inout Mac) -> Void) { mac.withLock { body(&$0) } }

    /// The answer to ``MacMap/script(everySpace:)``.
    private static func map(of mac: Mac, everySpace: Bool) -> Data {
        let hidden = Set(mac.apps.filter(\.isHidden).map(\.id))
        let windows = mac.displays.flatMap { display in
            display.spaces.flatMap { space in
                space.windows.filter { !hidden.contains($0.app) }.map { window -> [String: Any] in
                    [
                        "id": window.id, "app": window.app, "isOnScreen": space.id == display.current && !window.isMinimized,
                        "frame": [window.frame.0 + display.frame.x, window.frame.1 + display.frame.y, window.frame.2, window.frame.3],
                    ]
                }
            }
        }
        let spaces = mac.displays.map { display -> [String: Any] in
            [
                "display": display.id, "current": display.current,
                "all": display.spaces.map { ["id": $0.id, "kind": $0.isFullScreen ? 4 : 0, "windows": $0.windows.filter { !$0.isMinimized }.map(\.id)] },
            ]
        }
        let answer: [String: Any] = [
            "displays": mac.displays.map { ["id": $0.id, "name": $0.name, "isBuiltIn": $0.id == "D0", "frame": [$0.frame.x, $0.frame.y, $0.frame.width, $0.frame.height]] },
            "windows": windows, "spaces": everySpace ? spaces : NSNull(),
            "isMoving": mac.isInMissionControl, "canStep": mac.canStep, "followsApps": mac.followsApps,
        ]
        return (try? JSONSerialization.data(withJSONObject: answer)) ?? Data()
    }

    private static func follow(_ command: String, on mac: inout Mac) {
        if let match = command.firstMatch(of: /open -b "([^"]+)"/) {
            let id = String(match.1)
            if !mac.apps.contains(where: { $0.id == id }), let app = installed.first(where: { $0.id == id }) { mac.apps.append(app) }
            guard let index = mac.apps.firstIndex(where: { $0.id == id }) else { return }
            mac.apps[index].isHidden = false
            mac.front = id
            guard mac.followsApps else { return }
            for index in mac.displays.indices {
                let places = mac.displays[index].spaces.filter { $0.windows.contains { $0.app == id && !$0.isMinimized } }.map(\.id)
                if let place = places.first, !places.contains(mac.displays[index].current) { mac.displays[index].current = place }
            }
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
        var text = "minibook-accent\n" + (mac.accent.map { "\($0)\n" } ?? "") + "minibook-apps\n"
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
                pid = \(500 + index) type="Foreground" flavor=3 Version=\(app.version.map { "\"\($0)\"" } ?? "[ NULL ]") fileType="APPL" creator="????" Arch=ARM64 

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
            icon(initial: String(app.name.prefix(1)), color: app.color).map { "\(app.id)\t\($0.base64EncodedString())" }
        }
        return Data(lines.joined(separator: "\n").utf8)
    }

    /// A rounded square of the app's colour with its initial, as a PNG file.
    static func icon(initial: String, color: (Double, Double, Double)) -> Data? {
        let side = MacCommand.iconSide
        guard let context = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        let inset = CGFloat(side) * 0.1
        let square = CGRect(x: 0, y: 0, width: side, height: side).insetBy(dx: inset, dy: inset)
        context.addPath(CGPath(roundedRect: square, cornerWidth: square.width * 0.225, cornerHeight: square.width * 0.225, transform: nil))
        context.setFillColor(CGColor(srgbRed: color.0, green: color.1, blue: color.2, alpha: 1))
        context.fillPath()
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, square.height * 0.55, nil)
        let text = NSAttributedString(string: initial, attributes: [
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
    /// Give up the icon row only if doing so makes room for the Mac's actions and trackpad.
    public static func keepsAppRow(inDeckOf height: Double) -> Bool {
        appsHeight(inDeckOf: height - SessionLayout.appRow) != nil || appsHeight(inDeckOf: height) == nil
    }

    /// The height of the Apps page's apps above its keys in a deck this tall: the map's, or none
    /// where only the keys and the trackpad fit. `nil` where not even those do.
    public static func appsHeight(inDeckOf height: Double) -> Double? {
        cardsHeight(inDeckOf: height) ?? (height >= actionsHeight + DeckLayout.minimumPadHeight + 2 * rowSpacing ? 0 : nil)
    }
}
