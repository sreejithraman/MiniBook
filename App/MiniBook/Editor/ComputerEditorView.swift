// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later
// Modified 2026-12-13 for MiniBook.

import SwiftUI
import MiniBookKit

/// Add or edit a computer. Address, name and sign-in come first; everything else is tucked into
/// sections that open on demand, because most people never need them.
struct ComputerEditorView: View {
    @Bindable var model: ComputerEditorModel
    /// The SSH keys a tunnel can sign in with, and the servers it trusts.
    let sshKeys: SSHKeyStore
    let hostKeys: any KnownHostsStore
    /// Called with the saved configuration, or `nil` when the user cancelled.
    var onFinish: (ComputerConfiguration?) -> Void
    var onDelete: () -> Void

    @State private var showsConnection = false
    @State private var showsTunnel = false
    @State private var showsDisplay = false
    @State private var showsAudio = false
    @State private var showsPasswordSecurity = false
    @State private var showsSSHKeys = false
    @State private var ownerCheck = OwnerCheck.unavailable
    @State private var confirmsDiscard = false
    @State private var confirmsDelete = false
    @State private var keyNames: [String] = []
    @FocusState private var focus: Field?

    private enum Field: Hashable {
        case address
        case password
        case tunnelPassword
    }

    var body: some View {
        NavigationStack {
            Form {
                basics
                signIn
                passwordSecurity
                connection
                tunnel
                display
                audio
                if !model.isNew {
                    Section {
                        Button("Delete Computer", role: .destructive) { confirmsDelete = true }
                    }
                }
            }
            .task(id: model.address) { await model.lookUpTailscaleName(of: model.address) }
            .task(id: model.awayAddress) { await model.lookUpTailscaleName(of: model.awayAddress) }
            .navigationTitle(model.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) {
                        if model.hasChanges { confirmsDiscard = true } else { onFinish(nil) }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(model.isNew ? "Add" : "Save") {
                        Task { if let saved = await model.save() { onFinish(saved) } }
                    }
                    .disabled(!model.canSave)
                }
            }
            .confirmationDialog("Discard your changes?", isPresented: $confirmsDiscard, titleVisibility: .visible) {
                Button("Discard Changes", role: .destructive) { onFinish(nil) }
                Button("Keep Editing", role: .cancel) {}
            }
            .confirmationDialog("Delete this computer?", isPresented: $confirmsDelete, titleVisibility: .visible) {
                Button("Delete Computer", role: .destructive) { onDelete() }
            }
            .alert("Password Security", item: $model.problem) { _ in
                Button("OK", role: .cancel) {}
            } message: { problem in
                Text(problem)
            }
            .sheet(isPresented: $showsSSHKeys, onDismiss: reloadKeys) {
                SSHKeysView(store: sshKeys, hostKeys: hostKeys, owner: model.owner)
            }
            .onChange(of: focus) { _, field in
                // A password only the owner can read is shown once they agree to it; both are
                // unlocked by one agreement.
                if field == .password && model.isPasswordLocked || field == .tunnelPassword && model.isTunnelPasswordLocked {
                    Task { await model.unlockPasswords() }
                }
            }
        }
        .interactiveDismissDisabled(model.hasChanges)
        .holdsUnsavedWork(model.hasChanges)
        .onAppear {
            ownerCheck = model.owner.check()
            reloadKeys()
            showsTunnel = model.isTunnelEnabled
            if model.isNew && model.address.isEmpty { focus = .address }
        }
    }

    // MARK: Sections

    private var basics: some View {
        Section {
            FieldRow("Address") {
                TextField("Address", text: $model.address, prompt: Text(verbatim: "studio-mac.local"))
                    .textContentType(.URL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focus, equals: .address)
                    .onSubmit { model.commitAddress() }
                    .accessibilityIdentifier("address")
            }
            if let name = model.suggestedFullName {
                tailscaleSuggestion("Use Full Tailscale Name", name: name) { model.useFullName() }
            } else if let name = model.suggestedAwayName {
                tailscaleSuggestion("Use Tailscale Away from Home", name: name) { model.useAwayName() }
            }
            if !model.isTunnelEnabled {
                FieldRow("Away Address") {
                    TextField("Away Address", text: $model.awayAddress, prompt: Text("Optional"))
                        .textContentType(.URL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .foregroundStyle(model.isAwayAddressValid ? .primary : Color.errorText)
                        .accessibilityValue(model.isAwayAddressValid ? model.awayAddress : String(localized: "\(model.awayAddress), Invalid"))
                        .accessibilityIdentifier("away-address")
                }
                if let name = model.suggestedFullAwayName {
                    tailscaleSuggestion("Use Full Tailscale Name", name: name) { model.useAwayName() }
                }
            }
            FieldRow("Name") {
                TextField("Name", text: $model.configuration.name, prompt: Text(model.namePlaceholder))
                    .accessibilityIdentifier("name")
            }
            icon
            ComputerColorRow(selection: $model.configuration.chosenColor, automatic: model.automaticColor)
        } footer: {
            if let problem = model.addressProblem ?? model.awayAddressProblem {
                Label(problem, systemImage: "exclamationmark.circle")
                    .foregroundStyle(Color.errorText)
            } else if model.isNew, model.isTunnelEnabled {
                Text("Enter a host name or IP address. On a Mac, find it in System Settings → General → Sharing.")
            } else if model.isNew {
                Text("Enter a host name or IP address. On a Mac, find it in System Settings → General → Sharing. The away address, such as a Tailscale or VPN name, is used when the first doesn’t answer.")
            } else if !model.isTunnelEnabled {
                Text("The away address, such as a Tailscale or VPN name, is used when the first doesn’t answer.")
            }
        }
    }

    /// What the computer is shown as. Automatic has the picture of what MiniBook has learned, if anything.
    private var icon: some View {
        let automatic = model.automaticKind
        let chosen = model.configuration.chosenKind
        let title = chosen?.name ?? String(localized: "Automatic")
        // The whole row opens it, as a picker's does.
        return Menu {
            Picker("Icon", selection: $model.configuration.chosenKind) {
                Label { Text("Automatic") } icon: { Image(kind: automatic) }.tag(ComputerKind?.none)
                Section {
                    ForEach(ComputerKind.allCases, id: \.self) { kind in
                        Label { Text(verbatim: kind.name) } icon: { Image(kind: kind) }.tag(Optional(kind))
                    }
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            FieldRow("Icon") {
                let picture = Image(kind: chosen ?? automatic)
                let name = HStack(spacing: 6) {
                    Text(verbatim: title)
                    Image(systemName: "chevron.up.chevron.down").font(.footnote)
                }
                // Side by side, or stacked where the text is too large for that.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { picture; name }
                    VStack(alignment: .leading, spacing: 4) { picture; name }
                }
                .foregroundStyle(Color.supportingText)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .tint(.primary)
        .accessibilityLabel("Icon")
        .accessibilityValue(chosen == nil ? [title, automatic?.name].compactMap(\.self).joined(separator: ", ") : title)
        .accessibilityIdentifier("computer-icon")
    }

    private func tailscaleSuggestion(_ title: LocalizedStringKey, name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(verbatim: name)
                    .font(.footnote)
                    .foregroundStyle(Color.supportingText)
            }
        }
        .accessibilityIdentifier("tailscale-suggestion")
    }

    private var signIn: some View {
        Section {
            FieldRow("User Name") {
                TextField("User Name", text: $model.configuration.username, prompt: Text("Ask Every Time"))
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("username")
            }
            FieldRow("Password") {
                SecureField("Password", text: $model.password, prompt: Text(model.isPasswordLocked ? "Saved" : "Ask Every Time"))
                    .textContentType(.password)
                    .focused($focus, equals: .password)
                    .accessibilityIdentifier("password")
            }
        } header: {
            Text("Sign In")
        }
    }

    private var passwordSecurity: some View {
        Section {
            DisclosureGroup("Password Security", isExpanded: $showsPasswordSecurity) {
                SecretProtectionToggles(
                    protection: $model.configuration.passwordProtection, ownerCheck: ownerCheck,
                    applies: model.hasPassword, offersICloudKeychain: false
                )
            }
        }
    }

    private var connection: some View {
        Section {
            DisclosureGroup("Connection", isExpanded: $showsConnection) {
                // The protocol is detected on connecting, as Screen Sharing does. Modes are a Mac's:
                // a computer found to be another VNC server has none.
                if !model.configuration.isKnownVNCServer {
                    Picker("Mode", selection: modeBinding) {
                        ForEach(ComputerConfiguration.Mode.allCases, id: \.self) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .disabled(model.isTunnelEnabled)
                }
                FieldRow("Port") {
                    TextField("Port", text: $model.portText, prompt: Text("5900"))
                        .keyboardType(.numberPad)
                        .foregroundStyle(model.isPortValid ? .primary : Color.errorText)
                        // Not by colour alone.
                        .accessibilityValue(model.isPortValid ? model.portText : String(localized: "\(model.portText), Invalid"))
                }
                Toggle("View Only", isOn: $model.configuration.observeOnly)
                FieldRow("MAC Address") {
                    TextField("MAC Address", text: $model.wakeAddressText, prompt: Text("Optional"))
                        .keyboardType(.asciiCapable)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .foregroundStyle(model.isWakeAddressValid ? .primary : Color.errorText)
                        .accessibilityValue(model.isWakeAddressValid ? model.wakeAddressText : String(localized: "\(model.wakeAddressText), Invalid"))
                        .accessibilityIdentifier("wake-address")
                }
            }
        } footer: {
            if let problem = model.wakeAddressProblem {
                Label(problem, systemImage: "exclamationmark.circle")
                    .foregroundStyle(Color.errorText)
            } else if showsConnection {
                Text("With its MAC address, MiniBook can wake the computer on the same network. On a Mac, find it in System Settings → Network → Details → Hardware, or sign in to Files over SSH to fill it in. For now the wake goes straight to the computer’s IP address; waking it by its network name is coming.")
            }
        }
    }

    private var tunnel: some View {
        Section {
            DisclosureGroup("SSH", isExpanded: $showsTunnel) {
                Toggle("Use SSH Tunnel", isOn: $model.configuration.tunnel.isEnabled)
                    .accessibilityIdentifier("use-ssh-tunnel")
                FieldRow("Server") {
                    TextField("SSH Server", text: $model.configuration.tunnel.host, prompt: Text("Same as Address"))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                }
                FieldRow("Port") {
                    TextField("SSH Port", text: $model.tunnelPortText, prompt: Text("22"))
                        .keyboardType(.numberPad)
                        .foregroundStyle(model.isTunnelPortValid ? .primary : Color.errorText)
                        .accessibilityValue(model.isTunnelPortValid ? model.tunnelPortText : String(localized: "\(model.tunnelPortText), Invalid"))
                }
                FieldRow("User Name") {
                    TextField("SSH User Name", text: $model.configuration.tunnel.username, prompt: Text("Same as Sign In"))
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                FieldRow("Password") {
                    SecureField("SSH Password", text: $model.tunnelPassword, prompt: Text(model.isTunnelPasswordLocked ? "Saved" : "Ask Every Time"))
                        .focused($focus, equals: .tunnelPassword)
                }
                Picker("SSH Key", selection: $model.configuration.tunnel.keyName) {
                    Text("None").tag(String?.none)
                    ForEach(keyNames, id: \.self) { name in
                        Text(name).tag(Optional(name))
                    }
                }
                Button("Manage SSH Keys") { showsSSHKeys = true }
            }
        } footer: {
            if showsTunnel {
                if model.isTunnelEnabled {
                    Text("Screen sharing travels inside an encrypted SSH connection. High Performance mode and audio are turned off.")
                } else if model.resolved().tunnelServerIsComputer {
                    Text("Files, and windows on a Linux desktop, use this sign-in. Screen sharing connects directly.")
                } else {
                    Text("Only the tunnel uses this server. Files, and windows on a Linux desktop, sign in to the computer itself.")
                }
            }
        }
    }

    private var display: some View {
        Section {
            DisclosureGroup("Display", isExpanded: $showsDisplay) {
                Picker("Show", selection: displayBinding) {
                    Text("Computer’s Displays").tag(ComputerConfiguration.Display.remoteDisplays)
                    Text("Fit This Device").tag(ComputerConfiguration.Display.fitToDevice)
                }
                .disabled(!model.configuration.allowsFittedDisplay)
                if displayBinding.wrappedValue == .fitToDevice {
                    Toggle("Retina", isOn: $model.configuration.prefersRetina)
                        .accessibilityIdentifier("retina-display")
                    Toggle("Secondary Display", isOn: $model.configuration.hasSecondaryDisplay)
                        .accessibilityIdentifier("secondary-display")
                }
                Picker("Quality", selection: $model.configuration.quality) {
                    Text("Adaptive").tag(ComputerConfiguration.Quality.adaptive)
                    Text("Full").tag(ComputerConfiguration.Quality.full)
                }
            }
        } footer: {
            if showsDisplay { Text("Fit This Device makes a display the size of this screen in High Performance mode.") }
        }
    }

    private var audio: some View {
        Section {
            DisclosureGroup("Audio and Clipboard", isExpanded: $showsAudio) {
                Toggle("Play Sound", isOn: audioBinding)
                    .disabled(!model.configuration.allowsAudio)
                Toggle("Share Clipboard", isOn: $model.configuration.clipboardEnabled)
            }
        } footer: {
            if showsAudio { Text("Plays the computer’s sound on this device in High Performance mode.") }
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

    /// Shows Standard while the tunnel forces it, without overwriting the user's own choice.
    private var modeBinding: Binding<ComputerConfiguration.Mode> {
        Binding(get: { model.effectiveMode }, set: { model.configuration.mode = $0 })
    }

    /// Shows the computer's own displays while there can be no fitted one, keeping the user's choice.
    private var displayBinding: Binding<ComputerConfiguration.Display> {
        Binding(
            get: { model.configuration.allowsFittedDisplay ? model.configuration.display : .remoteDisplays },
            set: { model.configuration.display = $0 }
        )
    }

    /// Off while there can be no sound, and back to the user's choice when there can.
    private var audioBinding: Binding<Bool> {
        Binding(get: { model.configuration.audioEnabled && model.configuration.allowsAudio }, set: { model.configuration.audioEnabled = $0 })
    }
}
