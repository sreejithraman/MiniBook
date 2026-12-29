// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import SwiftUI

/// A computer's SSH settings, a page of its editor: they are part of its draft, and saved with it.
struct ComputerSSHView: View {
    @Bindable var model: ComputerEditorModel
    let sshKeys: SSHKeyStore
    let hostKeys: any KnownHostsStore

    @State private var keyNames: [String] = []
    @State private var showsKeys = false
    @FocusState private var isPasswordFocused: Bool

    private var usesOtherServer: Bool { !model.resolved().tunnelServerIsComputer }

    var body: some View {
        Form {
            Section {
                Toggle("Use SSH Tunnel", isOn: $model.configuration.tunnel.isEnabled)
                    .accessibilityIdentifier("use-ssh-tunnel")
            } footer: {
                if model.isTunnelEnabled {
                    Text("Screen sharing travels inside an encrypted SSH connection. High Performance mode and audio are turned off.")
                } else if usesOtherServer {
                    Text("Screen sharing connects directly.")
                } else {
                    Text("Files, and windows on a Linux desktop, use this sign-in. Screen sharing connects directly.")
                }
            }
            server
            signIn
        }
        .formLayout()
        .navigationTitle("SSH")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showsKeys, onDismiss: reloadKeys) {
            SSHKeysView(store: sshKeys, hostKeys: hostKeys, owner: model.owner)
        }
        .onAppear(perform: reloadKeys)
        .onChange(of: isPasswordFocused) { _, isFocused in
            if isFocused, model.isTunnelPasswordLocked { Task { await model.unlockPasswords() } }
        }
    }

    private var server: some View {
        Section {
            FieldRow("Host") {
                TextField("SSH Server", text: $model.configuration.tunnel.host, prompt: Text("Same as Address"))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .accessibilityIdentifier("ssh-server")
            }
            ExplainedRow(problem: model.tunnelPortProblem) {
                FieldRow("Port") {
                    TextField("SSH Port", text: $model.tunnelPortText, prompt: Text(verbatim: "22"))
                        .keyboardType(.numberPad)
                        .foregroundStyle(model.isTunnelPortValid ? .primary : Color.errorText)
                        .accessibilityValue(model.isTunnelPortValid ? model.tunnelPortText : String(localized: "\(model.tunnelPortText), Invalid"))
                        .accessibilityIdentifier("ssh-port")
                }
            }
        } header: {
            Text("SSH Server")
        } footer: {
            if usesOtherServer {
                Text("Only the tunnel uses this server. Files, and windows on a Linux desktop, sign in to the computer itself.")
            }
        }
    }

    private var signIn: some View {
        Section {
            FieldRow("User Name") {
                TextField("SSH User Name", text: $model.configuration.tunnel.username, prompt: Text("Same as Sign In"))
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("ssh-username")
            }
            FieldRow("Password") {
                PasswordField("SSH Password", text: $model.tunnelPassword, isLocked: model.isTunnelPasswordLocked)
                    .focused($isPasswordFocused)
                    .accessibilityIdentifier("ssh-password")
            }
            Picker("SSH Key", selection: $model.configuration.tunnel.keyName) {
                Text("None").tag(String?.none)
                ForEach(keyNames, id: \.self) { name in
                    Text(verbatim: name).tag(Optional(name))
                }
            }
            .accessibilityIdentifier("ssh-key")
            Button("Manage SSH Keys") { showsKeys = true }
        } header: {
            Text("SSH Sign In")
        }
    }

    private func reloadKeys() {
        guard let keys = try? sshKeys.all() else {
            // Unreadable for now: the choice stays as it is.
            keyNames = model.configuration.tunnel.keyName.map { [$0] } ?? []
            return
        }
        keyNames = keys.map(\.name)
        if let chosen = model.configuration.tunnel.keyName, !keyNames.contains(chosen) { model.configuration.tunnel.keyName = nil }
    }
}
