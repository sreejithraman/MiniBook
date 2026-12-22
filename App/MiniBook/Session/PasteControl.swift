// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import UIKit
import MiniBookKit

/// Sends this device's clipboard to the remote computer and pastes it there, in one press, from the
/// bar above the keyboard. It is the system's control, which gets the clipboard without iOS asking
/// "Allow Paste?". With clipboard sharing off it types the text instead. On the toolbar Paste is in More.
struct SessionPasteControl: View {
    let session: SessionModel

    var body: some View {
        // Give each copy its own button. Its callback can arrive after the next copy has
        // appeared, so capture the count here and never acknowledge a newer one on delivery.
        let offeredCount = UIPasteboard.general.changeCount
        HStack(alignment: .top, spacing: 2) {
            PasteButton(payloadType: String.self) { strings in
                let count = UIPasteboard.general.changeCount
                session.paste(strings.joined(separator: "\n"), changeCount: count == offeredCount ? count : nil)
            }
            .id(offeredCount)
            .transition(.identity)
            .labelStyle(.iconOnly)
            .buttonBorderShape(.roundedRectangle(radius: 6))
            .tint(Color(uiColor: .systemGray))
            .frame(height: 36)
            .accessibilityIdentifier("accessory-paste")
            ClipboardNewsDot(session: session).padding(.top, 2)
        }
        .animation(.snappy, value: session.clipboard.hasUnsentChange)
    }
}

/// Shows that this device's clipboard has changed since it was last sent.
struct ClipboardNewsDot: View {
    let session: SessionModel

    var body: some View {
        if session.clipboard.hasUnsentChange {
            Circle()
                .fill(Color.accentColor)
                .frame(width: 7, height: 7)
                .allowsHitTesting(false)
                .accessibilityElement()
                .accessibilityLabel("New Clipboard Contents")
                .accessibilityIdentifier("clipboard-changed")
                .transition(.scale.combined(with: .opacity))
        }
    }
}

/// Passwords are typed, and go on no clipboard, so they can be pasted in every clipboard mode: one from
/// the system's password picker (``PasswordEntryBar``), or the one the computer was signed in to with.
struct PastePasswordActions: View {
    let session: SessionModel

    var body: some View {
        Button("Password…", systemImage: "key") {
            session.setPasswordEntryPresented(true)
        }
        .accessibilityIdentifier("paste-password")
        Button("Login Password", systemImage: "person.badge.key") {
            session.pasteLoginPassword()
        }
        .disabled(!session.hasLoginPassword)
        .accessibilityIdentifier("paste-login-password")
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
