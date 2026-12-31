// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later
// Modified 2026-12-12. Adapt session controls to the fold and full-screen desktop.

import RemoteDesktopCore
import RemoteDesktopInteraction
import SwiftUI
import MiniBookKit

/// The lower pane of a session: a trackpad, with or without the Mac keyboard, a map of an Omarchy
/// desktop's workspaces or a Mac's apps on it. The toolbar is over it.
///
/// Folded like a laptop, the deck always fills the pane below the fold. Otherwise it is a panel over
/// the bottom of the remote display, or beside it in a wide window.
/// The deck stays in the view tree; only what it draws changes.
struct InputDeck: View {
    let session: SessionModel
    @Environment(\.foldContext) private var fold
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// A repeat tap can land on the newly shown trackpad or reach the desktop as it disappears.
    @State private var isSettled = true
    static let surface = NamedCoordinateSpace.named("deck-surface")
    /// The trackpad's width as a finger began to drag its edge. Gone with the finger, also when the system takes
    /// the drag away.
    @GestureState private var widthBeforeDrag: Double?
    /// The system keyboard was up until now. What comes in its place is there at once, for it to uncover.
    @State private var isUnderKeyboard = false

    private var isDocked: Bool { fold.pose == .docked }
    private var accessories: AccessoryDiscovery { .shared }

    var body: some View {
        let surface = isDocked ? session.uiState.deckSurface : session.shownDeckSurface
        GeometryReader { proxy in
            let insets = proxy.safeAreaInsets, isLeftToRight = layoutDirection == .leftToRight
            let safe = ViewInsets(insets, layoutDirection: layoutDirection)
            let screen = CGSize(width: proxy.size.width + insets.leading + insets.trailing, height: proxy.size.height + insets.top + insets.bottom)
            let arrangement = ScreenArrangement(of: session, size: screen, safe: safe, fold: fold, isLeftToRight: isLeftToRight), layout = arrangement.layout
            // The new arrangement can mount before the session has finished undocking.
            let isMore = session.controls.isMoreOpen, isGivingWay = session.uiState.isMoreGivingWay
            let showsMore = isMore || isGivingWay
            let frame = !isDocked && (session.uiState.hasOverlayDeck || showsMore) && !fold.isAwaitingOcclusions ? layout.panel : nil
            // Not by whether it can be dragged: there may be no room for that.
            let isBeside = layout.isPanelBeside
            let isDragged = session.uiState.isSidePanelDragged
            ZStack {
                if isDocked {
                    VStack(spacing: 0) {
                        LaptopStrip(session: session)
                        ZStack {
                            DeckPanel(session: session, surface: surface ?? .keyboard, docked: true, showsRow: session.hasAppRow)
                                .disabled(!session.acceptsInput)
                                .accessibilityHidden(isMore)
                                .allowsHitTesting(!isMore)
                            if isMore { MoreCard(session: session, docked: true).transition(.opacity) }
                        }
                    }
                    .background(Color(uiColor: .secondarySystemBackground))
                } else if let frame, surface != nil || showsMore {
                    let isFlush = frame.maxY >= screen.height - 1
                    let margins = isFlush ? ViewInsets(left: max(0, safe.left - frame.minX), bottom: DeckLayout.bottomMargin(safe.bottom),
                                                       right: max(0, frame.maxX - (screen.width - safe.right))) : .zero
                    ZStack {
                        if let surface {
                            DeckPanel(session: session, surface: surface, showsRow: isMore ? session.hasAppRow : layout.showsAppRow,
                                      hasKeyboardsPlace: session.uiState.hasOwnKeyboard && !isBeside, isFlush: isFlush, margins: margins,
                                      keyboardTrackpad: DeckLayout.trackpad(for: session.uiState.keyboardChoice, in: ViewSize(width: screen.width, height: screen.height)))
                                .accessibilityHidden(isMore)
                                .allowsHitTesting(!isMore)
                        }
                        // Over the panel that is there again after it.
                        if showsMore {
                            MoreCard(session: session, isFlush: isFlush, margins: margins)
                                .allowsHitTesting(isMore)
                                .accessibilityHidden(!isMore)
                                .transition(.opacity)
                        }
                    }
                        .allowsHitTesting(isSettled)
                        .modifier(PopoverShield(session: session, isInFront: true))
                        .overlay(alignment: isLeading(frame, in: screen) ? .trailing : .leading) {
                            if let widths = layout.panelWidths { sideHandle(width: frame.width, range: widths, isLeft: frame.midX < screen.width / 2) }
                        }
                        .environment(\.layoutDirection, layoutDirection)
                        .frame(width: frame.width, height: frame.height)
                        .position(x: frame.midX - safe.left, y: frame.midY - safe.top)
                        // From below the desktop to beside it is another panel: its keys would be squeezed on the way.
                        .id(isBeside)
                        .transition(isUnderKeyboard || isGivingWay ? .identity
                            : isBeside ? .opacity.combined(with: .offset(x: frame.midX < screen.width / 2 ? -60 : 60)) : .move(edge: .bottom))
                        .environment(\.layoutDirection, .leftToRight)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(reduceMotion ? nil : .controls(), value: surface != nil || showsMore)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: isMore)
            .allowsHitTesting(isDocked || surface != nil || isMore)
            .animation(reduceMotion || isDragged ? nil : .controls(), value: frame)
            .overlay {
                if !isSettled, let frame {
                    Color.clear.contentShape(.rect).onTapGesture {}.frame(width: frame.width, height: frame.height)
                        .position(x: frame.midX - safe.left, y: frame.midY - safe.top)
                        .environment(\.layoutDirection, .leftToRight)
                }
            }
            .overlay {
                // Over the panels, for a finger to drag it across them.
                if !isDocked, !session.uiState.isPasswordEntryPresented, !fold.isAwaitingOcclusions {
                    ControlStrip(session: session, arrangement: arrangement).environment(\.hasFlatKeys, false).ignoresSafeArea()
                }
            }
            .onChange(of: ScreenArrangement.largeScreen(screen), initial: true) { _, new in session.setLargeScreen(new) }
            .onChange(of: InputContext(isBook: fold.pose == .book, isDocked: isDocked || session.uiState.isDeckDocked,
                                       accessories: accessories.attached, isDiscovering: !accessories.isSettled), initial: true) { _, new in
                session.setInputContext(isBook: new.isBook, accessories: new.accessories, isDiscovering: new.isDiscovering, isDocked: new.isDocked)
            }
            .onChange(of: session.uiState.isKeyboardRequested, initial: true) { _, new in isUnderKeyboard = new }
            .onChange(of: frame != nil && layout.panelWidths != nil, initial: true) { _, new in session.setSidePanelResizable(new) }
        }
        .environment(\.hasFlatKeys, true)
        // Keep the touch guard where the trackpad was while the keyboard slides in.
        .ignoresSafeArea(.keyboard)
        .task(id: GivingWay(isMore: session.uiState.isMoreGivingWay, keyboard: session.uiState.keyboardHeight)) {
            guard session.uiState.isMoreGivingWay else { return }
            let height = session.uiState.keyboardHeight
            // As long as the keyboard takes to come up, once it has started.
            if height != 0 { try? await Task.sleep(for: .milliseconds(height == nil ? 900 : 450)) }
            if !Task.isCancelled { session.controls.moreGaveWay() }
        }
        .task(id: Shown(surface: surface, isMore: session.controls.isMoreOpen)) {
            // Docked, the switches never move under the finger.
            guard !isDocked, surface != nil || session.controls.isMoreOpen || session.uiState.isKeyboardRequested else {
                isSettled = true
                return
            }
            isSettled = false
            try? await Task.sleep(for: .milliseconds(600))
            if !Task.isCancelled { isSettled = true }
        }
    }
}

private struct GivingWay: Equatable {
    var isMore: Bool
    var keyboard: Double?
}

private struct Shown: Equatable {
    var surface: DeckSurface?
    var isMore: Bool
}

/// More on the same card as the other panels.
private struct MoreCard: View {
    let session: SessionModel
    var docked = false
    var isFlush = true
    var margins = ViewInsets.zero

    var body: some View {
        MorePanel(session: session).panelCard(docked: docked, isFlush: isFlush, margins: margins)
    }
}

private extension View {
    /// The room around a panel's contents and what is behind them. `margins`: what nothing to press may be in.
    func panelCard(docked: Bool, isFlush: Bool, margins: ViewInsets) -> some View {
        padding(.leading, 8 + margins.left)
            .padding(.trailing, 8 + margins.right)
            .padding(.top, 8)
            .padding(.bottom, (docked ? 6 : 8) + margins.bottom)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Only the background extends under the camera. The keys and their hit regions stay clear.
            .background {
                if docked {
                    Color(uiColor: .secondarySystemBackground).ignoresSafeArea()
                } else {
                    PanelShape(isFlush: isFlush).fill(Color(uiColor: .secondarySystemBackground))
                }
            }
    }
}

private struct InputContext: Equatable {
    var isBook: Bool
    var isDocked: Bool
    var accessories: InputAccessories
    var isDiscovering: Bool
}

private extension InputDeck {
    func isLeading(_ frame: CGRect, in screen: CGSize) -> Bool { (frame.midX < screen.width / 2) == (layoutDirection == .leftToRight) }

    /// The edge between the desktop and the trackpad beside it, to drag. A double tap brings back the usual
    /// width.
    func sideHandle(width: CGFloat, range: ClosedRange<CGFloat>, isLeft: Bool) -> some View {
        func resize(to width: Double, isFinal: Bool = true) {
            session.setSidePanelWidth(min(max(width, range.lowerBound), range.upperBound), isFinal: isFinal)
        }
        return Capsule()
            .fill(.white.opacity(widthBeforeDrag == nil ? 0.75 : 1))
            .frame(width: 5, height: 48)
            .frame(width: 32, height: 120)
            .contentShape(.rect)
            .gesture(
                // The handle moves with the edge, so measure against the screen.
                DragGesture(minimumDistance: 2, coordinateSpace: .global)
                    .updating($widthBeforeDrag) { _, start, _ in start = start ?? Double(width) }
                    .onChanged { drag in
                        let start = widthBeforeDrag ?? Double(width)
                        resize(to: start - drag.translation.width * (isLeft ? -1 : 1), isFinal: false)
                    }
            )
            .onChange(of: widthBeforeDrag == nil) { _, isOver in
                if isOver { session.setSidePanelWidth(session.uiState.sidePanelWidth) }
            }
            .simultaneousGesture(TapGesture(count: 2).onEnded { session.setSidePanelWidth(nil) })
            // In the gap between the two.
            .offset(x: isLeft ? 20 : -20)
            .accessibilityElement()
            .accessibilityLabel("Trackpad Width")
            .accessibilityValue(Text(Double(width) / Double(2 * range.upperBound), format: .percent.precision(.fractionLength(0))))
            .accessibilityAdjustableAction { direction in
                resize(to: Double(width) + (direction == .increment ? 40 : -40))
            }
            .accessibilityAction(named: "Usual Width") { session.setSidePanelWidth(nil) }
            .accessibilityIdentifier("side-panel-handle")
    }
}

/// What the deck draws: the trackpad alone, or the Mac keyboard or the map of workspaces with a
/// trackpad in whatever room they leave. A finger that goes from there into the keys or the map has
/// the whole deck as a trackpad until it lifts: they give way to it as the finger nears them, as the
/// system keyboard's keys do when its space bar is held.
private struct DeckPanel: View {
    let session: SessionModel
    let surface: DeckSurface
    var docked = false
    /// The computer's apps or workspaces are at the top.
    var showsRow = false
    /// It is where MiniBook's own keyboard is as well, and the row on top has the same buttons in both.
    var hasKeyboardsPlace = false
    /// It goes on to the bottom of the screen, or else it is a card.
    var isFlush = true
    /// What nothing to press may be in.
    var margins = ViewInsets.zero
    /// With MiniBook's own keyboard on a screen that is not folded.
    var keyboardTrackpad = DeckLayout.KeyboardTrackpad.none
    @AppStorage(TrackpadHint.usedKey) private var hasUsedTrackpad = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { area in
            let wantsMap = surface == .trackpad && session.trackpadPage.isAboveTrackpad
            let isApps = session.trackpadPage == .apps
            // The map says all that the row does, and has its place.
            let workspacesHeight = wantsMap && !isApps ? WorkspaceMapLayout.workspacesHeight(inDeckOf: area.size.height) : nil
            let showsRow = showsRow && workspacesHeight == nil
            let rowGap = session.showsWorkspaceStrip ? WorkspaceRowLayout.gapBelow : AppRow.height - WorkspaceStrip.height
            let height = area.size.height - (showsRow ? WorkspaceStrip.height + rowGap : 0)
            let compactApps = !docked && wantsMap && isApps && WorkspaceMapLayout.cardsHeight(inDeckOf: height) == nil
                ? DeckLayout.compactAppsHeight(inDeckOf: height) : nil
            let cardsHeight = !wantsMap ? nil : !isApps ? workspacesHeight
                : compactApps ?? spacesHeight(inDeckOf: height) ?? WorkspaceMapLayout.appsHeight(inDeckOf: height)
            VStack(spacing: rowGap) {
                if showsRow { AppRow(session: session, hasKeys: surface == .keyboard || docked || hasKeyboardsPlace) }
                touchSurface(cardsHeight: cardsHeight, isCompactApps: compactApps != nil, isShort: wantsMap && cardsHeight == nil && !docked, showsRow: showsRow)
            }
            .animation(reduceMotion ? nil : .controls(), value: workspacesHeight != nil)
            // As the device turns, the panel moves as one. Moving by themselves, the map's buttons would stop on their way.
            .animation(nil, value: area.size)
            .geometryGroup()
        }
        .panelCard(docked: docked, isFlush: isFlush, margins: margins)
        .background {
            Color.clear
                .accessibilityElement()
                .accessibilityIdentifier("input-deck")
                .accessibilityHidden(false)
        }
    }

    /// The Apps page is taller while it has the Mac's Spaces, or is signing in to ask for them.
    private func spacesHeight(inDeckOf height: Double) -> Double? {
        session.showsWindows || session.isOpeningWindows ? MacMapLayout.height(inDeckOf: height) : nil
    }

    /// What there is a key or a button for between the toolbar and the trackpad.
    private func commands(on layout: DeckLayout, cardsHeight: Double?, showsRow: Bool) -> Set<SessionCommand> {
        let context = session.commandContext
        var commands: [SessionCommand] = []
        if showsRow, session.showsWorkspaceStrip {
            commands += SessionCommandCatalog.workspaceStripLeading(in: context) + SessionCommandCatalog.workspaceStripActions(in: context)
        }
        if surface == .keyboard {
            commands += layout.keyFrames.map(\.key).map { key in
                // An F-key that is a MacBook's own needs fn, and is not the same as one on the toolbar.
                if case .system(let system) = key.role { .shortcut(system.shortcut) } else { .key(key.key) }
            }
            // Every layout has them all.
            commands += ModifierLatch.Modifier.allCases.map(SessionCommand.modifier)
        } else if let cardsHeight, session.trackpadPage == .apps {
            commands += MacAppsPage.commands(for: session, cardsHeight: cardsHeight)
        } else if cardsHeight != nil {
            commands += SessionCommandCatalog.workspaceMapActions(in: context)
        }
        return Set(commands)
    }

    private func keysLayout(in size: ViewSize, hasFunctionRow: Bool) -> DeckLayout {
        docked ? DeckLayout(in: size, docked: true, functionRow: hasFunctionRow, systemKeys: session.systemKeys)
            : DeckLayout(keysIn: size, trackpad: keyboardTrackpad, functionRow: hasFunctionRow, systemKeys: session.systemKeys)
    }

    private func touchSurface(cardsHeight: Double?, isCompactApps: Bool, isShort: Bool, showsRow: Bool) -> some View {
        GeometryReader { proxy in
            let whole = ViewRect(x: 0, y: 0, width: proxy.size.width, height: proxy.size.height)
            // The strip takes the function row's place. fn and the digits still reach F1 to F12.
            let layout = cardsHeight.map { cards in
                DeckLayout(in: whole.size, mapHeight: cards + WorkspaceMapLayout.rowSpacing + WorkspaceMapLayout.actionsHeight)
            } ?? keysLayout(in: whole.size, hasFunctionRow: !(showsRow && session.showsWorkspaceStrip))
            let growth = session.uiState.deckTrackpadGrowth
            let showsKeys = surface == .keyboard
            let sharesSurface = showsKeys || cardsHeight != nil
            let commands = !docked ? [] : self.commands(on: layout, cardsHeight: cardsHeight, showsRow: showsRow)
            let trackpad = sharesSurface ? layout.trackpadRegions : [whole]
            ZStack(alignment: .topLeading) {
                if sharesSurface {
                    ForEach(layout.trackpadRegions, id: \.self) { region in
                        TrackpadSurface(hasHint: region.width >= 240, notch: isCompactApps ? DeckLayout.fullPageNotch : nil).placed(at: region)
                    }
                    Group {
                        if let cardsHeight, isCompactApps {
                            CompactAppsPage(session: session, cardsHeight: cardsHeight)
                        } else if let cardsHeight, session.trackpadPage == .apps {
                            MacAppsPage(session: session, cardsHeight: cardsHeight)
                        } else if let cardsHeight {
                            WorkspaceMap(session: session, cardsHeight: cardsHeight)
                        } else {
                            // Faded out, the keys stay: one that is held when the trackpad grows
                            // over it is let go by its own finger. The deck's capture view reads all
                            // touches on them.
                            MacKeyboardView(session: session, layout: layout)
                        }
                    }
                    .placed(at: layout.keys)
                    .opacity(1 - growth)
                    .accessibilityHidden(growth >= 1)
                    .transition(.opacity)
                    if growth > 0 {
                        TrackpadSurface().opacity(growth)
                    }
                } else {
                    TrackpadSurface(hasHint: proxy.size.width >= 240, notch: isShort ? DeckLayout.fullPageNotch : nil).transition(.opacity)
                }
                InputCapture(
                    session: session,
                    surface: .deck,
                    accessibilityLabel: String(localized: "Trackpad"),
                    accessibilityHint: String(localized: "Tap to click. Tap with two fingers to right-click. Slide two fingers to scroll."),
                    deckLayout: layout,
                    deckShowsKeys: sharesSurface,
                    trackpadFrames: trackpad.map(CGRect.init)
                )
                if isCompactApps || isShort, let pad = isShort ? whole : layout.trackpadRegions.first {
                    FullPageButton(session: session) { samples in
                        session.setDeckLayout(layout, showsKeys: sharesSurface)
                        session.pointing { session.handleTouches(samples, on: .deck, hitTested: true) }
                    }
                        .placed(at: DeckLayout.fullPageButton(in: pad))
                        .opacity(1 - growth)
                }
            }
            .coordinateSpace(InputDeck.surface)
            // DeckLayout measures Mac keys and their touch targets from the same physical left edge.
            .transformEnvironment(\.layoutDirection) { direction in
                if showsKeys { direction = .leftToRight }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: growth)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: showsKeys)
            .onChange(of: commands, initial: true) { if docked { session.setDockedCommands(commands) } }
            .onChange(of: session.uiState.hasUsedDeckTrackpad, initial: true) { _, used in if used { hasUsedTrackpad = true } }
        }
    }
}

/// The look of a trackpad on the deck, whatever its size. Touches are the deck's ``InputCapture``'s,
/// which lies over all of it; what it declines goes to the keys, never to this.
struct TrackpadSurface: View {
    /// It has room for the hint, which goes for good once a finger has used a trackpad.
    var hasHint = false
    /// A button has this much of its upper right corner.
    var notch: ViewSize?
    @AppStorage(TrackpadHint.usedKey) private var isUsed = false
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = PadShape(radius: KeyTone.surfaceRadius, notch: notch.map { CGSize(width: $0.width, height: $0.height) })
        shape
            .fill(.primary.opacity(0.035))
            .overlay { shape.stroke(.primary.opacity(contrast == .increased ? 0.6 : 0.09), lineWidth: 1) }
            .overlay {
                GeometryReader { proxy in
                    // Beside the button and not under it, where the button is as high as the trackpad.
                    let isBeside = proxy.size.height < DeckLayout.leastAroundButton
                    if hasHint, !isUsed {
                        TrackpadHint()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .padding(.trailing, isBeside ? notch?.width ?? 0 : 0)
                            .transition(.opacity)
                    }
                }
            }
            .animation(.easeOut(duration: 0.3), value: isUsed)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// A rounded rectangle, less a rounded step in its upper right corner.
private struct PadShape: Shape {
    let radius: CGFloat
    let notch: CGSize?

    func path(in rect: CGRect) -> Path {
        guard let notch, rect.width > notch.width + 2 * radius else { return RoundedRectangle(cornerRadius: radius).path(in: rect) }
        guard rect.height >= DeckLayout.leastAroundButton else {
            return RoundedRectangle(cornerRadius: radius).path(in: CGRect(x: rect.minX, y: rect.minY, width: rect.width - notch.width, height: rect.height))
        }
        let step = CGPoint(x: rect.maxX - notch.width, y: rect.minY + notch.height)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + radius))
        path.addArc(tangent1End: rect.origin, tangent2End: CGPoint(x: step.x, y: rect.minY), radius: radius)
        path.addArc(tangent1End: CGPoint(x: step.x, y: rect.minY), tangent2End: step, radius: 12)
        path.addArc(tangent1End: step, tangent2End: CGPoint(x: rect.maxX, y: step.y), radius: 12)
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: step.y), tangent2End: CGPoint(x: rect.maxX, y: rect.maxY), radius: 12)
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.maxY), radius: radius)
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: rect.origin, radius: radius)
        path.closeSubpath()
        return path
    }
}

/// The hint sits under the capture view so the entire surface responds to a stroke.
private struct TrackpadHint: View {
    static let usedKey = "trackpad.hasBeenUsed"

    var body: some View {
        ViewThatFits(in: .vertical) {
            VStack(spacing: 6) {
                Image(systemName: "hand.draw")
                    .font(.title2)
                    .padding(.bottom, 4)
                Text("Slide to move · Tap to click")
                    .font(.subheadline.weight(.medium))
                Text("Two fingers to scroll")
                    .font(.footnote)
            }
            .padding(.vertical, 16)
            // Below the keys there is often room for only a line.
            Label("Tap to click", systemImage: "hand.draw")
                .font(.footnote.weight(.medium))
                .padding(.vertical, 8)
            Color.clear
        }
        .multilineTextAlignment(.center)
        .foregroundStyle(Color.supportingText)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension View {
    /// Puts the view at `rect` of a top-leading `ZStack`.
    func placed(at rect: ViewRect) -> some View {
        frame(width: rect.width, height: rect.height)
            .offset(x: rect.x, y: rect.y)
    }
}
