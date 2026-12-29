// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import RemoteDesktopCore
import SwiftUI
import UniformTypeIdentifiers
import MiniBookKit

/// Files on the remote computer: browse, fetch, send, and watch transfers.
///
/// File access comes with the session when the back end has it, rides on the SSH tunnel when there
/// is one, and otherwise needs a separate SSH sign-in, which this sheet offers.
struct FilesSheet: View {
    /// What the sheet was opened with.
    enum Entry {
        /// A command, such as the one in More: Send Files is offered here too.
        case command
        /// The title bar's Files, which has Send Files itself.
        case browse
    }

    let session: SessionModel
    var entry = Entry.command
    @State private var sender = FileSender()
    @State private var showsDragHelp = false

    private var files: FileAccessModel { session.files }

    var body: some View {
        NavigationStack {
            content
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { session.setFilesPresented(false) }
                    }
                }
        }
        // Sign-in questions (host key, password) have to appear over this sheet, not under it.
        .sheet(item: session.promptForSheet(inFiles: true)) { pending in
            PromptSheet(pending: pending, broker: session.prompts, computerName: session.title)
        }
        .sheet(isPresented: $showsDragHelp) {
            HelpSheet(topic: .draggingFiles)
        }
        .picksFiles(for: sender, sendingWith: session.transfers)
    }

    @ViewBuilder
    private var content: some View {
        switch files.state {
        case .ready:
            if let browser = session.fileBrowser {
                FileBrowser(
                    session: session, browser: browser, entry: entry, onSend: { sender.pick(to: $0) },
                    onDrop: { sender.send($0, to: $1, with: session.transfers) }, onHelp: { showsDragHelp = true }
                )
            } else if !files.canBrowse {
                SendOnlyFiles(
                    session: session, onSend: { sender.pick(to: $0) },
                    onDrop: { sender.send($0, to: files.usualDestination, with: session.transfers) }, onHelp: { showsDragHelp = true }
                )
            } else {
                FilesStatusPage(session: session) { ProgressView() }
            }
        case .connecting:
            FilesStatusPage(session: session) {
                VStack(spacing: 12) {
                    ProgressView().controlSize(.large)
                    Text("Signing in over SSH…").foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Files")
        case .signedOut:
            FilesStatusPage(session: session) {
                ContentUnavailableView {
                    Label("Sign In to Use Files", systemImage: "folder.badge.person.crop")
                } description: {
                    if session.commandContext.desktop == .omarchy {
                        Text("SSH must be turned on at “\(session.title)”, in the Omarchy menu: Setup › Security › SSHD.")
                    } else {
                        Text("Remote Login must be turned on at “\(session.title)”.")
                    }
                } actions: {
                    ActionButtons {
                        Button("Sign In over SSH") { files.signIn() }
                            .buttonStyle(.action(.primary))
                            .disabled(!files.canSignIn)
                    }
                }
            }
            .navigationTitle("Files")
        case .failed(let message):
            FilesStatusPage(session: session) {
                ContentUnavailableView {
                    Label("Couldn’t Reach Files", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(message)
                } actions: {
                    ActionButtons {
                        if session.canTurnOnSSH { turnOnSSH.buttonStyle(.action(.primary)) }
                        Button("Try Again") { files.signIn() }
                            .buttonStyle(.action(session.canTurnOnSSH ? .secondary : .primary))
                            .disabled(!files.canSignIn)
                    }
                }
            }
            .navigationTitle("Files")
        case .unavailable(let message):
            FilesStatusPage(session: session) {
                ContentUnavailableView("Files Aren’t Available", systemImage: "folder.badge.questionmark", description: Text(message))
            }
            .navigationTitle("Files")
        }
    }

    private var turnOnSSH: some View {
        Button("Turn On SSH…") { session.turnOnSSHForFiles() }
            .accessibilityIdentifier("files-turn-on-ssh")
    }
}

/// Says why there are no files to show. The transfers there have been stay within reach above it.
private struct FilesStatusPage<Content: View>: View {
    let session: SessionModel
    @ViewBuilder let content: () -> Content

    private var hasTransfers: Bool { !session.transfers.items.isEmpty }

    var body: some View {
        if hasTransfers {
            List {
                TransferSection(session: session)
                Section {
                    content()
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                }
            }
        } else {
            ScrollIfNeeded { content() }
        }
    }
}

/// Files through Screen Sharing itself: sending works, to the Mac's Downloads folder, but the Mac's
/// folders cannot be listed. Browsing needs Remote Login, which is offered here.
private struct SendOnlyFiles: View {
    let session: SessionModel
    var onSend: (UploadDestination) -> Void
    var onDrop: ([URL]) -> Void
    var onHelp: () -> Void

    private var files: FileAccessModel { session.files }

    var body: some View {
        List {
            TransferSection(session: session)
            Section {
                QuickSendRows(session: session, identifier: "files-send", onSend: onSend)
                    .listRowInsets(EdgeInsets())
            }
            // Without SSH there is nothing to offer here, and an empty section would look broken.
            if files.isSigningIn || files.canSignIn || files.signInFailure != nil {
                Section {
                    if files.isSigningIn {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Signing in over SSH…").foregroundStyle(.secondary)
                        }
                    } else if files.canSignIn {
                        Button("Sign In over SSH", systemImage: "folder.badge.person.crop") { files.signIn() }
                    }
                    if let failure = files.signInFailure {
                        Label(failure, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.secondary)
                    }
                    if session.canTurnOnSSH {
                        Button("Turn On SSH…", systemImage: "terminal") { session.turnOnSSHForFiles() }
                            .accessibilityIdentifier("files-turn-on-ssh")
                    }
                } header: {
                    Text(session.commandContext.desktop == .omarchy ? "Browse Files" : "Browse the Mac’s Files")
                } footer: {
                    if session.commandContext.desktop == .omarchy {
                        Text("SSH must be turned on at “\(session.title)”, in the Omarchy menu: Setup › Security › SSHD.")
                    } else {
                        Text("Remote Login must be turned on at “\(session.title)”.")
                    }
                }
            }
            DragHelpSection(session: session, onHelp: onHelp)
        }
        .dropDestination(for: URL.self) { urls, _ in
            onDrop(urls)
            return !urls.isEmpty
        }
        .navigationTitle("Files")
    }
}

/// Help on dragging files onto and off the remote display, where supported: it needs no sheet and
/// is easy to miss.
private struct DragHelpSection: View {
    let session: SessionModel
    var onHelp: () -> Void

    var body: some View {
        if session.features.fileDrag.isAvailable {
            Section {
                Button("About Dragging Files", systemImage: "questionmark.circle", action: onHelp)
                    .accessibilityIdentifier("files-drag-help")
            }
        }
    }
}

private struct TransferSection: View {
    let session: SessionModel
    @State private var isExpanded = true
    @State private var deleteFailure: String?

    /// Those under way first.
    private var items: [TransferQueue.Item] {
        let all = session.transfers.items
        return all.filter(\.isActive) + all.filter { !$0.isActive }
    }

    // Reads the transfers itself so the enclosing list is not redrawn at every progress step.
    var body: some View {
        if !session.transfers.items.isEmpty {
            section
        }
    }

    private var section: some View {
        Section {
            ForEach(isExpanded ? items : Array(items.prefix(1))) { item in
                TransferRow(item: item) {
                    session.transfers.cancel(item.id)
                } onDelete: {
                    do {
                        try session.transfers.deleteReceivedFile(item.id)
                    } catch {
                        deleteFailure = error.localizedDescription
                    }
                }
                // Only a row on screen has been looked at: not one that is folded away.
                .onChange(of: item.hasFailed, initial: true) { _, failed in
                    if failed { session.transfers.reviewFailure(of: item.id) }
                }
            }
        } header: {
            HStack {
                if items.count > 1 {
                    Button { isExpanded.toggle() } label: {
                        HStack(spacing: 6) {
                            Text("Transfers (\(items.count))")
                            Image(systemName: isExpanded ? "chevron.down" : "chevron.forward").imageScale(.small)
                        }
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
                    .accessibilityIdentifier("transfers-expand")
                } else {
                    Text("Transfers")
                }
                Spacer()
                if items.contains(where: { !$0.isActive }) {
                    Button("Clear Finished") { session.transfers.clearCompleted(keepingUnreviewed: true) }
                        .font(.footnote)
                        .accessibilityHint("Keeps the files you received")
                        .accessibilityIdentifier("transfers-clear")
                }
            }
        }
        .alert("Couldn’t Delete File", item: $deleteFailure) { _ in
            Button("OK", role: .cancel) {}
        } message: { failure in
            Text(failure)
        }
    }
}

private struct FileBrowser: View {
    let session: SessionModel
    let browser: RemoteFileBrowserModel
    let entry: FilesSheet.Entry
    var onSend: (UploadDestination) -> Void
    var onDrop: ([URL], UploadDestination) -> Void
    var onHelp: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        List {
            TransferSection(session: session)
            if entry == .command {
                Section {
                    QuickSendRows(session: session, onSend: onSend)
                        .listRowInsets(EdgeInsets())
                }
            }
            Section {
                if let message = browser.errorMessage {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.secondary)
                } else if browser.entries.isEmpty, !browser.isLoading {
                    Text("This folder is empty.")
                        .foregroundStyle(.secondary)
                }
                ForEach(browser.entries) { entry in
                    Button {
                        if entry.isDirectory {
                            browser.open(entry)
                        } else {
                            session.transfers.download(entry)
                        }
                    } label: {
                        EntryRow(entry: entry)
                    }
                    .accessibilityValue(entry.isDirectory ? "Folder" : "")
                    .accessibilityHint(entry.isDirectory ? "Opens this folder" : "Downloads this file")
                    .accessibilityIdentifier("file-\(entry.name)")
                }
            } header: {
                Text(browser.path)
                    .textCase(nil)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
                    .truncationMode(.head)
            }
            DragHelpSection(session: session, onHelp: onHelp)
        }
        .overlay {
            if browser.isLoading, browser.entries.isEmpty { ProgressView() }
        }
        .refreshable { browser.reload() }
        .dropDestination(for: URL.self) { urls, _ in
            guard !urls.isEmpty, let destination = browser.uploadDestination else { return false }
            onDrop(urls, destination)
            return true
        }
        .navigationTitle(browser.breadcrumbs.last?.name ?? String(localized: "Files"))
        .navigationSubtitle(session.title)
        .toolbarTitleMenu {
            ForEach(browser.breadcrumbs.reversed()) { crumb in
                Button(crumb.name, systemImage: "folder") { browser.go(to: crumb.path) }
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Enclosing Folder", systemImage: "chevron.up") { browser.goUp() }
                    .disabled(!browser.canGoUp)
                    .accessibilityIdentifier("files-up")
            }
        }
        // Not the toolbar's own bottom bar, which takes the touches around its buttons from the row above them.
        .safeAreaBar(edge: .bottom) { bottomBar }
    }

    private var bottomBar: some View {
        let send = browser.path.isEmpty ? Text("Send Files…") : Text("Send to “\(RemoteFolder.name(of: browser.path))”…")
        return HStack(spacing: 12) {
            // To the folder in view, this once.
            Button {
                if let destination = browser.uploadDestination { onSend(destination) }
            } label: {
                Label {
                    send.lineLimit(1).truncationMode(.middle)
                } icon: {
                    Image(systemName: "paperplane")
                }
                .frame(minHeight: 30)
            }
            .disabled(browser.uploadDestination == nil)
            .accessibilityShowsLargeContentViewer { Label { send } icon: { Image(systemName: "paperplane") } }
            .accessibilityIdentifier("files-send")
            if session.files.isSignedIn {
                Spacer(minLength: 0)
                // It would end what is under way.
                Button("Sign Out") { session.files.signOut() }
                    .frame(minHeight: 30)
                    .disabled(session.transfers.hasActiveTransfers)
                    .accessibilityShowsLargeContentViewer()
            }
        }
        .buttonStyle(.glass)
        // A bar cannot grow with the text.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}

private struct EntryRow: View {
    let entry: RemoteFileEntry
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let stacked = dynamicTypeSize.isAccessibilitySize
        HStack {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.name)
                        .foregroundStyle(Color.primary)
                        .lineLimit(stacked ? nil : 2)
                    if stacked, !entry.isDirectory, let size = entry.size { sizeText(Int64(size)) }
                }
            } icon: {
                Image(systemName: entry.isDirectory ? "folder.fill" : "doc")
            }
            Spacer()
            if entry.isDirectory {
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            } else {
                if !stacked, let size = entry.size { sizeText(Int64(size)) }
                Image(systemName: "arrow.down.circle")
                    .accessibilityHidden(true)
            }
        }
    }

    private func sizeText(_ size: Int64) -> some View {
        Text(size, format: .byteCount(style: .file))
            .font(.footnote)
            .foregroundStyle(Color.secondary)
    }
}

private struct TransferRow: View {
    let item: TransferQueue.Item
    var onCancel: () -> Void
    var onDelete: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if item.direction == .download, item.state == .finished, let url = item.localURL {
            // iPad: a received file can be dragged to another app. Offered as file contents, since
            // other apps take a URL for a link.
            row
                .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
                .contextMenu {
                    ShareLink(item: url) {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                    Button("Delete", systemImage: "trash", role: .destructive, action: onDelete)
                        .accessibilityIdentifier("delete-received-file")
                }
        } else {
            row
        }
    }

    private var row: some View {
        HStack(spacing: 12) {
            Image(systemName: item.symbolName)
                .foregroundStyle(item.hasFailed ? AnyShapeStyle(Color.errorText) : AnyShapeStyle(.secondary))
                .accessibilityLabel(item.direction == .upload ? "Upload" : "Download")
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name).lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
                Text(verbatim: item.status)
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(item.hasFailed ? Color.errorText : Color.supportingText)
                    .fixedSize(horizontal: false, vertical: true)
                if item.state == .running {
                    ProgressView(value: item.progress?.fraction)
                        .tint(.primary)
                        .accessibilityHidden(true)
                }
            }
            Spacer(minLength: 0)
            if item.isActive {
                Button("Cancel Transfer", systemImage: "xmark.circle.fill", action: onCancel)
                    .labelStyle(.iconOnly)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(.rect)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
            } else if item.state == .finished, let url = item.localURL {
                ShareLink(item: url) {
                    Image(systemName: "square.and.arrow.up")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Share")
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("transfer-\(item.name)")
    }
}
