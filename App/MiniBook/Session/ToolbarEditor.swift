// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import RemoteDesktopCore
import RemoteDesktopInteraction
import SwiftUI
import UIKit

/// What is pinned to the toolbar, to reorder and take off, with what stays beside the handle. A change is on the
/// toolbar at once.
struct ToolbarEditor: View {
    let session: SessionModel
    private enum Page: Hashable { case add, record, kept, preview }

    @State private var path: [Page] = []
    @State private var confirmsReset = false
    /// Recorded, so it would have to be recorded again.
    @State private var removing: SessionCommand?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let context = session.commandContext
        NavigationStack(path: $path) {
            List {
                pinned(in: context)
                Section {
                    // A link does nothing while the list is being edited, as this one always is.
                    Button { path.append(.kept) } label: {
                        HStack(spacing: 8) {
                            LabeledContent("When Collapsed") {
                                Text(session.title(of: session.keptButton)).foregroundStyle(Color.supportingText)
                            }
                            Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
                        }
                        .contentShape(.rect)
                    }
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("keep-when-collapsed")
                }
                Section {
                    Button("Reset Toolbar", role: .destructive) { confirmsReset = true }
                        .disabled(!session.hasCustomizedToolbar)
                        .accessibilityIdentifier("reset-toolbar")
                }
            }
            .buttonStyle(.borderless)
            .environment(\.editMode, .constant(.active))
            .sensoryFeedback(.selection, trigger: session.pinnedCommands)
            .navigationTitle("Edit Toolbar")
            .navigationSubtitle(scope)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Preview Toolbar", systemImage: "eye") { path.append(.preview) }
                        .accessibilityIdentifier("preview-toolbar")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { session.setPresentedTool(nil) }
                        .accessibilityIdentifier("close-toolbar-editor")
                }
            }
            .alert(resetTitle, isPresented: $confirmsReset) {
                Button("Reset Toolbar", role: .destructive) { change { session.resetToolbar() } }
                Button("Cancel", role: .cancel) {}
            } message: {
                let recorded = session.recordedPinCount
                if recorded > 0 {
                    Text("This restores the original pins and keeps the last panel when collapsed. ^[\(recorded) recorded shortcut](inflect: true) will be removed.")
                } else {
                    Text("This restores the original pins and keeps the last panel when collapsed.")
                }
            }
            .alert("Remove Shortcut?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { command in
                Button("Remove", role: .destructive) { take(command) }
                Button("Cancel", role: .cancel) {}
            } message: { command in
                Text("To use \(session.title(of: command)) here again, you’ll have to record it again.")
            }
            .navigationDestination(for: Page.self) { page in
                switch page {
                case .add: AddShortcutScreen(session: session, record: { path.append(.record) }, add: add)
                case .record:
                    ShortcutRecorderScreen(session: session) { command in
                        add(command)
                        path = []
                    }
                case .kept: KeptButtonScreen(session: session)
                case .preview: ToolbarPreview(session: session)
                }
            }
        }
        .environment(\.sessionAccent, session.accent)
        .modifier(LowerPane(session: session))
    }

    private func pinned(in context: SessionCommandContext) -> some View {
        let pinned = chosen
        return Section {
            if pinned.isEmpty {
                Text("Nothing is pinned. Choose Add to pin keys and actions.").foregroundStyle(Color.supportingText)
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
            HStack {
                Text("Pinned")
                Spacer()
                Button { path.append(.add) } label: {
                    Label("Add", systemImage: "plus")
                        .font(.subheadline.weight(.semibold))
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(.rect)
                }
                .foregroundStyle(.tint)
                .accessibilityLabel("Add to Toolbar")
                .accessibilityIdentifier("add-to-toolbar")
            }
        } footer: {
            Text("These are among the toolbar’s keys, in this order, after the modifiers, Escape and Tab. Swipe along the toolbar to see them all.")
        }
    }

    private var scope: Text {
        switch session.commandContext.desktop {
        case .mac: Text("All Macs on this device")
        case .omarchy: Text("All Omarchy desktops on this device")
        case .other: Text("All other computers on this device")
        }
    }

    private var resetTitle: Text {
        switch session.commandContext.desktop {
        case .mac: Text("Reset Toolbar for All Macs?")
        case .omarchy: Text("Reset Toolbar for All Omarchy Desktops?")
        case .other: Text("Reset Toolbar for All Other Computers?")
        }
    }

    /// Without the keys every toolbar has. Those stay in the saved list.
    private var chosen: [SessionCommand] { session.pinnedCommands.filter { !SessionCommandCatalog.isAlwaysOnToolbar($0) } }

    private func add(_ command: SessionCommand) {
        guard !session.isPinned(command) else { return }
        change { session.setPinnedCommands(session.pinnedCommands + [command]) }
        AccessibilityNotification.Announcement(String(localized: "Added \(session.title(of: command))")).post()
    }

    private func move(_ offsets: IndexSet, to destination: Int) {
        var commands = chosen
        commands.move(fromOffsets: offsets, toOffset: destination)
        change { session.setPinnedCommands(session.pinnedCommands.filter(SessionCommandCatalog.isAlwaysOnToolbar) + commands) }
    }

    private func remove(_ offsets: IndexSet) {
        let commands = chosen
        for command in offsets.map({ commands[$0] }) {
            if SessionCommandCatalog.requiresRecording(command) { removing = command } else { take(command) }
        }
    }

    private func take(_ command: SessionCommand) {
        change { session.setPinnedCommands(session.pinnedCommands.filter { $0 != command }) }
    }

    private func change(_ body: () -> Void) {
        withAnimation(reduceMotion ? nil : .default, body)
    }
}

/// Folded like a laptop the editor has the pane below the fold, and the desktop stays in sight above it.
private struct LowerPane: ViewModifier {
    let session: SessionModel

    func body(content: Content) -> some View {
        if session.uiState.isDeckDocked, let height = session.controls.deckHeight {
            content.presentationDetents([.height(height)]).presentationDragIndicator(.hidden)
        } else {
            content
        }
    }
}

/// What can be pinned, with the way to record what is not here.
private struct AddShortcutScreen: View {
    let session: SessionModel
    let record: () -> Void
    let add: (SessionCommand) -> Void
    @State private var query = ""

    var body: some View {
        let context = session.commandContext
        let words = query.trimmingCharacters(in: .whitespaces)
        let groups = SessionCommandCatalog.tray(in: context).compactMap { group in
            var group = group
            group.commands.removeAll(where: SessionCommandCatalog.isAlwaysOnToolbar)
            if !words.isEmpty { group.commands.removeAll { !matches($0, words) } }
            return group.commands.isEmpty ? nil : group
        }
        List {
            Section {
                Button("Record Shortcut…", systemImage: "record.circle", action: record)
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("record-shortcut")
            }
            ForEach(groups) { group in
                Section(group.title) { ForEach(group.commands, id: \.self, content: row) }
            }
        }
        .overlay { if groups.isEmpty { ContentUnavailableView.search(text: words) } }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search keys and actions")
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .navigationTitle("Add to Toolbar")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func matches(_ command: SessionCommand, _ words: String) -> Bool {
        let keys = command.combination.map { $0.text(on: session.commandContext.desktop) } ?? command.keyCap ?? ""
        return session.title(of: command).localizedStandardContains(words) || keys.localizedStandardContains(words)
    }

    private func row(_ command: SessionCommand) -> some View {
        let isPinned = session.isPinned(command)
        return Button { add(command) } label: {
            HStack(spacing: 12) {
                PinnedRow(session: session, command: command).frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: isPinned ? "checkmark" : "plus").font(.body.weight(.medium)).foregroundStyle(Color.supportingText)
            }
            .contentShape(.rect)
        }
        .foregroundStyle(.primary)
        .disabled(isPinned)
        .accessibilityLabel(isPinned ? Text(session.title(of: command)) : Text("Add \(session.title(of: command))"))
        .accessibilityValue(isPinned ? Text("Already pinned") : Text(verbatim: ""))
        .accessibilityIdentifier("add-\(command.id)")
    }
}

/// What stays beside the handle.
private struct KeptButtonScreen: View {
    let session: SessionModel
    @ScaledMetric(relativeTo: .body) private var scaledSide: CGFloat = 36

    var body: some View {
        let kept = session.keptButton
        let side = min(scaledSide, 56)
        List {
            Section {
                ForEach(session.toolbarButtons) { button in
                    Button { session.setKeptButton(button) } label: {
                        HStack(spacing: 12) {
                            ToolbarFace(session: session, button: button, size: side / 2)
                                .frame(width: side, height: side)
                                .background(Color(uiColor: .tertiarySystemFill), in: .rect(cornerRadius: side / 4))
                                .accessibilityHidden(true)
                            Text(session.title(of: button)).frame(maxWidth: .infinity, alignment: .leading)
                            if button == kept { Image(systemName: "checkmark").fontWeight(.semibold).accessibilityHidden(true) }
                        }
                        .contentShape(.rect)
                    }
                    .foregroundStyle(.primary)
                    .accessibilityLabel(session.title(of: button))
                    .accessibilityAddTraits(button == kept ? .isSelected : [])
                    .accessibilityIdentifier("keep-\(button.id)")
                }
            } header: {
                VStack(spacing: 12) {
                    HandlePreview(session: session, button: kept)
                    Text("Choose one control to keep beside the handle when the toolbar collapses.")
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                }
                .textCase(nil)
                .frame(maxWidth: .infinity)
                .padding(.bottom, 12)
            }
        }
        .sensoryFeedback(.selection, trigger: kept)
        .navigationTitle("When Collapsed")
        .navigationBarTitleDisplayMode(.inline)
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
    private var isPinned: Bool { command.map(session.isPinned) ?? false }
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
    private var showsKeyboard = true
    private let emptyInputView = UIView(frame: .zero)
    private var asking: Task<Void, Never>?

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
        asking?.cancel()
        guard window != nil else { return }
        // Not during layout, which taking the keyboard starts again.
        askForKeyboard()
    }

    @objc private func tapped() { takeKeyboard() }

    override func accessibilityActivate() -> Bool { takeKeyboard() }

    // Nothing on screen once the keyboard was taken away.
    override var inputView: UIView? { showsKeyboard ? nil : emptyInputView }

    @discardableResult
    private func takeKeyboard() -> Bool {
        if !showsKeyboard {
            showsKeyboard = true
            if isFirstResponder { reloadInputViews() }
        }
        return becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        let had = isFirstResponder, done = super.resignFirstResponder()
        // The person tapped the iPad keyboard's Hide key, or iOS took the keyboard away by itself: they look the same.
        // It stays off the screen until a tap, and this has the hardware keyboard back.
        if had, done { askForKeyboard(showing: false) }
        return done
    }

    /// Nothing is over this, and it is not on its way out.
    private func isInFront(in window: UIWindow) -> Bool {
        guard var top = window.rootViewController else { return false }
        while let next = top.presentedViewController { top = next }
        let page = sequence(first: self as UIResponder, next: \.next).lazy.compactMap { $0 as? UIViewController }.first
        return isDescendant(of: top.view) && page?.transitionCoordinator == nil
    }

    /// Asks again for a moment while the request is refused or a menu is open, but not once something else has the keyboard.
    private func askForKeyboard(showing: Bool = true) {
        asking?.cancel()
        asking = Task { [weak self] in
            for _ in 0..<20 {
                guard let self, let window, !isFirstResponder else { return }
                if showing {
                    if becomeFirstResponder() { return }
                } else if window.firstView(where: \.isFirstResponder) != nil {
                    return
                } else if window.isKeyWindow, isInFront(in: window) {
                    showsKeyboard = false
                    if becomeFirstResponder() { return }
                }
                guard (try? await Task.sleep(for: .milliseconds(100))) != nil else { return }
            }
        }
    }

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
