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
    /// The current panel transition.
    @State private var move: PanelMove?
    /// Location of the last panel selection, used to recognize repeat taps.
    @State private var tapped: LastTouch.Landing?
    @State private var lastTouch = LastTouch()
    private static let repeatTap: CGFloat = 64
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
            let least = !isDocked && (session.uiState.hasOverlayDeck || showsMore) && !fold.isAwaitingOcclusions ? layout.panel : nil
            let spare = arrangement.spareHeight
            let frame = least.map { CGRect(x: $0.minX, y: $0.minY - spare, width: $0.width, height: $0.height + spare) }
            // Not by whether it can be dragged: there may be no room for that.
            let isBeside = layout.isPanelBeside
            let opensKeyboard = session.uiState.isKeyboardRequested && !session.uiState.hasHardwareKeyboard
            let shown = Shown(surface: surface, isMore: isMore, keyboard: session.uiState.keyboardChoice,
                              opensKeyboard: opensKeyboard, frame: surface != nil || isMore ? frame : nil)
            let isDragged = session.uiState.isPanelDragged
            ZStack {
                if isDocked {
                    VStack(spacing: 0) {
                        LaptopStrip(session: session)
                        ZStack {
                            DeckPanel(session: session, surface: surface ?? .keyboard, docked: true, showsRow: session.hasAppRow, rowReplacesKeys: session.showsWorkspaceStrip)
                                .disabled(!session.acceptsInput)
                                .accessibilityHidden(isMore)
                                .allowsHitTesting(!isMore)
                            if isMore { MoreCard(session: session, docked: true).transition(.opacity) }
                        }
                    }
                    .background(Color(uiColor: .secondarySystemBackground))
                } else if let frame, surface != nil || showsMore {
                    let isFlush = frame.maxY >= screen.height - 1
                    let margins = isFlush ? SessionLayout.PanelMargins(of: frame, on: arrangement.screen) : .zero
                    ZStack {
                        if let surface {
                            DeckPanel(session: session, surface: surface, showsRow: isMore ? session.hasAppRow : layout.showsAppRow,
                                      rowReplacesKeys: layout.topRow?.replacesKeys ?? session.showsWorkspaceStrip,
                                      hasKeyboardsPlace: session.uiState.hasOwnKeyboard && !isBeside, isFlush: isFlush, margins: margins,
                                      basePanelHeight: layout.isPanelTall ? layout.basePanelHeight : nil,
                                      heightHandle: !showsMore ? layout.panelHeights.map {
                                          BottomHandle(session: session, height: screen.height - frame.minY, range: $0, screenHeight: screen.height)
                                      } : nil,
                                      inlineNotice: arrangement.screen.padContent == .appNotice && (layout.panelHeights != nil || layout.edge.isVertical && !layout.isInColumn),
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
                        .modifier(PopoverShield(session: session, isInFront: true))
                        .overlay(alignment: isLeading(frame, in: screen) ? .trailing : .leading) {
                            if let widths = layout.panelWidths { sideHandle(width: frame.width, range: widths, isLeft: frame.midX < screen.width / 2) }
                        }
                        .environment(\.layoutDirection, layoutDirection)
                        .frame(width: frame.width, height: frame.height)
                        .background {
                            let origin = proxy.frame(in: .global).origin
                            ArrivalReader(start: move?.readyAt == nil ? move?.start : nil, target: frame.offsetBy(dx: origin.x - safe.left, dy: origin.y - safe.top)) { start in
                                if move?.ends(byArrivalOf: start) == true { endMove() }
                            } onRemoval: {
                                if move?.endsByRemoval == true { endMove() }
                            }
                        }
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
            // A pinch or a pan takes the top of the panel along as it goes.
            .animation(reduceMotion || isDragged ? nil : .controls(), value: Place(panel: least, desktop: arrangement.screen.hasTallPanels ? layout.desktop : .zero))
            .overlay {
                TouchGate(move: move).ignoresSafeArea().accessibilityHidden(true)
                if let place = tapped?.place {
                    let origin = proxy.frame(in: .global).origin
                    Color.clear.contentShape(.rect).onTapGesture {}.frame(width: Self.repeatTap, height: Self.repeatTap)
                        .position(x: place.x - origin.x, y: place.y - origin.y)
                        .accessibilityHidden(true)
                        .environment(\.layoutDirection, .leftToRight)
                }
            }
            .overlay {
                // Over the panels, for a finger to drag it across them.
                if !isDocked, !session.uiState.isPasswordEntryPresented, !fold.isAwaitingOcclusions {
                    ControlStrip(session: session, arrangement: arrangement, panelMove: move).environment(\.hasFlatKeys, false).ignoresSafeArea()
                }
            }
            .onChange(of: ScreenArrangement.largeScreen(screen), initial: true) { _, new in session.setLargeScreen(new) }
            .onChange(of: InputContext(isBook: fold.pose == .book, isDocked: isDocked || session.uiState.isDeckDocked,
                                       accessories: accessories.attached, isDiscovering: !accessories.isSettled), initial: true) { _, new in
                session.setInputContext(isBook: new.isBook, accessories: new.accessories, isDiscovering: new.isDiscovering, isDocked: new.isDocked)
            }
            .onChange(of: shown) { old, new in
                guard !old.isSamePanel(as: new) else { return }
                // Docked, the switches never move under the finger.
                tapped = isDocked ? nil : lastTouch.recent
                move = isDocked || reduceMotion && !new.opensKeyboard ? nil
                    : PanelMove(from: old.frame, to: new.frame, opensKeyboard: new.opensKeyboard, after: move, at: ProcessInfo.processInfo.systemUptime)
                if !new.opensKeyboard { session.controls.moreGaveWay() }
            }
            .onChange(of: session.uiState.usesSystemKeyboard) {
                session.systemKeyboardUseChanged(in: ViewSize(width: screen.width, height: screen.height), bottomInset: safe.bottom,
                                                 at: ProcessInfo.processInfo.systemUptime, limit: TouchGate.isKeyboardSlow ? 15 : 1)
            }
            .onChange(of: session.uiState.keyboardCover.arrivedAt) { _, time in
                if let time, move?.endsByKeyboard == true { endMove(at: time) }
            }
            .onChange(of: session.uiState.isKeyboardRequested, initial: true) { _, new in isUnderKeyboard = new }
            .onChange(of: layout.topRow, initial: true) { _, new in session.keepTopRow(new) }
            .onChange(of: layout.yieldsToKeyboard, initial: true) { _, new in session.keepYielded(new) }
            .onChange(of: frame != nil && layout.panelHeights != nil, initial: true) { _, new in session.setBottomPanelResizable(new) }
            .onChange(of: frame != nil && layout.panelWidths != nil, initial: true) { _, new in session.setSidePanelResizable(new) }
        }
        .environment(\.hasFlatKeys, true)
        // Keep the touch guard where the trackpad was while the keyboard slides in.
        .ignoresSafeArea(.keyboard)
        .background { LastTouchReader(touch: lastTouch) }
        .task(id: move) {
            guard let move, move.readyAt == nil else { return }
            try? await Task.sleep(for: TouchGate.isKeyboardSlow ? .seconds(15) : move.limit)
            if !Task.isCancelled { endMove() }
        }
        .task(id: tapped) {
            guard tapped != nil else { return }
            try? await Task.sleep(for: LastTouch.panelOpenerTime)
            if !Task.isCancelled { tapped = nil }
        }
    }

    /// More was in sight until here, for iOS's keyboard to come up over.
    private func endMove(at time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        move?.end(at: time)
        session.controls.moreGaveWay()
    }
}

private struct Place: Equatable {
    var panel: CGRect?
    var desktop: CGRect
}

private struct Shown: Equatable {
    var surface: DeckSurface?
    var isMore: Bool
    var keyboard: KeyboardChoice
    var opensKeyboard: Bool
    var frame: CGRect?

    /// Its place may be another: a side panel's edge is dragged, or the device is turned.
    func isSamePanel(as other: Shown) -> Bool {
        (surface, isMore, keyboard, opensKeyboard) == (other.surface, other.isMore, other.keyboard, other.opensKeyboard)
    }
}

/// More on the same card as the other panels.
private struct MoreCard: View {
    let session: SessionModel
    var docked = false
    var isFlush = true
    var margins = SessionLayout.PanelMargins.zero

    var body: some View {
        MorePanel(session: session).panelCard(docked: docked, isFlush: isFlush, margins: margins)
    }
}

private extension View {
    /// The room around a panel's contents and what is behind them. `margins`: what nothing to press may be in.
    func panelCard(docked: Bool, isFlush: Bool, margins: SessionLayout.PanelMargins) -> some View {
        padding(.leading, 8 + margins.leading)
            .padding(.trailing, 8 + margins.trailing)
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

private struct BottomHandle: View {
    let session: SessionModel
    let height: CGFloat
    let range: ClosedRange<CGFloat>
    let screenHeight: CGFloat
    @GestureState private var heightBeforeDrag: Double?

    var body: some View {
        func resize(to height: Double, isFinal: Bool = true) {
            session.setBottomPanelHeight(min(max(height, range.lowerBound), range.upperBound), isFinal: isFinal)
        }
        return Capsule()
            .fill(.white.opacity(heightBeforeDrag == nil ? 0.75 : 1))
            .frame(width: 48, height: 5)
            .frame(width: 120, height: SessionLayout.heightHandleTarget)
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .global)
                    .updating($heightBeforeDrag) { _, start, _ in start = start ?? height }
                    .onChanged { drag in
                        resize(to: (heightBeforeDrag ?? height) - drag.translation.height, isFinal: false)
                    }
                    .onEnded { _ in session.finishBottomPanelDrag() }
            )
            .onChange(of: heightBeforeDrag == nil) { _, isOver in
                if isOver { session.setBottomPanelHeight(nil, isFinal: false) }
            }
            .simultaneousGesture(TapGesture(count: 2).onEnded { session.setBottomPanelHeight(nil) })
            .accessibilityElement()
            .accessibilityLabel("Trackpad Height")
            .accessibilityValue(Text(Double(height / screenHeight), format: .percent.precision(.fractionLength(0))))
            .accessibilityAdjustableAction { direction in
                resize(to: height + (direction == .increment ? 40 : -40))
            }
            .accessibilityAction(named: "Usual Height") { session.setBottomPanelHeight(nil) }
            .accessibilityIdentifier("bottom-panel-handle")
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
    /// They have the place of the keyboard's Escape and function keys, with Escape of their own.
    var rowReplacesKeys = false
    /// It is where MiniBook's own keyboard is as well, and the row on top has the same buttons in both.
    var hasKeyboardsPlace = false
    /// It goes on to the bottom of the screen, or else it is a card.
    var isFlush = true
    /// What nothing to press may be in.
    var margins = SessionLayout.PanelMargins.zero
    /// Before growing into spare space. Zooming must not change which rows fit.
    var basePanelHeight: CGFloat?
    var heightHandle: BottomHandle?
    var inlineNotice = false
    /// With MiniBook's own keyboard on a screen that is not folded.
    var keyboardTrackpad = DeckLayout.KeyboardTrackpad.none
    @AppStorage(TrackpadHint.usedKey) private var hasUsedTrackpad = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { area in
            let wantsMap = surface == .trackpad && session.trackpadPage.isAboveTrackpad
            let isApps = session.trackpadPage == .apps
            // The map says all that the row does, and has its place.
            let inset = heightHandle == nil ? 0 : SessionLayout.heightHandleInset
            let available = area.size.height - inset
            let least = basePanelHeight.map { max(0, $0 - 16 - margins.bottom - inset) } ?? available
            let spareHeight = max(0, available - least)
            let workspacesHeight = wantsMap && !isApps ? WorkspaceMapLayout.workspacesHeight(inDeckOf: least, spare: spareHeight) : nil
            let keepsAppRow = !wantsMap || !isApps || WorkspaceMapLayout.keepsAppRow(inDeckOf: least)
            let showsRow = showsRow && workspacesHeight == nil && keepsAppRow
            let hasKeys = (surface == .keyboard || docked || hasKeyboardsPlace) && rowReplacesKeys
            let rowGap = session.showsWorkspaceStrip || hasKeys ? WorkspaceRowLayout.gapBelow : AppRow.height - WorkspaceStrip.height
            // Keep the row in its keyboard position. Only the surface below it gives way to the handle.
            let sharedRow = hasKeyboardsPlace && showsRow && heightHandle != nil
            let gap = sharedRow ? SessionLayout.heightHandleTarget : rowGap
            let height = (sharedRow ? area.size.height : least) - (showsRow ? WorkspaceStrip.height + gap : 0)
            let isCompact = !docked && wantsMap && isApps && WorkspaceMapLayout.cardsHeight(inDeckOf: height) == nil
            let compactApps = isCompact ? DeckLayout.compactAppsHeight(inDeckOf: height) : nil
            let inline = inlineNotice && wantsMap && isApps && !showsRow && CompactAppsPage.hasNotice(for: session)
            let cardsHeight = inline ? 0 : !wantsMap ? nil : !isApps ? workspacesHeight
                : spacesHeight(inDeckOf: height) ?? compactApps ?? WorkspaceMapLayout.appsHeight(inDeckOf: height)
            VStack(spacing: gap) {
                if showsRow { AppRow(session: session, hasKeys: hasKeys) }
                touchSurface(cardsHeight: cardsHeight, inline: inline, isCompactApps: compactApps != nil, isShort: wantsMap && !isApps && cardsHeight == nil && !docked, showsRow: showsRow)
            }
            .padding(.top, sharedRow ? 0 : inset)
            .overlay(alignment: .top) {
                heightHandle.offset(y: sharedRow ? WorkspaceStrip.height : -inset)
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

    /// The Mac's Spaces have one row, as soon as it is signed in to ask for them.
    private func spacesHeight(inDeckOf height: Double) -> Double? {
        let hasSpaces = (session.showsWindows || session.isOpeningWindows) && (session.macDesk.map != nil || !session.macDesk.hasMapReply)
        return hasSpaces && !CompactAppsPage.hasNotice(for: session) ? MacMapLayout.height(inDeckOf: height) : nil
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

    private func touchSurface(cardsHeight: Double?, inline: Bool, isCompactApps: Bool, isShort: Bool, showsRow: Bool) -> some View {
        GeometryReader { proxy in
            let whole = ViewRect(x: 0, y: 0, width: proxy.size.width, height: proxy.size.height)
            // The row takes the function row's place. fn and the digits still reach F1 to F12.
            let layout = cardsHeight.map { cards in
                DeckLayout(in: whole.size, mapHeight: inline ? WorkspaceMapLayout.actionsHeight : cards + WorkspaceMapLayout.rowSpacing + WorkspaceMapLayout.actionsHeight,
                           inlineActions: inline)
            } ?? keysLayout(in: whole.size, hasFunctionRow: !(showsRow && rowReplacesKeys))
            let growth = session.uiState.deckTrackpadGrowth
            let showsKeys = surface == .keyboard
            let sharesSurface = showsKeys || cardsHeight != nil
            let commands = !docked ? [] : self.commands(on: layout, cardsHeight: cardsHeight, showsRow: showsRow)
            let trackpad = sharesSurface ? layout.trackpadRegions : [whole]
            ZStack(alignment: .topLeading) {
                if sharesSurface {
                    ForEach(layout.trackpadRegions, id: \.self) { region in
                        TrackpadSurface(hasHint: region.width >= 240).placed(at: region)
                    }
                    Group {
                        if inline {
                            MacAppsPage(session: session, cardsHeight: 0, inlineNotice: true)
                        } else if let cardsHeight, isCompactApps {
                            CompactAppsPage(session: session, cardsHeight: cardsHeight)
                        } else if let cardsHeight, session.trackpadPage == .apps {
                            MacAppsPage(session: session, cardsHeight: cardsHeight)
                        } else if let cardsHeight {
                            WorkspaceMap(session: session, cardsHeight: cardsHeight, inDeck: true)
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
                    deckPanel: surface,
                    followsDesktop: basePanelHeight != nil,
                    trackpadFrames: trackpad.map(CGRect.init)
                )
                if isShort {
                    FullPageButton(session: session) { samples in
                        session.setDeckLayout(layout, showsKeys: sharesSurface)
                        session.pointing { session.handleTouches(samples, on: .deck, hitTested: true, panel: surface) }
                    }
                        .placed(at: DeckLayout.fullPageButton(in: whole))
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
