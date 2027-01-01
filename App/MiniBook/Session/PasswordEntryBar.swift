// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later
// Modified 2026-12-13. Share the password field clearance with the fitted desktop.

import SwiftUI
import MiniBookKit

/// A password field in the control strip's place, for a password to type at the remote computer.
///
/// iOS opens its password picker only from a password field that has the keyboard: the Passwords key
/// above the keyboard, or AutoFill in the field's menu. A password chosen there, or pasted, is sent
/// as it arrives; one typed by hand is sent with Return. The field is emptied before it goes away,
/// so that iOS is not left a filled password field to offer to save.
///
/// One that can't go on (``PasswordEntryStop``) says so and keeps the keyboard until it is put away: whoever is
/// still typing would otherwise type the rest at the desktop.
struct PasswordEntryBar: View {
    let session: SessionModel
    /// The system's own reserve at the bottom of the screen (the home indicator's strip).
    var bottomInset: CGFloat = 0
    var leadingInset: CGFloat = 0
    var trailingInset: CGFloat = 0
    /// The side the system stands its bars up along, if it does.
    var barEdge: HorizontalEdge?

    @State private var password = ""
    @FocusState private var isFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.foldContext) private var fold

    /// Clear of the system's bars and of the fold, as ``ControlStrip`` keeps.
    private func sidePadding(_ side: HorizontalEdge) -> CGFloat {
        var inset = side == .leading ? leadingInset : trailingInset
        if side == barEdge, session.uiState.showsFullScreen { inset = 0 }
        guard side == .leading, fold.pose == .book, let division = fold.division else { return 12 + inset }
        return max(12 + inset, division.maxX + 8)
    }

    static func bottomPadding(_ ui: SessionUIState, inset: CGFloat) -> CGFloat {
        max((ui.keyboardHeight ?? 0) + 8, ui.showsFullScreen ? 10 : inset + 4)
    }

    var body: some View {
        let bottom = Self.bottomPadding(session.uiState, inset: bottomInset)
        Group {
            if let stop = session.uiState.passwordEntryStop { stopped(stop.message(for: session.title)) } else { field }
        }
        .frame(maxWidth: 420)
        .padding(.leading, sidePadding(.leading))
        .padding(.trailing, sidePadding(.trailing))
        .padding(.bottom, bottom)
        // The whole stage, so that the caller's `ignoresSafeArea` measures from the screen's edge.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .animation(reduceMotion ? nil : .snappy, value: bottom)
        .environment(\.colorScheme, .dark)
        .onChange(of: session.uiState.passwordEntryStop) { password = "" }
        .onDisappear {
            // Made anew, as when the device is folded, it has lost what was in it. The rest is no password.
            if !password.isEmpty { session.stopPasswordEntry(.interrupted) }
            password = ""
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("password-entry")
    }

    private func stopped(_ message: String) -> some View {
        HStack(spacing: 12) {
            Text(message)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("password-entry-stopped")
            Button("OK", action: cancel)
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.plain)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
                .accessibilityIdentifier("password-entry-close")
        }
        .foregroundStyle(.white)
        .padding(.leading, 20)
        .padding(.trailing, 12)
        .padding(.vertical, 6)
        .background { KeySink(onEscape: cancel).accessibilityHidden(true) }
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .onAppear { AccessibilityNotification.Announcement(message).post() }
    }

    private var field: some View {
        HStack(spacing: 4) {
            Button(action: cancel) {
                ControlStripGlyph(systemImage: "xmark")
            }
            .buttonStyle(StripButtonStyle())
            .accessibilityLabel("Cancel")
            .accessibilityShowsLargeContentViewer { Label("Cancel", systemImage: "xmark") }
            .accessibilityIdentifier("password-entry-cancel")
            SecureField("Password", text: entry)
                .textContentType(.password)
                .focused($isFocused)
                .submitLabel(.send)
                .onSubmit(send)
                .onKeyPress(.escape) {
                    cancel()
                    return .handled
                }
                .padding(.trailing, 16)
                .frame(minHeight: 44)
                .accessibilityIdentifier("password-entry-field")
        }
        .padding(.leading, 6)
        .glassEffect(.regular, in: .capsule)
        .task {
            if TouchGate.isKeyboardSlow { try? await Task.sleep(for: .seconds(5)) }
            isFocused = true
        }
    }

    /// Each edit is judged as the field makes it. Seen once a view update instead, two keys typed
    /// in quick succession would look like a password arriving whole.
    private var entry: Binding<String> {
        Binding {
            password
        } set: { new in
            guard session.uiState.passwordEntryStop == nil else { return password = "" }
            let old = password
            password = new
            if PasswordEntry.isWholePassword(from: old, to: new) { send() }
        }
    }

    private func send() {
        guard session.uiState.passwordEntryStop == nil else { return password = "" }
        let entered = password
        password = ""
        if entered.isEmpty {
            session.setPasswordEntryPresented(false)
        } else {
            session.submitPasswordEntry(entered)
        }
    }

    private func cancel() {
        password = ""
        session.setPasswordEntryPresented(false)
    }
}

/// Has the keyboard and lets go of everything typed. It stays up on the screen as for the password field before it.
struct KeySink: UIViewRepresentable {
    /// Otherwise the keyboard stays as it was, and none comes up.
    var isForPassword = true
    var showsKeyboard = true
    let onEscape: () -> Void

    func makeUIView(context: Context) -> SinkView {
        let view = SinkView()
        view.isSecureTextEntry = isForPassword
        view.returnKeyType = isForPassword ? .send : .default
        view.showsKeyboard = showsKeyboard
        return view
    }
    func updateUIView(_ view: SinkView, context: Context) { view.onEscape = onEscape }

    final class SinkView: UIView, UIKeyInput {
        var onEscape: () -> Void = {}
        let hasText = false
        var showsKeyboard = true
        private let emptyInputView = UIView(frame: .zero)
        override var inputView: UIView? { showsKeyboard ? nil : emptyInputView }
        // As the password field's keyboard, which must not change under the fingers.
        var isSecureTextEntry = true
        var autocorrectionType: UITextAutocorrectionType = .no
        var autocapitalizationType: UITextAutocapitalizationType = .none
        var spellCheckingType: UITextSpellCheckingType = .no
        var returnKeyType: UIReturnKeyType = .send

        override var canBecomeFirstResponder: Bool { true }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { becomeFirstResponder() }
        }

        func insertText(_ text: String) {}
        func deleteBackward() {}

        // Not passed on, or menus and controls would have them.
        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            if presses.contains(where: { $0.key?.keyCode == .keyboardEscape }) { onEscape() }
        }
        override func pressesChanged(_ presses: Set<UIPress>, with event: UIPressesEvent?) {}
        override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {}
        override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {}
    }
}
