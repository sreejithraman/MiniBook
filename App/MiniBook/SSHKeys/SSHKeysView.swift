// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import UIKit
import MiniBookKit

/// The SSH keys this device can sign in with: make one, bring one in, hand out its public half. The
/// SSH servers it trusts are one level down.
struct SSHKeysView: View {
    let store: SSHKeyStore
    let hostKeys: any KnownHostsStore
    let owner: OwnerAuthentication

    @State private var keys: [SSHKeyInfo] = []
    @State private var form: SSHKeyFormModel?
    @State private var problem: String?
    @State private var copiedKey: String?
    @State private var ownerCheck = OwnerCheck.unavailable
    /// How many servers are remembered, once that has been read.
    @State private var hostCount: Int?
    @State private var isEditing = false
    /// The key whose deletion is being confirmed.
    @State private var deleting: SSHKeyInfo?
    @Environment(\.dismiss) private var dismiss

    private static let instructions = String(localized: "To sign in with a key, add its public key to ~/.ssh/authorized_keys on the computer.")

    var body: some View {
        NavigationStack {
            List {
                if keys.isEmpty { noKeys } else { yourKeys }
                Section {
                    NavigationLink {
                        KnownHostsView(store: hostKeys) { hostCount = $0 }
                    } label: {
                        LabeledContent {
                            if let hostCount { Text(hostCount, format: .number) }
                        } label: {
                            Label("Known Hosts", systemImage: "checkmark.shield")
                        }
                    }
                    .accessibilityLabel("Known Hosts")
                    .accessibilityValue(hostCount?.formatted() ?? "")
                    .accessibilityIdentifier("known-hosts")
                } footer: {
                    Text("SSH servers you’ve chosen to remember.")
                }
            }
            .formLayout()
            .navigationTitle("SSH Keys")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu("Add Key", systemImage: "plus") {
                        Button("New Key", systemImage: "key") { start(.new) }
                        Button("Import Existing Key", systemImage: "square.and.arrow.down") { start(.importing) }
                    }
                    .accessibilityIdentifier("add-ssh-key")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(item: $form, onDismiss: reload) { model in
                SSHKeyFormView(model: model)
            }
            .alert(
                "Delete “\(deleting?.name ?? "")”?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting
            ) { key in
                Button("Delete Key", role: .destructive) { perform { try store.delete(named: key.name) } }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("Computers that use this key may need another way to sign in. This doesn’t remove the public key from those computers.")
            }
            .alert("SSH Key", item: $problem) { _ in
                Button("OK", role: .cancel) {}
            } message: { problem in
                Text(problem)
            }
            .onAppear {
                ownerCheck = owner.check()
                reload()
            }
            .task { hostCount = await hostKeys.all().count }
            // The button says so for a moment, and then offers to copy again.
            .task(id: copiedKey) {
                guard copiedKey != nil else { return }
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                copiedKey = nil
            }
        }
    }

    private var noKeys: some View {
        Section {
            ContentUnavailableView {
                Label("No SSH Keys", systemImage: "key")
            } description: {
                Text("Create a key or import an existing one to sign in with SSH.")
            } actions: {
                VStack(spacing: 12) {
                    Button { start(.new) } label: { Text("New Key").frame(maxWidth: 360) }
                        .buttonStyle(.borderedProminent)
                        .tint(.prominentFill)
                    Button { start(.importing) } label: { Text("Import Existing Key").frame(maxWidth: 360) }
                        .buttonStyle(.bordered)
                }
                .controlSize(.large)
            }
            .listRowBackground(Color.clear)
        }
    }

    private var yourKeys: some View {
        Section {
            ForEach(keys) { key in
                RemovableRow("Delete Key", name: key.name, isEditing: isEditing) { deleting = key } content: { row(key) }
            }
        } header: {
            HStack {
                Text("Your Keys")
                Spacer()
                RemovalButton(isEditing: $isEditing).font(.subheadline)
            }
        } footer: {
            Text(Self.instructions)
        }
    }

    private func row(_ key: SSHKeyInfo) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            let name = Text(verbatim: key.name).font(.headline)
            let type = Text(verbatim: key.typeName).font(.footnote).foregroundStyle(Color.supportingText)
            ViewThatFits(in: .horizontal) {
                HStack { name; Spacer(); type }
                VStack(alignment: .leading, spacing: 2) { name; type }
            }
            if let fingerprint = key.fingerprint { FingerprintText(fingerprint) }
            Label(key.storage.title(ownerCheck: ownerCheck), systemImage: storageSymbol(key.storage))
                .font(.footnote)
                .foregroundStyle(Color.supportingText)
            if key.isEncrypted {
                Label("Protected by a passphrase", systemImage: "lock")
                    .font(.footnote)
                    .foregroundStyle(Color.supportingText)
            }
            // Out of the way of the buttons that delete.
            if !isEditing, let line = key.authorizedKeysLine {
                let copy = Button(copiedKey == key.name ? "Copied" : "Copy Public Key", systemImage: copiedKey == key.name ? "checkmark" : "doc.on.doc") {
                    UIPasteboard.general.string = line
                    copiedKey = key.name
                    AccessibilityNotification.Announcement(String(localized: "Copied")).post()
                }
                // "Copied" is for the eye; the button keeps its name.
                .accessibilityLabel("Copy Public Key")
                let share = ShareLink("Share", item: line)
                ViewThatFits(in: .horizontal) {
                    HStack { copy; share }
                    VStack(alignment: .leading) { copy; share }
                }
                .buttonStyle(.bordered)
                .font(.footnote)
                .padding(.top, 6)
            }
        }
        .labelStyle(.compact)
        .padding(.vertical, 2)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ssh-key-\(key.name)")
    }

    private func storageSymbol(_ storage: SSHKeyStorage) -> String {
        if storage.isInSecureEnclave { return "cpu" }
        if storage.protection.synchronizes { return "icloud" }
        return storage.protection.includedInBackups ? "externaldrive" : UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
    }

    private func start(_ kind: SSHKeyFormModel.Kind) {
        form = SSHKeyFormModel(kind: kind, store: store, ownerCheck: owner.check())
    }

    private func perform(_ action: () throws -> Void) {
        do {
            try action()
        } catch let error as SSHKeyError {
            problem = error.message
        } catch {
            problem = String(localized: "The key couldn’t be changed.")
        }
        reload()
    }

    private func reload() {
        keys = (try? store.all()) ?? []
        if keys.isEmpty { isEditing = false }
    }
}

/// Makes a new key, or brings in one the user pastes, with where it is kept.
struct SSHKeyFormView: View {
    @Bindable var model: SSHKeyFormModel
    @State private var showsStorage = false
    @State private var choosesFile = false
    @State private var confirmsDiscard = false
    @ScaledMetric(relativeTo: .caption2) private var keyBoxHeight = 160
    @Environment(\.dismiss) private var dismiss

    private var isNew: Bool { model.kind == .new }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ExplainedRow(problem: problem(at: .name)) {
                        FieldRow("Name") {
                            TextField("Name", text: $model.name, prompt: Text(model.namePlaceholder))
                                .autocorrectionDisabled()
                                .accessibilityIdentifier("ssh-key-name")
                        }
                    }
                }
                if isNew { kind } else { pasted }
                storage
            }
            .formLayout()
            .navigationTitle(isNew ? "New SSH Key" : "Import SSH Key")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) {
                        if model.hasDraft { confirmsDiscard = true } else { dismiss() }
                    }
                    .disabled(model.isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if model.isSaving {
                        ProgressView()
                    } else {
                        Button(isNew ? "Create" : "Import") {
                            Task { if await model.save() != nil { dismiss() } }
                        }
                        .disabled(!model.canSave)
                    }
                }
            }
            .alert("Discard your changes?", isPresented: $confirmsDiscard) {
                Button("Discard Changes", role: .destructive) { dismiss() }
                Button("Keep Editing", role: .cancel) {}
            } message: {
                Text(isNew ? "The new key won’t be created." : "The key won’t be imported.")
            }
        }
        .interactiveDismissDisabled(model.isSaving || model.hasDraft)
        .holdsUnsavedWork(model.isSaving || model.hasDraft)
    }

    private var kind: some View {
        Section {
            Picker("Type", selection: typeBinding) {
                ForEach(SSHKeyType.allCases, id: \.self) { type in
                    Text(type.title).tag(type)
                }
            }
            .accessibilityIdentifier("ssh-key-type")
            if model.algorithm.type != .ed25519 {
                Picker("Strength", selection: bitsBinding) {
                    ForEach(model.algorithm.type.sizes, id: \.self) { bits in
                        Text(model.algorithm.sizeTitle(bits)).tag(bits)
                    }
                }
                .accessibilityIdentifier("ssh-key-strength")
            }
        } footer: {
            if let caution = model.algorithm.caution {
                Label(caution, systemImage: "exclamationmark.triangle")
            }
        }
        .disabled(model.storage.isInSecureEnclave)
    }

    private var pasted: some View {
        Section {
            ExplainedRow(problem: problem(at: .privateKey)) {
                // A fixed height: a long key scrolls inside the box instead of lengthening the form.
                TextEditor(text: $model.text)
                    .font(.caption2.monospaced())
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .frame(height: keyBoxHeight)
                    .accessibilityLabel("Private Key")
                    .accessibilityIdentifier("ssh-key-text")
            }
            Button("Choose File…", systemImage: "folder") { choosesFile = true }
                .accessibilityIdentifier("choose-ssh-key-file")
                // Key files rarely have an extension (id_ed25519), so any file may be chosen.
                .fileImporter(isPresented: $choosesFile, allowedContentTypes: [.item]) { result in
                    if case .success(let url) = result { model.loadFile(at: url) }
                }
        } header: {
            Text("Private Key")
        } footer: {
            Text("Paste the whole private key, or choose its file.")
        }
    }

    private var storage: some View {
        Section {
            DisclosureGroup(isExpanded: $showsStorage) {
                if model.offersSecureEnclave {
                    Toggle("Store in Secure Enclave", isOn: $model.storage.isInSecureEnclave)
                        .accessibilityIdentifier("secure-enclave")
                }
                SecretProtectionToggles(protection: $model.storage.protection, ownerCheck: model.ownerCheck)
            } label: {
                SummaryLabel("Storage", summary: model.effectiveStorage.title(ownerCheck: model.ownerCheck))
            }
        } footer: {
            VStack(alignment: .leading, spacing: 8) {
                if let problem = problem(at: .storage) { ProblemLabel(problem) }
                if model.storage.isInSecureEnclave {
                    Text("The key is stored in the Secure Enclave. It can’t be backed up, moved or restored in any way: if this device is lost, erased or replaced, the key is gone.")
                }
            }
        }
    }

    private func problem(at place: SSHKeyFormModel.ProblemPlace) -> String? {
        model.problemPlace == place ? model.problem : nil
    }

    /// Shows ECDSA while the Secure Enclave forces it, without losing the user's choice.
    private var typeBinding: Binding<SSHKeyType> {
        Binding(get: { model.algorithm.type }, set: { model.type = $0 })
    }

    private var bitsBinding: Binding<Int> {
        Binding(get: { model.algorithm.bits }, set: { model.bits = $0 })
    }
}

private extension SSHKeyStorage {
    /// Where the key is kept and what unlocks it, also for one that is on this device alone.
    func title(ownerCheck: OwnerCheck) -> String {
        if !isInSecureEnclave, !protection.includedInBackups {
            let place = String(localized: "This Device Only", comment: "Where an SSH key is kept: in no backup, nor in iCloud Keychain.")
            return protection.requiresUserPresence ? "\(place) · \(ownerCheck.name)" : place
        }
        return summary(ownerCheck: ownerCheck) ?? ""
    }
}

/// Who may read a secret and where copies of it go. Turning one on can turn another off: the model
/// applies the Keychain's rules.
struct SecretProtectionToggles: View {
    @Binding var protection: SecretProtection
    let ownerCheck: OwnerCheck
    /// Whether there is anything to protect; without it, every toggle is disabled and off.
    var applies = true
    /// Passwords stay out of iCloud Keychain: the computers they are for are on this device only.
    var offersICloudKeychain = true

    var body: some View {
        let canRequireOwner = applies && ownerCheck != .unavailable
        Toggle(ownerCheck.requirementTitle, isOn: option(\.requiresUserPresence, applies: canRequireOwner))
            .disabled(!canRequireOwner)
            .accessibilityIdentifier("require-owner")
        Toggle("Include in Encrypted Backups", isOn: option(\.includedInBackups, applies: applies))
            .disabled(!applies)
            .accessibilityIdentifier("include-in-backups")
        if offersICloudKeychain {
            Toggle("Include in iCloud Keychain", isOn: option(\.synchronizes, applies: applies))
                .disabled(!applies)
                .accessibilityIdentifier("include-in-icloud")
        }
    }

    /// An option that reads off while it does not apply, keeping the choice for when it does.
    private func option(_ keyPath: WritableKeyPath<SecretProtection, Bool>, applies: Bool) -> Binding<Bool> {
        Binding(get: { applies && protection[keyPath: keyPath] }, set: { protection[keyPath: keyPath] = $0 })
    }
}
