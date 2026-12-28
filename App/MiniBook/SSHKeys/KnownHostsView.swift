// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import MiniBookKit

/// The SSH servers whose host keys have been accepted and remembered.
struct KnownHostsView: View {
    let store: any KnownHostsStore
    /// Called with how many there are, whenever that has been read.
    var onCount: (Int) -> Void = { _ in }
    @State private var hosts: [KnownHost] = []
    @State private var isLoaded = false
    @State private var isEditing = false
    /// The host whose removal is being confirmed.
    @State private var forgetting: KnownHost?

    var body: some View {
        List {
            if !hosts.isEmpty {
                Section {
                    ForEach(hosts) { host in
                        RemovableRow("Forget Host", name: host.name, isEditing: isEditing) { forgetting = host } content: { row(host) }
                    }
                } footer: {
                    Text("MiniBook checks these fingerprints when you reconnect to a remembered SSH server.")
                }
            }
        }
        .formLayout()
        .overlay {
            if isLoaded, hosts.isEmpty {
                ContentUnavailableView(
                    "No Known Hosts",
                    systemImage: "checkmark.shield",
                    description: Text("SSH servers you choose to remember appear here.")
                )
            }
        }
        .navigationTitle("Known Hosts")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !hosts.isEmpty { RemovalButton(isEditing: $isEditing) }
        }
        .alert(
            "Forget “\(forgetting?.name ?? "")”?", isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } }), presenting: forgetting
        ) { host in
            Button("Forget Host", role: .destructive) {
                Task {
                    await store.remove(host: host.host, port: host.port)
                    await reload()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("MiniBook will ask you to verify this server the next time you connect. Your SSH keys and saved computers stay.")
        }
        .task { await reload() }
    }

    private func row(_ host: KnownHost) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            let name = Text(verbatim: host.name).font(.headline)
            let algorithm = Text(verbatim: host.key.algorithm).font(.footnote).foregroundStyle(Color.supportingText)
            ViewThatFits(in: .horizontal) {
                HStack { name; Spacer(); algorithm }
                VStack(alignment: .leading, spacing: 2) { name; algorithm }
            }
            FingerprintText(host.key.fingerprint)
            Text("Accepted \(host.added.formatted(date: .abbreviated, time: .shortened))")
                .font(.footnote)
                .foregroundStyle(Color.supportingText)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("known-host-\(host.name)")
    }

    private func reload() async {
        hosts = await store.all()
        isLoaded = true
        onCount(hosts.count)
        if hosts.isEmpty { isEditing = false }
    }
}

private extension KnownHost {
    /// The server, with its port where that isn't SSH's own.
    var name: String {
        if port == 22 { return host }
        return host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)"
    }
}

/// A complete fingerprint, for comparing with another or copying.
struct FingerprintText: View {
    let fingerprint: String

    init(_ fingerprint: String) { self.fingerprint = fingerprint }

    var body: some View {
        Text(verbatim: fingerprint)
            .font(.caption.monospaced())
            .foregroundStyle(Color.supportingText)
            // No language's: hyphenated as one, a line would end in a hyphen the fingerprint doesn't have.
            .typesettingLanguage(.init(identifier: "zxx"))
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
    }
}

/// A row that can be removed by swiping it, by a button in front of it while the list is edited, or by an
/// accessibility action. `remove` only asks: the row stays until that is confirmed, which a list's own
/// deletion doesn't allow for.
struct RemovableRow<Content: View>: View {
    let action: LocalizedStringKey
    let name: String
    let isEditing: Bool
    let remove: () -> Void
    @ViewBuilder var content: Content

    init(_ action: LocalizedStringKey, name: String, isEditing: Bool, remove: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.action = action
        self.name = name
        self.isEditing = isEditing
        self.remove = remove
        self.content = content()
    }

    var body: some View {
        HStack(spacing: 12) {
            if isEditing {
                Button(action: remove) {
                    Image(systemName: "minus.circle.fill")
                        .font(.title3)
                        .symbolRenderingMode(.multicolor)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .padding(.leading, -12)
                .accessibilityLabel(action)
                .accessibilityValue(name)
                .accessibilityIdentifier("remove-\(name)")
            }
            content.accessibilityAction(named: Text(action), remove)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(action, systemImage: "trash", action: remove).tint(.red)
        }
    }
}

/// Shows or hides the buttons that remove rows.
struct RemovalButton: View {
    @Binding var isEditing: Bool

    var body: some View {
        Button(isEditing ? "Done" : "Edit") { withAnimation { isEditing.toggle() } }
            .accessibilityIdentifier("edit-list")
    }
}
