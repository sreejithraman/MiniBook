// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later
// Modified 2026-12-13 for MiniBook.

import RemoteDesktopCore
import SwiftUI
import TipKit
import UIKit
import MiniBookKit

/// Home: the saved computers, and those found on the network.
struct LibraryView: View {
    let environment: AppEnvironment

    /// This window, for the unsaved work in it.
    @State private var window = UUID()
    @State private var editor: ComputerEditorModel?
    /// The kind of computer whose setup is explained.
    @State private var setupHelp: ComputerKind?
    /// The guide closed to go on with adding a computer, whose sheet has to wait for it.
    @State private var addsAfterHelp = false
    @State private var pendingDeletion: LibraryModel.Item?
    @State private var showsSettings = false
    @State private var showsSSHKeys = false
    /// The computer last woken, while the note saying so is up.
    @State private var wokenComputer: WokenComputer?
    @State private var wakeFailure: WakeFailure?
    private let addComputerTip = AddComputerTip()
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Between the margins, for how many computers go beside each other.
    @State private var width: CGFloat = 0
    /// The previews that sessions open out of.
    @Namespace private var previews

    private var library: LibraryModel { environment.library }
    private var sessions: SessionStore { environment.sessions }

    var body: some View {
        @Bindable var sessions = sessions
        NavigationStack {
            content
                .navigationTitle("Computers")
                .toolbar { toolbar }
        }
        .tint(.primary)
        .sheet(item: $editor) { model in
            ComputerEditorView(
                model: model, sshKeys: environment.sshKeys, hostKeys: environment.hostKeys,
                clipboardMode: SessionPreferences(defaults: environment.defaults).clipboardMode
            ) { _ in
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
                    .glassEffect(.regular, in: .rect(cornerRadius: 24))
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
        .sheet(item: $setupHelp) {
            guard addsAfterHelp else { return }
            addsAfterHelp = false
            if sessions.presented == nil { addComputer() }
        } content: { kind in
            HelpSheet(topic: .enableScreenSharing, kind: kind) {
                addsAfterHelp = true
                setupHelp = nil
            }
        }
        .sheet(isPresented: $showsSettings) {
            SettingsView(environment: environment)
        }
        .sheet(isPresented: $showsSSHKeys) {
            SSHKeysView(store: environment.sshKeys, hostKeys: environment.hostKeys, owner: environment.owner)
        }
        .fullScreenCover(item: $sessions.presented) { session in
            SessionScreen(session: session)
                .background(SessionAccessibility())
                .environment(\.launchOptions, environment.options)
                .environment(\.unsavedWorkContext, unsavedWorkContext(in: session.id))
                .modifier(SessionOpening(
                    computer: session.computer.id, previews: previews, reducesMotion: reduceMotion,
                    hasPreview: library.records.contains { $0.id == session.computer.id }
                ))
        }
        // Before iOS 27 there is no fade to open with, so a session is there at once.
        .transaction(value: sessions.presented?.id) { transaction in
            if #unavailable(iOS 27), reduceMotion { transaction.disablesAnimations = true }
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
        let nearby = library.discoveryState == .searching ? library.discovered : []
        return ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if library.isEmpty {
                    if nearby.isEmpty {
                        introduction
                    } else {
                        // An inline tip leaves the title, nearby computers and their hit targets clear.
                        TipView(addComputerTip).frame(maxWidth: 560)
                    }
                } else {
                    saved
                    if library.discoveryState == .denied { localNetworkDenied }
                }
                if !nearby.isEmpty {
                    self.nearby(nearby)
                    if library.isEmpty {
                        ActionButtons { tryDemo }
                        setupGuides
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .padding(.horizontal)
            .padding(.vertical, 8)
            // Fades only: what is saved stays where it is while computers come and go.
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: nearby.map(\.id))
        }
        .defaultScrollAnchor(library.isEmpty && nearby.isEmpty ? .center : .top, for: .alignment)
        .refreshable { await library.refreshDiscovery() }
    }

    private var saved: some View {
        ComputerGrid(columns: .saved(in: width, isAccessibilitySize: dynamicTypeSize.isAccessibilitySize), spacing: 20) {
            ForEach(library.items) { item in
                Button { connect(item.configuration) } label: {
                    ComputerCard(item: item, now: library.now, previews: previews)
                }
                .buttonStyle(.plain)
                .contextMenu { contextMenu(for: item) }
                .accessibilityActions { actions(for: item) }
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
    }

    private func nearby(_ computers: [DiscoveredComputer]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Nearby")
                .font(.title3.bold())
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("nearby-section")
            ComputerGrid(columns: .nearby(in: width, isAccessibilitySize: dynamicTypeSize.isAccessibilitySize), spacing: 12) {
                ForEach(computers) { computer in
                    Button { connect(library.unsavedConfiguration(for: computer), kind: computer.kind) } label: {
                        DiscoveredRow(computer: computer)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Connect", systemImage: "play") { connect(library.unsavedConfiguration(for: computer), kind: computer.kind) }
                        Button("Add…", systemImage: "plus") { editor = library.editor(for: computer) }
                    }
                    .accessibilityActions {
                        Button("Add…") { editor = library.editor(for: computer) }
                    }
                    .accessibilityHint("Connects to this computer")
                    .accessibilityIdentifier("discovered-\(computer.name)")
                    .transition(.opacity)
                }
            }
        }
        .transition(.opacity)
    }

    /// What there is to do with no computer to show: at first launch, without Local Network access, or after the
    /// last one was deleted, which is no reason to be welcomed again.
    private var introduction: some View {
        let isDenied = library.discoveryState == .denied
        let landscape = verticalSizeClass == .compact && !dynamicTypeSize.isAccessibilitySize
        let layout = landscape ? AnyLayout(HStackLayout(spacing: 32)) : AnyLayout(VStackLayout(spacing: 28))
        return layout {
            VStack(spacing: landscape ? 12 : 20) {
                if isDenied {
                    introductionSymbol("network.slash")
                } else if AddComputerTip.hasHadComputer {
                    introductionSymbol("display")
                } else {
                    Image(AppIconChoice.shared.icon.freestandingMark)
                        .resizable()
                        .frame(width: 96, height: 96)
                        .accessibilityHidden(true)
                }
                VStack(spacing: 8) {
                    Group {
                        if isDenied {
                            Text("Local Network Access Is Off")
                        } else if AddComputerTip.hasHadComputer {
                            Text("No Saved Computers")
                        } else {
                            Text("Welcome to MiniBook")
                        }
                    }
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                    Group {
                        if isDenied {
                            Text("Allow MiniBook to find computers on your local network. You can still add a computer by address. Connecting on this network may need access too.")
                        } else if AddComputerTip.hasHadComputer {
                            Text("Turn on Screen Sharing on a nearby Mac, or add a computer by name or IP address.")
                        } else {
                            Text("Control your Mac or Omarchy desktop from this device.")
                        }
                    }
                    .foregroundStyle(Color.supportingText)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            VStack(spacing: 24) {
                ActionButtons {
                    if isDenied {
                        openSettings.buttonStyle(.action(.primary))
                        addByAddress("Add by Address").buttonStyle(.action(.secondary))
                    } else {
                        addByAddress("Add a Computer").buttonStyle(.action(.primary))
                    }
                    tryDemo
                }
                setupGuides
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: landscape ? 720 : 400)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(isDenied ? "local-network-denied" : "introduction")
    }

    private func introductionSymbol(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 48))
            .foregroundStyle(Color.supportingText)
            .accessibilityHidden(true)
    }

    private func addByAddress(_ title: LocalizedStringKey) -> some View {
        Button(title, systemImage: "plus", action: addComputer)
            .accessibilityIdentifier("add-by-address")
    }

    private var tryDemo: some View {
        Button("Try Demo", systemImage: "play.circle") { connect(.demo) }
            .buttonStyle(.action(.tertiary))
            .accessibilityHint("Opens a simulated Mac on this device.")
            .accessibilityIdentifier("try-demo")
    }

    private var openSettings: some View {
        Button("Open Settings") {
            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        }
    }

    private var setupGuides: some View {
        VStack(spacing: 8) {
            Text("Setup Guides")
                .font(.subheadline)
                .foregroundStyle(Color.supportingText)
                .accessibilityAddTraits(.isHeader)
            // Side by side while both names fit on a line.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { guideButtons }.fixedSize()
                VStack(spacing: 12) { guideButtons }
            }
        }
        .frame(maxWidth: 360)
        .frame(maxWidth: .infinity)
    }

    private var guideButtons: some View {
        ForEach([ComputerKind.mac, .omarchy], id: \.self) { kind in
            Button { setupHelp = kind } label: {
                Label {
                    Text(verbatim: kind.name)
                } icon: {
                    Image(kind: kind == .mac ? .macBook : kind).foregroundStyle(ComputerTint(kind: kind).symbol)
                }
            }
            .buttonStyle(.action(.secondary))
            .accessibilityLabel(kind == .omarchy ? "Set Up Omarchy" : "Set Up a Mac")
            .accessibilityIdentifier("setup-guide-\(kind.rawValue)")
        }
    }

    private func addComputer() {
        addComputerTip.invalidate(reason: .actionPerformed)
        editor = library.editorForNewComputer()
    }

    /// Under the saved computers and across the columns: it is about the list, not one computer.
    private var localNetworkDenied: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Label("Local Network Access Is Off", systemImage: "network.slash")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Text("Allow MiniBook to find computers near you. Connecting on this network may need it too.")
                    .font(.subheadline)
                    .foregroundStyle(Color.supportingText)
            }
            openSettings.buttonStyle(.action(.secondary)).frame(maxWidth: 360)
        }
        .padding(16)
        .frame(maxWidth: 560, alignment: .leading)
        .background(.fill.quaternary, in: .rect(cornerRadius: 16))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("local-network-denied")
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button("Add Computer", systemImage: "plus", action: addComputer)
                .accessibilityIdentifier("add-computer")
        }
        ToolbarItem(placement: .secondaryAction) {
            Button("Try Demo", systemImage: "play.circle") { connect(.demo) }
        }
        ToolbarItem(placement: .secondaryAction) {
            Button("Set Up a Mac", systemImage: "laptopcomputer") { setupHelp = .mac }
        }
        ToolbarItem(placement: .secondaryAction) {
            Button { setupHelp = .omarchy } label: { Label { Text("Set Up Omarchy") } icon: { Image(kind: .omarchy) } }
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
        actions(for: item)
    }

    /// What else can be done with a saved computer, in its menu and as VoiceOver's actions.
    @ViewBuilder
    private func actions(for item: LibraryModel.Item) -> some View {
        if item.configuration.connection.wakeAddress != nil {
            Button("Wake", systemImage: "power") { wake(item) }
        }
        Button("Edit", systemImage: "pencil") { editor = library.editor(for: item.id) }
        Button("Duplicate", systemImage: "plus.square.on.square") { library.duplicate(item.id) }
        Divider()
        // The library's neutral tint would take the symbol too.
        Button("Delete", systemImage: "trash", role: .destructive) { pendingDeletion = item }.tint(.red)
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
        addsAfterHelp = false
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

/// The zoom transition can leave the library's navigation bar and cards in the accessibility tree.
/// Hide just the presenter in this window, including while the session presents sheets of its own.
private struct SessionAccessibility: UIViewControllerRepresentable {
    final class Controller: UIViewController {
        weak var library: UIView?

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            guard let presenter = presentingViewController?.viewIfLoaded,
                  !presenter.accessibilityElementsHidden, !view.isDescendant(of: presenter) else { return }
            library = presenter
            presenter.accessibilityElementsHidden = true
        }
    }

    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {}

    static func dismantleUIViewController(_ controller: Controller, coordinator: ()) {
        controller.library?.accessibilityElementsHidden = false
    }
}

/// A session opens out of its computer's preview and closes back into it. With Reduce Motion it fades instead, and
/// a computer without a card has the system's own way in. Settled when it opens, for the way back to match.
private struct SessionOpening: ViewModifier {
    private enum Style { case zoom, fade, system }

    let computer: UUID
    let previews: Namespace.ID
    @State private var style: Style

    init(computer: UUID, previews: Namespace.ID, reducesMotion: Bool, hasPreview: Bool) {
        self.computer = computer
        self.previews = previews
        _style = State(initialValue: reducesMotion ? .fade : hasPreview ? .zoom : .system)
    }

    func body(content: Content) -> some View {
        switch style {
        case .zoom:
            content
                .navigationTransition(.zoom(sourceID: computer, in: previews))
                // Its gestures close what opened this way, and here they belong to the remote desktop.
                .interactiveDismissDisabled()
        case .fade:
            if #available(iOS 27, *) {
                content.navigationTransition(.crossFade).interactiveDismissDisabled()
            } else {
                content
            }
        case .system:
            content
        }
    }
}

private extension AppIcon {
    /// The laptop of the icon without its background.
    var freestandingMark: ImageResource {
        switch self {
        case .mac: .welcomeMark
        case .both: .welcomeMarkBoth
        case .omarchy: .welcomeMarkOmarchy
        }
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

    var options: [any TipOption] { MaxDisplayCount(1) }

    var rules: [Rule] {
        #Rule(Self.$hasHadComputer) { $0 == false }
    }
}
