// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later
// Modified 2026-12-13 for MiniBook.

import SwiftUI
import MiniBookKit

/// Add or edit a computer. Address, name and sign-in come first. Everything else waits behind rows that
/// open on demand and say what is set behind them, because most people never need it.
struct ComputerEditorView: View {
    @Bindable var model: ComputerEditorModel
    /// The SSH keys a tunnel can sign in with, and the servers it trusts.
    let sshKeys: SSHKeyStore
    let hostKeys: any KnownHostsStore
    /// The app-wide clipboard setting, which limits this computer's.
    let clipboardMode: ClipboardMode
    /// Called with the saved configuration, or `nil` when the user cancelled.
    var onFinish: (ComputerConfiguration?) -> Void
    var onDelete: () -> Void

    @State private var showsAppearance = false
    @State private var showsConnection = false
    @State private var showsWake = false
    @State private var showsDisplay = false
    @State private var showsAudio = false
    @State private var showsPasswordSecurity = false
    @State private var ownerCheck = OwnerCheck.unavailable
    @State private var confirmsDiscard = false
    @State private var confirmsDelete = false
    /// The computer's name as the question came up.
    @State private var deletedName = ""
    @FocusState private var focus: Field?
    /// Someone types in the away address, also while an alert has the focus. It stays where it is as long.
    @State private var isTypingAwayAddress = false
    /// Counts the times the away address was to be scrolled into view.
    @State private var awayAddressReveals = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Field: Hashable {
        case address
        case awayAddress
        case name
        case username
        case password
        case port
        case wakeAddress
    }

    var body: some View {
        ScrollViewReader { form in
            editor.onChange(of: awayAddressReveals) {
                withAnimation(reduceMotion ? nil : .default) { form.scrollTo(Field.awayAddress) }
            }
        }
    }

    private var editor: some View {
        NavigationStack {
            Form {
                basics
                if model.isTailRemote {
                    Section {
                        if !model.showsConnectionMethod && (!model.password.isEmpty || !model.tunnelPassword.isEmpty) {
                            Button("Clear Entered Passwords") {
                                model.password = ""
                                model.tunnelPassword = ""
                            }
                        }
                        Toggle("Fit This Device", isOn: $model.fitsTailRemoteDisplay)
                        if model.showsTailRemoteSound {
                            Toggle("Play Sound", isOn: $model.configuration.audioEnabled)
                        }
                        Toggle("Share Clipboard", isOn: model.configuration.observeOnly ? .constant(false) : clipboardBinding)
                            .disabled(model.configuration.observeOnly || clipboardMode == .off)
                        Toggle("Observe Only", isOn: $model.configuration.observeOnly)
                        Toggle("Data Saver", isOn: $model.usesDataSaver)
                    } header: {
                        if let kind = model.automaticKind {
                            Text(kind == .omarchy ? "TailRemote for Omarchy" : "TailRemote for Mac")
                        } else {
                            Text(verbatim: "TailRemote")
                        }
                    } footer: {
                        Text("Fit This Device requests a virtual display. If it’s unavailable, MiniBook shows the primary display instead. Data Saver limits video to 30 fps and 3 Mbps.")
                    }
                } else {
                    signIn
                    options
                }
                if !model.isNew {
                    Section {
                        Button("Delete Computer", role: .destructive) { (deletedName, confirmsDelete) = (model.savedName, true) }
                    }
                }
            }
            .formLayout()
            .disabled(model.isSaving)
            .task(id: model.lookup) { await model.lookUpComputer() }
            .task(id: model.awayAddress) { await model.lookUpTailscaleName(of: model.awayAddress) }
            .navigationTitle(model.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) {
                        if model.hasChanges { confirmsDiscard = true } else { onFinish(nil) }
                    }
                    .disabled(model.isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(model.isNew ? "Add" : "Save") {
                        Task { if let saved = await model.save() { onFinish(saved) } }
                    }
                    .disabled(!model.canSave)
                }
            }
            // Alerts rather than confirmation dialogs, which leave out the way back where they are popovers.
            .alert("Discard your changes?", isPresented: $confirmsDiscard) {
                Button("Discard Changes", role: .destructive) { onFinish(nil) }
                Button("Keep Editing", role: .cancel) {}
            } message: {
                Text("Your edits to this computer will be lost.")
            }
            .alert("Delete “\(deletedName)”?", isPresented: $confirmsDelete) {
                Button("Delete Computer", role: .destructive) { onDelete() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("MiniBook removes the saved connection and its passwords. The computer itself isn’t affected.")
            }
            .alert("Couldn’t Save All Changes", item: $model.problem) { _ in
                Button("OK", role: .cancel) {}
            } message: { problem in
                Text(problem)
            }
            .onChange(of: model.showsConnectionMethod) { _, available in
                if available && !model.isSaving && !model.isTailRemote {
                    AccessibilityNotification.Announcement(String(localized: "TailRemote is available under Connection Method.")).post()
                }
            }
            .onChange(of: focus) { _, field in
                // A password only the owner can read is shown once they agree to it.
                if field == .password, model.isPasswordLocked { Task { await model.unlockPasswords() } }
                // Not in the same update: one in which another field takes the focus shows without animation.
                Task { placeAwayAddress() }
            }
            .onChange(of: showsConnection) { placeAwayAddress() }
            .restoresSelection(after: showsAlert, isEditing: focus != nil)
        }
        .interactiveDismissDisabled(model.hasChanges)
        .holdsUnsavedWork(model.hasChanges)
        .onAppear {
            ownerCheck = model.owner.check()
            if model.isNew && model.address.isEmpty { focus = .address }
        }
    }

    private var showsAlert: Bool { confirmsDiscard || confirmsDelete || model.problem != nil }

    /// Moves the away address below the address once it is left and Connection is closed, in one movement.
    private func placeAwayAddress() {
        // An alert only borrows the focus.
        guard focus != nil || !showsAlert else { return }
        withAnimation {
            isTypingAwayAddress = focus == .awayAddress
            guard !showsConnection, !isTypingAwayAddress, !model.showsAwayAddressBelowAddress else { return }
            model.settleAwayAddress()
            // A field someone went on to stays in view instead.
            if model.showsAwayAddressBelowAddress, focus == nil { awayAddressReveals += 1 }
        }
    }

    // MARK: Address, name and appearance

    private var basics: some View {
        Section {
            ExplainedRow(problem: model.addressProblem) {
                FieldRow("Address") {
                    TextField("Address", text: $model.address, prompt: Text(verbatim: "studio-mac.local"))
                        .textContentType(.URL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focus, equals: .address)
                        .onSubmit { model.commitAddress() }
                        .foregroundStyle(model.addressProblem == nil ? .primary : Color.errorText)
                        .accessibilityValue(model.addressProblem == nil ? model.address : String(localized: "\(model.address), Invalid"))
                        .accessibilityIdentifier("address")
                }
            }
            if model.showsConnectionMethod {
                Picker("Connection Method", selection: $model.useDetectedTailRemote) {
                    Text("Screen Sharing").tag(false)
                    Text(verbatim: "TailRemote").tag(true)
                        .disabled(!model.isTailRemote && model.screenSharingProblem != nil)
                }
                .dynamicTypeSize(...DynamicTypeSize.accessibility3)
                // The form supplies the title. Omit the picker’s extra label so the button speaks its name once.
                .accessibilityLabel(Text(verbatim: ""))
                .accessibilityValue(model.isTailRemote ? Text(verbatim: "TailRemote") : Text("Screen Sharing"))
                .accessibilityIdentifier("connection-method")
                if !model.isTailRemote, let problem = model.screenSharingProblem {
                    Text(problem).foregroundStyle(Color.errorText)
                }
            } else if model.changedTailRemoteAddress {
                Text("Screen Sharing is selected. MiniBook needs to check TailRemote for the new address.")
                    .foregroundStyle(Color.supportingText)
            } else if model.canChooseTailRemote {
                Toggle("Use TailRemote", isOn: $model.useDetectedTailRemote)
                    .accessibilityIdentifier("use-tailremote")
            } else if model.showsSavedTailRemoteChoice {
                Toggle("Prefer TailRemote", isOn: Binding(
                    get: { model.configuration.prefersTailRemote == true },
                    set: { model.configuration.prefersTailRemote = $0 }
                ))
                .accessibilityIdentifier("prefer-tailremote")
            }
            if !model.isTailRemote, let name = model.suggestedFullName {
                tailscaleSuggestion("Use Full Tailscale Name", name: name) { model.useFullName() }
            } else if !model.isTailRemote, let name = model.suggestedAwayName {
                tailscaleSuggestion("Use Tailscale Away from Home", name: name) { withAnimation { model.useAwayName() } }
            }
            if model.showsAwayAddressBelowAddress { awayAddress }
            FieldRow("Name") {
                TextField("Name", text: $model.configuration.name, prompt: Text(model.namePlaceholder))
                    .focused($focus, equals: .name)
                    .accessibilityIdentifier("name")
            }
            DisclosureGroup(isExpanded: $showsAppearance) {
                icon
                ComputerColorRow(selection: $model.configuration.chosenColor, automatic: model.automaticColor)
            } label: {
                SummaryLabel("Appearance") { appearanceSummary }
            }
        } footer: {
            if let destination = model.tailRemoteDestination {
                if model.isTailRemote {
                    Text("TailRemote connects to \(destination.shownAsAddress) over Tailscale without your Mac password.")
                } else {
                    Text("With TailRemote, MiniBook connects to \(destination.shownAsAddress) over Tailscale without your Mac password.")
                }
                if model.usesScreenSharingFallback {
                    Text("If TailRemote is unavailable, MiniBook uses your saved Screen Sharing settings.")
                }
            } else if model.isTailRemote {
                Text("TailRemote uses Tailscale for access. No computer password is needed.")
                if model.showsTailRemoteAddressWarning {
                    Text("Adding this full address leaves out your other connection settings. Enter the computer’s name instead to keep them.")
                }
            } else if model.showsSavedTailRemoteChoice, model.configuration.prefersTailRemote == true {
                if model.automaticKind == .omarchy {
                    Text("MiniBook uses your WayShare settings below when TailRemote is unavailable.")
                } else {
                    Text("MiniBook uses your Screen Sharing settings below when TailRemote is unavailable.")
                }
            } else if model.address.trimmingCharacters(in: .whitespaces).isEmpty {
                Text("Enter a host name or IP address. On a Mac, find it in System Settings → General → Sharing.")
            }
        }
    }

    /// The one field for the away address, below the address or among the connection settings. A tunnel
    /// doesn't use it, so it waits with its text until the tunnel is off.
    @ViewBuilder private var awayAddress: some View {
        if !model.isTunnelEnabled && !model.isTailRemote {
            ExplainedRow(
                problem: model.awayAddressProblem,
                explanation: "MiniBook tries this address, such as a Tailscale or VPN name, if the first one doesn’t respond."
            ) {
                FieldRow("Away Address") {
                    TextField("Away Address", text: $model.awayAddress, prompt: Text("Optional"))
                        .textContentType(.URL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focus, equals: .awayAddress)
                        .foregroundStyle(model.isAwayAddressValid ? .primary : Color.errorText)
                        .accessibilityValue(model.isAwayAddressValid ? model.awayAddress : String(localized: "\(model.awayAddress), Invalid"))
                        .accessibilityIdentifier("away-address")
                }
            }
            .id(Field.awayAddress)
            if let name = model.suggestedFullAwayName {
                tailscaleSuggestion("Use Full Tailscale Name", name: name) {
                    model.awayAddress = name
                    awayAddressReveals += 1
                }
            }
        }
    }

    /// What was chosen instead of Automatic, if anything.
    @ViewBuilder private var appearanceSummary: some View {
        let color = model.configuration.chosenColor
        if model.configuration.chosenKind != nil || color != nil {
            HStack(spacing: 8) {
                if let kind = model.configuration.chosenKind { Text(verbatim: kind.name) }
                if let color {
                    Circle()
                        .fill(Color(color.color.block(isDark: false).top))
                        .frame(width: 16, height: 16)
                        .accessibilityLabel(ComputerColorRow.name(of: color))
                }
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

    // MARK: Sign-in

    private var signIn: some View {
        Section {
            FieldRow("User Name") {
                TextField("User Name", text: $model.configuration.username, prompt: Text("Ask Every Time"))
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focus, equals: .username)
                    .accessibilityIdentifier("username")
            }
            FieldRow("Password") {
                PasswordField("Password", text: $model.password, isLocked: model.isPasswordLocked)
                    .textContentType(.password)
                    .focused($focus, equals: .password)
                    .accessibilityIdentifier("password")
            }
            // Also for a password that is only for SSH.
            if model.hasPassword {
                DisclosureGroup("Password Security", isExpanded: $showsPasswordSecurity) {
                    SecretProtectionToggles(protection: $model.configuration.passwordProtection, ownerCheck: ownerCheck, offersICloudKeychain: false)
                    FormCaption("Applies to every password saved for this computer, including for SSH.")
                }
            }
        } header: {
            Text("Sign In")
        }
    }

    // MARK: Options

    private var options: some View {
        Section {
            connection
            wake
            NavigationLink {
                ComputerSSHView(model: model, sshKeys: sshKeys, hostKeys: hostKeys)
            } label: {
                SummaryLabel(
                    "SSH", summary: model.isTunnelEnabled ? String(localized: "Tunnel on") : nil,
                    problem: model.tunnelPortProblem == nil ? nil : String(localized: "Check port")
                )
            }
            .accessibilityIdentifier("ssh-settings")
            display
            audio
        } header: {
            Text("Options")
        }
    }

    /// The rows follow the group rather than being in it, so that closing it leaves the away address, with
    /// its focus and caret, for as long as someone types in it.
    @ViewBuilder private var connection: some View {
        DisclosureGroup(isExpanded: $showsConnection) {
        } label: {
            SummaryLabel("Connection", problem: hasConnectionProblem ? String(localized: "Check settings") : nil)
        }
        Group {
            if !model.showsAwayAddressBelowAddress, showsConnection || isTypingAwayAddress { awayAddress }
            if showsConnection { connectionSettings }
        }
        .padding(.leading, 20)
    }

    @ViewBuilder private var connectionSettings: some View {
        // The protocol is detected on connecting, as Screen Sharing does. Modes are a Mac's:
        // a computer found to be another VNC server has none.
        if !model.configuration.isKnownVNCServer {
            ExplainedRow(explanation: model.isTunnelEnabled ? "An SSH tunnel uses Standard mode. Your choice returns when you turn the tunnel off." : nil) {
                Picker("Mode", selection: modeBinding) {
                    ForEach(ComputerConfiguration.Mode.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .disabled(model.isTunnelEnabled)
            }
        }
        ExplainedRow(problem: model.portProblem) {
            FieldRow("Port") {
                TextField("Port", text: $model.portText, prompt: Text(verbatim: "5900"))
                    .keyboardType(.numberPad)
                    .focused($focus, equals: .port)
                    .foregroundStyle(model.isPortValid ? .primary : Color.errorText)
                    // Not by colour alone.
                    .accessibilityValue(model.isPortValid ? model.portText : String(localized: "\(model.portText), Invalid"))
                    .accessibilityIdentifier("port")
            }
        }
        Toggle("View Only", isOn: $model.configuration.observeOnly)
    }

    /// Something in the section is wrong, which it says while closed.
    private var hasConnectionProblem: Bool {
        !model.isPortValid || !model.showsAwayAddressBelowAddress && !model.isAwayAddressValid
    }

    private var wake: some View {
        DisclosureGroup(isExpanded: $showsWake) {
            ExplainedRow(
                problem: model.wakeAddressProblem,
                explanation: "With its MAC address, MiniBook can wake the computer on the same network. On a Mac, find it in System Settings → Network → Details → Hardware, or sign in to Files over SSH to fill it in. For now the wake goes straight to the computer’s IP address; waking it by its network name is coming."
            ) {
                FieldRow("MAC Address") {
                    TextField("MAC Address", text: $model.wakeAddressText, prompt: Text("Optional"))
                        .keyboardType(.asciiCapable)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focus, equals: .wakeAddress)
                        .foregroundStyle(model.isWakeAddressValid ? .primary : Color.errorText)
                        .accessibilityValue(model.isWakeAddressValid ? model.wakeAddressText : String(localized: "\(model.wakeAddressText), Invalid"))
                        .accessibilityIdentifier("wake-address")
                }
            }
        } label: {
            SummaryLabel(
                "Wake on LAN", summary: model.isWakeConfigured ? String(localized: "Configured") : nil,
                problem: model.isWakeAddressValid ? nil : String(localized: "Check address")
            )
        }
    }

    private var display: some View {
        DisclosureGroup(isExpanded: $showsDisplay) {
            if let restriction = model.configuration.highPerformanceRestriction {
                ExplainedRow(explanation: restriction.displayExplanation) {
                    LabeledContent("Show") { Text("Computer’s Displays") }
                }
            } else {
                DisplayChoiceRow(
                    "Fit This Device", explanation: "High Performance creates a virtual display sized for this device.",
                    picture: .device, isSelected: model.configuration.display == .fitToDevice
                ) { model.configuration.display = .fitToDevice }
                    .accessibilityIdentifier("display-fit-device")
                DisplayChoiceRow(
                    "Computer’s Displays", explanation: "Use the computer’s existing screens.",
                    picture: .computer, isSelected: model.configuration.display == .remoteDisplays
                ) { model.configuration.display = .remoteDisplays }
                    .accessibilityIdentifier("display-remote")
                if model.configuration.display == .fitToDevice {
                    Toggle("Retina", isOn: $model.configuration.prefersRetina)
                        .accessibilityIdentifier("retina-display")
                    Toggle("Secondary Display", isOn: $model.configuration.hasSecondaryDisplay)
                        .accessibilityIdentifier("secondary-display")
                }
            }
            Picker("Quality", selection: $model.configuration.quality) {
                Text("Adaptive").tag(ComputerConfiguration.Quality.adaptive)
                Text("Full").tag(ComputerConfiguration.Quality.full)
            }
        } label: {
            let fits = model.configuration.allowsFittedDisplay && model.configuration.display == .fitToDevice
            SummaryLabel("Display", summary: fits ? String(localized: "Fit This Device") : String(localized: "Computer’s Displays"))
        }
    }

    private var audio: some View {
        DisclosureGroup(isExpanded: $showsAudio) {
            Toggle(isOn: audioBinding) {
                Text("Play Sound")
                Text(model.configuration.highPerformanceRestriction?.soundExplanation ?? "Hear the computer’s audio on this device in High Performance mode.")
                    .foregroundStyle(Color.supportingText)
            }
            .disabled(!model.configuration.allowsAudio)
            .accessibilityIdentifier("play-sound")
            Toggle(isOn: clipboardBinding) {
                Text("Share Clipboard")
                Text(clipboardExplanation).foregroundStyle(Color.supportingText)
            }
            .disabled(clipboardMode == .off)
            .accessibilityIdentifier("share-clipboard")
        } label: {
            Text("Audio and Clipboard")
        }
    }

    private var clipboardExplanation: LocalizedStringKey {
        if clipboardMode == .off { return "Clipboard Sharing is off in MiniBook’s Settings." }
        guard model.configuration.clipboardEnabled else { return "Nothing is shared with this computer in either direction." }
        return clipboardMode == .automatic
            ? "Copies from the computer arrive automatically. This device sends automatically on encrypted connections. Otherwise, paste to send."
            : "Copies from the computer arrive automatically. This device sends only when you paste."
    }

    // MARK: Choices kept while they can't be had

    /// Shows Standard while the tunnel forces it, without overwriting the user's own choice.
    private var modeBinding: Binding<ComputerConfiguration.Mode> {
        Binding(get: { model.effectiveMode }, set: { model.configuration.mode = $0 })
    }

    /// Off while there can be no sound, and back to the user's choice when there can.
    private var audioBinding: Binding<Bool> {
        Binding(get: { model.configuration.audioEnabled && model.configuration.allowsAudio }, set: { model.configuration.audioEnabled = $0 })
    }

    /// The same while the clipboard is shared with no computer.
    private var clipboardBinding: Binding<Bool> {
        Binding(get: { model.configuration.clipboardEnabled && clipboardMode != .off }, set: { model.configuration.clipboardEnabled = $0 })
    }
}

private extension HighPerformanceRestriction {
    var displayExplanation: LocalizedStringKey {
        switch self {
        case .vncServer: "Fit This Device is unavailable over VNC."
        case .tunnel: "An SSH tunnel uses Standard mode, where Fit This Device is unavailable."
        case .standardMode: "Fit This Device requires High Performance mode."
        }
    }

    var soundExplanation: LocalizedStringKey {
        switch self {
        case .vncServer: "Sound is unavailable over VNC."
        case .tunnel: "Sound is unavailable through an SSH tunnel."
        case .standardMode: "Sound requires High Performance mode."
        }
    }
}

/// A password that may be saved where only the device's owner can read it: then a lock, and Saved, stand
/// for it until they unlock it.
struct PasswordField: View {
    let title: LocalizedStringKey
    @Binding var text: String
    let isLocked: Bool

    init(_ title: LocalizedStringKey, text: Binding<String>, isLocked: Bool) {
        self.title = title
        _text = text
        self.isLocked = isLocked
    }

    var body: some View {
        HStack(spacing: 6) {
            SecureField(title, text: $text, prompt: Text(isLocked ? "Saved" : "Ask Every Time"))
                .accessibilityHint(isLocked ? Text("Protected. Asks you to unlock it.") : Text(verbatim: ""))
            if isLocked, text.isEmpty {
                Image(systemName: "lock.fill")
                    .font(.footnote)
                    .foregroundStyle(Color.supportingText)
                    .accessibilityHidden(true)
            }
        }
    }
}
