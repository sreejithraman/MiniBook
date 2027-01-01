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
    static let columnTitleHeight: CGFloat = 54
    let session: SessionModel
    @Environment(\.launchOptions) private var launchOptions
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var titleTops: [UserInterfaceSizeClass: CGFloat] = [:]
    private var heightClass: UserInterfaceSizeClass { verticalSizeClass ?? .regular }
    @State private var knowsWindowMode = false
    @State private var haptics = GestureHaptics()
    @State private var titlePanels = TitlePanelState<FilesMenu.Choice>()
    @State private var titlePanelTaps = TitlePanelTaps()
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
    /// Beside an iPhone Duo's column the title is all there is, and a navigation bar would lie over the column
    /// and take the touches meant for the toolbar there.
    private var showsTitleAlone: Bool { showsRemoteDisplay && session.controls.isTitleInColumn && !hidesTitleBar }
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
                .onGeometryChange(for: CGFloat.self, of: { $0.safeAreaInsets.top }) { top in
                    if session.computer.display == .fitToDevice, !hidesTitleBar, !showsTitleAlone, top > 0 { titleTops[heightClass] = top }
                }
                .safeAreaInset(edge: .top, spacing: 0) {
                    if showsTitleAlone { title.frame(maxWidth: .infinity).frame(height: Self.columnTitleHeight) }
                }
                .overlay {
                    if titlePanels.isPresented, showsRemoteDisplay {
                        TitlePanelShield { titlePanels.dismiss() }.ignoresSafeArea()
                    }
                }
                .navigationTitle(session.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { toolbar }
                .toolbarVisibility(hidesTitleBar || showsTitleAlone ? .hidden : .automatic, for: .navigationBar)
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
            // A turn can change the title's height while the keyboard or full screen hides it.
            // Measure an inline title so restoring it won't resize the desktop again.
            if session.computer.display == .fitToDevice, hidesTitleBar, !session.uiState.isWindowed,
               !session.uiState.isDeckDocked, titleTops[heightClass] == nil {
                NavigationStack {
                    GeometryReader { proxy in
                        Color.clear.ignoresSafeArea()
                            .onChange(of: proxy.safeAreaInsets.top, initial: true) { _, top in
                                if top > 0 { titleTops[heightClass] = top }
                            }
                    }
                    .navigationTitle(session.title)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbarVisibility(.visible, for: .navigationBar)
                }
                .ignoresSafeArea(.keyboard)
                .opacity(0)
                .accessibilityHidden(true)
                .allowsHitTesting(false)
            }
            // In a window the desktop has the whole window, including the space used by Cancel while connecting.
            if case .connecting = session.phase, session.uiState.isWindowed { StagePaneProbe(session: session) }
            WindowModeProbe(override: launchOptions.isWindowedOverride) { windowed in
                session.setWindowed(windowed)
                knowsWindowMode = true
            }
        }
        .background { TransferAnnouncer(session: session) }
        // Full Keyboard Access starts on Cancel then.
        .accessibilityHidden(session.uiState.asksBeforeLoginPassword)
        // Over the title and the controls too.
        .overlay {
            if session.uiState.asksBeforeLoginPassword { LoginPasswordQuestion(session: session) }
        }

        .titlePanelSheet(in: $titlePanels, isSheet: showsPanelsAsSheets, taps: titlePanelTaps, onClose: panelClosed) { panel($0) }
        .sheet(item: afterPanels(session.promptForSheet(inFiles: false))) { pending in
            PromptSheet(pending: pending, broker: session.prompts)
                .sessionSheetAppearance(userColorScheme, hidesStatusBar: ownsTheScreen)
        }
        .sheet(item: afterPanels(Binding(get: { session.windowSetup }, set: { if $0 == nil { session.cancelWindowSetup() } }))) { setup in
            WindowSetupSheet(setup: setup, session: session)
                .sessionSheetAppearance(userColorScheme, hidesStatusBar: ownsTheScreen)
        }
        .sheet(isPresented: Binding(get: { session.uiState.isFilesPresented && !titlePanels.isPresented }, set: { session.setFilesPresented($0) })) {
            FilesSheet(session: session, entry: filesEntry)
                .sessionSheetAppearance(userColorScheme, hidesStatusBar: ownsTheScreen)
        }
        // Known by the time Files is opened.
        .task(id: session.files.transferRevision) { await session.files.resolveSendDestination() }
        .picksFiles(for: sender, sendingWith: session.transfers)
        .onChange(of: session.uiState.isFilesPresented) { _, isPresented in
            if !isPresented { filesEntry = .command }
        }
        // Keys stay here from the panel to the sheet or the picker it leads to, and what that says of a file it cannot read.
        .onChange(of: keepsKeysHere) { updateKeyGate() }
        .task(id: titlePanelTaps.comingUp) {
            guard titlePanelTaps.comingUp != nil, (try? await Task.sleep(for: .seconds(3))) != nil else { return }
            // It never will. If it was closed meanwhile, nothing says that it has gone.
            titlePanelTaps.giveUp()
            if titlePanels.shown == nil { titlePanels.keepOnly([]) }
        }
        // A panel goes with the control it belongs to: the desktop or a display was lost, or the title is hidden.
        .onChange(of: titleActions) { _, actions in
            titlePanels.keepOnly(actions)
            titlePanelTaps.keepOnly(actions)
        }
        .onChange(of: hasSheet) { _, hasSheet in
            if hasSheet { titlePanels.close() }
        }
        .sheet(item: afterPanels(Binding(get: { session.uiState.presentedTool }, set: { session.setPresentedTool($0) }))) { tool in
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
            session.controls.dropMore()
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
                .background { if knowsWindowMode, !session.uiState.isWindowed { StagePaneProbe(session: session) } }
        case .failed(let failure):
            FailureView(session: session, failure: failure)
        case .connected, .reconnecting, .ended:
            SessionArrangement(foldOverride: launchOptions.foldOverride, onPoseChange: { session.setDeckDocked($0 == .docked) }, isFullScreen: ownsTheScreen) {
                RemoteDisplayStage(session: session, titleTop: hidesTitleBar && !session.uiState.isWindowed ? titleTops[heightClass] : nil)
            } deck: {
                InputDeck(session: session)
            }
        case .closed:
            Color.black.ignoresSafeArea()
        }
    }

    // MARK: Title bar

    private var title: some View {
        SessionTitle(session: session) { openPanel(.connection) }
            .titlePanel(.connection, in: $titlePanels, isSheet: showsPanelsAsSheets, taps: titlePanelTaps, onSwitch: openPanel, onClose: panelClosed) { panel(.connection) }
    }

    @ToolbarContentBuilder
    private var titleBar: some ToolbarContent {
        let hasButtons = !session.controls.isTitleInColumn
        if session.offersDisplays, hasButtons {
            ToolbarItem(placement: .topBarLeading) {
                DisplaysTitleButton(session: session) { openPanel(.displays) }
                    .titlePanel(.displays, in: $titlePanels, isSheet: showsPanelsAsSheets, taps: titlePanelTaps, onSwitch: openPanel, onClose: panelClosed) { panel(.displays) }
            }
        }
        if hasButtons {
            ToolbarItem(placement: .principal) { title }
        }
        if hasButtons {
            ToolbarItem(placement: .topBarTrailing) {
                FilesTitleButton(session: session) { openPanel(.files) }
                    .titlePanel(.files, in: $titlePanels, isSheet: showsPanelsAsSheets, taps: titlePanelTaps, onSwitch: openPanel, onClose: panelClosed) { panel(.files) }
            }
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

    private var titleActions: Set<SessionTitleAction> { session.titleActions(isCompactHeight: verticalSizeClass == .compact) }

    private func openPanel(_ action: SessionTitleAction) {
        // The press can come after its control has gone, or a sheet has been asked for.
        guard titleActions.contains(action), !hasSheet else { return }
        // A press or drag under way ends. A locked modifier stays as it is.
        session.cancelGestures()
        titlePanels.open(action)
        titlePanelTaps.open(action)
        // Before the next key, which can come before the next update. Checked again then: the panel can have gone by that time.
        updateKeyGate()
        DispatchQueue.main.async { updateKeyGate() }
    }

    /// A question, a tool or Files, on screen or waiting for the title's panel to go.
    private var hasSheet: Bool {
        session.prompts.pending != nil || session.windowSetup != nil || session.uiState.isFilesPresented || session.uiState.presentedTool != nil
    }

    /// A sheet that is asked for while a panel is on screen would never come.
    private func afterPanels<Item>(_ item: Binding<Item?>) -> Binding<Item?> {
        Binding(get: { titlePanels.isPresented ? nil : item.wrappedValue }, set: { item.wrappedValue = $0 })
    }

    private var keepsKeysHere: Bool { titlePanels.isPresented || hasSheet || sender.isPresenting }

    private func updateKeyGate() {
        session.setLocalPanelOpen(keepsKeysHere) { titlePanels.dismiss() }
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
            // More has both too.
            if session.computer.isDemo, !session.controls.isTitleInColumn {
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
            Section(session.title) {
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
