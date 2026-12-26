// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later
// Modified 2026-12-13. Keep the fitted desktop and connection notices clear of the toolbar.

import RemoteDesktopCore
import RemoteDesktopInteraction
import SwiftUI
import MiniBookKit

/// The remote display: the Metal surface, the view that captures input over it, and status.
///
/// The display is content, so it runs edge to edge under the bars. The safe area is not used for
/// layout here; it is handed to the viewport model, which letterboxes a fitted desktop inside it so
/// that the remote menu bar and Dock never sit under a bar.
struct RemoteDisplayStage: View {
    let session: SessionModel
    @Environment(\.displayScale) private var displayScale
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.launchOptions) private var launchOptions
    @Environment(\.foldContext) private var fold
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var hasPlacedControls = false

    private struct Metrics: Equatable {
        var size: CGSize
        var insets: ViewInsets
        var scale: CGFloat
    }

    /// Folded like a laptop the stage has the pane above the fold and nothing under it: below are
    /// the fold and the other pane, where a system keyboard comes up with its edge against this
    /// pane's. Running under that keyboard, or counting it as this view's own margin, would size the
    /// stage, and with it the remote display, for both panes (iOS 27.1, iPhone Duo).
    private var isDocked: Bool { fold.pose == .docked }
    private var ignoredRegions: SafeAreaRegions { isDocked ? .container : .all }
    private var ignoredEdges: Edge.Set { isDocked ? [.top, .horizontal] : .all }

    private func stageInsets(_ proxy: GeometryProxy) -> EdgeInsets {
        var insets = proxy.safeAreaInsets
        if isDocked { insets.bottom = 0 }
        return insets
    }

    /// With a hardware keyboard iOS can report a zero-height keyboard while the row of Mac keys
    /// still covers the bottom of the screen. Leave room for it even before the first frame report.
    private func bottomObstruction(safe: ViewInsets) -> Double {
        let ui = session.uiState
        guard ui.isKeyboardRequested else { return ui.bottomObstruction }
        return max(ui.bottomObstruction, safe.bottom + KeyboardAccessoryView.height)
    }

    /// The column beyond the desktop, or the trackpad beside it, where the toolbar can be. `nil` if there is
    /// none now.
    private func column(in size: CGSize, insets: EdgeInsets) -> CGRect? {
        guard !isDocked, session.hasFreeColumn else { return nil }
        return fold.freeColumn(in: size, inset: insets.trailing, isTrailing: layoutDirection == .leftToRight, bottom: session.uiState.bottomObstruction)
    }

    /// How much of that column the desktop has: all but what the camera covers, while nothing else is there,
    /// such as when the system keyboard's row has taken the toolbar's place. Only a screen with a column at one
    /// side has it. A phone's margins are the same at both, and keep the picture in the middle.
    private func openColumn(in size: CGSize, insets: EdgeInsets, strip: ControlStripLayout) -> CGFloat {
        let ui = session.uiState
        guard !isDocked, session.hasFreeColumn, insets.trailing > insets.leading, ui.inputInsets.left == 0, ui.inputInsets.right == 0,
              !strip.isInColumn || ui.usesKeyboardToolbar || ui.isPasswordEntryPresented else { return 0 }
        return insets.trailing - fold.coveredWidth(in: size, inset: insets.trailing, isTrailing: layoutDirection == .leftToRight,
                                                   from: 0, to: size.height - ui.bottomObstruction)
    }

    private func controlStrip(in size: CGSize, safe: ViewInsets, column: CGRect?) -> ControlStripLayout {
        let ui = session.uiState
        // When the pad occupies one pane, the bounds already keep the strip on the other.
        let spansBook = fold.pose == .book && ui.inputInsets.left == 0 && ui.inputInsets.right == 0
        return ControlStripLayout(
            bounds: ControlStripLayout.bounds(in: size, safe: safe, bottom: bottomObstruction(safe: safe), isWindowed: ui.isWindowed),
            position: ui.controlStripPosition ?? ControlStripPosition(edge: .bottom), collapsed: ui.areControlsCollapsed,
            contents: session.toolbarContents(textSize: dynamicTypeSize),
            rowStart: spansBook ? fold.division.map { $0.maxX + 8 } : nil, rowMargin: 4,
            column: column, usesColumn: ui.isToolbarBesideTrackpad
        )
    }

    /// Only the fitted picture makes room for controls. Moving the strip must never resize the
    /// remote computer's display or change the stage coordinates during a drag.
    private func fittedInsets(size: CGSize, safe: ViewInsets, strip: ControlStripLayout, openColumn: CGFloat) -> ViewInsets {
        let ui = session.uiState
        var fit = safe
        // The side safe areas still protect the camera when the system bars disappear.
        if ui.showsFullScreen, !ui.isWindowed { fit.bottom = 0 }
        if layoutDirection == .leftToRight { fit.right -= openColumn } else { fit.left -= openColumn }
        if ui.isPasswordEntryPresented {
            fit.bottom = PasswordEntryBar.bottomPadding(ui, inset: safe.bottom) + 50
            return fit
        }
        guard !isDocked else { return fit }
        fit.bottom = max(fit.bottom, bottomObstruction(safe: safe))
        if ui.usesKeyboardToolbar || strip.isInColumn { return fit }
        switch strip.edge {
        case .left: fit.left = max(fit.left, strip.frame.maxX + 6)
        case .right: fit.right = max(fit.right, size.width - strip.frame.minX + 6)
        case .top: fit.top = strip.frame.maxY + 6
        case .bottom: fit.bottom = size.height - strip.frame.minY + 6
        }
        return fit
    }

    var body: some View {
        VerticalBarEdgeReader { edge in
            stage(barEdge: edge)
        }
    }

    private func stage(barEdge: HorizontalEdge?) -> some View {
        GeometryReader { proxy in
            let insets = stageInsets(proxy)
            let size = CGSize(
                width: proxy.size.width + insets.leading + insets.trailing,
                height: proxy.size.height + insets.top + insets.bottom
            )
            let input = session.uiState.inputInsets
            let sideDeck = session.shownDeckSurface == nil ? 0 : max(0, max(input.left, input.right) - insets.trailing)
            let safe = ViewInsets(insets, layoutDirection: layoutDirection)
                .union(ViewInsets(left: input.left, right: input.right))
            let column = column(in: size, insets: insets)
            let strip = controlStrip(in: size, safe: safe, column: column)
            let openColumn = openColumn(in: size, insets: insets, strip: strip)
            let metrics = Metrics(
                size: size, insets: fittedInsets(size: size, safe: safe, strip: strip, openColumn: openColumn), scale: displayScale
            )
            ZStack {
                ScreenHDRReader { session.windowScreenChanged(showsHDR: $0 || launchOptions.isHDRScreenOverride, screen: $1) }
                // Behind the picture: the system takes the window's content from here.
                PictureInPictureSource(session: session, startsAutomatically: session.startsPictureInPictureAutomatically)
                if session.externalDisplayMode == .externalOnly {
                    ExternalOnlyTrackpad(session: session)
                } else {
                    DisplaySurface(renderer: session.renderer)
                }
                InputCapture(
                    session: session,
                    surface: .stage,
                    takesKeyboard: session.phase == .connected && session.prompts.pending == nil
                        && !session.uiState.isPasswordEntryPresented && session.uiState.presentedTool == nil,
                    showsKeyboard: session.uiState.isKeyboardRequested,
                    accessibilityLabel: String(localized: "Remote Display, \(session.selectedDisplay?.name ?? session.title)"),
                    accessibilityHint: session.computer.isDemo
                        ? String(localized: "Try clicking, scrolling with two fingers, pressing Command-C and typing a few words. Choose Disconnect in More to leave the demo.")
                        : "",
                    reportsDiagnostics: launchOptions.reportsDiagnostics
                )
                if launchOptions.reportsDiagnostics {
                    // File drags start at a point on the desktop, which can be off-centre in the stage.
                    let picture = CGRect(session.uiState.viewport.contentFrame)
                    Color.clear
                        .frame(width: picture.width, height: picture.height)
                        .accessibilityElement()
                        .accessibilityIdentifier("remote-picture")
                        .accessibilityHidden(false)
                        .allowsHitTesting(false)
                        .position(x: picture.midX, y: picture.midY)
                        .environment(\.layoutDirection, .leftToRight)
                }
                // In the picture's coordinates, so the remote pointer can reach it.
                RemoteDragWell(session: session, surface: .device)
            }
            .ignoresSafeArea(ignoredRegions, edges: ignoredEdges)
            // Out of full screen the picture keeps running under the bars, as in full screen; a
            // frosted edge keeps the title and the bar's buttons legible over it.
            .overlay {
                if !session.uiState.showsFullScreen {
                    BarEdgeEffect(insets: insets, verticalBarEdge: barEdge)
                        .ignoresSafeArea(ignoredRegions, edges: ignoredEdges)
                        .transition(.opacity)
                }
            }
            // Laid out against the whole screen, so the strip can sit just above whatever is at the
            // bottom: the keyboard, the deck, or nothing.
            .overlay(alignment: .bottom) {
                Group {
                    if session.uiState.isPasswordEntryPresented {
                        PasswordEntryBar(
                            session: session,
                            bottomInset: insets.bottom,
                            leadingInset: insets.leading,
                            trailingInset: insets.trailing,
                            barEdge: barEdge
                        )
                    } else if !isDocked, hasPlacedControls || session.shownDeckSurface == nil || input != .zero {
                        // When the session opens with a trackpad, wait for its first measurement.
                        // Otherwise the toolbar starts behind it and slides through its hit area.
                        ControlStrip(session: session, placement: strip)
                            .background(alignment: .trailing) {
                                if strip.isInColumn, !session.uiState.usesKeyboardToolbar {
                                    // One panel with the trackpad, or like the letterbox. Touches between the
                                    // buttons are not the desktop's.
                                    (sideDeck > 0 ? Color(uiColor: .secondarySystemBackground) : .black)
                                        .frame(width: insets.trailing - (sideDeck > 0 ? FoldContext.toolbarMargin(inset: insets.trailing) : 0))
                                        .contentShape(.rect)
                                        .onTapGesture {}
                                        .accessibilityHidden(true)
                                }
                            }
                            .onAppear { hasPlacedControls = true }
                    }
                }
                // A row with an intrinsic height otherwise stops at the safe-area edge, even
                // with ignoresSafeArea, effectively adding the home indicator's inset twice.
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .ignoresSafeArea(ignoredRegions, edges: ignoredEdges)
            }
            // A terminal's text starts at the top, and is what the user has to read meanwhile.
            .overlay(alignment: .bottom) {
                Group {
                    if let startup = session.sshStartup, !session.uiState.isPasswordEntryPresented {
                        SSHStartupBar(session: session, startup: startup)
                            .padding(.leading, metrics.insets.left + 16)
                            .padding(.trailing, max(metrics.insets.right, sideDeck) + 16)
                            .padding(.bottom, metrics.insets.bottom + 8)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .ignoresSafeArea(ignoredRegions, edges: ignoredEdges)
                .animation(.snappy, value: session.sshStartup)
            }
            .overlay {
                StageStatus(session: session)
                    .padding(.trailing, sideDeck)
            }
            .overlay(alignment: .top) {
                // The drop well has the top of the picture while files are dragged there.
                if session.fileDrags.remoteDrag == nil {
                    let ui = session.uiState
                    let edge = isDocked || ui.isPasswordEntryPresented || ui.usesKeyboardToolbar || strip.isInColumn ? nil : strip.edge
                    let top = edge == .top ? strip.frame.maxY - safe.top + 8 : 8
                    let unlockOffer = session.unlockOffer
                    VStack(spacing: 8) {
                        // Above any notice: it is what the person is doing now.
                        if let dictation = session.dictation {
                            DictationBar(session: session, state: dictation)
                        }
                        if let banner = session.banner {
                            SessionBannerView(banner: banner) { session.dismissBanner() }
                        }
                        if let unlockOffer {
                            UnlockControl(session: session, offer: unlockOffer)
                                .transition(.move(edge: .top).combined(with: .opacity))
                        } else if session.isWaitingToTypePassword {
                            PasswordWait(isMac: !session.callsCommandSuper).transition(.opacity)
                        }
                    }
                    .padding(.horizontal, edge == .left || edge == .right ? 60 : 16)
                    .padding(.trailing, sideDeck)
                    .padding(.top, max(top, ui.isWindowed ? 44 : 8))
                    .environment(\.colorScheme, .dark)
                    .animation(.snappy, value: unlockOffer)
                    .animation(.snappy, value: session.isWaitingToTypePassword)
                    .onChange(of: session.loginPasswordsTyped) {
                        AccessibilityNotification.Announcement(String(localized: "Password typed. Press Return to send it.")).post()
                    }
                }
            }
            .onChange(of: openColumn, initial: true) { _, new in session.setOpenColumn(new) }
            .onChange(of: metrics, initial: true) { _, new in
                session.stageLayoutChanged(size: new.size, safeArea: new.insets, deviceScale: new.scale)
            }
        }
        // The keyboard must not resize the stage; the viewport model slides the desktop instead.
        .ignoresSafeArea(isDocked ? [] : .keyboard)
        .background { Color.black.ignoresSafeArea() }
    }
}

/// The edge effect behind the bars where the remote display runs under them.
///
/// The remote display is not a scroll view, so the system's scroll edge effect is drawn here: a
/// material solid along the screen's edge, where the title and clock are, fading toward the picture.
/// Not a bar background (no line or fill of its own); takes no touches.
private struct BarEdgeEffect: View {
    let insets: EdgeInsets
    /// The side the bars stand along as a column (closed iPhone Duo), or nil where they run across the top.
    let verticalBarEdge: HorizontalEdge?

    var body: some View {
        ZStack {
            band(edge: .top, length: insets.top)
            if let verticalBarEdge {
                band(
                    edge: verticalBarEdge == .leading ? .leading : .trailing,
                    length: verticalBarEdge == .leading ? insets.leading : insets.trailing
                )
            }
        }
        .environment(\.colorScheme, .dark)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func band(edge: Edge, length: CGFloat) -> some View {
        if length > 0 {
            // A little past the bar, so the fade ends below the bar's own items rather than at them.
            let extent = length + 16
            let alignment: Alignment = switch edge {
            case .top: .top
            case .bottom: .bottom
            case .leading: .leading
            case .trailing: .trailing
            }
            let (start, end): (UnitPoint, UnitPoint) = switch edge {
            case .top: (.top, .bottom)
            case .bottom: (.bottom, .top)
            case .leading: (.leading, .trailing)
            case .trailing: (.trailing, .leading)
            }
            // The material blurs; the black over it keeps the band from showing as grey over the
            // black surround, where the bars would otherwise sit on a slab of their own.
            Rectangle()
                .fill(.regularMaterial)
                .overlay { Color.black.opacity(0.45) }
                .mask {
                    LinearGradient(
                        stops: [
                            .init(color: .black, location: 0),
                            .init(color: .black, location: 0.55),
                            .init(color: .clear, location: 1),
                        ],
                        startPoint: start,
                        endPoint: end
                    )
                }
                .frame(
                    width: edge == .top || edge == .bottom ? nil : extent,
                    height: edge == .top || edge == .bottom ? extent : nil
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
        }
    }
}

/// The device's screen while the picture is on the monitor: a trackpad surface that says so.
private struct ExternalOnlyTrackpad: View {
    let session: SessionModel
    @ScaledMetric(relativeTo: .largeTitle) private var symbolSize: CGFloat = 44

    var body: some View {
        ZStack {
            // Black like the letterbox around a remote display, so the bars look the same over it.
            Color.black
            VStack(spacing: 10) {
                Image(systemName: "display")
                    .font(.system(size: symbolSize, weight: .light))
                    .accessibilityHidden(true)
                Text("Showing on External Display")
                    .font(.headline)
                Text("Use this screen as a trackpad.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(.white)
            .padding()
            .environment(\.colorScheme, .dark)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("external-only-trackpad")
    }
}

/// Reports the pane a remote display would get here, and whether its screen can show HDR, before
/// there is one. A session asks for its displays while it connects: a "fit to this device" one
/// needs the shape to ask for, and High Performance whether to ask for HDR.
struct StagePaneProbe: ViewModifier {
    let session: SessionModel
    @Environment(\.displayScale) private var displayScale
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.launchOptions) private var launchOptions

    func body(content: Content) -> some View {
        content.background {
            ScreenHDRReader { session.windowScreenChanged(showsHDR: $0 || launchOptions.isHDRScreenOverride, screen: $1) }
            GeometryReader { proxy in
                let insets = proxy.safeAreaInsets
                let size = CGSize(
                    width: proxy.size.width + insets.leading + insets.trailing,
                    height: proxy.size.height + insets.top + insets.bottom
                )
                Color.clear
                    .onChange(of: size, initial: true) { _, new in
                        session.stageLayoutChanged(size: new, safeArea: ViewInsets(insets, layoutDirection: layoutDirection), deviceScale: displayScale)
                    }
            }
            .ignoresSafeArea(.keyboard)
        }
    }
}

/// What is said over the remote display when it is not simply live.
private struct StageStatus: View {
    let session: SessionModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        switch session.phase {
        case .reconnecting where session.isResuming, .connected where session.isResuming:
            // Coming back after time away: the last picture stays clear until the new one arrives.
            ProgressView()
                .controlSize(.regular)
                .tint(.white)
                .padding(14)
                .background(.black.opacity(0.5), in: .circle)
                .allowsHitTesting(false)
                .accessibilityLabel("Resuming")
                .accessibilityIdentifier("session-resuming")
        case .connected where !session.hasFirstFrame:
            ProgressView()
                .controlSize(.large)
                .tint(.white)
                .accessibilityLabel("Waiting for the first picture")
        case .connected where session.isDisplayReconfiguring:
            // A resize is in flight. The last frame stays up, slightly dimmed, until the new size
            // arrives; blanking would make every rotation flash.
            ZStack {
                Color.black.opacity(0.25).ignoresSafeArea()
                ProgressView()
                    .controlSize(.regular)
                    .tint(.white)
                    .padding(14)
                    .background(.black.opacity(0.5), in: .circle)
            }
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityLabel("Resizing the display")
        case .connected where session.isRemoteScreenAsleep:
            Button { session.wakeRemoteScreen() } label: {
                Label("Screen asleep. Tap to wake.", systemImage: "moon.zzz.fill")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.glass)
            .environment(\.colorScheme, .dark)
            .accessibilityIdentifier("wake-screen")
            .padding()
            // Clear of the keyboard, and of the words in the middle when the picture is elsewhere.
            .padding(.bottom, session.uiState.bottomObstruction)
            .frame(maxHeight: .infinity, alignment: session.externalDisplayMode == .externalOnly ? .top : .center)
        case .reconnecting:
            dimmed {
                ProgressView().controlSize(.large)
                Text("Reconnecting…").font(.headline).accessibilityAddTraits(.isHeader)
                Text("The connection to “\(session.title)” was interrupted.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Disconnect") { session.disconnect() }
                    .buttonStyle(.bordered)
            }
        case .ended(let reason):
            dimmed {
                Text(reason.title).font(.headline).multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
                if !reason.message.isEmpty {
                    Text(reason.message)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                ActionButtons {
                    Button("Reconnect") { session.reconnect() }
                        .buttonStyle(.borderedProminent).tint(.prominentFill)
                    Button("Close") { session.disconnect() }
                        .buttonStyle(.bordered)
                }
            }
        default:
            EmptyView()
        }
    }

    /// A card over the last frame, which stays visible but dimmed behind it. At the largest text
    /// sizes the card is wider, and scrolls if its buttons would not fit on the screen otherwise.
    private func dimmed(@ViewBuilder content: () -> some View) -> some View {
        let card = VStack(spacing: 12) {
            content()
        }
        .padding(24)
        .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? 520 : 340)
        return ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            ScrollIfNeeded { card }
                .background(.regularMaterial, in: .rect(cornerRadius: 24))
                .clipShape(.rect(cornerRadius: 24))
                .padding()
                .accessibilityElement(children: .contain)
        }
    }
}

/// A notice that floats over the session without stopping it.
struct SessionBannerView: View {
    let banner: SessionBanner
    var onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: banner.kind == .fallback ? "exclamationmark.triangle.fill" : "info.circle.fill")
                .foregroundStyle(banner.kind == .fallback ? .yellow : .blue)
                .font(.title3)
                .accessibilityHidden(true)
            // Over glass and whatever picture is behind it, so nothing here is dimmed.
            VStack(alignment: .leading, spacing: 2) {
                Text(banner.title).font(.subheadline.weight(.semibold))
                if !banner.message.isEmpty {
                    Text(banner.message).font(.footnote)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            Button("Dismiss", systemImage: "xmark", action: onDismiss)
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .foregroundStyle(.primary)
                .frame(minWidth: 28, minHeight: 28)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: 520)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("session-banner")
        // A notice goes away by itself after a few seconds, so it is said aloud when it comes.
        .onChange(of: banner.id, initial: true) {
            var text = AttributedString([banner.title, banner.message].filter { !$0.isEmpty }.joined(separator: ". "))
            text.accessibilitySpeechAnnouncementPriority = .high
            AccessibilityNotification.Announcement(text).post()
        }
    }
}
