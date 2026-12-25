// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import SwiftUI

/// Lets a Linux desktop that turned this device down know it from now on, or turns SSH on there. Below
/// the fold, so that the terminal it opens there stays in view above.
struct WindowSetupSheet: View {
    let setup: WindowSetup
    let session: SessionModel
    @State private var detent: PresentationDetent

    init(setup: WindowSetup, session: SessionModel) {
        self.setup = setup
        self.session = session
        // Turning SSH on changes more, all of it to be read before there is anything to see above.
        _detent = State(initialValue: setup.need == .ssh ? .large : .medium)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let problem = setup.problem {
                        Label(problem, systemImage: "exclamationmark.circle.fill")
                            .foregroundStyle(Color.errorText)
                            .accessibilityIdentifier("window-setup-problem")
                    }
                    if setup.hasTerminal {
                        switch setup.need {
                        case .key:
                            Text("A terminal is opening on “\(session.title)”. Once you see it, tap Add This iPhone. MiniBook types this there for you:")
                        case .ssh:
                            Text("Do you see a new terminal in front on “\(session.title)”? Then tap Enter Command. Read it there, press Return, and type your password for “\(session.title)” when it asks. MiniBook doesn’t save that password.")
                        }
                        if setup.need == .key { command }
                        // Out of the way: copying ends the setup, with the rest left to the user.
                        Menu("Terminal didn’t open?") {
                            Button("Open Terminal Again", systemImage: "terminal") { session.openTerminal() }
                            Button("Copy Command", systemImage: "doc.on.doc") { session.copyWindowSetupCommand() }
                                .accessibilityIdentifier("window-setup-copy")
                        }
                        .font(.footnote)
                        .accessibilityIdentifier("window-setup-help")
                        // Read already, before there was a terminal.
                        if setup.need == .ssh { command }
                    } else if setup.need == .ssh {
                        Text("“\(session.title)” doesn’t answer over SSH, so it’s probably turned off there. MiniBook can open a terminal and enter Omarchy’s own command to turn it on:")
                        command
                        VStack(alignment: .leading, spacing: 8) {
                            change("SSH turns on now and whenever “\(session.title)” starts, and its firewall lets SSH in. If the SSH server isn’t installed, it’s installed first.", systemImage: "power")
                            change("This device gets a key to sign in to your account there, for windows and files.", systemImage: "key")
                            change("Signing in over SSH with a password is turned off. Any device that does so needs a key first.", systemImage: "lock")
                        }
                        .font(.footnote)
                        Text("If the desktop is locked, unlock it first.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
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
            .safeAreaBar(edge: .bottom) {
                proceed
                    .buttonStyle(.borderedProminent).tint(.prominentFill)
                    .controlSize(.large)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 8)
            }
            .navigationTitle(setup.need == .ssh ? "Turn On SSH" : setup.isForFiles ? "Set Up Files" : "Set Up Windows")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { session.cancelWindowSetup() }
                }
            }
        }
        .presentationBackground(Color(uiColor: .systemGroupedBackground))
        .presentationDetents([.medium, .large], selection: $detent)
        .onChange(of: setup.hasTerminal) { detent = .medium }
        // Not dimmed: the desktop above shows when the terminal is there.
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        .interactiveDismissDisabled()
    }

    @ViewBuilder
    private var command: some View {
        if let command = setup.command {
            Text(verbatim: command)
                .font(.footnote.monospaced())
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 10))
                .accessibilityIdentifier("window-setup-command")
        }
    }

    private func change(_ text: LocalizedStringKey, systemImage: String) -> some View {
        Label(text, systemImage: systemImage)
            .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var proceed: some View {
        if !setup.hasTerminal {
            Button { session.beginWindowSetup() } label: {
                Text(setup.need == .ssh ? "Open Terminal" : "Set Up").frame(maxWidth: .infinity)
            }
            .accessibilityIdentifier("window-setup-begin")
        } else {
            Button { session.finishWindowSetup() } label: {
                Text(setup.need == .ssh ? "Enter Command" : "Add This iPhone").frame(maxWidth: .infinity)
            }
            .disabled(setup.isTerminalOpening)
            .accessibilityIdentifier("window-setup-add")
        }
    }
}
