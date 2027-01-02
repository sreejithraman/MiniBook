// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later
// Modified 2026-12-13. Keep the fitted desktop and connection notices clear of the toolbar.

import RemoteDesktopCore
import RemoteDesktopInteraction
import SwiftUI
import MiniBookKit

/// The remote display: the Metal surface, the view that captures input over it, and status.
///
/// The display runs edge to edge. The viewport fits the desktop inside the safe area and
/// the expanded toolbar. A collapsed handle floats over the desktop.
struct RemoteDisplayStage: View {
    let session: SessionModel
    let titleTop: CGFloat?
    @Environment(\.displayScale) private var displayScale
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.launchOptions) private var launchOptions
    @Environment(\.foldContext) private var fold
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilitySwitchControlEnabled) private var switchControl
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var savesPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var returnFrame: CGRect?

    /// A notice or offer slides in from its edge, or with Reduce Motion fades in where it stays.
    private func arrival(from edge: Edge) -> AnyTransition {
        reduceMotion ? .opacity.animation(.easeOut(duration: 0.2)) : .move(edge: edge).combined(with: .opacity)
    }
    /// What is already there moves over for it at once with Reduce Motion.
    private var arrivalAnimation: Animation? { reduceMotion ? nil : .snappy }

    /// Folded like a laptop the stage has the pane above the fold and nothing under it: below are
    /// the fold and the other pane, where a system keyboard comes up with its edge against this
    /// pane's. Running under that keyboard, or counting it as this view's own margin, would size the
    /// stage, and with it the remote display, for both panes (iOS 27.1, iPhone Duo).
    private var isDocked: Bool { fold.pose == .docked }
    private var ignoredRegions: SafeAreaRegions { isDocked ? .container : .all }
    private var ignoredEdges: Edge.Set { isDocked ? [.top, .horizontal] : .all }

    /// What the picture keeps clear of locally, including temporary controls.
    private func pictureInsets(size: CGSize, safe: ViewInsets, layout: SessionLayout) -> ViewInsets {
        let ui = session.uiState
        guard !isDocked else { return safe }
        guard ui.isPasswordEntryPresented else { return layout.insets(in: size) }
        var insets = safe
        insets.bottom = PasswordEntryBar.bottomPadding(ui, inset: safe.bottom) + 50
        return insets
    }

    /// What is said at the top of the picture, and what the person can do about a locked screen.
    @ViewBuilder
    private func notices(_ banner: SessionBanner?) -> some View {
        let unlockOffer = session.unlockOffer
        let button = session.passwordReturn
        VStack(spacing: 8) {
            if session.fileDrags.remoteDrag == nil {
                // Above any notice: it is what the person is doing now.
                if let dictation = session.dictation {
                    DictationBar(session: session, state: dictation).layoutPriority(1)
                }
                if let banner {
                    SessionBannerView(banner: banner, onHold: { session.setBannerHeld($0, for: banner.id) }) { session.dismissBanner() }
                        .transition(arrival(from: .top))
                }
                if let unlockOffer {
                    UnlockControl(session: session, offer: unlockOffer).layoutPriority(1)
                        .transition(arrival(from: .top))
                } else if session.isWaitingToTypePassword {
                    PasswordWait(isMac: !session.callsCommandSuper).layoutPriority(1).transition(.opacity)
                } else if let button {
                    PasswordReturnButton(session: session, button: button).layoutPriority(1).transition(.opacity)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("display-stage")) } action: {
                            if session.passwordReturn == button { returnFrame = $0 }
                        }
                } else if let check = session.ownerCheckOffer {
                    OwnerCheckOffer(session: session, check: check).layoutPriority(1)
                        .transition(arrival(from: .top))
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .animation(arrivalAnimation, value: unlockOffer)
        .animation(arrivalAnimation, value: session.isWaitingToTypePassword)
        .animation(arrivalAnimation, value: button)
        .animation(arrivalAnimation, value: session.ownerCheckOffer)
    }

    /// From the safe area to the desktop, in reading order.
    private func clearance(of picture: ViewInsets, safe: ViewInsets, layout: SessionLayout, spareHeight: CGFloat) -> EdgeInsets {
        let pill = isDocked || session.uiState.isPasswordEntryPresented || !layout.isCollapsed || layout.isInColumn ? 0 : SessionLayout.thickness
        let left = max(0, picture.left - safe.left) + (layout.edge == .left ? pill : 0), right = max(0, picture.right - safe.right) + (layout.edge == .right ? pill : 0)
        let isLeftToRight = layoutDirection == .leftToRight
        return EdgeInsets(top: max(0, picture.top - safe.top) + (layout.edge == .top ? pill : 0), leading: isLeftToRight ? left : right,
                          bottom: max(0, picture.bottom + spareHeight - safe.bottom) + (layout.edge == .bottom ? pill : 0), trailing: isLeftToRight ? right : left)
    }

    var body: some View {
        VerticalBarEdgeReader { edge in
            stage(barEdge: edge)
        }
    }

    private func stage(barEdge: HorizontalEdge?) -> some View {
        GeometryReader { proxy in
            let stage = StageMeasurement(proxy, session: session, direction: layoutDirection, fold: fold, hasColumnTitle: barEdge != nil, titleTop: titleTop)
            let size = stage.size, insets = stage.insets, safe = stage.safe, layout = stage.layout
            let picture = pictureInsets(size: size, safe: safe, layout: layout)
            // Words and buttons keep to the desktop's part of the screen, clear of the fold, the panel and the pill.
            let clearance = clearance(of: picture, safe: safe, layout: layout, spareHeight: stage.spareHeight)
            ZStack {
                ScreenHDRReader { session.windowScreenChanged(showsHDR: $0 || launchOptions.isHDRScreenOverride, screen: $1, maximumFPS: $2) }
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
                    takesKeyboard: session.phase == .connected && !session.isShowingEarlierPicture && session.prompts.pending == nil
                        && !session.uiState.isPasswordEntryPresented && !session.uiState.asksBeforeLoginPassword && session.uiState.presentedTool == nil
                        && !session.uiState.isFilesPresented,
                    showsKeyboard: session.uiState.isKeyboardRequested,
                    accessibilityLabel: String(localized: "Remote Display, \(session.selectedDisplay?.name ?? session.title)"),
                    accessibilityHint: session.computer.isDemo
                        ? String(localized: "Try clicking, scrolling with two fingers, pressing Command-C and typing a few words, in any order. Choose Done, or End Demo in More, to leave.")
                        : "",
                    reportsDiagnostics: launchOptions.reportsDiagnostics
                )
                if launchOptions.reportsDiagnostics {
                    // File drags start at a point on the desktop, which can be off-centre in the stage.
                    let picture = CGRect(session.uiState.viewport.contentFrame)
                    Color.clear
                        .frame(width: picture.width, height: picture.height)
                        .accessibilityElement()
                        .accessibilityLabel("Desktop")
                        .accessibilityIdentifier("remote-picture")
                        .accessibilityHidden(session.uiState.asksBeforeLoginPassword)
                        .allowsHitTesting(false)
                        .position(x: picture.midX, y: picture.midY)
                        .environment(\.layoutDirection, .leftToRight)
                }
                // In the picture's coordinates, so the remote pointer can reach it.
                RemoteDragWell(session: session, surface: .device, controlInsets: picture)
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
            // Laid out against the whole screen, to sit just above the keyboard.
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
                    } else if !isDocked, session.uiState.isKeyboardRequested, layout.showsAppRow, let panel = layout.panel {
                        KeyboardAppRow(session: session, margins: .init(of: panel, on: stage.screen)).position(x: panel.midX, y: panel.minY + KeyboardAppRow.height / 2)
                            .environment(\.layoutDirection, .leftToRight)
                            .transition(.opacity)
                    }
                }
                // A row with an intrinsic height otherwise stops at the safe-area edge, even
                // with ignoresSafeArea, effectively adding the home indicator's inset twice.
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .ignoresSafeArea(ignoredRegions, edges: ignoredEdges)
            }
            .overlay {
                StageStatus(session: session, clearance: clearance)
            }
            .overlay {
                let ui = session.uiState
                let startup = ui.isPasswordEntryPresented ? nil : session.sshStartup
                // The drop well has the top of the picture while files are dragged there.
                let banner = session.fileDrags.remoteDrag == nil ? session.banner : nil
                let top = max(clearance.top, ui.isWindowed ? 36 : 0) + 8, bottom = clearance.bottom + 8
                // They share the room between the title and the controls, and scroll in what each gets of it.
                // Where that is low and wide, such as on a phone on its side, they stand side by side.
                let isBeside = startup != nil && banner != nil
                    && proxy.size.height - top - bottom < 300 && proxy.size.width - clearance.leading - clearance.trailing >= 592
                let layout = isBeside
                    ? AnyLayout(HStackLayout(alignment: .bottom, spacing: 8)) : AnyLayout(VStackLayout(spacing: 8))
                layout {
                    notices(banner).frame(maxHeight: isBeside ? .infinity : nil, alignment: .top)
                    if !isBeside { Spacer(minLength: 0).layoutPriority(-1) }
                    // A terminal's text starts at the top, and is what the user has to read meanwhile.
                    if let startup {
                        SSHStartupBar(session: session, startup: startup)
                            .transition(arrival(from: .bottom))
                    }
                }
                .padding(.leading, clearance.leading + 16)
                .padding(.trailing, clearance.trailing + 16)
                .padding(.top, top)
                .padding(.bottom, bottom)
                .frame(maxWidth: .infinity)
                .animation(arrivalAnimation, value: startup)
                .animation(arrivalAnimation, value: banner?.id)
            }
            .coordinateSpace(name: "display-stage")
            .overlay {
                if let frame = returnFrame, session.passwordReturn == nil {
                    Color.clear.contentShape(.rect).onTapGesture {}
                        .frame(width: frame.width, height: frame.height)
                        .position(x: frame.midX, y: frame.midY)
                        .accessibilityHidden(true)
                        .transition(.identity)
                        .task {
                            try? await Task.sleep(for: LastTouch.returnTime)
                            if !Task.isCancelled { returnFrame = nil }
                        }
                }
            }
            .onChange(of: size) {
                if session.passwordReturn == nil { returnFrame = nil }
            }
            .onChange(of: voiceOver || switchControl, initial: true) {
                session.setReturnAccessibility(voiceOver: voiceOver, switchControl: switchControl)
            }
            .onChange(of: session.banner?.id, initial: true) {
                guard let words = session.takeBannerAnnouncement() else { return }
                var text = AttributedString(words)
                text.accessibilitySpeechAnnouncementPriority = .high
                AccessibilityNotification.Announcement(text).post()
            }
            .onChange(of: session.passwordReturn) { _, button in
                if button != nil { AccessibilityNotification.Announcement(String(localized: "Password typed. Return button available.")).post() }
            }
            .onChange(of: session.loginPasswordsTyped) {
                if session.isReturnAwaited, session.passwordReturn == nil { AccessibilityNotification.Announcement(String(localized: "Password typed.")).post() }
            }
            .playsConnectionFeedback(of: session)
            .onChange(of: barEdge != nil, initial: true) { _, isInColumn in session.controls.isTitleInColumn = isInColumn }
            // For the glass over it. A plain surround costs nothing.
            .onChange(of: !reduceTransparency && !savesPower, initial: true) { _, isOn in session.renderer.setAmbientFill(isOn) }
            .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).receive(on: DispatchQueue.main)) { _ in
                savesPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
            .background {
                // The renderer draws the desktop where it is told to, so each step of the way is told.
                StageLayout(session: session, stage: stage, scale: displayScale, goal: picture, insets: picture)
                    .animation(reduceMotion || session.uiState.isPanelDragged ? nil : .controls(), value: picture)
                    // Turned or opened, it is another stage, and the one before has no more to say.
                    .id(size)
                    .transition(.identity)
            }
        }
        // The keyboard must not resize the stage; the viewport model slides the desktop instead.
        .ignoresSafeArea(isDocked ? [] : .keyboard)
        .background { Color.black.ignoresSafeArea() }
    }
}

/// The same space is measured while connecting and while showing the desktop.
@MainActor
private struct StageMeasurement {
    let size: CGSize
    let insets: EdgeInsets
    let safe: ViewInsets
    /// As laid out from left to right in every language.
    let screen: SessionLayout.Screen
    let layout: SessionLayout
    let spareHeight: CGFloat
    let panel: SessionModel.StagePanel
    let panes: (size: CGSize, alternatives: [CGSize])?

    init(_ proxy: GeometryProxy, session: SessionModel, direction: LayoutDirection, fold: FoldContext, hasColumnTitle: Bool, titleTop: CGFloat? = nil) {
        var margins = proxy.safeAreaInsets
        if fold.pose == .docked { margins.bottom = 0 }
        insets = margins
        let measured = ViewInsets(margins, layoutDirection: direction)
        size = CGSize(width: proxy.size.width + measured.left + measured.right, height: proxy.size.height + measured.top + measured.bottom)
        let arrangement = ScreenArrangement(of: session, size: size, safe: measured, fold: fold, isLeftToRight: direction == .leftToRight)
        safe = fold.pose == .docked ? arrangement.screen.dockedInsets : measured
        var screen = arrangement.screen
        screen.isLeftToRight = true
        self.screen = screen
        layout = arrangement.layout
        spareHeight = arrangement.spareHeight
        panel = session.stagePanel
        panes = fold.pose == .docked ? nil : arrangement.displayPanes(for: session, titleTop: titleTop, hasColumnTitle: hasColumnTitle)
    }
}

/// Has the desktop make room, and take it back, together with the toolbar and the panel.
private struct StageLayout: View, Animatable {
    let session: SessionModel
    let stage: StageMeasurement
    let scale: CGFloat
    let goal: ViewInsets
    var insets: ViewInsets

    nonisolated var animatableData: AnimatablePair<AnimatablePair<Double, Double>, AnimatablePair<Double, Double>> {
        get { .init(.init(insets.top, insets.bottom), .init(insets.left, insets.right)) }
        set { insets = ViewInsets(top: newValue.first.first, left: newValue.second.first, bottom: newValue.first.second, right: newValue.second.second) }
    }

    private struct Metrics: Equatable {
        var size: CGSize
        var insets: ViewInsets
        var displayPane: CGSize?
        var alternatePanes: [CGSize]
        var goal: ViewInsets
        var scale: CGFloat
        var panel: SessionModel.StagePanel
    }

    var body: some View {
        let metrics = Metrics(size: stage.size, insets: insets, displayPane: stage.panes?.size,
                              alternatePanes: stage.panes?.alternatives ?? [], goal: goal, scale: scale, panel: stage.panel)
        Color.clear.onChange(of: metrics, initial: true) { _, new in
            session.stageLayoutChanged(size: new.size, safeArea: new.insets, goal: new.goal, deviceScale: new.scale,
                                       displayPane: new.displayPane, alternatePanes: new.alternatePanes, panel: new.panel)
        }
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
struct StagePaneProbe: View {
    let session: SessionModel
    @Environment(\.launchOptions) private var launchOptions

    var body: some View {
        ZStack {
            ScreenHDRReader { session.windowScreenChanged(showsHDR: $0 || launchOptions.isHDRScreenOverride, screen: $1, maximumFPS: $2) }
            SessionArrangement(foldOverride: launchOptions.foldOverride) {
                VerticalBarEdgeReader { edge in ConnectingPane(session: session, hasColumnTitle: edge != nil) }
            } deck: {
                EmptyView()
            }
            .ignoresSafeArea(.keyboard)
        }
    }
}

private struct ConnectingPane: View {
    let session: SessionModel
    let hasColumnTitle: Bool
    @Environment(\.displayScale) private var displayScale
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.foldContext) private var fold

    var body: some View {
        GeometryReader { proxy in
            let stage = StageMeasurement(proxy, session: session, direction: layoutDirection, fold: fold, hasColumnTitle: hasColumnTitle)
            let largeScreen = ScreenArrangement.largeScreen(stage.size)
            // On large screens the toolbar keeps a button for each panel. Allow for them on the first request.
            Color.clear.onChange(of: largeScreen, initial: true) { _, new in session.setLargeScreen(new) }
            if !fold.isAwaitingOcclusions, session.uiState.largeScreen == largeScreen {
                StageLayout(session: session, stage: stage, scale: displayScale, goal: stage.safe, insets: stage.safe)
            }
        }
    }
}

/// What is said over the remote display when it is not simply live.
private struct StageStatus: View {
    let session: SessionModel
    /// What is kept free of words and buttons. The picture is dimmed there all the same.
    let clearance: EdgeInsets
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The computer's name, where the title bar that has it is hidden.
    private var name: String? { session.uiState.showsFullScreen ? session.title : nil }

    var body: some View {
        // The card fades away as the desktop becomes usable.
        ZStack { status }
            .animation(.easeOut(duration: 0.18), value: session.phase)
            .animation(.easeOut(duration: 0.18), value: session.isShowingEarlierPicture)
    }

    @ViewBuilder
    private var status: some View {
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
                .padding(clearance)
        case .reconnecting where session.isRecovering, .connected where session.isRecovering:
            dimmed {
                ProgressView().controlSize(.large)
                heading(String(localized: "Reconnecting…"))
                if session.phase == .connected {
                    explanation(name.map { String(localized: "Waiting for a new picture from “\($0)”.") }
                        ?? String(localized: "Waiting for the first picture"))
                } else {
                    explanation(name.map { String(localized: "The connection to “\($0)” was interrupted.") }
                        ?? String(localized: "The network connection was interrupted."))
                }
                RecoveryActions {
                    Button("Disconnect") { session.disconnect() }
                        .buttonStyle(.action(.secondary))
                }
                .padding(.top, 8)
            }
        case .connected where !session.hasFirstFrame:
            ProgressView()
                .controlSize(.large)
                .tint(.white)
                .accessibilityLabel("Waiting for the first picture")
                .padding(clearance)
                .allowsHitTesting(false)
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
                    .padding(clearance)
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
            .padding(clearance)
            .frame(maxHeight: .infinity, alignment: session.externalDisplayMode == .externalOnly ? .top : .center)
        case .ended(let reason):
            dimmed {
                heading(reason.title)
                let message = reason.message(naming: name)
                if !message.isEmpty { explanation(message) }
                RecoveryActions {
                    Button("Reconnect") { session.reconnect() }
                        .buttonStyle(.action(.primary))
                    Button("Close") { session.disconnect() }
                        .buttonStyle(.action(.secondary))
                }
                .padding(.top, 8)
            }
        default:
            EmptyView()
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .font(.headline)
            .multilineTextAlignment(.center)
            .accessibilityAddTraits(.isHeader)
    }

    private func explanation(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(Color.supportingText)
            .multilineTextAlignment(.center)
    }

    /// A card over the last frame, which stays visible but dimmed behind it. At the largest text
    /// sizes the card is wider, with narrower margins, and scrolls if its buttons would not fit on the
    /// screen otherwise.
    private func dimmed(@ViewBuilder content: () -> some View) -> some View {
        let isLarge = dynamicTypeSize.isAccessibilitySize
        let card = VStack(spacing: 8) {
            content()
        }
        .padding(.vertical, 24)
        .padding(.horizontal, isLarge ? 8 : 24)
        .frame(maxWidth: isLarge ? 520 : 340)
        return ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            ScrollIfNeeded { card }
                .background(.regularMaterial, in: .rect(cornerRadius: 24))
                .clipShape(.rect(cornerRadius: 24))
                .padding(isLarge ? 8 : 16)
                .padding(clearance)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("session-recovery")
        }
        .transition(.opacity)
    }
}

/// A notice that floats over the session without stopping it. It is said aloud by the stage, once.
/// Its words scroll where there is no room for all of them; the way to dismiss it stays in place.
struct SessionBannerView: View {
    let banner: SessionBanner
    /// The person is touching or reading it, so it should not go away by itself.
    var onHold: (Bool) -> Void = { _ in }
    var onDismiss: () -> Void
    @GestureState private var isTouched = false
    @State private var isHovered = false
    /// Also while it glides on after the finger has left.
    @State private var isScrolling = false
    @AccessibilityFocusState private var isRead: Bool
    @AccessibilityFocusState private var isDismissRead: Bool

    /// VoiceOver has gone on to something outside the notice. Its own focus states may not hear of that where
    /// the new place is UIKit's, such as the title.
    @State private var isFocusElsewhere = false

    private var isHeld: Bool { isTouched || isScrolling || isHovered || (isRead || isDismissRead) && !isFocusElsewhere }

    private func focusMoved(to element: NSObject) {
        let label = element.accessibilityLabel
        isFocusElsewhere = label?.hasPrefix(banner.title) != true && label != String(localized: "Dismiss")
        if isFocusElsewhere { isHovered = false }
    }

    private var symbol: String {
        if banner.kind == .fallback { return "exclamationmark.triangle.fill" }
        return banner.needsAttention ? "exclamationmark.circle.fill" : "info.circle.fill"
    }

    /// Over glass and whatever picture is behind it, so nothing here is dimmed.
    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(banner.title).font(.subheadline.weight(.semibold))
            if !banner.message.isEmpty {
                Text(banner.message).font(.footnote)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityFocused($isRead)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(banner.kind == .fallback || banner.needsAttention ? .yellow : .white)
                .font(.title3)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                FloatingWords(id: banner.id, isScrolling: $isScrolling) { words }
                if banner.offersSettings {
                    Button("Open Settings") {
                        onDismiss()
                        UIApplication.shared.openAppSettings()
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .underline()
                    .frame(minHeight: 44)
                    .padding(.bottom, -12)
                    .accessibilityIdentifier("banner-settings")
                }
            }
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.footnote.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.primary)
            .accessibilityLabel("Dismiss")
            .accessibilityFocused($isDismissRead)
            // The target reaches into the notice's margins; the symbol lines up with the title.
            .padding(.vertical, -12)
            .padding(.trailing, -12)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: 520)
        // Larger, it would leave nothing of the desktop.
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        // Dark enough for small white words over a bright desktop.
        .glassEffect(.regular.tint(.black.opacity(0.4)), in: .rect(cornerRadius: 16))
        .contentShape(.rect(cornerRadius: 16))
        .simultaneousGesture(DragGesture(minimumDistance: 0).updating($isTouched) { _, touched, _ in touched = true })
        .onHover { isHovered = $0 }
        .onReceive(NotificationCenter.default.publisher(for: UIAccessibility.elementFocusedNotification)) {
            if let element = $0.userInfo?[UIAccessibility.focusedElementUserInfoKey] as? NSObject { focusMoved(to: element) }
        }
        .onChange(of: isHeld) { _, held in onHold(held) }
        .onDisappear { onHold(false) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("session-banner")
    }
}

/// Words in a panel that floats over the session. Where there is no room for all of them they scroll,
/// each new text from its first line.
struct FloatingWords<ID: Hashable, Content: View>: View {
    let id: ID
    var isScrolling: Binding<Bool> = .constant(false)
    @ViewBuilder var content: Content
    @State private var hasMore = false
    @State private var position = ScrollPosition(edge: .top)

    var body: some View {
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }
                .scrollPosition($position)
                .scrollIndicatorsFlash(onAppear: true)
                .scrollIndicatorsFlash(trigger: id)
                .onScrollGeometryChange(for: Bool.self) { $0.visibleRect.maxY < $0.contentSize.height - 1 } action: { hasMore = $1 }
                // It can end between two lines, as if that were all.
                .mask {
                    VStack(spacing: 0) {
                        Color.black
                        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: hasMore ? 32 : 0)
                    }
                }
                .onScrollPhaseChange { _, phase in isScrolling.wrappedValue = phase != .idle }
                .onDisappear { isScrolling.wrappedValue = false }
        }
        .onChange(of: id) { position.scrollTo(edge: .top) }
    }
}
