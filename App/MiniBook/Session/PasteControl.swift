// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import UIKit
import MiniBookKit

/// The toolbar's ways to paste: this device's clipboard, the password the computer was signed in to with,
/// or another from the system's password picker (``PasswordEntryBar``).
struct PasteMenu: View {
    let session: SessionModel

    var body: some View {
        let command = SessionCommand.paste
        PasteMenuButton(session: session)
            .controlStripTarget()
            .accessibilityShowsLargeContentViewer { Label(command.title, systemImage: command.systemImage ?? "") }
    }
}

/// UIKit's button, which asks what is in its menu each time it opens. SwiftUI's `Menu` keeps what it first
/// showed, and with clipboard sharing off nothing says that there is something else on the clipboard.
private struct PasteMenuButton: UIViewRepresentable {
    let session: SessionModel

    /// The button outlives a change of session, which must not leave the other one's password in its menu.
    @MainActor final class Coordinator {
        weak var session: SessionModel?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIButton {
        let command = SessionCommand.paste
        var configuration = UIButton.Configuration.plain()
        configuration.contentInsets = .zero
        // A tall symbol: at the 19 points of ``ControlStripGlyph`` it stands out from the others.
        configuration.image = UIImage(systemName: command.systemImage ?? "",
                                      withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .medium))
        // The toolbar dims it itself.
        configuration.imageColorTransformer = UIConfigurationColorTransformer { _ in .label }
        let button = UIButton(configuration: configuration)
        button.configurationUpdateHandler = { $0.alpha = $0.isHighlighted ? 0.6 : 1 }
        button.showsMenuAsPrimaryAction = true
        button.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [coordinator = context.coordinator] completion in
            completion(coordinator.session.map(Self.choices) ?? [])
        }])
        button.accessibilityLabel = command.title
        button.accessibilityHint = String(localized: "Pastes this device’s clipboard or a password")
        button.accessibilityIdentifier = "paste-menu"
        return button
    }

    func updateUIView(_ button: UIButton, context: Context) {
        context.coordinator.session = session
        button.isEnabled = context.environment.isEnabled
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIButton, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: ToolbarPlan.button, height: ToolbarPlan.button))
    }

    /// One that cannot be used says why.
    private static func choices(for session: SessionModel) -> [UIAction] {
        func choice(_ title: String, _ symbol: String, _ identifier: String, unavailable: String? = nil,
                    action: @escaping (SessionModel) -> Void) -> UIAction {
            let choice = UIAction(title: title, subtitle: unavailable, image: UIImage(systemName: symbol),
                                  attributes: unavailable == nil ? [] : .disabled) { [weak session] _ in
                if let session { action(session) }
            }
            choice.accessibilityIdentifier = identifier
            return choice
        }
        // Whether there is text can be asked without iOS's question.
        let hasText = UIPasteboard.general.hasStrings
        return [
            choice(SessionCommand.paste.title, SessionCommand.paste.systemImage ?? "", "paste-clipboard",
                   unavailable: hasText ? nil : String(localized: "No text on the clipboard")) { $0.pasteDeviceClipboard() },
            choice(String(localized: "Login Password"), "person.badge.key", "paste-login-password",
                   unavailable: session.hasLoginPassword ? nil : String(localized: "Not available in this session")) { $0.pasteLoginPassword() },
            choice(String(localized: "Password…"), "key", "paste-password") { $0.setPasswordEntryPresented(true) },
        ]
    }
}

/// Passwords are typed, and go on no clipboard, so they can be pasted in every clipboard mode. In More
/// above the keyboard, which has the clipboard beside it.
struct PastePasswordActions: View {
    let session: SessionModel

    var body: some View {
        let hasLogin = session.hasLoginPassword
        Button { session.pasteLoginPassword() } label: {
            // A menu shows the second text as a subtitle, though not one inside a `Label`.
            Text("Login Password")
            if !hasLogin { Text("Not available in this session") }
            Image(systemName: "person.badge.key")
        }
        .disabled(!hasLogin)
        .accessibilityIdentifier("paste-login-password")
        Button("Password…", systemImage: "key") { session.setPasswordEntryPresented(true) }
            .accessibilityIdentifier("paste-password")
    }
}

/// Sends this device's clipboard to the remote computer and pastes it there, in one press, from the
/// bar above the keyboard. It is the system's control, which gets the clipboard without iOS asking
/// "Allow Paste?". With clipboard sharing off it types the text instead.
struct SessionPasteControl: View {
    let session: SessionModel

    var body: some View {
        // Give each copy its own button. Its callback can arrive after the next copy has
        // appeared, so capture the count here and never acknowledge a newer one on delivery.
        let offeredCount = UIPasteboard.general.changeCount
        // Read for the view to follow it: nothing else here says that there is a new copy.
        let _ = session.clipboard.hasUnsentChange
        PasteButton(payloadType: String.self) { strings in
            let count = UIPasteboard.general.changeCount
            session.paste(strings.joined(separator: "\n"), changeCount: count == offeredCount ? count : nil)
        }
        .id(offeredCount)
        .labelStyle(.iconOnly)
        .buttonBorderShape(.roundedRectangle(radius: 6))
        .tint(Color(uiColor: .systemGray))
        .frame(height: 36)
        .accessibilityIdentifier("accessory-paste")
    }
}

extension SessionModel {
    /// Pastes this device's clipboard, read here and now: a press is the moment iOS may ask "Allow
    /// Paste?". A clipboard without text is not read, since the question would be for nothing.
    @discardableResult
    func pasteDeviceClipboard() -> CommandResult {
        paste {
            let count = UIPasteboard.general.changeCount
            guard UIPasteboard.general.hasStrings, let text = UIPasteboard.general.string else { return nil }
            return (text, UIPasteboard.general.changeCount == count ? count : nil)
        }
    }
}
