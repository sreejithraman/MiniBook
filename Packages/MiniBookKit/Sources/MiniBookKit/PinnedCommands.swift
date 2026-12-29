// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Foundation
public import RemoteDesktopCore
public import RemoteDesktopInteraction

// MARK: Recorded shortcuts

/// A key combination a person recorded, to press again with one tap. Its modifiers are the left-hand
/// keys, whichever side was held, and its key is one that has a name to show.
public struct RecordedShortcut: Sendable, Hashable {
    public let modifiers: KeyModifiers
    public let key: KeyCode

    /// The modifiers a combination can have, in the order it is written.
    public static let modifierKeys: [ModifierLatch.Modifier] = [.control, .option, .shift, .command]

    /// `nil` for a key without a name, a modifier among them.
    public init?(_ key: KeyCode, modifiers: KeyModifiers) {
        guard SessionCommand.hasName(key) else { return nil }
        self.key = key
        self.modifiers = Self.leftHand(modifiers)
    }

    /// From ``savedForm``. A key alone is saved as that key.
    init?(savedForm: Substring) {
        let parts = savedForm.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, let raw = UInt16(parts[1]) else { return nil }
        let names = parts[0].split(separator: "+")
        let held = Self.modifierKeys.filter { names.contains(Substring($0.rawValue)) }
        guard !held.isEmpty else { return nil }
        self.init(KeyCode(rawValue: raw), modifiers: held.reduce(into: []) { $0.formUnion($1.keyModifier) })
    }

    /// "option+command.14": stable across launches and versions.
    var savedForm: String {
        held.map(\.rawValue).joined(separator: "+") + ".\(key.rawValue)"
    }

    static func leftHand(_ modifiers: KeyModifiers) -> KeyModifiers {
        modifierKeys.reduce(into: []) {
            if !modifiers.isDisjoint(with: [$1.keyModifier(on: .left), $1.keyModifier(on: .right)]) { $0.formUnion($1.keyModifier) }
        }
    }

    private var held: [ModifierLatch.Modifier] { Self.modifierKeys.filter { modifiers.contains($0.keyModifier) } }

    /// As Mac menus print it: "⌥⌘K".
    public var symbols: String { modifiers.shortcutSymbols + keySymbol }

    public var keySymbol: String { SessionCommand.symbol(for: key) }

    /// As it is said: "Option-Command-K", or "Alt-Super-K" on an Omarchy desktop.
    public func name(on desktop: DesktopKind) -> String {
        (modifiers.isEmpty ? "" : Self.name(modifiers, on: desktop) + "-") + SessionCommand.key(key).keyName(on: desktop)
    }

    static func name(_ modifiers: KeyModifiers, on desktop: DesktopKind) -> String {
        modifierKeys.filter { modifiers.contains($0.keyModifier) }.map { SessionCommand.modifier($0).keyName(on: desktop) }.joined(separator: "-")
    }

    /// As it is written: Omarchy's list of its keys has no symbols.
    public func text(on desktop: DesktopKind) -> String { desktop == .omarchy ? name(on: desktop) : symbols }

    /// What pressing it again is: those keys, whatever else may have them. A key alone is that key.
    public var command: SessionCommand { modifiers.isEmpty ? .key(key) : .recorded(self) }

    var shortcut: Shortcut {
        Shortcut(id: "recorded.\(savedForm)", title: name(on: .mac), category: .system, modifiers: modifiers, key: key)
    }
}

/// A combination on its way to being a ``RecordedShortcut``: pressed on a hardware keyboard, or put
/// together from modifiers chosen on screen and a key typed or chosen there.
public struct ShortcutRecorder: Sendable, Hashable {
    public private(set) var key: KeyCode?
    /// The last key had no name to show. What was recorded before it stays.
    public private(set) var isRefused = false
    /// Chosen on screen. They stay for the next key.
    private var chosen: KeyModifiers = []
    /// Came with the last key, and go with it.
    private var pressed: KeyModifiers = []

    public init() {}

    public var modifiers: KeyModifiers { chosen.union(pressed) }
    public var shortcut: RecordedShortcut? { key.flatMap { RecordedShortcut($0, modifiers: modifiers) } }

    /// What there is of it so far, as it is written.
    public func text(on desktop: DesktopKind) -> String {
        shortcut?.text(on: desktop) ?? (desktop == .omarchy ? RecordedShortcut.name(modifiers, on: desktop) : modifiers.shortcutSymbols)
    }

    public mutating func toggle(_ modifier: ModifierLatch.Modifier) {
        let flag = modifier.keyModifier
        if modifiers.contains(flag) {
            chosen.subtract(flag)
            pressed.subtract(flag)
        } else {
            chosen.formUnion(flag)
        }
    }

    public mutating func choose(_ key: KeyCode) {
        record(key, with: [])
    }

    /// Text from the system's keyboard: its last character's key on a US keyboard.
    public mutating func type(_ text: String) {
        guard let character = text.last else { return }
        guard let (key, needsShift) = KeyTranslator.key(for: character) else {
            isRefused = true
            return
        }
        record(key, with: needsShift ? .leftShift : [])
    }

    /// A key went down on a hardware keyboard. `characters` are what it types with no modifier, not
    /// even Shift, and `modifiers` need not tell left from right.
    public mutating func press(_ key: KeyCode, characters: String?, modifiers: KeyModifiers) {
        // The start of a combination, not one.
        guard key.modifier == nil, key != .capsLock else { return }
        var key = key
        // A combination is sent as the characters of a US keyboard, so on another layout the character on
        // the key counts and not its place. Keys that type nothing, and the keypad's, have only a place.
        if !SessionCommand.hasOwnName(key), let characters, characters.count == 1 {
            // Where a US keyboard needs Shift for it, as for the "&" on a French 1, the place counts after all.
            if let typed = KeyTranslator.key(for: Character(characters.lowercased())), !typed.needsShift { key = typed.key }
        }
        record(key, with: RecordedShortcut.leftHand(modifiers))
    }

    private mutating func record(_ key: KeyCode, with held: KeyModifiers) {
        isRefused = !SessionCommand.hasName(key)
        guard !isRefused else { return }
        self.key = key
        pressed = held
    }
}

// MARK: Pinned commands

/// The commands a person pinned to the toolbar of one kind of desktop, in order. They are saved as
/// identifiers, on this device only. An identifier this version does not know, from a newer one,
/// keeps its place.
struct PinnedCommands: Sendable, Hashable {
    private struct Entry: Sendable, Hashable {
        var id: String
        var command: SessionCommand?
    }

    private var entries: [Entry]

    init(ids: [String] = []) {
        var seen: Set<String> = []
        entries = ids.filter { seen.insert($0).inserted }.map { Entry(id: $0, command: SessionCommand(pinnedID: $0)) }
    }

    /// `nil` where none were chosen, or what is there cannot be read.
    init?(savedFor desktop: DesktopKind, in defaults: UserDefaults) {
        guard let saved = defaults.array(forKey: Self.key(desktop)) else { return nil }
        self.init(ids: saved.compactMap { $0 as? String })
    }

    /// Apart from the other session preferences, which are all written whenever one of them changes:
    /// what cannot be read is replaced only by a new choice.
    static func save(_ pinned: Self?, for desktop: DesktopKind, in defaults: UserDefaults) {
        defaults.set(pinned?.entries.map(\.id), forKey: key(desktop))
    }

    private static func key(_ desktop: DesktopKind) -> String { "toolbar.pinned.\(desktop.rawValue)" }

    var commands: [SessionCommand] { entries.compactMap(\.command) }
    var ids: [String] { entries.map(\.id) }

    /// Takes a new list and order of the commands this version knows, around those it does not.
    mutating func replaceCommands(with commands: [SessionCommand]) {
        var rest = commands[...]
        let kept = entries.compactMap { $0.command == nil ? $0.id : rest.popFirst()?.id }
        self = Self(ids: kept + rest.map(\.id))
    }
}

extension SessionCommand {
    /// The keys it presses together, if that is what it does.
    public var combination: RecordedShortcut? {
        switch self {
        case .shortcut(let shortcut): RecordedShortcut(shortcut.key, modifiers: shortcut.modifiers)
        case .omarchy(let omarchy): RecordedShortcut(omarchy.shortcut.key, modifiers: omarchy.shortcut.modifiers)
        case .recorded(let shortcut): shortcut
        default: nil
        }
    }

    /// The name among the pinned commands, where what this app does and what the computer does with the
    /// same name can be side by side.
    func pinnedTitle(isOn: Bool) -> String {
        switch self {
        case .paste: String(localized: "Paste from This Device", bundle: #bundle)
        case .fullScreen where !isOn: String(localized: "MiniBook Full Screen", bundle: #bundle)
        default: title(isOn: isOn)
        }
    }

    /// The symbol among the pinned commands, for the same reason. Without a state it is the plain one.
    public func pinnedImage(isOn: Bool?) -> String? {
        if self == .fullScreen {
            return isOn == true ? "arrow.down.right.and.arrow.up.left.rectangle" : "arrow.up.left.and.arrow.down.right.rectangle"
        }
        return isOn.map(systemImage(isOn:)) ?? systemImage
    }

    /// The command with this ``id``, if it is one that can be pinned.
    init?(pinnedID id: String) {
        if let command = SessionCommandCatalog.pinnable[id] {
            self = command
        } else if id.hasPrefix("recorded."), let shortcut = RecordedShortcut(savedForm: id.dropFirst("recorded.".count)) {
            self = .recorded(shortcut)
        } else if id.hasPrefix("key."), let raw = UInt16(id.dropFirst("key.".count)), Self.hasName(KeyCode(rawValue: raw)) {
            self = .key(KeyCode(rawValue: raw))
        } else {
            return nil
        }
        guard self.id == id else { return nil }
    }
}

extension SessionCommandCatalog {
    /// The keys worth a row of their own in the tray.
    private static let trayKeys: [KeyCode] = [
        .escape, .tab, .returnOrEnter, .space, .deleteBackward, .deleteForward,
        .leftArrow, .rightArrow, .upArrow, .downArrow, .home, .end, .pageUp, .pageDown,
    ]

    /// A recording with no modifiers is saved as a plain key. Only tray keys can be added back directly.
    public static func requiresRecording(_ command: SessionCommand) -> Bool {
        switch command {
        case .recorded: true
        case .key(let key): !trayKeys.contains(key)
        default: false
        }
    }

    /// The keys the system's keyboard has no way to type, or no name for, to record in a combination.
    public static let recordableKeys: [[KeyCode]] = [trayKeys, functionKeys, systemKeys, keypadKeys]

    /// What the toolbar's pinned commands can be chosen from, in groups. The person's own combinations
    /// are not among them.
    public static func tray(in context: SessionCommandContext) -> [SessionCommandGroup] {
        tray(for: context.desktop, remoteActions: context.remoteActions).compactMap { group in
            var group = group
            group.commands.removeAll { !isAvailable($0, in: context) }
            return group.commands.isEmpty ? nil : group
        }
    }

    private static func tray(for desktop: DesktopKind, remoteActions: [RemoteAction]) -> [SessionCommandGroup] {
        func group(_ id: SessionCommandGroup.ID, _ title: String, _ commands: [SessionCommand]) -> SessionCommandGroup {
            SessionCommandGroup(id: id, kind: .section(title), commands: commands)
        }
        var groups = [group(.keys, String(localized: "Keys", bundle: #bundle), trayKeys.map(SessionCommand.key))]
        if desktop == .omarchy {
            groups.append(group(.omarchy, "Omarchy", OmarchyShortcut.allCases.map(SessionCommand.omarchy) + OmarchyShortcut.buttons.map(SessionCommand.shortcut)))
            // Omarchy copies and pastes with the same keys. The rest are only a Mac's.
            let editing = ["editing.copy", "editing.paste"].compactMap(ShortcutCatalog.shortcut(withID:))
            groups.append(group(.shortcuts(.editing), ShortcutCatalog.Category.editing.title, editing.map(SessionCommand.shortcut)))
        } else {
            for category in ShortcutCatalog.Category.allCases {
                groups.append(group(.shortcuts(category), category.title, ShortcutCatalog.shortcuts(in: category).map(SessionCommand.shortcut)))
            }
        }
        // These have a shortcut above that does the same.
        let actions = remoteActions.filter { $0 != .missionControl && $0 != .lockScreen }.map(SessionCommand.remoteAction)
        groups.append(group(.computer, String(localized: "On the Computer", bundle: #bundle), actions + [.curtain]))
        groups.append(group(.session, String(localized: "Session", bundle: #bundle), [
            .paste, .composeText, .dictate, .files, .mute, .fullScreen, .desktopOnly, .pictureInPicture,
        ]))
        return groups
    }

    /// By identifier, on any computer.
    static let pinnable: [String: SessionCommand] = {
        let groups = DesktopKind.allCases.flatMap { tray(for: $0, remoteActions: []) }
        let commands = groups.flatMap(\.commands) + RemoteAction.allCases.map(SessionCommand.remoteAction)
        return Dictionary(commands.map { ($0.id, $0) }) { first, _ in first }
    }()
}

extension SessionModel {
    /// What is pinned to this kind of desktop's toolbar, with those this computer cannot run.
    public var pinnedCommands: [SessionCommand] {
        uiState.pinned[desktopKind]?.commands ?? SessionCommandCatalog.defaultPins(for: desktopKind)
    }

    /// How many of the pinned commands are recordings, which a reset or a removal would lose for good.
    public var recordedPinCount: Int { pinnedCommands.count(where: SessionCommandCatalog.requiresRecording) }

    /// Whether `command`, or another with the same keys, is pinned.
    public func isPinned(_ command: SessionCommand) -> Bool {
        let keys = command.combination
        return pinnedCommands.contains { $0 == command || keys != nil && $0.combination == keys }
    }

    /// The person has chosen what is pinned, for this kind of desktop.
    public var hasChosenPins: Bool { uiState.pinned[desktopKind] != nil }

    /// A pinned command's name, or a modifier's, on this computer, where ⌘ can be Super.
    public func title(of command: SessionCommand) -> String {
        switch command {
        case .recorded(let shortcut): shortcut.name(on: desktopKind)
        // The keys are a Mac's, and only they are sure to arrive: another desktop may not lock its screen.
        case .shortcut(let shortcut) where desktopKind == .other: "\(command.title) (\(shortcut.symbols))"
        case .modifier, .key: command.keyName(on: desktopKind)
        default: command.pinnedTitle(isOn: isOn(command))
        }
    }
}
