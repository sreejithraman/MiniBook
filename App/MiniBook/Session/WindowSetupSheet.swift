// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import SwiftUI

/// Lets a Linux desktop that turned this device down know it from now on. Below the fold, so that
/// the terminal it opens there stays in view above.
struct WindowSetupSheet: View {
    let setup: WindowSetup
    let session: SessionModel

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let problem = setup.problem {
                        Label(problem, systemImage: "exclamationmark.circle.fill")
                            .foregroundStyle(Color.errorText)
                            .accessibilityIdentifier("window-setup-problem")
                    }
                    if let command = setup.command {
                        Text("A terminal is opening on “\(session.title)”. Once you see it, tap Add This iPhone. MiniBook types this there for you:")
                        Text(verbatim: command)
                            .font(.footnote.monospaced())
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 10))
                            .accessibilityIdentifier("window-setup-command")
                        // Out of the way: copying ends the setup, with the rest left to the user.
                        Menu("Terminal didn’t open?") {
                            Button("Open Terminal Again", systemImage: "terminal") { session.openTerminal() }
                            Button("Copy Command", systemImage: "doc.on.doc") { session.copyWindowSetupCommand() }
                                .accessibilityIdentifier("window-setup-copy")
                        }
                        .font(.footnote)
                        .accessibilityIdentifier("window-setup-help")
                    } else {
                        Text("“\(session.title)” doesn’t know this iPhone yet. MiniBook can make a key for it, then open a terminal there to add the key. If its screen is locked, unlock it first.")
                        Text("This iPhone will be able to sign in to your account there over SSH, for windows and files.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
            }
            .safeAreaInset(edge: .bottom) {
                proceed
                    .buttonStyle(.borderedProminent).tint(.prominentFill)
                    .controlSize(.large)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 8)
            }
            .navigationTitle("Set Up Windows")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { session.cancelWindowSetup() }
                }
            }
        }
        .presentationBackground(Color(uiColor: .systemGroupedBackground))
        .presentationDetents([.medium, .large])
        // Not dimmed: the desktop above shows when the terminal is there.
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        .interactiveDismissDisabled()
    }

    @ViewBuilder
    private var proceed: some View {
        if setup.command == nil {
            Button { session.beginWindowSetup() } label: { Text("Set Up").frame(maxWidth: .infinity) }
                .accessibilityIdentifier("window-setup-begin")
        } else {
            Button { session.finishWindowSetup() } label: { Text("Add This iPhone").frame(maxWidth: .infinity) }
                .disabled(setup.isTerminalOpening)
                .accessibilityIdentifier("window-setup-add")
        }
    }
}
