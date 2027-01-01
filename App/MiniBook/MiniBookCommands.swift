// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later
// Modified 2026-12-12. Adapt session controls to the fold and full-screen desktop.

import RemoteDesktopCore
import RemoteDesktopInteraction
import SwiftUI
import UIKit
import MiniBookKit

/// What the library offers the menu bar. Absent while a session covers the library.
struct LibraryActions {
    var newComputer: () -> Void
    var tryDemo: () -> Void
    var lookAgain: () -> Void
    var showSettings: () -> Void
    var showSSHKeys: () -> Void
    var showHelp: (ComputerKind) -> Void
}

/// What the menu bar acts on. The library says what it offers while it is on screen; the session
/// on screen is the one ``ExternalDisplayController`` already keeps track of.
@MainActor
@Observable
final class CommandTargets {
    static let shared = CommandTargets()
    var library: LibraryActions?
    var session: SessionModel? { ExternalDisplayController.shared.session }
}

/// The app's own keyboard shortcuts while a session is on screen.
///
/// A session sends every key to the remote machine, ⌘ combinations included: ⌘W must close a
/// window on the Mac, not the session. So session commands use ⌃⌥⌘ and a letter, unused on a Mac
/// for these letters, and only those are withheld from the remote machine. The library uses the
/// usual ⌘N and ⌘,.
enum AppShortcut {
    static let modifiers: EventModifiers = [.control, .option, .command]
    static let fullScreen: Character = "f"
    static let controls: Character = "h"
    static let inputMode: Character = "t"
    static let inputPanel: Character = "k"
    static let files: Character = "o"
    static let mute: Character = "m"
    static let disconnect: Character = "w"

    private static let keys: Set<UIKeyboardHIDUsage> = [
        .keyboardF, .keyboardH, .keyboardT, .keyboardK, .keyboardO, .keyboardM, .keyboardW,
    ]

    @MainActor
    static func isAppShortcut(_ key: UIKey) -> Bool {
        let held = key.modifierFlags.intersection([.control, .alternate, .command, .shift])
        return held == [.control, .alternate, .command] && keys.contains(key.keyCode)
    }

    /// Performs a shortcut pressed while the remote display has the keyboard. The display takes
    /// every key press before the menu system sees it; the menu bar lists the same shortcuts.
    @MainActor
    static func perform(_ key: UIKey, in session: SessionModel) {
        switch key.keyCode {
        case .keyboardF: session.setFullScreen(!session.uiState.isFullScreen)
        case .keyboardH: session.setControlsCollapsed(!session.uiState.areControlsCollapsed)
        case .keyboardT: session.toggleInputMode()
        case .keyboardK: session.toggleInputPanel()
        case .keyboardO: session.setFilesPresented(true)
        case .keyboardM: session.setAudioMuted(!session.isAudioMuted)
        case .keyboardW: session.disconnect()
        default: break
        }
    }
}

/// The menu bar (iPad, in a window or with a keyboard attached) and the keyboard shortcuts that
/// come with it on any device with a hardware keyboard.
struct MiniBookCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    private let targets = CommandTargets.shared
    private var library: LibraryActions? { targets.library }
    private var session: SessionModel? { targets.session }

    /// The switching shortcut, for the page it would show (`nil`: none).
    private func inputShortcut(for page: DeckPage?) -> KeyboardShortcut? {
        guard let session else { return nil }
        let next: DeckPage? = switch session.inputPanelAfterToggle {
        case .trackpad: session.trackpadPage
        case .systemKeyboard, .deckKeyboard: .keyboard
        case .hidden: nil
        }
        return next == page ? KeyboardShortcut(KeyEquivalent(AppShortcut.inputPanel), modifiers: AppShortcut.modifiers) : nil
    }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Computer…") { library?.newComputer() }
                .keyboardShortcut("n", modifiers: .command)
                .disabled(library == nil)
            Button("Refresh") { library?.lookAgain() }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(library == nil)
        }
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { library?.showSettings() }
                .keyboardShortcut(",", modifiers: .command)
                .disabled(library == nil)
            Button("SSH Keys…") { library?.showSSHKeys() }
                .disabled(library == nil)
        }
        CommandMenu("Session") {
            let groups = SessionCommandCatalog.menuBarSession(in: session?.commandContext)
            Group {
                ForEach(groups.indices, id: \.self) { index in
                    if index > 0 { Divider() }
                    ForEach(groups[index], id: \.self) { sessionItem($0) }
                }
            }
            .disabled(session == nil || session?.uiState.presentedTool != nil || session?.uiState.asksBeforeLoginPassword == true)
        }
        // For keys iPadOS keeps for itself (⌘Tab, ⌘Space, ⌘H, Globe) or when no keyboard is
        // attached. No shortcuts here: with a keyboard, the real combination goes to the computer.
        CommandMenu(desktop == .omarchy ? Text(verbatim: "Omarchy") : Text("Mac")) {
            Group {
            if let session {
                ForEach(SessionCommandCatalog.menuBarComputer(in: session.commandContext), id: \.self) { command in
                    if command == .curtain {
                        Toggle(command.title, isOn: Binding(get: { session.isOn(command) }, set: { session.setCurtained($0) }))
                    } else {
                        Button(command.title) { session.run(command) }
                    }
                }
                Divider()
            }
            ForEach(SessionCommandCatalog.keyboardShortcuts(for: desktop)) { group in
                Menu(group.title) {
                    ForEach(group.commands, id: \.self) { shortcut in
                        Button(shortcut.shortcutTitle(on: desktop)) { session?.run(shortcut) }
                    }
                }
            }
            }
            .disabled(session == nil || session?.acceptsInput != true || session?.uiState.presentedTool != nil || session?.uiState.asksBeforeLoginPassword == true)
        }
        CommandGroup(replacing: .help) {
            Button(SessionCommand.gestureGuide.title) { session?.run(.gestureGuide) }
                .disabled(!isEnabled(.gestureGuide))
            Button("Set Up a Mac") { library?.showHelp(.mac) }
                .disabled(library == nil)
            Button("Set Up Omarchy") { library?.showHelp(.omarchy) }
                .disabled(library == nil)
            Button("Try Demo") { library?.tryDemo() }
                .disabled(library == nil)
        }
    }

    private var desktop: DesktopKind { session?.commandContext.desktop ?? .mac }

    private func isEnabled(_ command: SessionCommand) -> Bool {
        session.map { SessionCommandCatalog.isEnabled(command, in: $0.commandContext) } ?? false
    }

    /// One of the catalog's commands as the Session menu has it, which is in words alone.
    @ViewBuilder
    private func sessionItem(_ command: SessionCommand) -> some View {
        switch command {
        case .desktopOnly:
            Button(command.title) { session?.run(command) }
                .disabled(session?.uiState.canShowDesktopOnly != true)
        case .fullScreen:
            // The laptop controls are permanent, regardless of the choices for an unfolded device.
            Toggle(command.title, isOn: Binding(get: { session?.uiState.showsFullScreen == true }, set: { session?.setFullScreen($0) }))
                .keyboardShortcut(KeyEquivalent(AppShortcut.fullScreen), modifiers: AppShortcut.modifiers)
                .disabled(session == nil || session?.uiState.isWindowed == true || session?.uiState.isDeckDocked == true)
        case .collapseControls:
            if session?.uiState.isDeckDocked != true {
                Toggle("Show Controls", isOn: Binding(
                    get: {
                        guard let ui = session?.uiState, !ui.isPasswordEntryPresented else { return false }
                        return !ui.canShowDesktopOnly || !ui.areControlsCollapsed
                    },
                    set: { session?.setControlsCollapsed(!$0) }
                ))
                    .keyboardShortcut(KeyEquivalent(AppShortcut.controls), modifiers: AppShortcut.modifiers)
                    .disabled(session?.uiState.canShowDesktopOnly != true)
            }
        case .toggleInputMode:
            // A checkmark on the current choice; the switching shortcut sits beside the choice it
            // would make.
            Menu(command.title) {
                ForEach([InputMode.touch, .trackpad], id: \.self) { mode in
                    Toggle(mode == .touch ? "Direct Input" : "Trackpad", isOn: Binding(get: { session?.uiState.inputMode == mode }, set: { if $0 { session?.setInputMode(mode) } }))
                        .keyboardShortcut(session.map { $0.uiState.inputMode != mode } == true ? KeyboardShortcut(KeyEquivalent(AppShortcut.inputMode), modifiers: AppShortcut.modifiers) : nil)
                }
            }
            .disabled(session?.externalDisplayMode == .externalOnly)
        case .inputPanel:
            Menu(command.title) {
                let isDocked = session?.uiState.isDeckDocked == true
                ForEach(session?.deckPages ?? [.keyboard, .trackpad], id: \.self) { page in
                    Toggle(session?.title(of: page) ?? page.title,
                           isOn: Binding(get: { session?.shownPage == page }, set: { if $0 { session?.setDeckPage(page) } }))
                        .keyboardShortcut(inputShortcut(for: page))
                }
                if !isDocked {
                    Divider()
                    Toggle(InputPanel.hidden.title, isOn: Binding(get: { session.map { $0.uiState.inputPanel == .hidden && !$0.controls.isMoreOpen } == true }, set: { if $0 { session?.setInputPanel(.hidden) } }))
                        .keyboardShortcut(inputShortcut(for: nil))
                }
                if let session, session.offersKeyboardChoice {
                    Picker("Keyboard Type", selection: Binding(get: { session.uiState.keyboardChoice }, set: { session.setKeyboardChoice($0) })) {
                        ForEach(KeyboardChoice.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                }
            }
            .disabled(!isEnabled(command))
        case .editToolbar, .composeText:
            Button(command.title) { session?.run(command) }
                .disabled(!isEnabled(command))
        case .dictate:
            if let session { DictateButton(session: session) }
        case .paste:
            Menu(command.title) {
                Button("From Clipboard") { session?.pasteDeviceClipboard() }
                Button("Password…") { session?.setPasswordEntryPresented(true) }
                Button("Login Password") { session?.pasteLoginPassword() }
                    .disabled(session?.hasLoginPassword != true)
            }
        case .zoom:
            Button("Scale to Fit") { session?.setScaleToFit(true) }
                .disabled(session == nil || session?.uiState.zoomMode == .fit)
            Button("Actual Size") { session?.setZoomMode(.actualSize) }
                .disabled(session == nil)
            if let session, session.offersWindowZoom {
                Button("Whole Window") { session.startZoom(to: .whole) { session.showWindowZoomNotice($0) } }
                Button("Window Width") { session.startZoom(to: .width) { session.showWindowZoomNotice($0) } }
            }
        case .view:
            if let session { displayMenus(session) }
        case .quality:
            if let session {
                Menu(command.title) {
                    ForEach(session.features.qualityPresets, id: \.self) { preset in
                        Button(preset.menuTitle) { session.setQuality(preset) }
                    }
                }
            }
        case .highDynamicRange:
            Toggle(command.title, isOn: Binding(get: { session?.isOn(command) == true }, set: { session?.setHDREnabled($0) }))
                .disabled(!isEnabled(command))
        case .pictureInPicture:
            Button(command.title(isOn: session?.isOn(command) == true)) { session?.run(command) }
        case .files:
            Button(command.title) { session?.run(command) }
                .keyboardShortcut(KeyEquivalent(AppShortcut.files), modifiers: AppShortcut.modifiers)
        case .mute:
            // Also without sound, for the next session that has it.
            Toggle(command.title, isOn: Binding(get: { session?.isAudioMuted == true }, set: { session?.setAudioMuted($0) }))
                .keyboardShortcut(KeyEquivalent(AppShortcut.mute), modifiers: AppShortcut.modifiers)
        case .disconnect:
            Button(command.title) { session?.run(command) }
                .keyboardShortcut(KeyEquivalent(AppShortcut.disconnect), modifiers: AppShortcut.modifiers)
        case .showWindows, .showApps, .remoteAction, .curtain, .keyboardShortcuts, .gestureGuide, .key, .modifier,
             .omarchy, .shortcut, .recorded, .pinnedKeys, .connection, .desktopPage:
            EmptyView()
        }
    }

    /// The computer's displays, and the screens attached here.
    @ViewBuilder
    private func displayMenus(_ session: SessionModel) -> some View {
        if session.layout.displays.count > 1 {
            Menu("Display") {
                ForEach(session.layout.displays) { display in
                    Button(display.name) { session.selectDisplay(display.id) }
                }
                if ExternalDisplayController.shared.offersDisplayWindow {
                    Divider()
                    Button("Show Other Display in New Window") {
                        let other = session.layout.displays.first { $0.id != session.selectedDisplay?.id } ?? session.layout.displays[0]
                        openWindow(id: "session", value: SessionWindowID(sessionID: session.id, displayID: other.id.rawValue))
                    }
                }
            }
        }
        if !session.availableExternalDisplayModes.isEmpty {
            Menu(ExternalDisplayController.shared.isWindow ? "Other Window" : "External Display") {
                ForEach(session.availableExternalDisplayModes, id: \.self) { mode in
                    Button(mode.title) { session.setExternalDisplayMode(mode) }
                }
            }
        }
    }
}

/// Tells whether the app's window is smaller than its screen (an iPad window, Split View, Stage
/// Manager), and again whenever that changes.
struct WindowModeProbe: UIViewRepresentable {
    /// `-MiniBookWindowed`: report a window whatever the real one is.
    var override = false
    var onChange: (Bool) -> Void

    func makeUIView(context: Context) -> Probe {
        let view = Probe()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: Probe, context: Context) {
        view.override = override
        view.onChange = onChange
        view.report()
    }

    final class Probe: UIView {
        var override = false
        var onChange: (Bool) -> Void = { _ in }
        private var last: Bool?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            report()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            report()
        }

        func report() {
            guard let window, let screen = window.windowScene?.screen else { return }
            let windowed = override
                || abs(window.bounds.width - screen.bounds.width) > 1
                || abs(window.bounds.height - screen.bounds.height) > 1
            guard windowed != last else { return }
            last = windowed
            // Not during layout: this changes observed state.
            DispatchQueue.main.async { [onChange] in onChange(windowed) }
        }
    }
}
