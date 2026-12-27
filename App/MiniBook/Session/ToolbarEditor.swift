// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import RemoteDesktopCore
import RemoteDesktopInteraction
import SwiftUI
import UIKit

/// What is pinned to the toolbar, to reorder and take off, above everything that can be added. A
/// change is on the toolbar at once.
struct ToolbarEditor: View {
    let session: SessionModel
    @State private var isRecording = false
    @State private var confirmsReset = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let context = session.commandContext
        let pinned = session.pinnedCommands
        NavigationStack {
            List {
                Section {
                    Picker("When collapsed, keep", selection: Binding(get: { session.keptButton }, set: session.setKeptButton)) {
                        ForEach(session.toolbarButtons) { button in
                            Text(title(of: button)).tag(button)
                        }
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("keep-when-collapsed")
                }
                Section {
                    if pinned.isEmpty {
                        Text("No keys on the toolbar. Add some from below.").foregroundStyle(Color.supportingText)
                    }
                    ForEach(pinned, id: \.self) { command in
                        let index = pinned.firstIndex(of: command) ?? 0
                        PinnedRow(session: session, command: command, isAvailable: SessionCommandCatalog.isAvailable(command, in: context))
                            .accessibilityElement(children: .combine)
                            .accessibilityActions {
                                if index > 0 { Button("Move Up") { move([index], to: index - 1) } }
                                if index < pinned.count - 1 { Button("Move Down") { move([index], to: index + 2) } }
                                Button("Remove") { remove([index]) }
                            }
                            .accessibilityIdentifier("edit-\(command.id)")
                    }
                    .onMove(perform: move)
                    .onDelete(perform: remove)
                } header: {
                    Text("On the Toolbar")
                } footer: {
                    if context.desktop == .omarchy {
                        Text("Where there’s less room, the last ones move behind the Keys button first.")
                    } else {
                        Text("Where there’s less room, the last ones move behind the ⌘ button first.")
                    }
                }
                Section {
                    Button("Record Shortcut…", systemImage: "record.circle") { isRecording = true }
                        .accessibilityIdentifier("record-shortcut")
                }
                ForEach(SessionCommandCatalog.tray(in: context)) { group in
                    let commands = group.commands.filter { !pinned.contains($0) }
                    if !commands.isEmpty, case .section(let title?) = group.kind {
                        Section(title) { ForEach(commands, id: \.self, content: addRow) }
                    }
                }
                Section {
                    Button("Reset to Defaults", role: .destructive) { confirmsReset = true }
                        .disabled(!session.hasCustomizedToolbar)
                        .accessibilityIdentifier("reset-toolbar")
                        .confirmationDialog("Reset the toolbar?", isPresented: $confirmsReset, titleVisibility: .visible) {
                            Button("Reset to Defaults", role: .destructive) { change { session.resetToolbar() } }
                        } message: {
                            if session.hasChosenPins {
                                Text("This restores the default keys and keeps Keyboard when collapsed. Shortcuts you recorded for this kind of computer will be removed.")
                            } else {
                                Text("The toolbar will keep Keyboard when collapsed.")
                            }
                        }
                } footer: {
                    Text(scope)
                }
            }
            .buttonStyle(.borderless)
            .environment(\.editMode, .constant(.active))
            .sensoryFeedback(.selection, trigger: pinned)
            .navigationTitle("Edit Toolbar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { session.setPresentedTool(nil) }
                        .accessibilityIdentifier("close-toolbar-editor")
                }
            }
            .navigationDestination(isPresented: $isRecording) {
                ShortcutRecorderScreen(session: session) { command in
                    add(command)
                    isRecording = false
                }
            }
        }
    }

    private func title(of button: ToolbarButton) -> String {
        switch button {
        case .nothing: String(localized: "Nothing")
        case .page(.keyboard): String(localized: "Keyboard")
        case .page(let page): page.title
        case .connection: SessionCommand.connection.title
        case .view: SessionCommand.view.title
        case .zoom: SessionCommand.zoom.title
        case .more: String(localized: "More")
        case .desktop: session.showsWorkspaceStrip ? String(localized: "Workspace Switcher") : String(localized: "App Switcher")
        case .keys: SessionCommand.pinnedKeys.title
        case .pasteMenu: String(localized: "Paste Menu")
        case .touchMode: SessionCommand.toggleInputMode.title
        case .pinned(let command):
            if case .shortcut = command { command.shortcutTitle(on: session.commandContext.desktop) }
            else { session.title(of: command) }
        }
    }

    private var scope: LocalizedStringKey {
        switch session.commandContext.desktop {
        case .mac: "This toolbar is for every Mac you connect to from this device."
        case .omarchy: "This toolbar is for every Omarchy desktop you connect to from this device."
        case .other: "This toolbar is for every computer you connect to from this device that isn’t a Mac or an Omarchy desktop."
        }
    }

    private func addRow(_ command: SessionCommand) -> some View {
        Button { add(command) } label: {
            HStack(spacing: 12) {
                Image(systemName: "plus.circle.fill")
                    .foregroundStyle(.white, .green)
                    .font(.title3)
                PinnedRow(session: session, command: command)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .foregroundStyle(.primary)
        .accessibilityLabel("Add \(session.title(of: command))")
        .accessibilityIdentifier("add-\(command.id)")
    }

    private func add(_ command: SessionCommand) {
        guard !session.pinnedCommands.contains(command) else { return }
        change { session.setPinnedCommands(session.pinnedCommands + [command]) }
        AccessibilityNotification.Announcement(String(localized: "Added \(session.title(of: command))")).post()
    }

    private func move(_ offsets: IndexSet, to destination: Int) {
        var commands = session.pinnedCommands
        commands.move(fromOffsets: offsets, toOffset: destination)
        change { session.setPinnedCommands(commands) }
    }

    private func remove(_ offsets: IndexSet) {
        var commands = session.pinnedCommands
        commands.remove(atOffsets: offsets)
        change { session.setPinnedCommands(commands) }
    }

    private func change(_ body: () -> Void) {
        withAnimation(reduceMotion ? nil : .default, body)
    }
}

/// A command as the toolbar draws it, with its name and keys.
private struct PinnedRow: View {
    let session: SessionModel
    let command: SessionCommand
    var isAvailable = true
    @ScaledMetric(relativeTo: .body) private var scaledSide: CGFloat = 36
    @Environment(\.dynamicTypeSize) private var textSize

    private var side: CGFloat { min(scaledSide, 56) }

    var body: some View {
        // Between the list's own controls there is not the width for both at the largest text sizes.
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            PinnedKeyFace(command: command, size: side / 2)
                .padding(2)
                .frame(width: side, height: side)
                .background(Color(uiColor: .tertiarySystemFill), in: .rect(cornerRadius: side / 4))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                // Said, since a list's own font for a row does not keep to the limit below.
                Text(session.title(of: command)).font(.body)
                if let detail { Text(verbatim: detail).font(.footnote).foregroundStyle(Color.supportingText) }
            }
            .multilineTextAlignment(.leading)
            // Larger, a word such as Screenshot no longer fits on a line.
            .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        }
        .opacity(isAvailable ? 1 : 0.6)
    }

    private var detail: String? {
        if !isAvailable { return String(localized: "Not available on this computer") }
        // Where the name does not have them.
        return command.combination.map { $0.text(on: session.commandContext.desktop) }.flatMap { session.title(of: command).contains($0) ? nil : $0 }
    }
}

// MARK: Recording

/// Records one combination: all at once on a hardware keyboard, or from modifiers chosen here and a
/// key typed on the system's keyboard or chosen from a menu.
private struct ShortcutRecorderScreen: View {
    let session: SessionModel
    let add: (SessionCommand) -> Void
    @State private var recorder = ShortcutRecorder()
    @Environment(\.dynamicTypeSize) private var textSize

    private var command: SessionCommand? { recorder.shortcut?.command }
    private var isPinned: Bool { command.map(session.pinnedCommands.contains) ?? false }
    private var canAdd: Bool { command != nil && !isPinned }

    var body: some View {
        Form {
            Section {
                combination
            } footer: {
                Text(note).foregroundStyle(recorder.isRefused ? Color.errorText : Color.supportingText)
                    .accessibilityIdentifier("recorder-note")
            }
            Section {
                modifiers
                Menu("Choose a Key", systemImage: "keyboard") {
                    ForEach(SessionCommandCatalog.recordableKeys, id: \.self) { keys in
                        Section {
                            ForEach(keys, id: \.self) { key in
                                Button(session.title(of: .key(key))) { recorder.choose(key) }
                            }
                        }
                    }
                }
                .accessibilityIdentifier("choose-key")
            } footer: {
                Text("This device keeps some combinations, such as ⌘Tab, for itself. Choose their modifiers and key here.")
            }
        }
        .scrollDismissesKeyboard(.never)
        .interactiveDismissDisabled(canAdd)
        .holdsUnsavedWork(canAdd)
        .navigationTitle("Record Shortcut")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Add") { if let command { add(command) } }
                    .disabled(!canAdd)
                    .accessibilityIdentifier("add-shortcut")
            }
        }
        .onChange(of: recorder) { _, new in
            guard let name = new.isRefused ? note : command.map(session.title(of:)) else { return }
            AccessibilityNotification.Announcement(name).post()
        }
    }

    private var combination: some View {
        let text = recorder.text(on: session.commandContext.desktop)
        let name = command.map(session.title(of:)) ?? String(localized: "Press a combination, or type a key")
        return VStack(spacing: 4) {
            Text(verbatim: text.isEmpty ? "–" : text)
                .font(.system(.largeTitle, design: .rounded).weight(.semibold))
                .minimumScaleFactor(0.5)
                .lineLimit(1)
            Text(name)
                .opacity(name == text ? 0 : 1)
                .font(.subheadline)
                .foregroundStyle(Color.supportingText)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .accessibilityHidden(true)
        // The keyboard belongs to this, and a tap brings it back.
        .overlay {
            KeyRecorder(value: command.map(session.title(of:)) ?? "") { recorder.press($0, characters: $1, modifiers: $2) } onType: { recorder.type($0) }
        }
    }

    private var note: String {
        if recorder.isRefused { return String(localized: "That key can’t be recorded.") }
        if isPinned { return String(localized: "This is already on the toolbar.") }
        return ""
    }

    private var modifiers: some View {
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            ForEach(RecordedShortcut.modifierKeys, id: \.self) { modifier in
                let isOn = recorder.modifiers.contains(modifier.keyModifier)
                let name = session.title(of: .modifier(modifier))
                Button { recorder.toggle(modifier) } label: {
                    VStack(spacing: 2) {
                        Text(verbatim: modifier.symbol).font(.title3.weight(.medium))
                        Text(name).font(.caption2).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .foregroundStyle(isOn ? Color.white : .primary)
                    .background(isOn ? Color.prominentFill : Color(uiColor: .tertiarySystemFill), in: .rect(cornerRadius: 10))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(name)
                .accessibilityAddTraits(isOn ? [.isToggle, .isSelected] : .isToggle)
                .accessibilityIdentifier("record-\(modifier.rawValue)")
            }
        }
    }
}

/// Takes the keyboard while a combination is recorded.
private struct KeyRecorder: UIViewRepresentable {
    let value: String
    let onPress: (KeyCode, String, KeyModifiers) -> Void
    let onType: (String) -> Void

    func makeUIView(context: Context) -> KeyRecorderView { KeyRecorderView() }

    func updateUIView(_ view: KeyRecorderView, context: Context) {
        view.onPress = onPress
        view.onType = onType
        view.accessibilityValue = value
    }
}

private final class KeyRecorderView: UIView, UIKeyInput {
    var onPress: (KeyCode, String, KeyModifiers) -> Void = { _, _, _ in }
    var onType: (String) -> Void = { _ in }
    private var lastPress: TimeInterval = 0

    init() {
        super.init(frame: .zero)
        backgroundColor = .clear
        isAccessibilityElement = true
        accessibilityLabel = String(localized: "Shortcut")
        accessibilityHint = String(localized: "Press a combination, or type a key")
        accessibilityIdentifier = "shortcut-recorder"
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override var canBecomeFirstResponder: Bool { true }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
        // Not during layout, which taking the keyboard starts again.
        Task { [weak self] in self?.becomeFirstResponder() }
    }

    @objc private func tapped() { becomeFirstResponder() }

    override func accessibilityActivate() -> Bool { becomeFirstResponder() }

    // Not passed on to `super`, or the system would type them too.

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let others = presses.filter { $0.key == nil }
        if !others.isEmpty { super.pressesBegan(others, with: event) }
        for key in presses.compactMap(\.key) {
            lastPress = ProcessInfo.processInfo.systemUptime
            onPress(KeyCode(rawValue: UInt16(truncatingIfNeeded: key.keyCode.rawValue)), key.charactersIgnoringModifiers,
                    InputCaptureView.modifiers(key.modifierFlags))
        }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let others = presses.filter { $0.key == nil }
        if !others.isEmpty { super.pressesEnded(others, with: event) }
    }

    let hasText = true

    func insertText(_ text: String) {
        // The system can deliver a hardware key's text as well.
        guard ProcessInfo.processInfo.systemUptime - lastPress > 0.05 else { return }
        onType(text)
    }

    func deleteBackward() { onPress(.deleteBackward, "", []) }

    var autocorrectionType: UITextAutocorrectionType = .no
    var autocapitalizationType: UITextAutocapitalizationType = .none
    var spellCheckingType: UITextSpellCheckingType = .no
    var smartQuotesType: UITextSmartQuotesType = .no
    var smartDashesType: UITextSmartDashesType = .no
    var smartInsertDeleteType: UITextSmartInsertDeleteType = .no
    var inlinePredictionType: UITextInlinePredictionType = .no
    var keyboardType: UIKeyboardType = .asciiCapable
}
