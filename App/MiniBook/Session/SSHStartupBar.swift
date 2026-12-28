// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import SwiftUI

/// Waits above the desktop while its user runs the command that turns SSH on, then connects.
struct SSHStartupBar: View {
    let session: SessionModel
    let startup: SSHStartup

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Over glass and whatever picture is behind it, so nothing here is dimmed.
            FloatingWords(id: message) {
                Label {
                    Text(message).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: startup.problem == nil ? "terminal.fill" : "exclamationmark.circle.fill")
                        .foregroundStyle(startup.problem == nil ? .white : .yellow)
                }
                .font(.footnote)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("ssh-startup-message")
            }
            HStack(spacing: 10) {
                if session.isOpeningWindows {
                    ProgressView()
                        .accessibilityLabel("Connecting…")
                }
                Spacer(minLength: 0)
                Button("Cancel", role: .cancel) { session.cancelSSHStartup() }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("ssh-startup-cancel")
                Button(startup.problem == nil ? "Connect" : "Try Again") { session.connectAfterSSHStartup() }
                    .buttonStyle(.borderedProminent).tint(.prominentFill)
                    .disabled(session.isOpeningWindows)
                    .accessibilityIdentifier("ssh-startup-connect")
            }
            .font(.subheadline.weight(.semibold))
            // Beside a notice or the toolbar, a little smaller rather than broken in two.
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .controlSize(.large)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: 520)
        // Larger, it would leave nothing of the terminal to read.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ssh-startup")
        .onChange(of: message, initial: true) {
            AccessibilityNotification.Announcement(message).post()
        }
    }

    private var message: String {
        if let problem = startup.problem { return problem }
        return startup.isCopied
            ? String(localized: "Paste the command in a terminal on “\(session.title)” and run it. When it says that the SSH server is running, tap Connect.")
            : String(localized: "Read the command and press Return. When it says that the SSH server is running, tap Connect.")
    }
}
