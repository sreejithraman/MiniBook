// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later
// Modified 2026-12-12. Adapt session controls to the fold and full-screen desktop.

import RemoteDesktopCore
import RemoteDesktopInteraction
import SwiftUI
import MiniBookKit

/// The lower pane of a session: a trackpad, with or without the Mac keyboard, a map of an Omarchy
/// desktop's workspaces or a Mac's apps on it.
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
    /// The trackpad's width as a finger began to drag its edge. Gone with the finger, also when the system takes
    /// the drag away.
    @GestureState private var widthBeforeDrag: Double?

    private var isDocked: Bool { fold.pose == .docked }
    private var accessories: AccessoryDiscovery { .shared }

    var body: some View {
        let surface = isDocked ? session.uiState.deckSurface : session.shownDeckSurface
        GeometryReader { proxy in
            let size = ViewSize(width: proxy.size.width, height: proxy.size.height)
            let division = fold.pose == .book ? fold.division : nil
            let bookFold = division.map { Double($0.minX)..<Double($0.maxX) }
            let width = DeckLayout.sidePanelWidth(in: size, bookFold: bookFold, preferred: session.uiState.sidePanelWidth,
                                                   showsMap: session.deckPage?.isAboveTrackpad == true).map { CGFloat($0) }
            let showsMap = session.deckPage?.isAboveTrackpad == true
            let height = width == nil ? CGFloat(panelHeight(in: proxy, showsMap: showsMap)) : nil
            let alignment: Alignment = width == nil ? .bottom : .trailing
            let overlap = EdgeInsets(top: 0, leading: 0, bottom: height.map { $0 + proxy.safeAreaInsets.bottom } ?? 0,
                                     trailing: width.map { $0 + (division?.width ?? 0) + proxy.safeAreaInsets.trailing } ?? 0)
            // Reserve the deck's space across reconnects, even while the panel itself is hidden.
            // The new arrangement can mount before the session has finished undocking.
            let reserved = !isDocked && session.uiState.hasOverlayDeck
                ? ViewInsets(overlap, layoutDirection: layoutDirection) : .zero
            // The toolbar has the column at the screen's edge, or the trackpad goes on to the edge.
            let insets = proxy.safeAreaInsets
            let screen = CGSize(width: size.width + insets.leading + insets.trailing, height: size.height + insets.top + insets.bottom)
            let isTrailing = layoutDirection == .leftToRight
            let column = width != nil && session.hasFreeColumn ? fold.columnWidth(of: screen, insets: insets) : nil
            let hasToolbar = session.uiState.isToolbarInColumn
                && column.flatMap { fold.freeColumn(in: screen, inset: $0, isTrailing: isTrailing, bottom: session.uiState.bottomObstruction) } != nil
            let reach = hasToolbar ? 0 : column ?? 0
            // Up to the toolbar, and as near to the bottom of the screen as to its top.
            let extra = hasToolbar ? CGSize(width: FoldContext.toolbarMargin(inset: insets.trailing), height: insets.bottom) : CGSize(width: reach, height: 0)
            let isResizable = width != nil && division == nil
            let covered = { (top: CGFloat, bottom: CGFloat) in
                reach == 0 ? 0 : fold.coveredWidth(in: screen, inset: reach, isTrailing: isTrailing, from: top + insets.top, to: bottom + insets.top)
            }
            ZStack {
                if isDocked {
                    VStack(spacing: 0) {
                        ControlStrip(session: session)
                        DeckPanel(session: session, surface: surface ?? .keyboard, docked: true)
                            .disabled(!session.acceptsInput)
                    }
                    .background(Color(uiColor: .secondarySystemBackground))
                } else if let surface {
                    DeckPanel(session: session, surface: surface, isCompact: isCompact(proxy), reachesEdge: reach > 0, leavesColumn: hasToolbar, covered: covered)
                        .allowsHitTesting(isSettled)
                        .opacity(session.uiState.isToolbarDraggedPastTrackpad ? 0.3 : 1)
                        .animation(.easeOut(duration: 0.15), value: session.uiState.isToolbarDraggedPastTrackpad)
                        .frame(width: width.map { $0 + extra.width }, height: height)
                        .modifier(PopoverShield(session: session, isInFront: true))
                        .overlay(alignment: .leading) {
                            if let width, isResizable { sideHandle(width: width, range: DeckLayout.sidePanelRange(in: size, showsMap: session.deckPage?.isAboveTrackpad == true)) }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
                        .padding(.trailing, -extra.width)
                        .padding(.bottom, -extra.height)
                        .transition(.move(edge: width == nil ? .bottom : .trailing))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: surface != nil)
            .allowsHitTesting(isDocked || surface != nil)
            .overlay(alignment: alignment) {
                if !isDocked, !isSettled {
                    Color.clear.contentShape(.rect).onTapGesture {}.frame(width: width.map { $0 + extra.width }, height: height)
                        .padding(.trailing, -extra.width)
                }
            }
            // The outgoing panel can still change size while sliding away.
            .onChange(of: reserved, initial: true) { _, insets in session.setDeckOverlap(insets) }
            .onChange(of: !isDocked && isCompact(proxy) ? panelHeight(in: proxy, showsMap: showsMap) + proxy.safeAreaInsets.bottom : 0, initial: true) { _, height in
                session.setUprightPanel(height: height)
            }
            .onChange(of: PanelReserve(height: !isDocked && isCompact(proxy) && session.uiState.hasOverlayDeck ? overlap.bottom : 0,
                                       isForKeyboard: session.uiState.isKeyboardRequested), initial: true) { old, new in
                if old.height > 0 || new.height > 0 {
                    session.reservePanel(new.height, isForKeyboard: new.isForKeyboard)
                }
            }
            .onChange(of: InputContext(isBook: fold.pose == .book, isDocked: isDocked || session.uiState.isDeckDocked,
                                       accessories: accessories.attached, isDiscovering: !accessories.isSettled), initial: true) { _, new in
                session.setInputContext(isBook: new.isBook, accessories: new.accessories, isDiscovering: new.isDiscovering, isDocked: new.isDocked)
            }
            .onChange(of: isResizable && reserved != .zero, initial: true) { _, new in session.setSidePanelResizable(new) }
        }
        .environment(\.hasFlatKeys, true)
        // Keep the touch guard where the trackpad was while the keyboard slides in.
        .ignoresSafeArea(.keyboard)
        .task(id: surface) {
            // Docked, the switches never move under the finger.
            guard !isDocked, surface != nil || session.uiState.isKeyboardRequested else {
                isSettled = true
                return
            }
            isSettled = false
            try? await Task.sleep(for: .milliseconds(600))
            if !Task.isCancelled { isSettled = true }
        }
    }
}

private struct PanelReserve: Equatable {
    var height: Double
    var isForKeyboard: Bool
}

private struct InputContext: Equatable {
    var isBook: Bool
    var isDocked: Bool
    var accessories: InputAccessories
    var isDiscovering: Bool
}

private extension InputDeck {
    func isCompact(_ proxy: GeometryProxy) -> Bool {
        UIDevice.current.userInterfaceIdiom == .phone
            && SharedKeyLayout.isCompact(width: proxy.size.width + proxy.safeAreaInsets.leading + proxy.safeAreaInsets.trailing)
    }

    /// On a phone held upright, as tall as makes the toolbar stay where the keyboard has it.
    func panelHeight(in proxy: GeometryProxy, showsMap: Bool) -> Double {
        let insets = proxy.safeAreaInsets, size = proxy.size
        let window = ViewSize(width: size.width + insets.leading + insets.trailing, height: size.height + insets.top + insets.bottom)
        guard isCompact(proxy) else {
            return DeckLayout.panelHeight(availableHeight: size.height, showsMap: showsMap)
        }
        let reach = session.uiState.keyboardReaches.reach(in: window, bottomInset: insets.bottom)
        return DeckLayout.panelHeight(asKeyboardUpTo: reach, bottomInset: insets.bottom, availableHeight: size.height,
                                      showsApps: showsMap && session.trackpadPage == .apps)
    }

    /// The edge between the desktop and the trackpad beside it, to drag. A double tap brings back the usual
    /// width.
    func sideHandle(width: CGFloat, range: ClosedRange<Double>) -> some View {
        func resize(to width: Double, isFinal: Bool = true) {
            session.setSidePanelWidth(min(max(width, range.lowerBound), range.upperBound), isFinal: isFinal)
        }
        return Capsule()
            .fill(.primary.opacity(widthBeforeDrag == nil ? 0.3 : 0.7))
            .frame(width: 5, height: 44)
            .frame(width: 32, height: 120)
            .contentShape(.rect)
            .gesture(
                // The handle moves with the edge, so measure against the screen.
                DragGesture(minimumDistance: 2, coordinateSpace: .global)
                    .updating($widthBeforeDrag) { _, start, _ in start = start ?? Double(width) }
                    .onChanged { drag in
                        let start = widthBeforeDrag ?? Double(width)
                        resize(to: start - drag.translation.width * (layoutDirection == .leftToRight ? 1 : -1), isFinal: false)
                    }
            )
            .onChange(of: widthBeforeDrag == nil) { _, isOver in
                if isOver { session.setSidePanelWidth(session.uiState.sidePanelWidth) }
            }
            .simultaneousGesture(TapGesture(count: 2).onEnded { session.setSidePanelWidth(nil) })
            // Centred in the margin before the trackpad.
            .padding(.leading, -12)
            .accessibilityElement()
            .accessibilityLabel("Trackpad Width")
            .accessibilityValue(Text(Double(width) / (range.upperBound + DeckLayout.minimumDesktopWidth), format: .percent.precision(.fractionLength(0))))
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
    /// On a phone held upright, no taller than its keyboard.
    var isCompact = false
    /// Beside the desktop, the trackpad goes on under the camera to the edge of the screen.
    var reachesEdge = false
    /// Or the toolbar is there, and draws its own background.
    var leavesColumn = false
    /// How far in the camera and the clock cover the panel between two heights. Nothing to press goes there.
    var covered: (_ top: CGFloat, _ bottom: CGFloat) -> CGFloat = { _, _ in 0 }
    @AppStorage(TrackpadHint.usedKey) private var hasUsedTrackpad = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { area in
            let trackpadOnly = surface == .trackpad
            let wantsMap = trackpadOnly && session.trackpadPage.isAboveTrackpad
            let compactApps = isCompact && wantsMap && session.trackpadPage == .apps && WorkspaceMapLayout.cardsHeight(inDeckOf: area.size.height) == nil
                ? DeckLayout.compactAppsHeight(inDeckOf: area.size.height) : nil
            let cardsHeight = !wantsMap ? nil : compactApps != nil ? compactApps
                : session.trackpadPage == .apps ? spacesHeight(inDeckOf: area.size.height) ?? WorkspaceMapLayout.appsHeight(inDeckOf: area.size.height)
                : WorkspaceMapLayout.cardsHeight(inDeckOf: area.size.height)
            // Where the map does not fit, the strip has its place.
            let hasStrip = session.showsWorkspaceStrip && (docked || wantsMap) && cardsHeight == nil
            let coveredBelow = covered(area.size.height - 40, area.size.height + 14)
            let tools = trackpadOnly && cardsHeight == nil && area.size.height >= 120
                ? TrackpadTools.commands(for: session, width: area.size.width - coveredBelow, hasStrip: hasStrip) : []
            let hasTools = !tools.isEmpty
            VStack(spacing: hasStrip ? DeckLayout.keySpacing : 8) {
                if hasStrip {
                    WorkspaceStrip(session: session)
                        .padding(.trailing, covered(0, 60))
                }
                touchSurface(cardsHeight: cardsHeight, isCompactApps: compactApps != nil, hasStrip: hasStrip, tools: tools)
                    .padding(.trailing, cardsHeight == nil ? 0 : covered(0, area.size.height))
                if hasTools {
                    HStack(spacing: 6) {
                        TrackpadTools(session: session, commands: tools)
                        if hasStrip, isCompact, wantsMap { FullPageButton(session: session).frame(width: FullPageButton.width, height: 44) }
                    }
                    .padding(.trailing, coveredBelow)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 8)
        .padding(.bottom, leavesColumn ? 8 : 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Only the background extends under the camera. The keys and their hit regions stay clear.
        .background {
            Color(uiColor: .secondarySystemBackground)
                .ignoresSafeArea(edges: leavesColumn ? [.vertical, .leading] : .all)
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
    private func commands(on layout: DeckLayout, cardsHeight: Double?, hasStrip: Bool) -> Set<SessionCommand> {
        let context = session.commandContext
        var commands: [SessionCommand] = []
        if hasStrip {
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

    private func touchSurface(cardsHeight: Double?, isCompactApps: Bool, hasStrip: Bool, tools: [SessionCommand]) -> some View {
        GeometryReader { proxy in
            let whole = ViewRect(x: 0, y: 0, width: proxy.size.width, height: proxy.size.height)
            let hasSharedKeys = surface == .trackpad && cardsHeight == nil && whole.width >= SharedKeyLayout.minimumPadWidth && whole.height >= 120
            let shared = hasSharedKeys ? SharedKeyLayout(width: whole.width, originX: 0, showsPaste: session.offersDevicePaste) : nil
            let notch = shared?.notch(in: whole.width)
            // The strip takes the function row's place. fn and the digits still reach F1 to F12.
            let layout = cardsHeight.map { cards in
                DeckLayout(in: whole.size, mapHeight: cards + WorkspaceMapLayout.rowSpacing + WorkspaceMapLayout.actionsHeight)
            } ?? shared.map { DeckLayout(sharedKeysIn: whole.size, row: $0) }
                ?? DeckLayout(in: whole.size, docked: docked, functionRow: !hasStrip, systemKeys: session.systemKeys)
            let growth = session.uiState.deckTrackpadGrowth
            let showsKeys = surface == .keyboard
            let sharesSurface = showsKeys || cardsHeight != nil
            let commands = !docked ? [] : self.commands(on: layout, cardsHeight: cardsHeight, hasStrip: hasStrip).union(tools)
                .union(hasSharedKeys ? [.modifier(.shift)] : [])
            let trackpad = sharesSurface ? layout.trackpadRegions : hasSharedKeys ? Array(layout.trackpadRegions.prefix(1)) : [whole]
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
                    TrackpadSurface(hasHint: proxy.size.width >= 240, isInCorner: reachesEdge && !hasStrip && !hasSharedKeys,
                                    notch: notch?.size, afterNotch: notch.map { whole.width - $0.maxX } ?? 0).transition(.opacity)
                    if hasSharedKeys { SharedPadKeys(session: session, layout: layout).transition(.opacity) }
                }
                InputCapture(
                    session: session,
                    surface: .deck,
                    accessibilityLabel: String(localized: "Trackpad"),
                    accessibilityHint: String(localized: "Tap to click. Tap with two fingers to right-click. Slide two fingers to scroll."),
                    deckLayout: layout,
                    deckShowsKeys: sharesSurface || hasSharedKeys,
                    trackpadFrames: trackpad.map(CGRect.init)
                )
                if isCompactApps, let pad = layout.trackpadRegions.first {
                    FullPageButton(session: session) { samples in
                        session.setDeckLayout(layout, showsKeys: true)
                        session.pointing { session.handleTouches(samples, on: .deck, hitTested: true) }
                    }
                        .placed(at: DeckLayout.fullPageButton(in: pad))
                        .opacity(1 - growth)
                }
                if let shared, shared.showsPaste { SharedPadPaste(session: session, layout: layout).placed(at: shared.paste) }
            }
            .coordinateSpace(SharedPadKeys.space)
            // DeckLayout measures Mac keys and their touch targets from the same physical left edge.
            .transformEnvironment(\.layoutDirection) { direction in
                if showsKeys || hasSharedKeys { direction = .leftToRight }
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
    /// Its lower corners are near the screen's.
    var bottomRadius: CGFloat?
    /// It reaches the screen's own rounded corner, and follows it.
    var isInCorner = false
    /// Shift and Paste have this much of its upper right corner.
    var notch: ViewSize?
    /// Usable trackpad beyond Paste when the accessory is narrower than the keyboard.
    var afterNotch: CGFloat = 0
    @AppStorage(TrackpadHint.usedKey) private var isUsed = false
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let radius = KeyTone.surfaceRadius
        let shape = PadShape(radius: radius, bottomRadius: bottomRadius ?? radius, cornerRadius: isInCorner ? 46 : radius,
                             notch: notch.map { CGSize(width: $0.width, height: $0.height) }, afterNotch: afterNotch)
        shape
            .fill(.primary.opacity(0.035))
            .overlay { shape.stroke(.primary.opacity(contrast == .increased ? 0.6 : 0.09), lineWidth: 1) }
            .overlay { if hasHint, !isUsed { TrackpadHint().transition(.opacity) } }
            .animation(.easeOut(duration: 0.3), value: isUsed)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// A rounded rectangle, less a rounded step in its upper right corner.
private struct PadShape: Shape {
    let radius: CGFloat
    let bottomRadius: CGFloat
    let cornerRadius: CGFloat
    let notch: CGSize?
    let afterNotch: CGFloat

    func path(in rect: CGRect) -> Path {
        guard let notch, rect.width > notch.width + afterNotch + 2 * radius, rect.height > notch.height + 2 * radius else {
            return UnevenRoundedRectangle(topLeadingRadius: radius, bottomLeadingRadius: bottomRadius, bottomTrailingRadius: bottomRadius,
                                          topTrailingRadius: cornerRadius).path(in: rect)
        }
        let step = CGPoint(x: rect.maxX - afterNotch - notch.width, y: rect.minY + notch.height)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + radius))
        path.addArc(tangent1End: rect.origin, tangent2End: CGPoint(x: step.x, y: rect.minY), radius: radius)
        path.addArc(tangent1End: CGPoint(x: step.x, y: rect.minY), tangent2End: step, radius: 12)
        path.addArc(tangent1End: step, tangent2End: CGPoint(x: rect.maxX, y: step.y), radius: 12)
        if afterNotch > 0 {
            let end = CGPoint(x: rect.maxX - afterNotch, y: step.y)
            let upper = CGPoint(x: end.x, y: rect.minY)
            let corner = CGPoint(x: rect.maxX, y: rect.minY)
            path.addArc(tangent1End: end, tangent2End: upper, radius: 12)
            path.addArc(tangent1End: upper, tangent2End: corner, radius: min(12, afterNotch / 2))
            path.addArc(tangent1End: corner, tangent2End: CGPoint(x: rect.maxX, y: rect.maxY), radius: min(cornerRadius, afterNotch / 2))
        } else {
            path.addArc(tangent1End: CGPoint(x: rect.maxX, y: step.y), tangent2End: CGPoint(x: rect.maxX, y: rect.maxY), radius: 12)
        }
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.maxY), radius: bottomRadius)
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: rect.origin, radius: bottomRadius)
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
