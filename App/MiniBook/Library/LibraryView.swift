// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later
// Modified 2026-12-13 for MiniBook.

import RemoteDesktopCore
import SwiftUI
import TipKit
import UIKit
import MiniBookKit

/// Home: the saved computers, and the Macs found on the network.
struct LibraryView: View {
    let environment: AppEnvironment

    /// This window, for the unsaved work in it.
    @State private var window = UUID()
    @State private var editor: ComputerEditorModel?
    /// The kind of computer whose setup is explained.
    @State private var setupHelp: ComputerKind?
    @State private var pendingDeletion: LibraryModel.Item?
    @State private var showsSettings = false
    @State private var showsSSHKeys = false
    /// The computer last woken, while the note saying so is up.
    @State private var wokenComputer: WokenComputer?
    @State private var wakeFailure: WakeFailure?
    private let addComputerTip = AddComputerTip()
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var library: LibraryModel { environment.library }
    private var sessions: SessionStore { environment.sessions }

    var body: some View {
        @Bindable var sessions = sessions
        NavigationStack {
            content
                .navigationTitle("Computers")
                .toolbar { toolbar }
        }
        .sheet(item: $editor) { model in
            ComputerEditorView(model: model, sshKeys: environment.sshKeys, hostKeys: environment.hostKeys) { _ in
                editor = nil
            } onDelete: {
                editor = nil
                library.delete(model.configuration.id)
            }
        }
        .overlay(alignment: .bottom) {
            if let woken = wokenComputer {
                Label(woken.note, systemImage: "power")
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .glassEffect(.regular, in: .capsule)
                    .padding(.horizontal)
                    .padding(.bottom, 24)
                    .allowsHitTesting(false)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    .accessibilityIdentifier("wake-sent")
            }
        }
        .animation(.default, value: wokenComputer)
        .task(id: wokenComputer) {
            guard let woken = wokenComputer else { return }
            // Waking again replaces the note, and its time starts over.
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            if wokenComputer == woken { wokenComputer = nil }
        }
        .alert("Couldn’t Wake “\(wakeFailure?.name ?? "")”", isPresented: Binding(get: { wakeFailure != nil }, set: { if !$0 { wakeFailure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(wakeFailure?.explanation ?? "")
        }
        .sheet(item: $setupHelp) { kind in
            HelpSheet(topic: .enableScreenSharing, kind: kind)
        }
        .sheet(isPresented: $showsSettings) {
            SettingsView(environment: environment)
        }
        .sheet(isPresented: $showsSSHKeys) {
            SSHKeysView(store: environment.sshKeys, hostKeys: environment.hostKeys, owner: environment.owner)
        }
        .fullScreenCover(item: $sessions.presented) { session in
            SessionScreen(session: session)
                .environment(\.launchOptions, environment.options)
                .environment(\.unsavedWorkContext, unsavedWorkContext(in: session.id))
        }
        .environment(\.unsavedWorkContext, unsavedWorkContext(in: window))
        .onChange(of: scenePhase == .active && sessions.canOpenRequest(in: window), initial: true) { _, opens in
            if opens, let computer = sessions.requested { sessions.open(computer) }
        }
        .onChange(of: sessions.presented == nil) { _, dismissed in
            guard dismissed else {
                makeWayForSession()
                return
            }
            library.reload()
            if let id = sessions.editRequest, !sessions.holdsUnsavedWork(in: window) {
                sessions.editRequest = nil
                editor = library.editor(for: id)
            }
        }
        // After the first computer the tip has done its job, even if all are deleted later.
        .onChange(of: library.isEmpty, initial: true) { _, isEmpty in
            if !isEmpty { AddComputerTip.hasHadComputer = true }
        }
        // Restarts a search the system stopped while in the background or behind a session.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { library.resumeDiscovery() }
        }
        .onChange(of: sessions.presented == nil, initial: true) { _, showsLibrary in
            if showsLibrary { library.resumeDiscovery() }
            CommandTargets.shared.library = showsLibrary ? LibraryActions(
                newComputer: addComputer,
                tryDemo: { sessions.request(.demo) },
                lookAgain: { Task { await library.refreshDiscovery() } },
                showSettings: { showsSettings = true },
                showSSHKeys: { showsSSHKeys = true },
                showHelp: { setupHelp = $0 }
            ) : nil
        }
    }

    // MARK: Pieces

    private var content: some View {
        let nearby = library.discovered
        return ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if !library.isEmpty {
                    cardGrid {
                        ForEach(library.items) { item in
                            Button { connect(item.configuration) } label: {
                                ComputerCard(item: item, now: library.now)
                            }
                            .buttonStyle(.plain)
                            .contextMenu { contextMenu(for: item) }
                            // On the card, so that where it shows as a popover (iPad, an open Duo)
                            // it points at the computer being deleted.
                            .confirmationDialog(
                                "Delete “\(item.configuration.displayName)”?",
                                isPresented: Binding(
                                    get: { pendingDeletion?.id == item.id },
                                    set: { if !$0, pendingDeletion?.id == item.id { pendingDeletion = nil } }
                                ),
                                titleVisibility: .visible
                            ) {
                                Button("Delete Computer", role: .destructive) { library.delete(item.id) }
                            }
                            .accessibilityIdentifier("computer-\(item.configuration.displayName)")
                        }
                    }
                } else if library.discoveryState == .denied {
                    localNetworkDenied
                    addByAddress
                    gettingStarted
                } else if nearby.isEmpty {
                    welcome
                } else {
                    // An inline tip leaves the title, nearby computers and their hit targets clear.
                    TipView(addComputerTip)
                }
                switch library.discoveryState {
                case .denied where !library.isEmpty:
                    localNetworkDenied
                case .searching where !nearby.isEmpty:
                    VStack(alignment: .leading, spacing: 0) {
                        discoveryHeader.padding(.bottom, 6)
                        ForEach(nearby) { computer in
                            if computer.id != nearby.first?.id {
                                Divider().padding(.leading, dynamicTypeSize.isAccessibilitySize ? 0 : 60)
                            }
                            Button { connect(library.unsavedConfiguration(for: computer), kind: computer.kind) } label: {
                                DiscoveredRow(computer: computer)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("Connect", systemImage: "play") { connect(library.unsavedConfiguration(for: computer), kind: computer.kind) }
                                Button("Add…", systemImage: "plus") { editor = library.editor(for: computer) }
                            }
                            .accessibilityHint("Connects to this computer")
                            .accessibilityIdentifier("discovered-\(computer.name)")
                        }
                    }
                    if library.isEmpty { gettingStarted }
                default:
                    EmptyView()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
        .defaultScrollAnchor(library.isEmpty && nearby.isEmpty ? .center : .top, for: .alignment)
        .refreshable { await library.refreshDiscovery() }
    }

    /// Two columns on a phone; larger cards where there is room for them. At the largest text sizes
    /// a name needs the width: one column on a phone, wider cards elsewhere.
    private func cardGrid(@ViewBuilder content: () -> some View) -> some View {
        let large = dynamicTypeSize.isAccessibilitySize
        let regular = horizontalSizeClass == .regular
        let columns = large && !regular
            ? [GridItem(.flexible(), spacing: 16, alignment: .top)]
            : [GridItem(.adaptive(minimum: regular ? (large ? 320 : 220) : 158, maximum: large ? 480 : 360), spacing: 16, alignment: .top)]
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 20) {
            content()
        }
    }

    private var welcome: some View {
        let landscape = verticalSizeClass == .compact && !dynamicTypeSize.isAccessibilitySize
        let layout = landscape ? AnyLayout(HStackLayout(spacing: 32)) : AnyLayout(VStackLayout(spacing: 22))
        return layout {
            VStack(spacing: landscape ? 12 : 22) {
                Image(AppIconChoice.shared.icon.picture)
                    .resizable()
                    .frame(width: 86, height: 86)
                    .accessibilityHidden(true)
                VStack(spacing: 8) {
                    Text("Connect to a Mac")
                        .font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text("Turn on Screen Sharing on a nearby Mac, or add a computer by its name or IP address.")
                        .foregroundStyle(Color.supportingText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity)
            VStack(spacing: 16) {
                addByAddress
                gettingStarted
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: landscape ? 680 : 360)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .padding(.horizontal)
    }

    private var addByAddress: some View {
        Button(action: addComputer) {
            Label("Add a Computer", systemImage: "plus")
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 28)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .tint(.prominentFill)
        .accessibilityIdentifier("add-by-address")
        .frame(maxWidth: 360)
        .frame(maxWidth: .infinity)
    }

    private var gettingStarted: some View {
        VStack(spacing: 8) {
            Button { connect(.demo) } label: {
                Label("Try Demo", systemImage: "play.circle.fill")
                    .font(.headline)
                    .frame(minHeight: 44)
                    .contentShape(.rect)
            }
            .accessibilityHint("Opens a simulated Mac on this device.")
            .accessibilityIdentifier("try-demo")
            ForEach([ComputerKind.mac, .omarchy], id: \.self) { kind in
                Button { setupHelp = kind } label: {
                    Text(HelpTopic.enableScreenSharing.title(on: kind))
                        .font(.subheadline)
                        .multilineTextAlignment(.center)
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func addComputer() {
        addComputerTip.invalidate(reason: .actionPerformed)
        editor = library.editorForNewComputer()
    }

    /// Across the whole width, not in a card's cell: it is about the list, not one computer.
    private var localNetworkDenied: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Local Network Access Is Off", systemImage: "network.slash")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Text("MiniBook needs it to find computers near you.")
                .font(.subheadline)
                .foregroundStyle(Color.supportingText)
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.fill.quaternary, in: .rect(cornerRadius: 16))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("local-network-denied")
    }

    private var discoveryHeader: some View {
        Text("On This Network")
            .font(.title3.bold())
            .padding(.top, library.isEmpty ? 0 : 8)
            .accessibilityAddTraits(.isHeader)
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button("Add Computer", systemImage: "plus", action: addComputer)
                .accessibilityIdentifier("add-computer")
        }
        if !library.isEmpty {
            ToolbarItem(placement: .secondaryAction) {
                Button("Try Demo", systemImage: "play.circle.fill") { connect(.demo) }
                    .accessibilityIdentifier("try-demo")
            }
        }
        ToolbarItem(placement: .secondaryAction) {
            Button("How to Turn On Screen Sharing", systemImage: "questionmark.circle") { setupHelp = .mac }
        }
        ToolbarItem(placement: .secondaryAction) {
            Button("How to Set Up Omarchy", systemImage: "questionmark.circle") { setupHelp = .omarchy }
        }
        ToolbarItem(placement: .secondaryAction) {
            Button("Settings", systemImage: "gear") { showsSettings = true }
        }
        ToolbarItem(placement: .secondaryAction) {
            Button("SSH Keys", systemImage: "key") { showsSSHKeys = true }
        }
    }

    @ViewBuilder
    private func contextMenu(for item: LibraryModel.Item) -> some View {
        Button("Connect", systemImage: "play") { connect(item.configuration) }
        if item.configuration.wakeAddress != nil {
            Button("Wake", systemImage: "power") { wake(item) }
        }
        Button("Edit", systemImage: "pencil") { editor = library.editor(for: item.id) }
        Button("Duplicate", systemImage: "plus.square.on.square") { library.duplicate(item.id) }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) { pendingDeletion = item }
    }

    /// Siri, a widget or a control can open a session while the library shows a sheet, which would
    /// keep the session from the screen. Unsaved work stays: another window opened the session.
    private func makeWayForSession() {
        if !sessions.holdsUnsavedWork(in: window) { closeSheets() }
    }

    private func unsavedWorkContext(in place: UUID) -> UnsavedWorkContext {
        UnsavedWorkContext(sessions: sessions, place: place) { computer in
            closeSheets()
            sessions.open(computer)
        }
    }

    private func closeSheets() {
        editor = nil
        setupHelp = nil
        pendingDeletion = nil
        showsSettings = false
        showsSSHKeys = false
        wakeFailure = nil
    }

    private func wake(_ item: LibraryModel.Item) {
        let name = item.configuration.displayName
        Task {
            do throws(WakeError) {
                guard try await library.wake(item.id) else { return }
                // A new note each time, so that waking again keeps it up for its full time.
                let woken = WokenComputer(name: name)
                wokenComputer = woken
                AccessibilityNotification.Announcement(woken.note).post()
            } catch {
                wakeFailure = WakeFailure(name: name, explanation: error.explanation)
            }
        }
    }

    private func connect(_ configuration: ComputerConfiguration, kind: ComputerKind? = nil) {
        sessions.open(configuration, kind: kind)
    }
}

private struct WokenComputer: Hashable {
    let id = UUID()
    var name: String

    var note: String { String(localized: "Wake Sent to “\(name)”") }
}

private struct WakeFailure: Hashable {
    var name: String
    var explanation: String
}

extension ComputerKind: @retroactive Identifiable {
    public var id: String { rawValue }
}

extension HelpTopic: @retroactive Identifiable {
    public var id: String { rawValue }
}

/// Nearby computers are already actionable, including while this tip is on screen.
struct AddComputerTip: Tip {
    /// Set once any computer has been saved; the tip never comes back after that.
    @Parameter static var hasHadComputer: Bool = false

    var title: Text { Text("Add a Computer") }
    var message: Text? { Text("Choose a computer below, or tap + to enter an address.") }
    var image: Image? { Image(systemName: "plus.circle") }

    var rules: [Rule] {
        #Rule(Self.$hasHadComputer) { $0 == false }
    }
}
