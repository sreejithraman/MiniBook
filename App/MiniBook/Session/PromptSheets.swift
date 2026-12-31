// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import RemoteDesktopCore
import SwiftUI
import MiniBookKit

extension SessionModel {
    /// Files presents its own questions. A dismissal belongs to the question this sheet showed.
    func promptForSheet(inFiles: Bool) -> Binding<PromptBroker.Pending?> {
        let shown = uiState.isFilesPresented == inFiles ? prompts.pending : nil
        return Binding(get: { shown }, set: { value in
            if value == nil, let shown, self.uiState.isFilesPresented == inFiles {
                self.prompts.cancelPending(id: shown.id)
            }
        })
    }
}

/// The sheet for whatever question the back end is asking.
struct PromptSheet: View {
    let pending: PromptBroker.Pending
    let broker: PromptBroker
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        NavigationStack {
            Group {
                switch pending.prompt {
                case .credentials(let request):
                    CredentialForm(request: request, broker: broker, isFromFallbackRung: pending.isFromFallbackRung)
                case .hostKey(let challenge):
                    HostKeyForm(challenge: challenge, broker: broker) { broker.cancelPending(id: pending.id) }
                case .sessionSelect(let request):
                    SessionSelectForm(request: request, broker: broker)
                case .keyPassphrase(let request):
                    AnswersForm(
                        identity: PromptIdentity(
                            symbol: "key.fill", title: request.keyName, address: broker.asked.address, detail: String(localized: "SSH key for “\(broker.asked.name)”")
                        ),
                        title: "",
                        instruction: String(localized: "Enter the passphrase for the key “\(request.keyName)”."),
                        note: String(localized: "It only unlocks this key, and isn’t saved."),
                        failure: request.attempt > 1 ? String(localized: "That passphrase didn’t unlock the key.") : nil,
                        questions: [.init(text: String(localized: "Passphrase"), echoesInput: false)], broker: broker
                    ) { broker.reply(.passphrase($0[0]), remember: false) }
                case .keyboardInteractive(let request):
                    AnswersForm(
                        identity: PromptIdentity(context: request.context, broker: broker),
                        title: request.title, instruction: request.instruction,
                        note: String(localized: "Your answer is used once and isn’t saved."),
                        failure: nil, questions: request.questions, broker: broker
                    ) {
                        broker.reply(.answers($0))
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !isChangedHostKey {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel", role: .cancel) { broker.cancelPending(id: pending.id) }
                    }
                }
            }
        }
        // Swiping the sheet away would leave the back end waiting; make the choice explicit.
        .interactiveDismissDisabled()
        .presentationDetents(isChangedHostKey || broker.needsRoomForAddress(at: dynamicTypeSize) ? [.large] : [.medium, .large])
    }

    private var isChangedHostKey: Bool {
        if case .hostKey(let challenge) = pending.prompt, case .changed = challenge.status { true } else { false }
    }
}

private extension PromptBroker {
    /// At the largest text sizes the address takes most of the screen: a sheet of half of it, or the keyboard,
    /// would hide it. The keyboard is then left to a tap.
    func needsRoomForAddress(at size: DynamicTypeSize) -> Bool { size.isAccessibilitySize && asked.address != nil }
}

extension Text {
    /// An address or a fingerprint. A hyphen added where a line breaks would look like part of it.
    init(exact text: String) {
        self = Text(verbatim: text).typesettingLanguage(.init(identifier: "zxx"))
    }
}

/// Which computer, server or key is asking, and what for.
private struct PromptIdentity: View {
    var kind: ComputerKind?
    /// In place of the computer's own symbol.
    var symbol: String?
    var accent = SessionAccent(tile: Color(uiColor: .secondarySystemFill), glyph: .primary, solid: .secondary)
    let title: String
    /// On a line of its own, where it is read whole.
    var address: String?
    let detail: String
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(spacing: 12) {
            if !dynamicTypeSize.isAccessibilitySize {
                (symbol.map { Image(systemName: $0) } ?? Image(kind: kind))
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(accent.glyph)
                    .frame(width: 48, height: 48)
                    .background(accent.tile, in: .rect(cornerRadius: 12))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(exact: title).font(.headline).foregroundStyle(Color.primary)
                    .lineLimit(symbol == nil && address != nil && dynamicTypeSize.isAccessibilitySize ? 2 : nil)
                // Under the computer's name, which a server or a key has in its detail.
                if symbol == nil { addressLine }
                Text(detail).font(.subheadline).foregroundStyle(Color.supportingText)
                if symbol != nil { addressLine }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textCase(nil)
        .padding(.bottom, 8)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("prompt-identity")
    }

    @ViewBuilder private var addressLine: some View {
        if let address {
            // Quiet beside the name, but in full contrast at the largest text sizes.
            let isLarge = dynamicTypeSize.isAccessibilitySize
            Text(exact: address).font(.subheadline.weight(isLarge ? .medium : .regular))
                .foregroundStyle(isLarge ? Color.primary : Color.supportingText)
        }
    }
}

extension PromptIdentity {
    init(kind: ComputerKind?, accent: SessionAccent? = nil, computer: AskedComputer, detail: String) {
        self.init(kind: kind, title: computer.name, address: computer.address, detail: detail)
        if let accent { self.accent = accent }
    }

    init(symbol: String, title: String, address: String? = nil, detail: String) {
        self.symbol = symbol
        self.title = title
        self.address = address
        self.detail = detail
    }

    @MainActor
    init(context: PromptContext, broker: PromptBroker, isFromFallbackRung: Bool = false) {
        let session = broker.session
        func computer(_ detail: String) -> PromptIdentity {
            var identity = PromptIdentity(kind: session?.shownKind, computer: broker.asked, detail: detail)
            if let session { identity.accent = session.accent }
            return identity
        }
        let tunnelEnd: AskedComputer? = if case .sshTunnel(let host) = context { broker.tunnelEnd(through: host) } else { nil }
        self = switch context {
        case .remoteDesktop:
            computer(isFromFallbackRung || session?.computer.backendID == BackendID.vnc ? String(localized: "VNC") : String(localized: "Screen Sharing"))
        case .sshTunnel(let host):
            PromptIdentity(symbol: "lock.fill", title: host.shownAsAddress, address: tunnelEnd?.address,
                           detail: tunnelEnd.map { String(localized: "SSH tunnel to “\($0.name)”") } ?? String(localized: "SSH Tunnel"))
        case .fileAccess(let host):
            PromptIdentity(symbol: "lock.fill", title: host.shownAsAddress, detail: session?.isSigningInForWindows == true
                ? String(localized: "Windows and apps over SSH") : String(localized: "Files over SSH"))
        case .lockScreen(let user, _):
            computer(String(localized: "Unlock as “\(user)”"))
        }
    }
}

private struct CredentialForm: View {
    let request: CredentialRequest
    let broker: PromptBroker
    /// Asked for by a weaker fallback connection after the computer's own failed: the password is
    /// used for this connection only and never kept, so nothing is offered to remember.
    var isFromFallbackRung = false
    @State private var username = ""
    @State private var password = ""
    @State private var remember = true
    @FocusState private var focus: Field?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private enum Field { case username, password }

    private var needsUsername: Bool { request.kind == .usernameAndPassword }
    /// Connected straight from the network: keeping the password means keeping the computer.
    private var offersToSaveComputer: Bool {
        if case .remoteDesktop = request.context { !broker.isComputerSaved } else { false }
    }
    private var canSubmit: Bool { !password.isEmpty && (!needsUsername || !username.isEmpty) }

    /// What was wrong with the last answer, said beside the fields and aloud.
    private var failure: String? {
        guard request.attempt > 1 else { return nil }
        return request.previousFailure ?? (needsUsername
            ? String(localized: "The user name or password is incorrect.") : String(localized: "The password is incorrect."))
    }

    /// It is typed at the lock screen, where the person then presses Return: nobody signs in.
    private var isForLockScreen: Bool { if case .lockScreen = request.context { true } else { false } }

    var body: some View {
        Form {
            Section {
                if needsUsername {
                    TextField("User Name", text: $username)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focus, equals: .username)
                        .submitLabel(.next)
                        .onSubmit { focus = .password }
                        .accessibilityIdentifier("prompt-username")
                }
                SecureField("Password", text: $password)
                    .textContentType(.password)
                    .focused($focus, equals: .password)
                    .submitLabel(.go)
                    .onSubmit(submit)
                    .accessibilityIdentifier("prompt-password")
            } header: {
                PromptIdentity(context: request.context, broker: broker, isFromFallbackRung: isFromFallbackRung)
            } footer: {
                if let failure {
                    Label(failure, systemImage: "exclamationmark.circle.fill")
                        .foregroundStyle(Color.errorText)
                        .accessibilityIdentifier("prompt-error")
                }
            }
            if isFromFallbackRung {
                Section {
                } footer: {
                    Text("Screen Sharing failed. This password is for a VNC connection and isn’t saved.")
                }
            } else {
                Section {
                    if offersToSaveComputer {
                        PromptToggle(title: "Save This Computer", isOn: $remember)
                            .accessibilityIdentifier("prompt-save-computer")
                    } else if !isForLockScreen || broker.isComputerSaved {
                        PromptToggle(title: "Remember Password", isOn: $remember)
                    }
                } footer: {
                    if isForLockScreen {
                        Text(broker.isComputerSaved
                            ? "The password this user unlocks the computer with. MiniBook types it at the lock screen, and you press Return. It’s saved once it has worked."
                            : "The password this user unlocks the computer with. MiniBook types it at the lock screen, and you press Return.")
                    } else if offersToSaveComputer {
                        Text(remember
                            ? "After you connect, this computer and its password are saved."
                            : "The password is used for this connection only.")
                    }
                }
            }
        }
        .navigationTitle(isForLockScreen ? "Unlock" : "Sign In")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(isForLockScreen ? "Continue" : "Connect", action: submit)
                    .disabled(!canSubmit)
            }
        }
        .onChange(of: request.attempt, initial: true) {
            if let failure { AccessibilityNotification.Announcement(failure).post() }
        }
        .onAppear {
            username = broker.suggestedUsername(for: request)
            guard !broker.needsRoomForAddress(at: dynamicTypeSize) else { return }
            focus = needsUsername && username.isEmpty ? .username : .password
        }
    }

    private func submit() {
        guard canSubmit else { return }
        broker.reply(.credentials(username: username, password: password), remember: remember && !isFromFallbackRung)
    }
}

/// At the largest text sizes the switch goes under its words, which need the width to stay whole.
private struct PromptToggle: View {
    let title: LocalizedStringKey
    @Binding var isOn: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).accessibilityHidden(true)
                Toggle(title, isOn: $isOn).labelsHidden()
            }
        } else {
            Toggle(title, isOn: $isOn)
        }
    }
}

private struct HostKeyForm: View {
    let challenge: HostKeyChallenge
    let broker: PromptBroker
    let onCancel: () -> Void
    @State private var remember = true

    private var previousFingerprint: String? {
        if case .changed(let previous) = challenge.status { previous } else { nil }
    }

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Label {
                        Text(previousFingerprint == nil ? "First Connection to This Server" : "This Server’s Identity Has Changed")
                            .font(.headline)
                    } icon: {
                        Image(systemName: previousFingerprint == nil ? "key.viewfinder" : "exclamationmark.shield.fill")
                            .foregroundStyle(previousFingerprint == nil ? Color.primary : Color.errorText)
                    }
                    .accessibilityAddTraits(.isHeader)
                    Text(explanation)
                        .font(.subheadline)
                }
                .padding(.vertical, 4)
            }
            if previousFingerprint != nil {
                // The choice comes straight after the warning so that stopping never needs a scroll.
                Section {
                    // Stopping is the safe choice, so it is the prominent one.
                    Button("Cancel Connection", action: onCancel)
                    .buttonStyle(.action(.primary))
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .keyboardShortcut(.defaultAction)
                }
            }
            Section("Server") {
                LabeledContent("Address") { Text(exact: challenge.port == 22 ? challenge.host.shownAsAddress : "\(challenge.host.shownAsAddress):\(challenge.port)") }
                LabeledContent("Key Type", value: challenge.algorithm)
            }
            Section(previousFingerprint == nil ? "Fingerprint" : "New Fingerprint") {
                fingerprint(challenge.fingerprint)
            }
            if let previousFingerprint {
                Section("Fingerprint You Trusted Before") {
                    fingerprint(previousFingerprint)
                }
                // Only after both fingerprints: there is nothing to decide before they are compared.
                Section {
                    Button("Connect Anyway", role: .destructive) { broker.reply(.trustHostKey(remember: true)) }
                        .foregroundStyle(Color.errorText)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                } footer: {
                    Text("Connecting replaces the key saved for this server.")
                }
            } else {
                Section {
                    PromptToggle(title: "Remember This Server", isOn: $remember)
                } footer: {
                    Text(remember
                        ? "MiniBook warns you if the fingerprint changes."
                        : "You’ll be asked to verify this server again next time.")
                }
            }
        }
        .navigationTitle(previousFingerprint == nil ? "Verify Server" : "Warning")
        .toolbar {
            if previousFingerprint == nil {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Trust") { broker.reply(.trustHostKey(remember: remember)) }
                }
            }
        }
    }

    private var explanation: String {
        previousFingerprint == nil
            ? String(localized: "Check that the fingerprint matches the one shown on the computer.")
            : String(localized: "Someone could be intercepting the connection. Don’t continue unless you know why the key changed.")
    }

    private func fingerprint(_ text: String) -> some View {
        Text(exact: text)
            .font(.callout.monospaced())
            .textSelection(.enabled)
            .accessibilityLabel("Fingerprint")
            // Checked character by character, so it is spoken that way.
            .accessibilityValue(Text(verbatim: text).speechSpellsOutCharacters())
    }
}

private struct SessionSelectForm: View {
    let request: SessionSelectRequest
    let broker: PromptBroker

    var body: some View {
        Form {
            Section {
                ForEach(request.choices, id: \.self) { choice in
                    Button { broker.reply(.sessionChoice(choice)) } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(choice.title).font(.body.weight(.medium))
                                // A concrete colour: inside a button, hierarchical styles follow the tint.
                                Text(choice.explanation(consoleUser: request.consoleUser))
                                    .font(.footnote)
                                    .foregroundStyle(Color.supportingText)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        } icon: {
                            Image(systemName: choice == .askToShareConsole ? "display" : "person.fill")
                        }
                        .foregroundStyle(Color.primary)
                        .padding(.vertical, 4)
                    }
                }
            } header: {
                PromptIdentity(
                    kind: broker.session?.shownKind, accent: broker.session?.accent ?? .mac,
                    computer: broker.asked, detail: String(localized: "\(request.consoleUser) is using this computer")
                )
            } footer: {
                if request.previousRequestDeclined {
                    Label("\(request.consoleUser) declined your request to share the display.", systemImage: "hand.raised.fill")
                        .foregroundStyle(Color.errorText)
                        .accessibilityIdentifier("prompt-error")
                }
            }
        }
        .onChange(of: request, initial: true) {
            guard request.previousRequestDeclined else { return }
            AccessibilityNotification.Announcement(String(localized: "\(request.consoleUser) declined your request to share the display.")).post()
        }
        .navigationTitle("Choose How to Connect")
    }
}

/// One or more free-form questions (keyboard-interactive sign-in, key passphrase).
private struct AnswersForm: View {
    let identity: PromptIdentity
    let title: String
    let instruction: String
    /// What becomes of the answer.
    let note: String
    let failure: String?
    let questions: [KeyboardInteractiveRequest.Question]
    let broker: PromptBroker
    var onSubmit: ([String]) -> Void
    @State private var answers: [String] = []
    @FocusState private var focus: Int?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var canSubmit: Bool { !answers.contains(where: \.isEmpty) }

    private func next(after index: Int) {
        if index + 1 < questions.count { focus = index + 1 } else if canSubmit { onSubmit(answers) }
    }

    var body: some View {
        Form {
            Section {
                ForEach(Array(questions.enumerated()), id: \.offset) { index, question in
                    let binding = Binding(get: { answers.indices.contains(index) ? answers[index] : "" }, set: { if answers.indices.contains(index) { answers[index] = $0 } })
                    Group {
                        if question.echoesInput {
                            TextField(question.text, text: binding)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        } else {
                            SecureField(question.text, text: binding)
                        }
                    }
                    .focused($focus, equals: index)
                    .submitLabel(index + 1 < questions.count ? .next : .continue)
                    .onSubmit { next(after: index) }
                }
            } header: {
                // The server's name for the exchange can be any length, so it goes here rather than
                // in the bar, which truncates.
                VStack(alignment: .leading, spacing: 4) {
                    identity
                    if !title.isEmpty {
                        Text(title).font(.headline).foregroundStyle(Color.primary).textCase(nil)
                    }
                    if !instruction.isEmpty { Text(instruction).textCase(nil) }
                }
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    if let failure {
                        Label(failure, systemImage: "exclamationmark.circle.fill")
                            .foregroundStyle(Color.errorText)
                            .accessibilityIdentifier("prompt-error")
                    }
                    Text(note)
                }
            }
        }
        .onChange(of: failure, initial: true) { _, failure in
            if let failure { AccessibilityNotification.Announcement(failure).post() }
        }
        .navigationTitle("Sign In")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Continue") { onSubmit(answers) }
                    .disabled(!canSubmit)
            }
        }
        .onAppear {
            answers = Array(repeating: "", count: questions.count)
            guard !broker.needsRoomForAddress(at: dynamicTypeSize) else { return }
            focus = questions.isEmpty ? nil : 0
        }
    }
}
