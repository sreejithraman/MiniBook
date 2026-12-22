// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
public import RemoteDesktopInteraction

/// A Mac's Spaces with the windows on them, at one moment. Where the Mac tells only what documented
/// calls do, just the Space each display shows, and which apps have windows that are elsewhere.
public struct MacMap: Sendable, Hashable {
    public struct Window: Sendable, Hashable, Identifiable {
        public var id: Int
        public var app: MacState.App.ID
        /// In points, from the top left of the Space's display.
        public var frame: ViewRect
    }

    public struct Space: Sendable, Hashable, Identifiable {
        public enum Kind: Sendable, Hashable {
            /// Numbered as Mission Control numbers them, over all displays.
            case desktop(Int)
            case fullScreen
            /// On screen, and that is all there is to know of it.
            case shown
        }

        public var id: Int
        public var kind: Kind
        /// Front to back, without those in the Dock or of hidden apps.
        public var windows: [Window]

        /// Each app once, in the order of its frontmost window.
        public var apps: [MacState.App.ID] {
            windows.reduce(into: []) { apps, window in if !apps.contains(window.app) { apps.append(window.app) } }
        }
    }

    public struct Display: Sendable, Hashable, Identifiable {
        public var id: String
        /// As System Settings names it.
        public var name: String
        /// A MacBook's own, or an iMac's.
        public var isBuiltIn: Bool
        /// In the Mac's own coordinates.
        var frame: ViewRect
        /// In points.
        public var size: ViewSize { frame.size }
        /// In the order Control-Left and Control-Right go through them.
        public var spaces: [Space]
        public var current: Space.ID
    }

    /// Never empty.
    public var displays: [Display]
    /// The apps with a window that is not on screen, where that is all the Mac tells of other Spaces:
    /// it may be on one of them, or in the Dock. `nil` where every Space is in ``displays``.
    public var elsewhere: [MacState.App.ID]?
    /// The display with the pointer, which is the one Control-Left and Control-Right act on.
    var pointerDisplay: Display.ID?
    /// Control-Left and Control-Right move between Spaces. They can be turned off, or be other keys,
    /// in the Mac's settings.
    public var canStep = true
    /// Bringing an app to the front goes to a Space with its windows. This can be turned off too.
    var followsApps = true

    public var showsEverySpace: Bool { elsewhere == nil }

    public func isCurrent(_ space: Space.ID) -> Bool { displays.contains { $0.current == space } }

    func display(of space: Space.ID) -> Display? { displays.first { $0.spaces.contains { $0.id == space } } }

    /// How to get to a Space.
    enum Route: Sendable, Hashable {
        case here
        /// This many presses of Control-Right, or of Control-Left below zero, with the pointer on the display.
        case steps(Int, on: Display)
        /// Bringing this app to the front goes there.
        case app(MacState.App.ID)
    }

    /// `nil` where there is no way from here. `app` is one to bring to the front there.
    func route(to space: Space.ID, for app: MacState.App.ID? = nil) -> Route? {
        guard let display = display(of: space), let there = display.spaces.firstIndex(where: { $0.id == space }) else { return nil }
        if display.current == space { return .here }
        // One slide, however many Spaces are between. It goes to a Space of the app's own choosing
        // where the app has windows on several.
        if let app, followsApps, isOnly(app, on: space) { return .app(app) }
        if canStep, let here = display.spaces.firstIndex(where: { $0.id == display.current }) { return .steps(there - here, on: display) }
        guard followsApps else { return nil }
        return display.spaces[there].apps.first { isOnly($0, on: space) }.map(Route.app)
    }

    /// Whether a tap on the Space's card would get there.
    public func canGo(to space: Space.ID) -> Bool { route(to: space) != nil }

    private func isOnly(_ app: MacState.App.ID, on space: Space.ID) -> Bool {
        let places = displays.flatMap(\.spaces).filter { $0.windows.contains { $0.app == app } }
        return places.map(\.id) == [space]
    }
}

/// Where Control-Left and Control-Right go from the Space on screen.
public enum MacSpaceStep: Sendable, CaseIterable {
    case previous
    case next

    public var shortcut: Shortcut {
        switch self {
        case .previous:
            Shortcut(id: "mac.previousSpace", title: String(localized: "Previous Space", bundle: #bundle), category: .windows, modifiers: .leftControl, key: .leftArrow)
        case .next:
            Shortcut(id: "mac.nextSpace", title: String(localized: "Next Space", bundle: #bundle), category: .windows, modifiers: .leftControl, key: .rightArrow)
        }
    }
}

// MARK: Asking the Mac

extension MacMap {
    /// What one look at the Mac's Spaces came to.
    enum Reading: Sendable, Hashable {
        case map(MacMap)
        /// Windows are on their way between places, or shrunk into Mission Control: where they seem to
        /// be is not where they are.
        case moving
        case unusable
    }

    /// More than fit on a Mac, so that an answer cannot fill the page or the memory.
    static let mostSpaces = 128, mostWindows = 1000, mostDisplays = 16
    /// Less is a menu bar's or a shadow's window, or some other help to a real one.
    private static let leastWindow = 50.0

    /// The script for `osascript -l JavaScript`. Without `everySpace` it has only documented calls.
    ///
    /// Titles are never asked for. A script that hangs is ended by its own alarm, so that nothing is
    /// left running on the Mac.
    static func script(everySpace: Bool) -> String {
        """
        ObjC.import("AppKit"); ObjC.import("CoreGraphics"); ObjC.import("ColorSync");
        ObjC.bindFunction("alarm", ["unsigned int", ["unsigned int"]]);
        $.alarm(\(alarm));
        function list(option) { return ObjC.deepUnwrap(ObjC.castRefToObject($.CGWindowListCopyWindowInfo(option, 0))) || []; }
        function place(window) { var bounds = window.kCGWindowBounds; return [bounds.X, bounds.Y, bounds.Width, bounds.Height]; }
        function places(windows) { return JSON.stringify(windows.filter(function (window) { return window.kCGWindowLayer === 0; }).map(function (window) { return [window.kCGWindowNumber, place(window)]; })); }
        var owners = {};
        function owner(window) {
            var pid = window.kCGWindowOwnerPID;
            if (!owners[pid]) {
                var app = $.NSRunningApplication.runningApplicationWithProcessIdentifier(pid);
                owners[pid] = app.isNil() ? {} : { id: ObjC.unwrap(app.bundleIdentifier), isShown: app.activationPolicy === $.NSApplicationActivationPolicyRegular && !app.hidden };
            }
            return owners[pid];
        }
        var displays = [], screens = $.NSScreen.screens;
        for (var i = 0; i < screens.count; i++) {
            var screen = screens.objectAtIndex(i), number = ObjC.unwrap(screen.deviceDescription.objectForKey("NSScreenNumber")), bounds = $.CGDisplayBounds(number);
            var id = $.CGDisplayCreateUUIDFromDisplayID(number);
            // A display just connected or removed has none, and asking for its text would crash.
            if (ObjC.castRefToObject(id).isNil()) continue;
            displays.push({
                id: ObjC.castRefToObject($.CFUUIDCreateString(null, id)).js, name: screen.localizedName.js, isBuiltIn: !!$.CGDisplayIsBuiltin(number),
                frame: [bounds.origin.x, bounds.origin.y, bounds.size.width, bounds.size.height]
            });
        }
        var spaces = null, before = places(list(1));
        try {
        \(everySpace ? MacSpacesScript.source ?? "" : "")
        } catch (error) { spaces = null; }
        $.NSThread.sleepForTimeInterval(0.1);
        var shown = list(1), pointer = $.CGEventGetLocation($.CGEventCreate(null));
        var isCovered = shown.some(function (window) {
            var id = owner(window).id, bounds = place(window);
            return (id === "com.apple.dock" || id === "com.apple.WindowManager") && window.kCGWindowLayer > 0 && window.kCGWindowLayer < 20
                && displays.some(function (display) { return bounds[2] >= display.frame[2] && bounds[3] >= display.frame[3]; });
        });
        var numbers = {};
        shown.forEach(function (window) { numbers[window.kCGWindowNumber] = true; });
        var windows = shown.concat(list(0).filter(function (window) { return !numbers[window.kCGWindowNumber]; })).filter(function (window) {
            return window.kCGWindowLayer === 0 && window.kCGWindowAlpha > 0 && owner(window).id && owner(window).isShown;
        }).map(function (window) {
            return { id: window.kCGWindowNumber, app: owner(window).id, frame: place(window), isOnScreen: !!numbers[window.kCGWindowNumber] };
        });
        var keys = ObjC.deepUnwrap($.NSUserDefaults.alloc.initWithSuiteName("com.apple.symbolichotkeys").dictionaryForKey("AppleSymbolicHotKeys")) || {};
        function isArrow(number, code) {
            var key = keys[number], parameters = key && key.value && key.value.parameters;
            return !key || !!key.enabled && (!parameters || parameters[1] === code && (parameters[2] & 0x1E0000) === 0x40000);
        }
        JSON.stringify({
            displays: displays, spaces: spaces, windows: windows, pointer: [pointer.x, pointer.y],
            isMoving: isCovered || before !== places(shown), canStep: isArrow(79, 123) && isArrow(81, 124),
            followsApps: ObjC.unwrap($.NSUserDefaults.standardUserDefaults.objectForKey("AppleSpacesSwitchOnActivate")) !== false
        });
        """
    }

    /// Seconds until a script that has not ended is ended. Less than ``MacDesk/patience``.
    static let alarm = 6

    /// The Mac's answer, as ``script(everySpace:)`` prints it.
    private struct Answer: Decodable {
        struct Display: Decodable {
            var id: String
            var name: String
            var isBuiltIn: Bool
            var frame: [Double]
        }

        struct Window: Decodable {
            var id: Int
            var app: String
            var frame: [Double]
            var isOnScreen: Bool
        }

        struct Spaces: Decodable {
            struct Space: Decodable {
                var id: Int
                var kind: Int
                var windows: [Int]
            }

            var display: String
            var current: Int
            var all: [Space]
        }

        var displays: [Display]
        var windows: [Window]
        var pointer: [Double]
        var isMoving: Bool
        var canStep: Bool
        var followsApps: Bool
        /// `nil` also where it is not as it should be, which the rest can still be shown without.
        var spaces: [Spaces]?

        enum CodingKeys: CodingKey { case displays, windows, pointer, isMoving, canStep, followsApps, spaces }

        init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            displays = try values.decode([Display].self, forKey: .displays)
            windows = try values.decode([Window].self, forKey: .windows)
            pointer = try values.decode([Double].self, forKey: .pointer)
            isMoving = try values.decode(Bool.self, forKey: .isMoving)
            canStep = try values.decode(Bool.self, forKey: .canStep)
            followsApps = try values.decode(Bool.self, forKey: .followsApps)
            spaces = try? values.decode([Spaces].self, forKey: .spaces)
        }
    }

    static func reading(from output: Data) -> Reading {
        guard let answer = try? JSONDecoder().decode(Answer.self, from: output),
              (1...mostDisplays).contains(answer.displays.count), Set(answer.displays.map(\.id)).count == answer.displays.count
        else { return .unusable }
        var frames: [Display.ID: ViewRect] = [:]
        for display in answer.displays {
            guard let frame = ViewRect(display.frame), frame.width >= 1, frame.height >= 1 else { return .unusable }
            frames[display.id] = frame
        }
        // The Mac names displays and apps, and could be anyone's.
        let windows = answer.windows.prefix(mostWindows).compactMap { window -> (window: Window, isOnScreen: Bool)? in
            guard MacCommand.isBundleID(window.app), let frame = ViewRect(window.frame), frame.width >= leastWindow, frame.height >= leastWindow else { return nil }
            return (Window(id: window.id, app: window.app, frame: frame), window.isOnScreen)
        }
        if answer.isMoving { return .moving }
        if let spaces = answer.spaces, let reading = everySpace(spaces, answer: answer, frames: frames, windows: windows) { return reading }
        return .map(onScreen(answer, frames: frames, windows: windows))
    }

    private init(displays: [Display], elsewhere: [MacState.App.ID]?, answer: Answer) {
        self.displays = displays
        self.elsewhere = elsewhere
        canStep = answer.canStep
        followsApps = answer.followsApps
        if answer.pointer.count == 2 {
            let pointer = ViewPoint(x: answer.pointer[0], y: answer.pointer[1])
            pointerDisplay = displays.first { $0.frame.contains(pointer) }?.id
        }
    }

    /// `nil` where the answer does not add up: a Space on no display, or of a kind not known.
    private static func everySpace(
        _ all: [Answer.Spaces], answer: Answer, frames: [Display.ID: ViewRect], windows: [(window: Window, isOnScreen: Bool)]
    ) -> Reading? {
        let ids = all.flatMap { $0.all.map(\.id) }
        guard !all.isEmpty, all.count <= frames.count, ids.count <= mostSpaces, Set(ids).count == ids.count else { return nil }
        let byID = Dictionary(windows.map { ($0.window.id, $0) }) { first, _ in first }
        let shown = Set(all.flatMap { spaces in spaces.all.filter { $0.id == spaces.current }.flatMap(\.windows) })
        var displays: [Display] = [], desktops = 0
        for spaces in all {
            // With “Displays have separate Spaces” off, all displays share one row of them.
            let isShared = all.count == 1 && frames[spaces.display] == nil
            guard let frame = isShared ? frames.values.reduce(nil, { ViewRect.union($0, $1) }) : frames[spaces.display],
                  spaces.all.contains(where: { $0.id == spaces.current }) else { return nil }
            let found = answer.displays.first { $0.id == spaces.display }
            var display = Display(
                id: spaces.display, name: found?.name ?? "", isBuiltIn: found?.isBuiltIn ?? false, frame: frame, spaces: [], current: spaces.current
            )
            for space in spaces.all {
                let kind: Space.Kind
                switch space.kind {
                case 0:
                    desktops += 1
                    kind = .desktop(desktops)
                case 4: kind = .fullScreen
                default: return nil
                }
                let found = space.windows.compactMap { byID[$0] }
                let isShown = space.id == spaces.current
                // Seen while its Space is not on screen: a slide between the two is on its way.
                if !isShown, found.contains(where: { $0.isOnScreen && !shown.contains($0.window.id) }) { return .moving }
                display.spaces.append(Space(id: space.id, kind: kind, windows: found.filter { !isShown || $0.isOnScreen }.map { $0.window.moved(to: frame) }))
            }
            displays.append(display)
        }
        guard Set(displays.map(\.id)).count == displays.count else { return nil }
        return .map(MacMap(displays: displays, elsewhere: nil, answer: answer))
    }

    /// What there is without the Spaces: the windows on screen, on the display each is mostly on.
    private static func onScreen(_ answer: Answer, frames: [Display.ID: ViewRect], windows: [(window: Window, isOnScreen: Bool)]) -> MacMap {
        var displays = answer.displays.enumerated().map { index, display in
            Display(
                id: display.id, name: display.name, isBuiltIn: display.isBuiltIn, frame: frames[display.id] ?? .zero,
                spaces: [Space(id: -1 - index, kind: .shown, windows: [])], current: -1 - index
            )
        }
        for (window, isOnScreen) in windows where isOnScreen {
            guard let index = displays.indices.max(by: { displays[$0].frame.overlap(with: window.frame) < displays[$1].frame.overlap(with: window.frame) }) else { continue }
            displays[index].spaces[0].windows.append(window.moved(to: displays[index].frame))
        }
        let elsewhere = windows.reduce(into: [MacState.App.ID]()) { apps, found in
            if !found.isOnScreen, !apps.contains(found.window.app) { apps.append(found.window.app) }
        }
        return MacMap(displays: displays, elsewhere: elsewhere, answer: answer)
    }
}

private extension MacMap.Window {
    func moved(to display: ViewRect) -> Self {
        var window = self
        window.frame.x -= display.x
        window.frame.y -= display.y
        return window
    }
}

private extension ViewRect {
    /// `nil` unless it is four numbers a desktop could have.
    init?(_ numbers: [Double]) {
        guard numbers.count == 4, numbers.allSatisfy({ $0.isFinite && abs($0) <= 1_000_000 }), numbers[2] >= 0, numbers[3] >= 0 else { return nil }
        self.init(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])
    }

    static func union(_ first: ViewRect?, _ second: ViewRect) -> ViewRect {
        guard let first else { return second }
        let x = min(first.minX, second.minX), y = min(first.minY, second.minY)
        return ViewRect(x: x, y: y, width: max(first.maxX, second.maxX) - x, height: max(first.maxY, second.maxY) - y)
    }

    func overlap(with other: ViewRect) -> Double {
        max(0, min(maxX, other.maxX) - max(minX, other.minX)) * max(0, min(maxY, other.maxY) - max(minY, other.minY))
    }
}
