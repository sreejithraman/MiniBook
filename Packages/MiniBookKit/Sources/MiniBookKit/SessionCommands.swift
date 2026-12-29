// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation
public import RemoteDesktopCore
public import RemoteDesktopInteraction

/// The desktop a session shows, as far as its commands care.
public enum DesktopKind: String, Sendable, Hashable, CaseIterable {
    case mac
    /// Omarchy's Hyprland desktop.
    case omarchy
    /// Any other VNC server, a Mac's included if it is not the Mac's own Screen Sharing.
    case other

    /// The session alone says, not what is remembered of the computer: another machine may answer
    /// at its address. ``other`` until it has connected.
    init(_ info: SessionInfo?) {
        if info?.desktopEnvironment == .hyprland {
            self = .omarchy
        } else {
            self = info?.takesMacKeys == true ? .mac : .other
        }
    }
}

/// What a session can do at the moment, as its commands need it.
public struct CommandCapabilities: OptionSet, Sendable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    /// Connected, and not only watching.
    public static let input = Self(rawValue: 1 << 0)
    /// The device's clipboard and passwords can be pasted: not in the demo, which echoes text.
    public static let devicePaste = Self(rawValue: 1 << 1)
    public static let audio = Self(rawValue: 1 << 2)
    /// More than one display to choose from, on the computer or on a screen attached here.
    public static let displayChoice = Self(rawValue: 1 << 3)
    public static let qualityPresets = Self(rawValue: 1 << 4)
    /// The desktop's windows can be seen, over SSH.
    public static let windows = Self(rawValue: 1 << 5)
    public static let pictureInPicture = Self(rawValue: 1 << 6)
    /// High Performance, whose displays can be HDR.
    public static let highPerformance = Self(rawValue: 1 << 7)
    /// A screen showing the session can show the HDR the session can give.
    public static let highDynamicRange = Self(rawValue: 1 << 8)
    /// The computer is of a kind that can hide its own screen, though perhaps not now.
    public static let curtain = Self(rawValue: 1 << 9)
    /// The picture is on this device's own screen, where it can be touched.
    public static let localPicture = Self(rawValue: 1 << 10)
    /// Nothing covers the session, so a sheet can open over it.
    public static let sheets = Self(rawValue: 1 << 11)
    /// Speech can be typed into the session.
    public static let dictation = Self(rawValue: 1 << 12)
    /// Dictation can start, or, while it runs, stop: not while it finishes.
    public static let dictationControl = Self(rawValue: 1 << 13)
    /// The computer's screen can be hidden now: in Standard mode, unlocked, and allowed.
    public static let curtainControl = Self(rawValue: 1 << 14)
    /// A Mac's running apps can be seen, over SSH, and their page is shown.
    public static let apps = Self(rawValue: 1 << 15)
    /// Not only watching. Unlike ``input``, it holds while a dropped connection comes back, so that the
    /// toolbar keeps its shape.
    public static let controls = Self(rawValue: 1 << 16)
}

/// Where a command is offered, and when it can be used.
public struct CommandAvailability: Sendable, Hashable {
    public var desktops: Set<DesktopKind>
    /// Without these the command is not offered.
    public var requires: CommandCapabilities
    /// Without these the command is offered, but disabled.
    public var enabledBy: CommandCapabilities

    public init(desktops: Set<DesktopKind> = Set(DesktopKind.allCases), requires: CommandCapabilities = [],
                enabledBy: CommandCapabilities = []) {
        self.desktops = desktops
        self.requires = requires
        self.enabledBy = enabledBy
    }
}

/// One thing a person can do in a session, wherever it is offered: on the floating toolbar, in
/// More, in the menu bar, on the row above the laptop keyboard, on the keys row above the iOS keyboard,
/// or on the Omarchy workspace strip and map. ``SessionCommandCatalog`` decides which of them each
/// surface shows and in what order; ``SessionModel/run(_:)`` carries one out.
public enum SessionCommand: Sendable, Hashable {
    /// Touching the picture directly, or using it as a trackpad.
    case toggleInputMode
    /// A menu of the panels to type and point on.
    case inputPanel
    /// This device's clipboard. More offers it when the current controls have no route to it.
    case paste
    /// Press and slide to zoom; a tap toggles between the whole desktop and the last zoom.
    case zoom
    case fullScreen
    case files
    case mute
    /// A menu: zoom, the display shown and external screens.
    case view
    /// A menu of the session's quality presets.
    case quality
    case composeText
    /// Starts live dictation, or stops it while it runs.
    case dictate
    case showWindows
    /// A Mac's running apps, on their own page.
    case showApps
    /// Folds the toolbar into its handle.
    case collapseControls
    /// Hides the input panel and the toolbar.
    case desktopOnly
    case pictureInPicture
    case highDynamicRange
    case remoteAction(RemoteAction)
    case curtain
    /// A menu of ``ShortcutCatalog``'s shortcuts.
    case keyboardShortcuts
    case gestureGuide
    case disconnect
    /// A page of the keys row.
    case accessoryPage(AccessoryPage)
    case key(KeyCode)
    /// A modifier, which latches for the next key.
    case modifier(ModifierLatch.Modifier)
    case omarchy(OmarchyShortcut)
    case shortcut(Shortcut)
    /// A combination the person recorded.
    case recorded(RecordedShortcut)
    /// The grid of the pinned commands the toolbar has no room for.
    case pinnedKeys
    /// A menu of how the session is connected, where the toolbar has no room for the computer's own.
    case connection
    /// Shows or hides the desktop's own page, where the toolbar has no room for its button.
    case desktopPage(DeckPage)
    /// Chooses what is pinned to the toolbar.
    case editToolbar

    /// Stable across launches and versions, for anything that saves or names a command.
    public var id: String {
        switch self {
        case .toggleInputMode: "inputMode"
        case .inputPanel: "inputPanel"
        case .paste: "paste"
        case .zoom: "zoom"
        case .fullScreen: "fullScreen"
        case .files: "files"
        case .mute: "mute"
        case .view: "view"
        case .quality: "quality"
        case .composeText: "composeText"
        case .dictate: "dictate"
        case .showWindows: "showWindows"
        case .showApps: "showApps"
        case .collapseControls: "collapseControls"
        case .desktopOnly: "desktopOnly"
        case .pictureInPicture: "pictureInPicture"
        case .highDynamicRange: "highDynamicRange"
        case .remoteAction(let action): "remote.\(action)"
        case .curtain: "curtain"
        case .keyboardShortcuts: "keyboardShortcuts"
        case .gestureGuide: "gestureGuide"
        case .disconnect: "disconnect"
        case .accessoryPage(let page): "page.\(page.rawValue)"
        case .key(let key): "key.\(key.rawValue)"
        case .modifier(let modifier): "modifier.\(modifier.rawValue)"
        case .omarchy(let shortcut): shortcut.shortcut.id
        case .shortcut(let shortcut): shortcut.id
        case .recorded(let shortcut): shortcut.shortcut.id
        case .pinnedKeys: "pinnedKeys"
        case .connection: "connection"
        case .desktopPage(let page): "panel.\(page)"
        case .editToolbar: "editToolbar"
        }
    }

    /// The name people see, or hear from VoiceOver.
    public var title: String { title(isOn: false) }

    /// The name while the command's state is on: in full screen, in Picture in Picture.
    public func title(isOn: Bool) -> String {
        switch self {
        case .toggleInputMode: String(localized: "Touch Mode", bundle: #bundle)
        case .inputPanel: String(localized: "On-Screen Input", bundle: #bundle)
        case .paste: String(localized: "Paste", bundle: #bundle)
        case .zoom: String(localized: "Zoom", bundle: #bundle)
        case .fullScreen:
            isOn ? String(localized: "Exit Full Screen", bundle: #bundle) : String(localized: "Full Screen", bundle: #bundle)
        case .files: String(localized: "Files…", bundle: #bundle)
        case .mute: String(localized: "Mute Sound", bundle: #bundle)
        case .view: String(localized: "View", bundle: #bundle)
        case .quality: String(localized: "Quality", bundle: #bundle)
        case .composeText: String(localized: "Compose Text…", bundle: #bundle)
        case .dictate: isOn ? String(localized: "Stop Dictation", bundle: #bundle) : String(localized: "Dictate", bundle: #bundle)
        case .showWindows: String(localized: "Show Windows", bundle: #bundle)
        case .showApps: String(localized: "Show Apps", bundle: #bundle)
        case .collapseControls: String(localized: "Hide Controls", bundle: #bundle)
        case .desktopOnly: String(localized: "Fit & Hide Controls", bundle: #bundle)
        case .pictureInPicture:
            isOn ? String(localized: "Stop Picture in Picture", bundle: #bundle) : String(localized: "Picture in Picture", bundle: #bundle)
        case .highDynamicRange: String(localized: "High Dynamic Range", bundle: #bundle)
        case .remoteAction(let action): action.title
        case .curtain: String(localized: "Curtain Mode", bundle: #bundle)
        case .keyboardShortcuts: String(localized: "Keyboard Shortcuts", bundle: #bundle)
        case .gestureGuide: String(localized: "Controls and Gestures", bundle: #bundle)
        case .disconnect: String(localized: "Disconnect", bundle: #bundle)
        case .accessoryPage(.keys): String(localized: "Modifier Keys", bundle: #bundle)
        case .accessoryPage(.functionKeys): String(localized: "Function Keys", bundle: #bundle)
        case .accessoryPage(.moreKeys): String(localized: "More Keys", bundle: #bundle)
        case .key(let key): Self.label(for: key)?.name ?? "\(key.rawValue)"
        case .modifier(.control): String(localized: "Control", bundle: #bundle)
        case .modifier(.option): String(localized: "Option", bundle: #bundle)
        case .modifier(.shift): String(localized: "Shift", bundle: #bundle)
        case .modifier(.command): String(localized: "Command", bundle: #bundle)
        case .modifier(.function): String(localized: "Function", bundle: #bundle)
        case .omarchy(let shortcut): shortcut.shortcut.title
        // Among keys, "Selection" does not say enough.
        case .shortcut(let shortcut) where shortcut.id == "screenshots.selection": String(localized: "Screenshot", bundle: #bundle)
        case .shortcut(let shortcut) where shortcut.id == "screenshots.screen": String(localized: "Screenshot of Entire Screen", bundle: #bundle)
        case .shortcut(let shortcut) where shortcut.id == "screenshots.toolbar": String(localized: "Screenshot Options", bundle: #bundle)
        case .shortcut(let shortcut): shortcut.title
        case .recorded(let shortcut): shortcut.name(on: .mac)
        case .pinnedKeys: String(localized: "Shortcuts", bundle: #bundle)
        case .connection: String(localized: "Connection", bundle: #bundle)
        case .desktopPage(.workspaces): String(localized: "Workspaces", bundle: #bundle)
        case .desktopPage: String(localized: "Apps", bundle: #bundle)
        case .editToolbar: String(localized: "Edit Toolbar…", bundle: #bundle)
        }
    }

    /// The SF Symbol it is drawn with, if it has one. A key without one shows ``keyCap``.
    public var systemImage: String? {
        // Mute shows what it does; the toolbar's button shows what the sound is doing.
        self == .mute ? "speaker.slash" : systemImage(isOn: false)
    }

    /// The symbol for the command's state: whether the sound is muted, input is direct, the
    /// session is in full screen or in Picture in Picture.
    public func systemImage(isOn: Bool) -> String? {
        switch self {
        case .toggleInputMode: isOn ? "hand.tap" : "cursorarrow.motionlines"
        case .inputPanel: "keyboard"
        case .paste: "list.clipboard"
        case .zoom: "plus.magnifyingglass"
        case .fullScreen: isOn ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
        case .files: "folder"
        case .mute: isOn ? "speaker.slash" : "speaker.wave.2"
        case .view: "display.2"
        case .quality: "dial.medium"
        case .composeText: "square.and.pencil"
        case .dictate: isOn ? "mic.slash" : "mic"
        case .showWindows: "macwindow.on.rectangle"
        case .showApps: "square.grid.2x2"
        case .collapseControls: "arrow.right.and.line.vertical.and.arrow.left"
        case .desktopOnly: "rectangle.arrowtriangle.2.inward"
        case .pictureInPicture: isOn ? "pip.exit" : "pip.enter"
        case .highDynamicRange: "square.stack.3d.up"
        case .remoteAction(let action): action.symbolName
        case .curtain: "lock.display"
        case .keyboardShortcuts: "command"
        case .gestureGuide: "questionmark.circle"
        case .disconnect: "xmark.circle"
        case .accessoryPage, .modifier, .recorded: nil
        case .key(let key): Self.keys[key]?.image
        case .omarchy(.fullScreen): "arrow.up.left.and.arrow.down.right"
        case .omarchy(.close): "xmark"
        case .omarchy(.float): "macwindow"
        case .omarchy(.terminal): "terminal"
        case .omarchy(.apps): "square.grid.2x2"
        // Omarchy's own mark, in the app's assets.
        case .omarchy(.menu): nil
        case .shortcut(let shortcut): Self.shortcutSymbols[shortcut.id]
        case .pinnedKeys: "ellipsis.rectangle"
        case .connection: "info.circle"
        case .desktopPage(.workspaces): "rectangle.split.3x1"
        case .desktopPage: "square.grid.2x2"
        case .editToolbar: "slider.horizontal.3"
        }
    }

    private static let shortcutSymbols = [
        "system.spotlight": "magnifyingglass",
        "system.missionControl": "rectangle.3.group",
        "screenshots.selection": "camera.viewfinder",
        "omarchy.minimize": "dock.arrow.down.rectangle",
        "omarchy.layout": "uiwindow.split.2x1",
        "omarchy.scratchpad": "tray",
        "omarchy.clipboard": "doc.on.clipboard",
        "omarchy.screenshot": "camera.viewfinder",
        "omarchy.lock": "lock",
    ]

    /// What a key's cap says when it has no symbol: "esc", "pg up", "⌘C".
    public var keyCap: String? {
        switch self {
        case .shortcut(let shortcut): shortcut.symbols
        case .recorded(let shortcut): shortcut.symbols
        case .key(let key): Self.label(for: key)?.cap
        default: nil
        }
    }

    /// The accessibility identifier the toolbar and More give it, for UI tests.
    public func identifier(isOn: Bool = false) -> String? {
        switch self {
        case .toggleInputMode: "toggle-input-mode"
        case .fullScreen: isOn ? "exit-full-screen" : "enter-full-screen"
        case .files: "open-files"
        case .mute: "mute-sound"
        case .view: "view-menu"
        case .quality: "quality-menu"
        case .composeText: "compose-text"
        case .dictate: "dictate"
        case .showWindows, .showApps: "show-windows"
        case .collapseControls: "collapse-from-menu"
        case .desktopOnly: "desktop-only"
        case .pictureInPicture: "picture-in-picture"
        case .highDynamicRange: "high-dynamic-range"
        case .curtain: "curtain-mode"
        case .gestureGuide: "guide-in-menu"
        case .pinnedKeys: "pinned-keys"
        case .connection: "connection-details"
        case .desktopPage: "desktop-page"
        case .editToolbar: "edit-toolbar"
        // The menu bar has none, and the paste and zoom controls, the pinned keys, the keys row, the
        // workspace strip and the map name their own parts.
        case .inputPanel, .paste, .zoom, .remoteAction, .keyboardShortcuts, .disconnect, .accessoryPage, .key, .modifier, .omarchy, .shortcut,
             .recorded: nil
        }
    }

    /// The identifier among the toolbar's pinned keys, wherever those are.
    public var pinnedIdentifier: String { "pinned-\(id)" }

    /// The identifier on the Omarchy workspace strip, which has its own copies of some commands.
    public var stripIdentifier: String? {
        switch self {
        case .key(.escape): "strip-escape"
        case .showWindows: "strip-show-windows"
        case .omarchy(let shortcut): "strip-\(shortcut)"
        default: nil
        }
    }

    /// The identifier on the map of Omarchy's workspaces.
    public var mapIdentifier: String? {
        switch self {
        case .omarchy(let shortcut): "map-\(shortcut)"
        case .shortcut(OmarchyShortcut.layout): "map-layout"
        default: nil
        }
    }

    /// The symbol on that desktop. They are the same on every kind for now.
    public func systemImage(isOn: Bool = false, on desktop: DesktopKind) -> String? {
        systemImage(isOn: isOn)
    }

    /// The name in More, where this app's own actions stand beside the computer's.
    public func moreTitle(isOn: Bool = false, on desktop: DesktopKind) -> String {
        switch self {
        case .files: String(localized: "Files & Transfers", bundle: #bundle)
        case .view: String(localized: "Displays", bundle: #bundle)
        case .keyboardShortcuts: String(localized: "All Keyboard Shortcuts", bundle: #bundle)
        case .omarchy(.fullScreen): String(localized: "Full Screen Window", bundle: #bundle)
        case .paste: pinnedTitle(isOn: isOn)
        default: title(isOn: isOn)
        }
    }

    /// A key's or a modifier's name on that desktop. Omarchy has a PC's, as its own list of keys does.
    public func keyName(on desktop: DesktopKind) -> String {
        guard desktop == .omarchy else { return title }
        return switch self {
        case .modifier(.control): String(localized: "Ctrl", bundle: #bundle)
        case .modifier(.option): String(localized: "Alt", bundle: #bundle)
        case .modifier(.command): String(localized: "Super", bundle: #bundle)
        case .key(.printScreen): String(localized: "Print", bundle: #bundle)
        default: title
        }
    }

    /// The name and the keys in the menu of keyboard shortcuts, where the section's title says the rest.
    public func shortcutTitle(on desktop: DesktopKind) -> String {
        let name = if case .shortcut(let shortcut) = self { shortcut.title } else { title }
        guard let combination else { return name }
        return "\(name)  \(combination.text(on: desktop))"
    }

    public var availability: CommandAvailability {
        switch self {
        case .toggleInputMode, .zoom: CommandAvailability(enabledBy: .localPicture)
        case .paste: CommandAvailability(requires: .devicePaste)
        case .mute: CommandAvailability(requires: .audio)
        case .quality: CommandAvailability(requires: .qualityPresets)
        case .composeText: CommandAvailability(requires: .input, enabledBy: .sheets)
        case .dictate: CommandAvailability(requires: .dictation, enabledBy: .dictationControl)
        case .showWindows: CommandAvailability(desktops: [.omarchy], requires: .windows)
        case .showApps: CommandAvailability(requires: .apps)
        case .pictureInPicture: CommandAvailability(requires: .pictureInPicture)
        case .highDynamicRange: CommandAvailability(requires: .highPerformance, enabledBy: .highDynamicRange)
        case .curtain: CommandAvailability(requires: .curtain, enabledBy: .curtainControl)
        case .keyboardShortcuts, .key, .modifier, .shortcut, .recorded, .pinnedKeys, .desktopPage: CommandAvailability(enabledBy: .input)
        case .gestureGuide: CommandAvailability(enabledBy: .sheets)
        case .editToolbar: CommandAvailability(requires: .controls, enabledBy: .sheets)
        case .remoteAction, .inputPanel: CommandAvailability(enabledBy: .input)
        case .omarchy: CommandAvailability(desktops: [.omarchy], enabledBy: .input)
        // View always has the zoom commands to hold, whether or not there are displays to choose from.
        case .view, .fullScreen, .files, .collapseControls, .desktopOnly, .disconnect, .accessoryPage,
             .connection:
            CommandAvailability()
        }
    }

    // MARK: Keys

    private struct KeyLabel {
        var cap: String
        var name: String
        var image: String?
    }

    /// Whether the key has a name to show. One without can be neither offered nor recorded.
    static func hasName(_ key: KeyCode) -> Bool { label(for: key) != nil }

    /// Whether that is a name of its own, not the character the key types on a US keyboard.
    static func hasOwnName(_ key: KeyCode) -> Bool { keys[key] != nil }

    /// The key at the end of a combination, as Mac menus print it, or as its cap says where they never do.
    static func symbol(for key: KeyCode) -> String {
        let symbol = key.shortcutSymbol
        return symbol == "?" ? label(for: key)?.cap ?? symbol : symbol
    }

    private static func label(for key: KeyCode) -> KeyLabel? {
        if let label = keys[key] { return label }
        guard let character = KeyTranslator.character(for: key, shift: false) else { return nil }
        let cap = character.uppercased()
        return KeyLabel(cap: cap, name: cap)
    }

    static let functionKeys: [KeyCode] = [.f1, .f2, .f3, .f4, .f5, .f6, .f7, .f8, .f9, .f10, .f11, .f12]

    private static let keys: [KeyCode: KeyLabel] = {
        var keys: [KeyCode: KeyLabel] = [
            .escape: KeyLabel(cap: String(localized: "esc", bundle: #bundle), name: String(localized: "Escape", bundle: #bundle)),
            .returnOrEnter: KeyLabel(cap: String(localized: "return", bundle: #bundle), name: String(localized: "Return", bundle: #bundle), image: "return"),
            .tab: KeyLabel(cap: String(localized: "tab", bundle: #bundle), name: String(localized: "Tab", bundle: #bundle), image: "arrow.right.to.line"),
            .space: KeyLabel(cap: String(localized: "space", bundle: #bundle), name: String(localized: "Space", bundle: #bundle), image: "space"),
            .deleteBackward: KeyLabel(cap: String(localized: "delete", bundle: #bundle), name: String(localized: "Delete", bundle: #bundle), image: "delete.backward"),
            .leftArrow: KeyLabel(cap: "", name: String(localized: "Left Arrow", bundle: #bundle), image: "arrow.left"),
            .downArrow: KeyLabel(cap: "", name: String(localized: "Down Arrow", bundle: #bundle), image: "arrow.down"),
            .upArrow: KeyLabel(cap: "", name: String(localized: "Up Arrow", bundle: #bundle), image: "arrow.up"),
            .rightArrow: KeyLabel(cap: "", name: String(localized: "Right Arrow", bundle: #bundle), image: "arrow.right"),
            .deleteForward: KeyLabel(cap: String(localized: "del", bundle: #bundle), name: String(localized: "Forward Delete", bundle: #bundle), image: "delete.forward"),
            .home: KeyLabel(cap: String(localized: "home", bundle: #bundle), name: String(localized: "Home", bundle: #bundle)),
            .end: KeyLabel(cap: String(localized: "end", bundle: #bundle), name: String(localized: "End", bundle: #bundle)),
            .pageUp: KeyLabel(cap: String(localized: "pg up", bundle: #bundle), name: String(localized: "Page Up", bundle: #bundle)),
            .pageDown: KeyLabel(cap: String(localized: "pg dn", bundle: #bundle), name: String(localized: "Page Down", bundle: #bundle)),
            .insert: KeyLabel(cap: String(localized: "ins", bundle: #bundle), name: String(localized: "Insert (Help on a Mac)", bundle: #bundle)),
            .printScreen: KeyLabel(cap: String(localized: "prt sc", bundle: #bundle), name: String(localized: "Print Screen", bundle: #bundle)),
            .scrollLock: KeyLabel(cap: String(localized: "scr lk", bundle: #bundle), name: String(localized: "Scroll Lock", bundle: #bundle)),
            .pause: KeyLabel(cap: String(localized: "pause", bundle: #bundle), name: String(localized: "Pause", bundle: #bundle)),
            .application: KeyLabel(cap: String(localized: "menu", bundle: #bundle), name: String(localized: "Menu", bundle: #bundle)),
            .capsLock: KeyLabel(cap: String(localized: "caps", bundle: #bundle), name: String(localized: "Caps Lock", bundle: #bundle)),
            .keypadNumLock: KeyLabel(cap: String(localized: "clear", bundle: #bundle), name: String(localized: "Keypad Clear (Num Lock)", bundle: #bundle)),
            .keypadEqual: KeyLabel(cap: "=", name: String(localized: "Keypad Equals", bundle: #bundle)),
            .keypadSlash: KeyLabel(cap: "÷", name: String(localized: "Keypad Divide", bundle: #bundle)),
            .keypadAsterisk: KeyLabel(cap: "×", name: String(localized: "Keypad Multiply", bundle: #bundle)),
            .keypadHyphen: KeyLabel(cap: "−", name: String(localized: "Keypad Minus", bundle: #bundle)),
            .keypadPlus: KeyLabel(cap: "+", name: String(localized: "Keypad Plus", bundle: #bundle)),
            .keypadPeriod: KeyLabel(cap: ".", name: String(localized: "Keypad Decimal Point", bundle: #bundle)),
            .keypadEnter: KeyLabel(cap: String(localized: "enter", bundle: #bundle), name: String(localized: "Keypad Enter", bundle: #bundle)),
        ]
        let digits: [KeyCode] = [.keypad0, .keypad1, .keypad2, .keypad3, .keypad4, .keypad5, .keypad6, .keypad7, .keypad8, .keypad9]
        for (number, key) in digits.enumerated() {
            keys[key] = KeyLabel(cap: "\(number)", name: String(localized: "Keypad \(number)", bundle: #bundle))
        }
        for (index, key) in SessionCommandCatalog.functionKeys.enumerated() {
            keys[key] = KeyLabel(cap: "F\(index + 1)", name: "F\(index + 1)")
        }
        return keys
    }()
}

/// The commands of one part of a menu.
public struct SessionCommandGroup: Sendable, Hashable, Identifiable {
    /// The part it is, whatever commands it has at the moment, so that one coming or going does not
    /// replace the others in an open menu.
    public enum ID: Sendable, Hashable {
        /// The quick actions at the top of More.
        case main
        /// What the title bar has while it is there.
        case session
        /// What is typed or pasted.
        case text
        case computer
        /// What of the session is on screen, and how well.
        case shown
        /// The controls themselves, and how to use them.
        case tools
        // In the tray the toolbar is edited from.
        case keys
        case omarchy
        case shortcuts(ShortcutCatalog.Category)
    }

    public enum Kind: Sendable, Hashable {
        /// In the menu itself.
        case inline
        /// In a section of its own, with a heading if it has a title.
        case section(String?)
    }

    public var id: ID
    public var kind: Kind
    public var commands: [SessionCommand]
}

/// What decides which commands a session's surfaces offer: the session and where its controls are.
public struct SessionCommandContext: Sendable, Hashable {
    public var desktop: DesktopKind
    public var capabilities: CommandCapabilities
    /// What it can do besides once a dropped connection is back. The toolbar keeps room for it meanwhile.
    public var whenConnected: CommandCapabilities
    /// The system functions the computer has, in the order to offer them.
    public var remoteActions: [RemoteAction]
    /// In an iPad window smaller than the screen, which is always full screen.
    public var isWindowed: Bool
    /// Folded like a laptop, with the input deck on the lower half.
    public var isDeckDocked: Bool
    /// The toolbar can fold into its handle from More: a panel is up, and the toolbar floats.
    public var canCollapseControls: Bool
    public var accessoryPage: AccessoryPage
    /// A transfer's progress is on the toolbar, and opens Files.
    public var isTransferring: Bool
    /// The page of its own that the desktop has: its workspaces or its apps.
    public var desktopPage: DeckPage?
    /// What the person pinned to this kind of desktop's toolbar. `nil` until they choose.
    public var pinned: [SessionCommand]?
    /// What the page of the deck right below the toolbar has a key or a button for.
    public var commandsBelow: Set<SessionCommand>
    /// What the session's title bar offers now. None while it is hidden: More has those commands then.
    public var titleCommands: Set<SessionCommand>

    public init(desktop: DesktopKind = .mac, capabilities: CommandCapabilities = [], whenConnected: CommandCapabilities = [],
                remoteActions: [RemoteAction] = [],
                isWindowed: Bool = false, isDeckDocked: Bool = false, canCollapseControls: Bool = false,
                accessoryPage: AccessoryPage = .keys, isTransferring: Bool = false, desktopPage: DeckPage? = nil,
                pinned: [SessionCommand]? = nil, commandsBelow: Set<SessionCommand> = [], titleCommands: Set<SessionCommand> = []) {
        self.desktop = desktop
        self.capabilities = capabilities
        self.whenConnected = whenConnected
        self.remoteActions = remoteActions
        self.isWindowed = isWindowed
        self.isDeckDocked = isDeckDocked
        self.canCollapseControls = canCollapseControls
        self.accessoryPage = accessoryPage
        self.isTransferring = isTransferring
        self.desktopPage = desktopPage
        self.pinned = pinned
        self.commandsBelow = commandsBelow
        self.titleCommands = titleCommands
    }

    /// The page below the toolbar has a key or a button for `command`.
    func isBelow(_ command: SessionCommand) -> Bool {
        if commandsBelow.contains(command) { return true }
        // A Mac keyboard's own key opens it whatever its shortcut there is, so only the name is the same.
        if case .shortcut(let shortcut) = command, shortcut.id == "system.missionControl",
           commandsBelow.contains(.shortcut(MacSystemKey.missionControl.shortcut)) { return true }
        guard let keys = command.combination else { return false }
        switch command {
        // The Apps page, the catalog and whoever recorded them each have a name of their own for the same keys.
        case .shortcut, .recorded:
            return commandsBelow.contains { below in
                switch below {
                case .shortcut: below.combination == keys
                // The others can act on a window over SSH instead of pressing their keys.
                case .omarchy(let shortcut): shortcut.windowAction == nil && below.combination == keys
                default: false
                }
            }
        default: return false
        }
    }
}

/// Which commands each surface offers, and in what order. No surface keeps a list of its own.
public enum SessionCommandCatalog {
    /// Whether the session offers `command` at all.
    public static func isAvailable(_ command: SessionCommand, in context: SessionCommandContext) -> Bool {
        let fits = switch command {
        case .remoteAction(let action): context.remoteActions.contains(action)
        case .key(let key): SessionCommand.hasName(key)
        case .desktopPage(let page): page == context.desktopPage
        // A window is always full screen, and so is the upper pane.
        case .fullScreen: !context.isWindowed && !context.isDeckDocked
        case .desktopOnly: !context.isDeckDocked
        case .collapseControls: context.canCollapseControls
        default: true
        }
        let availability = command.availability
        return fits && availability.desktops.contains(context.desktop) && context.capabilities.isSuperset(of: availability.requires)
    }

    /// Whether `command` can be used now.
    public static func isEnabled(_ command: SessionCommand, in context: SessionCommandContext) -> Bool {
        let availability = command.availability
        return context.capabilities.isSuperset(of: availability.requires.union(availability.enabledBy))
    }

    // MARK: Toolbar

    /// What is pinned to a desktop's toolbar until the person chooses their own.
    public static func defaultPins(for desktop: DesktopKind) -> [SessionCommand] {
        switch desktop {
        case .mac:
            [.key(.escape), .key(.tab), .key(.returnOrEnter)]
                + ["system.spotlight", "system.missionControl", "screenshots.selection"]
                .compactMap(ShortcutCatalog.shortcut(withID:)).map(SessionCommand.shortcut)
        case .omarchy:
            [.key(.escape), .key(.returnOrEnter)]
                + [OmarchyShortcut.apps, .terminal, .fullScreen, .close].map(SessionCommand.omarchy)
        case .other:
            [.key(.escape), .key(.tab), .key(.returnOrEnter)]
        }
    }

    /// The pinned commands in reach on the toolbar, most wanted first: the last give way first when
    /// space runs out. One this computer cannot run is left out, and stays saved, as does one that the
    /// page right below has.
    public static func pinnedCommands(in context: SessionCommandContext) -> [SessionCommand] {
        guard context.capabilities.contains(.controls) else { return [] }
        // While a dropped connection comes back, what needs one is only disabled: the toolbar keeps its shape.
        var context = context
        context.capabilities.formUnion(context.whenConnected)
        return (context.pinned ?? defaultPins(for: context.desktop)).filter { isAvailable($0, in: context) && !context.isBelow($0) }
    }

    /// What the row under a phone's keys row has: Shift and Paste over either panel, and the others only over the keyboard.
    public static func sharedKeys(withTrackpad: Bool) -> Set<SessionCommand> {
        let keys: Set<SessionCommand> = [.key(.escape), .key(.tab), .key(.leftArrow), .key(.rightArrow), .key(.upArrow), .key(.downArrow)]
        return (withTrackpad ? [] : keys).union([.modifier(.shift), .paste])
    }

    /// Those behind the Shortcuts button.
    public static func foldedCommands(_ plan: ToolbarPlan, in context: SessionCommandContext) -> [SessionCommand] {
        Array(pinnedCommands(in: context).dropFirst(plan.pinnedCount))
    }

    /// The pinned commands with a way to them on the bar itself: a button of their own, or Shortcuts.
    private static func pinsInReach(_ plan: ToolbarPlan, in context: SessionCommandContext) -> [SessionCommand] {
        let pinned = pinnedCommands(in: context)
        return plan.showsKeys ? pinned : Array(pinned.prefix(plan.pinnedCount))
    }

    /// What a phone has in reach on the row above its keyboard or trackpad, and on the shared keys below that row.
    public static func commandsOnSharedRow(_ plan: ToolbarPlan, withTrackpad: Bool, in context: SessionCommandContext) -> Set<SessionCommand> {
        let shared = sharedKeys(withTrackpad: withTrackpad)
        var context = context
        context.commandsBelow.formUnion(shared)
        return shared.union(pinsInReach(plan, in: context))
    }

    /// The pinned commands that the row above the keyboard has no key for while it shows `page`: those behind its
    /// Shortcuts. A row that scrolls has the keys that are out of sight too, so a narrow one has the same.
    public static func pinsBesideKeysRow(_ page: AccessoryPage, in context: SessionCommandContext) -> [SessionCommand] {
        var context = context
        context.commandsBelow.formUnion(keysRow(page, compact: true, in: context).flatMap(\.self))
        return pinnedCommands(in: context)
    }

    /// What is in reach on the row above the keyboard while it shows `page`. `hasShortcuts`: a wide one has the pins too.
    public static func commandsOnKeysRow(_ page: AccessoryPage, compact: Bool, hasShortcuts: Bool, in context: SessionCommandContext) -> Set<SessionCommand> {
        Set(keysRow(page, compact: compact, in: context).flatMap(\.self) + (hasShortcuts ? pinnedCommands(in: context) : []))
    }

    // MARK: More

    /// The pinned commands on More's own page of them: those that the bar it is on has no button for. `onKeysRow`: as
    /// for ``moreMenu(_:in:hasKeyPages:onKeysRow:)``.
    public static func pinsInMore(_ plan: ToolbarPlan?, in context: SessionCommandContext, onKeysRow: Set<SessionCommand> = []) -> [SessionCommand] {
        if let plan { return foldedCommands(plan, in: context) }
        return pinnedCommands(in: context).filter { pin in !onKeysRow.contains { $0.doesTheSame(as: pin) } }
    }

    /// What More always ends with, apart from its groups: in a footer that does not scroll.
    public static let moreExit = SessionCommand.disconnect

    /// More's commands. `plan` is what the toolbar or laptop row it is on shows, or `nil` on the keys
    /// row, which has none of the toolbar's own controls.
    ///
    /// A command that is on the toolbar, in the title bar or pinned within reach is left out, and is back as
    /// soon as that way to it goes. A pin behind Shortcuts is within reach. `hasKeyPages`: the keys row has other
    /// pages of keys to turn to. `onKeysRow`: what that row has in reach, if More is on it.
    public static func moreMenu(_ plan: ToolbarPlan?, in context: SessionCommandContext, hasKeyPages: Bool = true,
                                onKeysRow: Set<SessionCommand> = []) -> [SessionCommandGroup] {
        var reachable = context.titleCommands.union(context.commandsBelow.filter { $0 == .paste })
        if let plan {
            reachable.formUnion(pinsInReach(plan, in: context))
            if plan.showsTouchMode { reachable.insert(.toggleInputMode) }
            if plan.showsPaste { reachable.insert(.paste) }
        } else {
            reachable.formUnion(onKeysRow)
        }
        // A pinned folder opens Files but only the title and More report transfer status.
        if !context.titleCommands.contains(.files) { reachable.remove(.files) }
        func offered(_ commands: [SessionCommand]) -> [SessionCommand] {
            commands.filter { command in
                isAvailable(command, in: context) && !reachable.contains { $0.doesTheSame(as: command) }
            }
        }
        func section(_ title: String, _ id: SessionCommandGroup.ID, _ commands: [SessionCommand]) -> SessionCommandGroup {
            SessionCommandGroup(id: id, kind: .section(title), commands: offered(commands))
        }
        // The presets are for every toolbar: its own Zoom goes between the whole desktop and the last zoom.
        let zoom: [SessionCommand] = [.zoom]
        let displays: [SessionCommand] = context.capabilities.contains(.displayChoice) ? [.view] : []
        let hidesZoom = plan?.showsZoom != true
        var tools: [SessionCommand] = [.toggleInputMode]
        if plan == nil, hasKeyPages {
            tools += [.keys, .functionKeys, .moreKeys].filter { $0 != context.accessoryPage }.map(SessionCommand.accessoryPage)
        }
        if plan?.showsKeys != true, !pinsInMore(plan, in: context, onKeysRow: onKeysRow).isEmpty { tools.append(.pinnedKeys) }
        tools += [.editToolbar, .showWindows, .showApps, .keyboardShortcuts, .gestureGuide]
        let computer = switch context.desktop {
        case .mac: String(localized: "On the Mac", bundle: #bundle)
        case .omarchy: String(localized: "On Omarchy", bundle: #bundle)
        case .other: String(localized: "On the Computer", bundle: #bundle)
        }
        return [
            SessionCommandGroup(id: .main, kind: .inline, commands: offered((hidesZoom ? zoom : []) + [.fullScreen, .mute])),
            SessionCommandGroup(id: .session, kind: .inline, commands: offered([.connection] + displays + [.files])),
            SessionCommandGroup(id: .text, kind: .inline, commands: offered([.paste, .composeText, .dictate])),
            section(computer, .computer, moreComputerCommands(in: context)),
            section(String(localized: "View", bundle: #bundle), .shown,
                    (hidesZoom ? [] : zoom) + [.quality, .highDynamicRange, .desktopOnly, .collapseControls, .pictureInPicture]),
            section(String(localized: "Controls", bundle: #bundle), .tools, tools),
        ].filter { !$0.commands.isEmpty || $0.id == .text && offersPasswords(in: context) }
    }

    /// More has the passwords to type, whatever else pastes this device's clipboard.
    public static func offersPasswords(in context: SessionCommandContext) -> Bool { context.capabilities.contains(.devicePaste) }

    private static func computerCommands(in context: SessionCommandContext) -> [SessionCommand] {
        context.remoteActions.map(SessionCommand.remoteAction) + (isAvailable(.curtain, in: context) ? [.curtain] : [])
    }

    /// More's part for the computer. The menu bar has Omarchy's among its keyboard shortcuts.
    private static func moreComputerCommands(in context: SessionCommandContext) -> [SessionCommand] {
        let omarchy: [SessionCommand] = context.desktop != .omarchy ? []
            : [OmarchyShortcut.apps, .terminal, .menu, .float, .fullScreen].map(SessionCommand.omarchy)
                + [.shortcut(OmarchyShortcut.layout), .omarchy(.close)]
        return omarchy + computerCommands(in: context)
    }

    // MARK: Menu bar

    /// The Session menu's commands, in groups that it separates. What every session has stays in place
    /// where it cannot be used, and without a session (`nil`).
    public static func menuBarSession(in context: SessionCommandContext?) -> [[SessionCommand]] {
        func offered(_ commands: SessionCommand...) -> [SessionCommand] {
            context.map { context in commands.filter { isAvailable($0, in: context) } } ?? []
        }
        let displays: [SessionCommand] = context?.capabilities.contains(.displayChoice) == true ? [.view] : []
        return [
            [.desktopOnly, .fullScreen, .collapseControls],
            [.toggleInputMode, .inputPanel, .editToolbar, .composeText] + offered(.dictate, .paste),
            [.zoom],
            displays + offered(.quality, .highDynamicRange, .pictureInPicture) + [.files, .mute],
            [.disconnect],
        ]
    }

    /// The Mac menu's commands, before the keyboard shortcuts. The curtain is there only where it can be
    /// used: the menu bar has no room to say why not.
    public static func menuBarComputer(in context: SessionCommandContext) -> [SessionCommand] {
        var context = context
        context.capabilities.formUnion(context.whenConnected)
        return computerCommands(in: context).filter { $0 != .curtain || isEnabled($0, in: context) }
    }

    // MARK: Keys row

    /// The keys on one page of the row above the iOS keyboard, in groups that a wide row separates.
    /// A paged row keeps the primary modifiers, Shift and device Paste ahead of secondary keys.
    public static func keysRow(_ page: AccessoryPage, compact: Bool, in context: SessionCommandContext) -> [[SessionCommand]] {
        let groups: [[SessionCommand]]
        switch page {
        case .keys:
            let editing: [SessionCommand] = [.key(.escape), .key(.tab)]
            let others = ModifierLatch.Modifier.allCases.filter { $0 != .command }.map(SessionCommand.modifier)
            let arrows: [SessionCommand] = [.key(.leftArrow), .key(.downArrow), .key(.upArrow), .key(.rightArrow)]
            let paste: [SessionCommand] = isAvailable(.paste, in: context) ? [.paste] : []
            // Backspace too: the trackpad can be in the keyboard's place.
            let deletes: [SessionCommand] = [.key(.deleteBackward), .key(.deleteForward)]
            if compact {
                let primary: [SessionCommand] = [.modifier(.control), .modifier(.option), .modifier(.command), .modifier(.shift)]
                groups = [editing + primary + paste + arrows + [.modifier(.function)] + deletes]
            } else {
                groups = [editing + others + [.modifier(.command)] + arrows + paste,
                          deletes + [.accessoryPage(.functionKeys)]]
            }
        case .functionKeys:
            groups = [[.accessoryPage(.keys)], SessionCommand.functionKeys.map(SessionCommand.key)]
        case .moreKeys:
            let keys: [[KeyCode]] = [
                [.home, .end, .pageUp, .pageDown, .insert],
                Array(functionKeys.dropFirst(SessionCommand.functionKeys.count)),
                [.printScreen, .scrollLock, .pause, .application, .capsLock],
                keypadKeys,
            ]
            groups = [[.accessoryPage(.keys)]] + keys.map { $0.map(SessionCommand.key) }
        }
        return compact ? [groups.flatMap(\.self)] : groups
    }

    static let functionKeys: [KeyCode] = SessionCommand.functionKeys + [.f13, .f14, .f15, .f16, .f17, .f18, .f19, .f20]
    static let systemKeys: [KeyCode] = [.insert, .printScreen, .scrollLock, .pause, .application]
    static let keypadKeys: [KeyCode] = [
        .keypadNumLock, .keypadEqual, .keypadSlash, .keypadAsterisk,
        .keypad7, .keypad8, .keypad9, .keypadHyphen,
        .keypad4, .keypad5, .keypad6, .keypadPlus,
        .keypad1, .keypad2, .keypad3,
        .keypad0, .keypadPeriod, .keypadEnter,
    ]

    /// The keys a computer has and a phone's keyboard lacks, for wherever there is room to list them.
    public static let keyPages: [(title: String, keys: [SessionCommand])] = [
        (String(localized: "Function Keys", bundle: #bundle), SessionCommand.functionKeys.map(SessionCommand.key)),
        (String(localized: "More Keys", bundle: #bundle), ([
            .leftArrow, .upArrow, .downArrow, .rightArrow, .home, .end, .pageUp, .pageDown, .deleteForward,
        ] + systemKeys + [.capsLock] + functionKeys.dropFirst(SessionCommand.functionKeys.count)).map(SessionCommand.key)),
        (String(localized: "Keypad", bundle: #bundle), keypadKeys.map(SessionCommand.key)),
    ]

    // MARK: Keyboard shortcuts

    /// The menu of shortcuts, in More and in the menu bar. On Omarchy a Mac's do something else.
    public static func keyboardShortcuts(for desktop: DesktopKind) -> [SessionCommandGroup] {
        ShortcutCatalog.Category.allCases.map { category in
            let macs = ShortcutCatalog.shortcuts(in: category)
            let commands: [SessionCommand] = if desktop != .omarchy {
                macs.map(SessionCommand.shortcut)
            } else if category == .editing {
                // Omarchy has these on the same keys.
                macs.filter { ["editing.copy", "editing.cut", "editing.paste"].contains($0.id) }.map(SessionCommand.shortcut)
            } else {
                OmarchyShortcut.allCases.filter { $0.shortcut.category == category }.map(SessionCommand.omarchy)
                    + OmarchyShortcut.more.filter { $0.category == category }.map(SessionCommand.shortcut)
            }
            return SessionCommandGroup(id: .shortcuts(category), kind: .section(category.title), commands: commands)
        }
    }

    // MARK: Workspace strip

    /// Before the workspaces on the Omarchy strip.
    public static func workspaceStripLeading(in context: SessionCommandContext) -> [SessionCommand] {
        [.key(.escape)]
    }

    /// After the workspaces: Show Windows until they are shown (`seesWindows`), then the window
    /// actions. The strip alone follows the windows, so they are not part of the context.
    public static func workspaceStripActions(in context: SessionCommandContext, seesWindows: Bool = false) -> [SessionCommand] {
        var commands: [SessionCommand] = []
        if !seesWindows, isAvailable(.showWindows, in: context) { commands.append(.showWindows) }
        commands += [OmarchyShortcut.fullScreen, .close, .menu].map(SessionCommand.omarchy).filter { isAvailable($0, in: context) }
        return commands
    }

    /// Under the map of the workspaces.
    public static func workspaceMapActions(in context: SessionCommandContext) -> [SessionCommand] {
        guard context.desktop == .omarchy else { return [] }
        return [OmarchyShortcut.menu, .apps, .fullScreen, .float].map(SessionCommand.omarchy) + [.shortcut(OmarchyShortcut.layout), .omarchy(.close)]
    }
}

/// What came of a command asked for.
public enum CommandResult: Sendable, Hashable {
    /// It was carried out, or sent to the computer.
    case done
    /// This session does not offer it. Menus are never carried out themselves.
    case unavailable
    /// The session offers it, but not at the moment: the connection is coming back, or a sheet is up.
    case disabled
}

extension SessionCommand {
    /// Whether the two are one action under different names: the Mac's own, and the keys for it.
    func doesTheSame(as other: SessionCommand) -> Bool {
        if self == other { return true }
        let keys: [RemoteAction: String] = [.missionControl: "system.missionControl", .appExpose: "system.appWindows", .lockScreen: "system.lockScreen"]
        return switch (self, other) {
        case (.remoteAction(let action), .shortcut(let shortcut)), (.shortcut(let shortcut), .remoteAction(let action)): keys[action] == shortcut.id
        default: false
        }
    }
}

extension SessionModel {
    var desktopKind: DesktopKind { DesktopKind(info) }

    /// Selection dismisses Shortcuts. Dispatch still checks the actual context after dismissal.
    public var shortcutsContext: SessionCommandContext {
        var context = commandContext
        if canStartDictationAfterShortcuts { context.capabilities.insert(.dictationControl) }
        return context
    }

    /// What this session's surfaces ask the catalog with.
    public var commandContext: SessionCommandContext {
        var capabilities: CommandCapabilities = []
        if acceptsInput { capabilities.insert(.input) }
        if offersInput { capabilities.insert(.controls) }
        if offersDevicePaste { capabilities.insert(.devicePaste) }
        if features.audio.isAvailable { capabilities.insert(.audio) }
        if layout.displays.count > 1 || !availableExternalDisplayModes.isEmpty { capabilities.insert(.displayChoice) }
        if !features.qualityPresets.isEmpty { capabilities.insert(.qualityPresets) }
        if offersWindows { capabilities.insert(showsAppsPage ? .apps : .windows) }
        if canTogglePictureInPicture { capabilities.insert(.pictureInPicture) }
        if offersHDR { capabilities.insert(.highPerformance) }
        if isHDRAvailable { capabilities.insert(.highDynamicRange) }
        if features.curtain != .unavailable(.notSupportedByBackend) { capabilities.insert(.curtain) }
        // The features outlive the connection, to keep the controls in place while it is made again.
        if phase == .connected, features.curtain.isAvailable { capabilities.insert(.curtainControl) }
        if externalDisplayMode != .externalOnly { capabilities.insert(.localPicture) }
        if canPresent(.gestureGuide) { capabilities.insert(.sheets) }
        if offersDictation { capabilities.insert(.dictation) }
        if isDictating ? dictationPhase != .finishing : canStartDictation { capabilities.insert(.dictationControl) }
        var whenConnected: CommandCapabilities = []
        if offersInput {
            whenConnected.insert(.input)
            if hasPasteMenu { whenConnected.insert(.devicePaste) }
            if hearsSpeech { whenConnected.insert(.dictation) }
        }
        if isPictureInPictureAvailable { whenConnected.insert(.pictureInPicture) }
        if features.curtain.isAvailable { whenConnected.insert(.curtainControl) }
        return SessionCommandContext(
            desktop: desktopKind, capabilities: capabilities, whenConnected: whenConnected, remoteActions: features.remoteActions,
            isWindowed: uiState.isWindowed, isDeckDocked: uiState.isDeckDocked,
            canCollapseControls: uiState.canCollapseControls && !uiState.areControlsCollapsed && deckPage != nil,
            accessoryPage: uiState.accessoryPage, isTransferring: transfers.hasActivity, desktopPage: desktopPage,
            pinned: uiState.pinned[desktopKind]?.commands,
            commandsBelow: uiState.isDeckDocked ? uiState.dockedCommands : [],
            titleCommands: controls.titleCommands
        )
    }

    /// Whether the command's state is on: muted, direct input, full screen and so on.
    public func isOn(_ command: SessionCommand) -> Bool {
        switch command {
        case .toggleInputMode: uiState.inputMode == .touch
        case .fullScreen: uiState.isFullScreen
        case .mute: isAudioMuted
        case .showWindows, .showApps: showsWindows
        case .pictureInPicture: isPictureInPictureActive
        case .dictate: isDictating
        case .highDynamicRange: isHDREnabled && isHDRAvailable
        case .curtain: features.isCurtained
        case .desktopPage(let page): deckPage == page
        // For the next key or locked. Which of the two is for the button to show.
        case .modifier(let modifier): uiState.modifiers.state(of: modifier) != .off
        default: false
        }
    }

    /// Carries out what a button said it would: for a command that turns something on and off, nothing
    /// where that has happened by itself since the button showed `isShownOn`.
    @discardableResult
    public func run(_ command: SessionCommand, shownOn isShownOn: Bool) -> CommandResult {
        isOn(command) == isShownOn ? run(command) : .done
    }

    /// Carries out a command that acts at once, if the session can at this moment, whatever a button
    /// or a saved command was made for. Menus (On-Screen Input, Paste, View, Quality, Keyboard Shortcuts,
    /// Keys, Connection) act through their items instead.
    @discardableResult
    public func run(_ command: SessionCommand) -> CommandResult {
        let context = commandContext
        guard SessionCommandCatalog.isAvailable(command, in: context) else { return .unavailable }
        guard SessionCommandCatalog.isEnabled(command, in: context) else { return .disabled }
        switch command {
        case .toggleInputMode: toggleInputMode()
        case .zoom: toggleZoom()
        case .fullScreen: setFullScreen(!uiState.isFullScreen)
        case .files:
            setFilesPresented(true)
            if !uiState.isFilesPresented { return .disabled }
        case .mute: setAudioMuted(!isAudioMuted)
        case .composeText: setPresentedTool(.composeText)
        case .dictate: if isDictating { stopDictation() } else { startDictation() }
        case .showWindows, .showApps: setShowsWindows(!showsWindows)
        case .collapseControls: setControlsCollapsed(true)
        case .desktopOnly:
            guard uiState.canShowDesktopOnly else { return .disabled }
            showDesktopOnly()
        case .pictureInPicture: togglePictureInPicture()
        case .highDynamicRange: setHDREnabled(!isOn(.highDynamicRange))
        case .remoteAction(let action): if !perform(action) { return .disabled }
        case .curtain: setCurtained(!features.isCurtained)
        case .gestureGuide: setPresentedTool(.gestureGuide)
        case .editToolbar: setPresentedTool(.toolbarEditor)
        case .disconnect: disconnect()
        case .accessoryPage(let page): setAccessoryPage(page)
        case .key(let key): pressKey(key)
        case .modifier(let modifier): tapModifier(modifier)
        case .omarchy(let shortcut): if !perform(shortcut) { return .disabled }
        case .shortcut(let shortcut):
            if !perform(shortcut) { return .disabled }
            if desktopKind == .omarchy { desk.shortcutSent() }
        case .recorded(let recorded): if !perform(recorded.shortcut) { return .disabled }
        case .desktopPage(let page):
            // The lower half always shows a panel.
            if !isOn(command) { setDeckPage(page) } else if uiState.isDeckDocked { setDeckPage(.keyboard) } else { setInputPanel(.hidden) }
        case .inputPanel, .paste, .view, .quality, .keyboardShortcuts, .pinnedKeys, .connection: return .unavailable
        }
        return .done
    }
}
