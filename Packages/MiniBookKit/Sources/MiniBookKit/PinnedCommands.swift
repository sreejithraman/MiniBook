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

    private static let kinds: [(name: String, side: KeyModifiers, either: KeyModifiers)] = [
        ("control", .leftControl, .control), ("option", .leftOption, .option),
        ("shift", .leftShift, .shift), ("command", .leftCommand, .command),
    ]

    /// `nil` for a key without a name, a modifier among them.
    public init?(_ key: KeyCode, modifiers: KeyModifiers) {
        guard SessionCommand.hasName(key) else { return nil }
        self.key = key
        self.modifiers = Self.leftHand(modifiers)
    }

    /// From ``savedForm``, exactly as this version writes it.
    init?(savedForm: Substring) {
        let parts = savedForm.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, let raw = UInt16(parts[1]) else { return nil }
        let names = parts[0].split(separator: "+")
        let modifiers = Self.kinds.filter { names.contains(Substring($0.name)) }.reduce(into: KeyModifiers()) { $0.formUnion($1.side) }
        self.init(KeyCode(rawValue: raw), modifiers: modifiers)
        // A key alone is saved as that key.
        guard !modifiers.isEmpty, self.savedForm == savedForm else { return nil }
    }

    /// "option+command.14": stable across launches and versions.
    var savedForm: String {
        Self.kinds.filter { modifiers.contains($0.side) }.map(\.name).joined(separator: "+") + ".\(key.rawValue)"
    }

    static func leftHand(_ modifiers: KeyModifiers) -> KeyModifiers {
        kinds.reduce(into: []) { if !modifiers.isDisjoint(with: $1.either) { $0.formUnion($1.side) } }
    }

    /// As Mac menus print it: "⌥⌘K".
    public var symbols: String { modifiers.shortcutSymbols + keySymbol }

    public var keySymbol: String { SessionCommand.symbol(for: key) }

    /// As it is said: "Option-Command-K".
    public var name: String { name(callsCommandSuper: false) }

    /// `callsCommandSuper` as an Omarchy desktop does (``SessionModel/callsCommandSuper``).
    public func name(callsCommandSuper: Bool) -> String {
        let held = ModifierLatch.Modifier.allCases.filter { modifiers.contains($0.keyModifier) }
        let names = held.map { $0 == .command && callsCommandSuper ? String(localized: "Super", bundle: #bundle) : SessionCommand.modifier($0).title }
        return (names + [SessionCommand.key(key).title]).joined(separator: "-")
    }

    var shortcut: Shortcut {
        Shortcut(id: "recorded.\(savedForm)", title: name, category: .system, modifiers: modifiers, key: key)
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

    /// A key went down on a hardware keyboard. `characters` are what it types with no modifier but
    /// Shift, and `modifiers` need not tell left from right.
    public mutating func press(_ key: KeyCode, characters: String?, modifiers: KeyModifiers) {
        // The start of a combination, not one.
        guard key.modifier == nil, key != .capsLock else { return }
        var (key, held) = (key, RecordedShortcut.leftHand(modifiers))
        // A combination is sent as the characters of a US keyboard, so on another layout the character on
        // the key counts and not its place. Keys that type nothing, and the keypad's, have only a place.
        if !SessionCommand.hasOwnName(key), let characters, characters.count == 1 {
            // Caps Lock makes a capital too.
            if let typed = KeyTranslator.key(for: Character(characters.lowercased())) {
                key = typed.key
                if typed.needsShift { held.formUnion(.leftShift) }
            }
        }
        record(key, with: held)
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

    init(_ commands: [SessionCommand]) {
        self.init(ids: commands.map(\.id))
    }

    private init(ids: [String]) {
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
            groups.append(group(.omarchy, "Omarchy", OmarchyShortcut.allCases.map(SessionCommand.omarchy)))
            // Omarchy copies and pastes with the same keys. The rest are only a Mac's.
            let editing = ["editing.copy", "editing.paste"].compactMap(ShortcutCatalog.shortcut(withID:))
            groups.append(group(.shortcuts(.editing), ShortcutCatalog.Category.editing.title, editing.map(SessionCommand.shortcut)))
        } else {
            for category in ShortcutCatalog.Category.allCases {
                groups.append(group(.shortcuts(category), category.title, ShortcutCatalog.shortcuts(in: category).map(SessionCommand.shortcut)))
            }
        }
        // One name, one row: a Mac has both a shortcut and an action for Mission Control.
        let names = Set(groups.flatMap(\.commands).map(\.title))
        let actions = remoteActions.map(SessionCommand.remoteAction).filter { !names.contains($0.title) }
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

    /// The command that presses a recorded combination: one the tray has under a name, if it has it.
    public static func command(for recorded: RecordedShortcut, in context: SessionCommandContext) -> SessionCommand {
        if recorded.modifiers.isEmpty { return .key(recorded.key) }
        return tray(in: context).flatMap(\.commands).first { $0.combination == recorded } ?? .recorded(recorded)
    }
}

extension SessionModel {
    /// What is pinned to this kind of desktop's toolbar, with those this computer cannot run.
    public var pinnedCommands: [SessionCommand] {
        uiState.pinned[desktopKind]?.commands ?? SessionCommandCatalog.defaultPins(for: desktopKind)
    }

    /// The person has chosen what is pinned, for this kind of desktop.
    public var hasChosenPins: Bool { uiState.pinned[desktopKind] != nil }

    /// The command's name on this computer, where ⌘ can be Super.
    public func title(of command: SessionCommand) -> String {
        if case .recorded(let shortcut) = command { return shortcut.name(callsCommandSuper: callsCommandSuper) }
        return command.title(isOn: isOn(command))
    }
}
