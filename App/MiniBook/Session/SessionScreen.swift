// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later
// Modified 2026-12-12. Adapt session controls to the fold and full-screen desktop.

import RemoteDesktopCore
import RemoteDesktopInteraction
import SwiftUI
import UIKit
import MiniBookKit

/// A session, from "Connecting…" to the live remote display.
///
/// The remote display can use the whole screen or leave room for the system bars. Folded like a
/// laptop, the upper pane belongs to the remote display and the controls move to the lower pane.
struct SessionScreen: View {
    let session: SessionModel
    @Environment(\.launchOptions) private var launchOptions
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var haptics = GestureHaptics()
    @State private var titlePanels = TitlePanelState<FilesMenu.Choice>()
    @State private var filesEntry = FilesSheet.Entry.command
    @State private var sender = FileSender()

    private var showsRemoteDisplay: Bool { session.phase.showsRemoteDisplay }

    /// The appearance the person chose, which this presentation's own dark override hides from its
    /// environment: a screen's traits are the system's.
    private var userColorScheme: ColorScheme {
        if let forced = launchOptions.appearance { return forced == .dark ? .dark : .light }
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        return scene?.screen.traitCollection.userInterfaceStyle == .dark ? .dark : .light
    }
    /// In landscape on a phone, showing the title and an input panel at once leaves very
    /// little height for the Mac. The title returns as soon as the panel closes.
    private var hidesTitleBar: Bool { session.hidesTitleBar(isCompactHeight: verticalSizeClass == .compact) }
    private var showsPanelsAsSheets: Bool {
        textSize.isAccessibilitySize && (horizontalSizeClass == .compact || verticalSizeClass == .compact)
    }
    /// The user's full screen with the whole screen to itself: only then are the system's own
    /// overlays and gestures held back. A window has no clock or home indicator to hide, and its
    /// edges are not the screen's.
    private var ownsTheScreen: Bool { showsRemoteDisplay && session.uiState.showsFullScreen && !session.uiState.isWindowed }

    var body: some View {
        NavigationStack {
            content
                .overlay {
                    if titlePanels.isPresented, showsRemoteDisplay {
                        TitlePanelShield(holdsKeyboard: false) { titlePanels.dismiss() }.ignoresSafeArea()
                    }
                }
                .environment(\.isLocalPanelPresented, titlePanels.isPresented || sender.isPresenting)
                .navigationTitle(session.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { toolbar }
                .toolbarVisibility(hidesTitleBar ? .hidden : .automatic, for: .navigationBar)
                // The remote display's letterbox is black in either appearance; bars must read on it.
                .toolbarColorScheme(showsRemoteDisplay ? .dark : nil, for: .navigationBar)
        }
        // The surround is black in either appearance, so the presentation is dark while the remote
        // display shows: the status bar takes its style from the presentation, not from the bars.
        // Sheets restore the person's own appearance.
        .preferredColorScheme(showsRemoteDisplay ? .dark : nil)
        // Full screen only: no clock or home indicator, and edge swipes go to the remote desktop
        // first (its Dock, menu bar, hot corners), so system gestures need a second swipe.
        .statusBarHidden(ownsTheScreen)
        .persistentSystemOverlays(ownsTheScreen ? .hidden : .automatic)
        .defersSystemGestures(on: ownsTheScreen ? .all : [])
        .background {
            WindowModeProbe(override: launchOptions.isWindowedOverride) { session.setWindowed($0) }
        }
        .background { TransferAnnouncer(session: session) }

        .titlePanelSheet(in: $titlePanels, isSheet: showsPanelsAsSheets, onClose: panelClosed) { panel($0) }
        .sheet(item: session.promptForSheet(inFiles: false)) { pending in
            PromptSheet(pending: pending, broker: session.prompts, computerName: session.title)
                .sessionSheetAppearance(userColorScheme, hidesStatusBar: ownsTheScreen)
        }
        .sheet(item: Binding(get: { session.windowSetup }, set: { if $0 == nil { session.cancelWindowSetup() } })) { setup in
            WindowSetupSheet(setup: setup, session: session)
                .sessionSheetAppearance(userColorScheme, hidesStatusBar: ownsTheScreen)
        }
        .sheet(isPresented: Binding(get: { session.uiState.isFilesPresented }, set: { session.setFilesPresented($0) })) {
            FilesSheet(session: session, entry: filesEntry)
                .sessionSheetAppearance(userColorScheme, hidesStatusBar: ownsTheScreen)
        }
        // Known by the time Files is opened.
        .task(id: session.files.transferRevision) { await session.files.resolveSendDestination() }
        .picksFiles(for: sender, sendingWith: session.transfers)
        .onChange(of: session.uiState.isFilesPresented) { _, isPresented in
            if !isPresented { filesEntry = .command }
        }
        // Keys stay here from the panel to the picker it leads to, and what that says of a file it cannot read.
        .onChange(of: titlePanels.isPresented || sender.isPresenting) { _, isOpen in
            session.setLocalPanelOpen(isOpen) { titlePanels.dismiss() }
        }
        // A panel goes with the control it belongs to: the desktop or a display was lost, or the title is hidden.
        .onChange(of: session.titleActions(isCompactHeight: verticalSizeClass == .compact)) { _, actions in
            titlePanels.keepOnly(actions)
        }
        // A question has fields of its own to type in.
        .onChange(of: session.prompts.pending?.id) { _, question in
            if question != nil { titlePanels.close() }
        }
        .sheet(item: Binding(get: { session.uiState.presentedTool }, set: { session.setPresentedTool($0) })) { tool in
            Group {
                switch tool {
                case .composeText: ComposeTextSheet(session: session)
                case .gestureGuide: GestureGuide(session: session)
                case .toolbarEditor: ToolbarEditor(session: session)
                }
            }
            .sessionSheetAppearance(userColorScheme, hidesStatusBar: ownsTheScreen)
        }
        // Connection status changes on its own, so it is announced.
        .onChange(of: session.spokenStatus) { _, status in
            guard let status else { return }
            AccessibilityNotification.Announcement(status).post()
        }
        .onChange(of: session.phase == .connected, initial: true) { _, connected in
            // Watching a remote screen is not "idle", even with no touches.
            UIApplication.shared.isIdleTimerDisabled = connected
        }
        .onAppear {
            session.reloadPointerSettings()
            session.onFeedback = { [haptics] in haptics.play($0) }
            ExternalDisplayController.shared.sessionAppeared(session)
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            session.setLocalPanelOpen(false)
            // The session stays open behind the library: nothing may stay pressed meanwhile. (App
            // lifecycle events reach every session from `SessionLifecycle`.)
            session.releaseAllInput()
            session.captureThumbnail()
            ExternalDisplayController.shared.sessionDisappeared(session)
        }
        // Outside the sheets and the title's panels, which have the computer's colour too.
        .environment(\.sessionAccent, session.accent)
    }

    @ViewBuilder
    private var content: some View {
        switch session.phase {
        case .connecting(let step):
            ConnectingView(session: session, step: step)
                .modifier(StagePaneProbe(session: session))
        case .failed(let failure):
            FailureView(session: session, failure: failure)
        case .connected, .reconnecting, .ended:
            SessionArrangement(foldOverride: launchOptions.foldOverride, onPoseChange: { session.setDeckDocked($0 == .docked) }) {
                RemoteDisplayStage(session: session)
            } deck: {
                InputDeck(session: session)
            }
        case .closed:
            Color.black.ignoresSafeArea()
        }
    }

    // MARK: Title bar

    @ToolbarContentBuilder
    private var titleBar: some ToolbarContent {
        if session.offersDisplays {
            ToolbarItem(placement: .topBarLeading) {
                DisplaysTitleButton(session: session) { openPanel(.displays) }
                    .titlePanel(.displays, in: $titlePanels, isSheet: showsPanelsAsSheets, onClose: panelClosed) { panel(.displays) }
            }
        }
        ToolbarItem(placement: .principal) {
            SessionTitle(session: session) { openPanel(.connection) }
                .titlePanel(.connection, in: $titlePanels, isSheet: showsPanelsAsSheets, onClose: panelClosed) { panel(.connection) }
        }
        ToolbarItem(placement: .topBarTrailing) {
            FilesTitleButton(session: session) { openPanel(.files) }
                .titlePanel(.files, in: $titlePanels, isSheet: showsPanelsAsSheets, onClose: panelClosed) { panel(.files) }
        }
    }

    @ViewBuilder
    private func panel(_ action: SessionTitleAction) -> some View {
        switch action {
        case .displays: SessionDisplaysView(session: session) { titlePanels.close() }
        case .connection: ConnectionDetailsView(session: session, statistics: session.statisticsSource)
        case .files: FilesMenu(session: session) { titlePanels.close(choosing: $0) }
        }
    }

    private func openPanel(_ action: SessionTitleAction) {
        // A press or drag under way ends. A locked modifier stays as it is.
        session.cancelGestures()
        titlePanels.open(action)
    }

    private func panelClosed(_ choice: FilesMenu.Choice?) {
        guard let choice, showsRemoteDisplay else { return }
        switch choice {
        case .send(let destination): sender.pick(to: destination)
        case .browse: openFiles(.browse)
        case .signIn:
            // The questions are asked over the sheet. Turning them down leaves the desktop as it is.
            openFiles(.browse)
            session.files.signIn()
        }
    }

    private func openFiles(_ entry: FilesSheet.Entry) {
        filesEntry = entry
        session.setFilesPresented(true)
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if showsRemoteDisplay { titleBar }
        if session.phase == .connected {
            if session.computer.isDemo {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { session.disconnect() }
                        .accessibilityHint("Returns to Computers")
                        .accessibilityIdentifier("finish-demo")
                }
                // For those still learning the controls: other sessions have the guide only in More.
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Controls and Gestures", systemImage: "questionmark") { session.setPresentedTool(.gestureGuide) }
                        .disabled(!session.canPresent(.gestureGuide))
                        .accessibilityIdentifier("gesture-guide")
                }
            }
        } else if !showsRemoteDisplay {
            ToolbarItem(placement: .topBarLeading) {
                if session.phase.isConnecting {
                    Button("Cancel", role: .cancel) { session.disconnect() }
                } else {
                    Button("Disconnect", systemImage: "xmark", role: .close) { session.disconnect() }
                        .accessibilityIdentifier("close-session")
                }
            }
        }
    }
}

/// The menu of the computer's button on the toolbar.
struct SessionConnectionMenu: View {
    let session: SessionModel

    var body: some View {
        SessionConnectionDetails(session: session)
        Button("Disconnect", systemImage: "xmark.circle", role: .destructive) { session.disconnect() }
    }
}

/// How the session is connected, and what it cannot do.
struct SessionConnectionDetails: View {
    let session: SessionModel

    var body: some View {
        if session.computer.isDemo {
            Label("This demo runs entirely on your device.", systemImage: "hand.tap")
        } else if let info = session.info {
            Section(info.remoteName) {
                Label(info.mode.title, systemImage: info.mode == .highPerformance ? "bolt.fill" : "display")
                if info.isTunnelled {
                    Label("Through an SSH Tunnel", systemImage: "lock.fill")
                } else if info.isEncrypted {
                    Label("Direct Connection, Encrypted", systemImage: "lock.fill")
                } else {
                    // A menu shows the second text as a subtitle, which wraps; one long label is cut off.
                    Label {
                        Text("Not Secure")
                        Text(SessionBanner.notEncryptedMessage)
                    } icon: {
                        Image(systemName: "lock.open")
                    }
                }
                if session.isShowingHDR {
                    Label("HDR", systemImage: "sun.max")
                }
                if case .unavailable(let reason) = session.features.audio {
                    Label {
                        Text("No Sound")
                        Text(reason.explanation)
                    } icon: {
                        Image(systemName: "speaker.slash")
                    }
                }
            }
        }
    }
}
