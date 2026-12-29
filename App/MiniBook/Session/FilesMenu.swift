// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import SwiftUI

/// Picks files on this device and queues them for one folder. The folder is the one that was on offer when the
/// choice began, whatever is browsed meanwhile.
@MainActor
@Observable
final class FileSender {
    var isPicking = false
    var problem: String?
    @ObservationIgnored private var destination = UploadDestination.usual(shown: nil)

    /// The picker or what it led to is on screen.
    var isPresenting: Bool { isPicking || problem != nil }

    func pick(to destination: UploadDestination) {
        self.destination = destination
        isPicking = true
    }

    func sendPicked(_ urls: [URL], with transfers: TransferQueue) {
        send(urls, to: destination, with: transfers)
    }

    /// Picked and dropped files are only readable for a moment, so each is copied aside first; the copy goes
    /// when it has been sent.
    func send(_ urls: [URL], to destination: UploadDestination, with transfers: TransferQueue) {
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                transfers.upload(try StagedUpload(copying: url), to: destination)
            } catch {
                problem = String(localized: "“\(url.lastPathComponent)” couldn’t be read.")
            }
        }
    }
}

extension View {
    /// Presents `sender`'s picker, and what went wrong with what was picked.
    func picksFiles(for sender: FileSender, sendingWith transfers: TransferQueue) -> some View {
        modifier(FilePicking(sender: sender, transfers: transfers))
    }
}

private struct FilePicking: ViewModifier {
    @Bindable var sender: FileSender
    let transfers: TransferQueue

    func body(content: Content) -> some View {
        content
            .fileImporter(isPresented: $sender.isPicking, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { sender.sendPicked(urls, with: transfers) }
            }
            .alert("Couldn’t Send File", item: $sender.problem) { _ in
                Button("OK", role: .cancel) {}
            } message: { problem in
                Text(problem)
            }
    }
}

/// Send Files, to the computer's usual folder and with its name. Without that folder the user chooses another.
struct QuickSendRows: View {
    let session: SessionModel
    var identifier = "files-quick-send"
    let onSend: (UploadDestination) -> Void
    /// To choose a folder, where folders can be browsed.
    var onBrowse: (() -> Void)?

    private var files: FileAccessModel { session.files }

    var body: some View {
        Group {
            switch files.sendDestination {
            case .resolving:
                row(String(localized: "Send Files…"), String(localized: "Checking the folder…")) {}.disabled(true)
            case .folder(let path):
                row(String(localized: "Send Files…"), String(localized: "To \(RemoteFolder.name(of: path))")) { onSend(.usual(shown: path)) }
            case .unavailable(let wanted, let alternative):
                Label {
                    Text("“\(RemoteFolder.name(of: wanted))” isn’t available on “\(session.title)”.")
                } icon: {
                    Image(systemName: "exclamationmark.triangle")
                }
                .font(.subheadline)
                .foregroundStyle(Color.supportingText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .accessibilityIdentifier("send-folder-unavailable")
                if let alternative {
                    row(String(localized: "Send to “\(RemoteFolder.name(of: alternative))”…"), nil, identifier: "files-send-elsewhere") { onSend(.folder(alternative)) }
                }
                if files.canBrowse, let onBrowse {
                    MenuRow(title: String(localized: "Choose a Folder…")) { Image(systemName: "folder.badge.questionmark") } action: { onBrowse() }
                        .accessibilityIdentifier("files-choose-folder")
                }
            }
        }
        // Each time this opens, and after a failure: the folder can have gone.
        .task(id: [files.transferRevision, session.transfers.tally.failed]) { await files.resolveSendDestination() }
    }

    private func row(_ title: String, _ detail: String?, identifier: String? = nil, action: @escaping () -> Void) -> some View {
        MenuRow(title: title, detail: detail) { Image(systemName: "paperplane") } action: { action() }
            .accessibilityIdentifier(identifier ?? self.identifier)
    }
}

/// What the folder in the title bar opens: sending, the way to the browser, and how the transfers are doing.
struct FilesMenu: View {
    enum Choice: Equatable {
        case send(to: UploadDestination)
        case browse
        case signIn
    }

    let session: SessionModel
    let onChoose: (Choice) -> Void

    private var files: FileAccessModel { session.files }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch files.state {
            case .ready:
                QuickSendRows(session: session) { onChoose(.send(to: $0)) } onBrowse: { onChoose(.browse) }
                if files.canBrowse {
                    row("Browse Files", "folder", "files-browse") { onChoose(.browse) }
                } else if files.isSigningIn {
                    row("Signing In…", "key", "files-sign-in", "Connects over SSH") { onChoose(.browse) }
                } else if files.canSignIn {
                    row("Sign In to Browse…", "key", "files-sign-in", "Connects over SSH") { onChoose(.signIn) }
                }
            case .signedOut:
                row("Sign In to Use Files…", "key", "files-sign-in", "Connects over SSH") { onChoose(.signIn) }
            case .connecting:
                row("Signing In…", "key", "files-sign-in", "Connects over SSH") { onChoose(.browse) }
            case .failed(let message):
                note(message)
                row("Try Again…", "arrow.clockwise", "files-sign-in", "Connects over SSH") { onChoose(.signIn) }
            case .unavailable(let message):
                note(message)
            }
            TransferSummary(session: session) { onChoose(.browse) }
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("files-menu")
    }

    private func row(
        _ title: LocalizedStringResource, _ symbol: String, _ identifier: String, _ detail: LocalizedStringResource? = nil, action: @escaping () -> Void
    ) -> some View {
        MenuRow(title: String(localized: title), detail: detail.map { String(localized: $0) }) { Image(systemName: symbol) } action: { action() }
            .accessibilityIdentifier(identifier)
    }

    private func note(_ message: String) -> some View {
        Label { Text(verbatim: message) } icon: { Image(systemName: "exclamationmark.triangle") }
            .font(.subheadline)
            .foregroundStyle(Color.supportingText)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
    }
}

/// A view of its own: progress redraws only this.
private struct TransferSummary: View {
    let session: SessionModel
    let action: () -> Void

    var body: some View {
        let items = session.transfers.items
        if let shown = items.first(where: { $0.state == .running }) ?? items.first(where: \.isActive) ?? items.last(where: \.hasFailed) ?? items.last {
            Divider().padding(.vertical, 4)
            VStack(spacing: 0) {
                MenuRow(title: String(localized: "Transfers"), detail: "\(shown.name)\n\(shown.status)") {
                    Image(systemName: shown.symbolName).foregroundStyle(shown.hasFailed ? AnyShapeStyle(Color.errorText) : AnyShapeStyle(.primary))
                } action: { action() }
                if shown.state == .running {
                    ProgressView(value: shown.progress?.fraction)
                        .tint(.primary)
                        .padding(.leading, 56)
                        .padding(.trailing, 16)
                        .padding(.bottom, 8)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityIdentifier("files-transfers")
        }
    }
}

extension TransferQueue.Item {
    var hasFailed: Bool {
        if case .failed = state { true } else { false }
    }

    var symbolName: String {
        if hasFailed { return "exclamationmark.circle" }
        return direction == .upload ? "arrow.up.circle" : "arrow.down.circle"
    }

    /// Where it stands, in words.
    var status: String {
        switch state {
        case .waiting:
            guard let folder else { return String(localized: "Waiting…") }
            return String(localized: "Waiting to send to \(folder)")
        case .running:
            guard let progress, let fraction = progress.fraction, let total = progress.totalBytes else {
                return direction == .upload ? String(localized: "Sending…") : String(localized: "Receiving…")
            }
            let done = Int64(progress.bytesTransferred).formatted(.byteCount(style: .file, spellsOutZero: false))
            let size = Int64(total).formatted(.byteCount(style: .file, spellsOutZero: false))
            let percent = fraction.formatted(.percent.precision(.fractionLength(0)))
            return String(localized: "\(done) of \(size) · \(percent)")
        case .finished:
            guard direction == .upload else { return String(localized: "Saved to Files") }
            guard let folder else { return String(localized: "Sent") }
            return String(localized: "Sent to \(folder)")
        case .failed(let message): return message
        case .cancelled: return String(localized: "Cancelled")
        }
    }

    private var folder: String? { remoteDirectory.map(RemoteFolder.name(of:)) }
}

/// The folder in the title bar. A ring fills around it while files move, a check says for a moment that they
/// have, and a failure stays marked until the transfers have been looked at.
struct FilesTitleButton: View {
    let session: SessionModel
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let activity = session.transfers.activity
        let isActive = if case .active = activity?.phase { true } else { false }
        let isDone = if case .finished = activity?.phase { true } else { false }
        let hasFailed = session.transfers.hasUnreviewedFailure
        Button(action: action) {
            Image(systemName: "folder")
                .font(.system(size: isActive ? 13 : 17, weight: .medium))
                .frame(width: 30, height: 30)
                .overlay {
                    if isActive, let activity {
                        Circle().stroke(.primary.opacity(0.25), lineWidth: 2)
                        Circle()
                            .trim(from: 0, to: activity.fraction)
                            .stroke(.primary, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(reduceMotion ? nil : .linear(duration: 0.2), value: activity.fraction)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if hasFailed {
                        badge("exclamationmark.circle.fill", .yellow)
                    } else if isDone {
                        badge("checkmark.circle.fill", .white)
                    }
                }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: isActive)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: isDone)
                .contentShape(.rect)
        }
        .accessibilityLabel("Files")
        .accessibilityValue(activity?.summary ?? (hasFailed ? String(localized: "A transfer failed") : ""))
        .accessibilityAddTraits(isActive ? .updatesFrequently : [])
        .accessibilityShowsLargeContentViewer { Label("Files", systemImage: "folder") }
        .accessibilityIdentifier(SessionTitleAction.files.identifier)
    }

    private func badge(_ symbol: String, _ color: Color) -> some View {
        Image(systemName: symbol)
            .symbolRenderingMode(.palette)
            .foregroundStyle(.black, color)
            .font(.system(size: 12, weight: .bold))
            .transition(.opacity)
    }
}
