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
    @Environment(\.displayScale) private var displayScale
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.launchOptions) private var launchOptions
    @Environment(\.foldContext) private var fold
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hasPlacedControls = false
    /// A password has just been typed for the person, who has yet to press Return.
    @State private var passwordAwaitingReturn: Int?

    /// A notice or offer slides in from its edge, or with Reduce Motion fades in where it stays.
    private func arrival(from edge: Edge) -> AnyTransition {
        reduceMotion ? .opacity.animation(.easeOut(duration: 0.2)) : .move(edge: edge).combined(with: .opacity)
    }
    /// What is already there moves over for it at once with Reduce Motion.
    private var arrivalAnimation: Animation? { reduceMotion ? nil : .snappy }

    private struct Metrics: Equatable {
        var size: CGSize
        var insets: ViewInsets
        var scale: CGFloat
        var toolbarInColumn: Bool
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

    /// How much of a view this wide is the fold and the pane after it, where a trackpad would be.
    private func paneClearance(width: CGFloat) -> CGFloat {
        guard fold.pose == .book, let division = fold.division else { return 0 }
        return max(0, layoutDirection == .leftToRight ? width - division.minX : division.maxX)
    }

    /// The column beyond the desktop, or the trackpad beside it, where the toolbar can be. `nil` if there is
    /// none now.
    private func column(in size: CGSize, insets: EdgeInsets) -> CGRect? {
        guard !isDocked, session.hasFreeColumn, let inset = fold.columnWidth(of: size, insets: insets) else { return nil }
        return fold.freeColumn(in: size, inset: inset, isTrailing: layoutDirection == .leftToRight, bottom: session.uiState.bottomObstruction)
    }

    /// How much of that column the desktop has: all but what the camera covers, while nothing else is there,
    /// such as when the system keyboard's row has taken the toolbar's place.
    private func openColumn(in size: CGSize, insets: EdgeInsets, strip: ControlStripLayout) -> CGFloat {
        let ui = session.uiState
        guard !isDocked, session.hasFreeColumn, let inset = fold.columnWidth(of: size, insets: insets), ui.inputInsets.left == 0, ui.inputInsets.right == 0,
              !strip.isInColumn || ui.usesKeyboardToolbar || ui.isPasswordEntryPresented else { return 0 }
        return inset - fold.coveredWidth(in: size, inset: inset, isTrailing: layoutDirection == .leftToRight, from: 0, to: size.height - ui.bottomObstruction)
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
            column: column, usesColumn: ui.isToolbarInColumn
        )
    }

    /// Only the fitted picture makes room for controls. Moving the strip must never resize the
    /// remote computer's display or change the stage coordinates during a drag.
    private func fittedInsets(size: CGSize, safe: ViewInsets, strip: ControlStripLayout, openColumn: CGFloat) -> (picture: ViewInsets, controls: ViewInsets) {
        let ui = session.uiState
        var fit = safe
        // The side safe areas still protect the camera when the system bars disappear.
        if ui.showsFullScreen, !ui.isWindowed { fit.bottom = 0 }
        if layoutDirection == .leftToRight { fit.right -= openColumn } else { fit.left -= openColumn }
        if ui.isPasswordEntryPresented {
            fit.bottom = PasswordEntryBar.bottomPadding(ui, inset: safe.bottom) + 50
            return (fit, fit)
        }
        guard !isDocked else { return (fit, fit) }
        fit.bottom = max(fit.bottom, bottomObstruction(safe: safe))
        if ui.usesKeyboardToolbar { return (fit, fit) }
        return strip.fittedInsets(in: size, preserving: fit)
    }

    /// What is said at the top of the picture, and what the person can do about a locked screen.
    @ViewBuilder
    private func notices(_ banner: SessionBanner?) -> some View {
        let unlockOffer = session.unlockOffer
        let awaitsReturn = passwordAwaitingReturn != nil && session.isReturnAwaited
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
                } else if awaitsReturn {
                    PasswordTyped().layoutPriority(1).transition(.opacity)
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .animation(arrivalAnimation, value: unlockOffer)
        .animation(arrivalAnimation, value: session.isWaitingToTypePassword)
        .animation(arrivalAnimation, value: awaitsReturn)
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
            // Folded like a book, words and buttons keep to the desktop's pane, clear of the fold.
            let sideClearance = max(sideDeck, paneClearance(width: proxy.size.width))
            let safe = ViewInsets(insets, layoutDirection: layoutDirection)
                .union(ViewInsets(left: input.left, right: input.right))
            let column = column(in: size, insets: insets)
            let strip = controlStrip(in: size, safe: safe, column: column)
            let openColumn = openColumn(in: size, insets: insets, strip: strip)
            let (pictureInsets, controls) = fittedInsets(size: size, safe: safe, strip: strip, openColumn: openColumn)
            let metrics = Metrics(
                size: size, insets: pictureInsets,
                scale: displayScale, toolbarInColumn: strip.isInColumn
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
                    takesKeyboard: session.phase == .connected && !session.isShowingEarlierPicture && session.prompts.pending == nil
                        && !session.uiState.isPasswordEntryPresented && session.uiState.presentedTool == nil
                        && !session.uiState.isFilesPresented,
                    showsKeyboard: session.uiState.isKeyboardRequested,
                    showsTrackpad: session.uiState.isTrackpadInKeyboard,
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
                        .accessibilityHidden(false)
                        .allowsHitTesting(false)
                        .position(x: picture.midX, y: picture.midY)
                        .environment(\.layoutDirection, .leftToRight)
                }
                // In the picture's coordinates, so the remote pointer can reach it.
                RemoteDragWell(session: session, surface: .device, controlInsets: controls)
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
            .overlay {
                StageStatus(session: session, trailingClearance: sideClearance - sideDeck)
                    .padding(.trailing, sideDeck)
            }
            .overlay {
                let ui = session.uiState
                let edge = isDocked || ui.isPasswordEntryPresented || ui.usesKeyboardToolbar || strip.isInColumn ? nil : strip.edge
                // Room for a toolbar at a side. Past the fold it takes none from the desktop's pane.
                let isLeftToRight = layoutDirection == .leftToRight
                let leading: CGFloat = edge == (isLeftToRight ? .left : .right) ? 60 : 16
                let trailing = sideClearance + (edge == (isLeftToRight ? .right : .left) && sideClearance == sideDeck ? 60 : 16)
                let top = max(edge == .top ? strip.frame.maxY - safe.top + 8 : 8, ui.isWindowed ? 44 : 8)
                let bottom = max(0, controls.bottom - insets.bottom) + 8
                let startup = ui.isPasswordEntryPresented ? nil : session.sshStartup
                // The drop well has the top of the picture while files are dragged there.
                let banner = session.fileDrags.remoteDrag == nil ? session.banner : nil
                // They share the room between the title and the controls, and scroll in what each gets of it.
                // Where that is low and wide, such as on a phone on its side, they stand side by side.
                let isBeside = startup != nil && banner != nil
                    && proxy.size.height - top - bottom < 300 && proxy.size.width - leading - trailing >= 560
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
                .padding(.leading, leading)
                .padding(.trailing, trailing)
                .padding(.top, top)
                .padding(.bottom, bottom)
                .frame(maxWidth: .infinity)
                .animation(arrivalAnimation, value: startup)
                .animation(arrivalAnimation, value: banner?.id)
            }
            .onChange(of: session.banner?.id, initial: true) {
                guard let words = session.takeBannerAnnouncement() else { return }
                var text = AttributedString(words)
                text.accessibilitySpeechAnnouncementPriority = .high
                AccessibilityNotification.Announcement(text).post()
            }
            .onChange(of: session.loginPasswordsTyped) { _, count in
                guard session.isReturnAwaited else { return }
                AccessibilityNotification.Announcement(String(localized: "Password typed. Press Return to send it.")).post()
                passwordAwaitingReturn = count
            }
            .task(id: passwordAwaitingReturn) {
                guard passwordAwaitingReturn != nil else { return }
                try? await Task.sleep(for: .seconds(6))
                if !Task.isCancelled { passwordAwaitingReturn = nil }
            }
            .playsConnectionFeedback(of: session)
            .onChange(of: openColumn, initial: true) { _, new in session.setOpenColumn(new) }
            .onChange(of: metrics, initial: true) { _, new in
                session.stageLayoutChanged(size: new.size, safeArea: new.insets, deviceScale: new.scale, toolbarInColumn: new.toolbarInColumn)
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
    /// What is kept free of words and buttons. The picture is dimmed there all the same.
    let trailingClearance: CGFloat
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
                .padding(.trailing, trailingClearance)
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
                .padding(.trailing, trailingClearance)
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
                    .padding(.trailing, trailingClearance)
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
            .padding(.trailing, trailingClearance)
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
                .padding(.trailing, trailingClearance)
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
            FloatingWords(id: banner.id, isScrolling: $isScrolling) { words }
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
