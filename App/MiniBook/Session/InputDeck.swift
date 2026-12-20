// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later
// Modified 2026-12-12. Adapt session controls to the fold and full-screen desktop.

import RemoteDesktopCore
import RemoteDesktopInteraction
import SwiftUI
import MiniBookKit

/// The lower pane of a session: a trackpad, with or without the Mac keyboard on it.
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

    private var isDocked: Bool { fold.pose == .docked }

    var body: some View {
        let surface = isDocked ? session.uiState.deckSurface : session.shownDeckSurface
        GeometryReader { proxy in
            let size = ViewSize(width: proxy.size.width, height: proxy.size.height)
            let division = fold.pose == .book ? fold.division : nil
            let bookFold = division.map { Double($0.minX)..<Double($0.maxX) }
            let width = DeckLayout.sidePanelWidth(in: size, bookFold: bookFold).map { CGFloat($0) }
            let height = width == nil ? CGFloat(DeckLayout.panelHeight(availableHeight: size.height)) : nil
            let alignment: Alignment = width == nil ? .bottom : .trailing
            let overlap = EdgeInsets(top: 0, leading: 0, bottom: height.map { $0 + proxy.safeAreaInsets.bottom } ?? 0,
                                     trailing: width.map { $0 + (division?.width ?? 0) + proxy.safeAreaInsets.trailing } ?? 0)
            // Reserve the deck's space across reconnects, even while the panel itself is hidden.
            // The new arrangement can mount before the session has finished undocking.
            let reserved = !isDocked && session.uiState.hasOverlayDeck
                ? ViewInsets(overlap, layoutDirection: layoutDirection) : .zero
            ZStack {
                if isDocked {
                    VStack(spacing: 0) {
                        ControlStrip(session: session)
                        DeckPanel(session: session, surface: surface ?? .keyboard, docked: true)
                            .disabled(!session.acceptsInput)
                    }
                    .background(Color(uiColor: .secondarySystemBackground))
                } else if let surface {
                    DeckPanel(session: session, surface: surface)
                        .allowsHitTesting(isSettled)
                        .frame(width: width, height: height)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
                        .transition(.move(edge: width == nil ? .bottom : .trailing))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(reduceMotion ? nil : .snappy, value: surface != nil)
            .allowsHitTesting(isDocked || surface != nil)
            .overlay(alignment: alignment) {
                if !isDocked, !isSettled {
                    Color.clear.contentShape(.rect).onTapGesture {}.frame(width: width, height: height)
                }
            }
            // The outgoing panel can still change size while sliding away.
            .onChange(of: reserved, initial: true) { _, insets in session.setDeckOverlap(insets) }
        }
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

/// What the deck draws: the trackpad alone, or the Mac keyboard with a trackpad in whatever room
/// the keys leave beside them. A finger that goes from there into the keys has the whole deck as a
/// trackpad until it lifts: the keys give way to it as the finger nears them, as the system
/// keyboard's do when its space bar is held.
private struct DeckPanel: View {
    let session: SessionModel
    let surface: DeckSurface
    var docked = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { area in
            let trackpadOnly = surface == .trackpad
            let hasMap = docked && session.deckPage == .workspaces && WorkspaceMap.fits(in: area.size.height)
            let hasTools = trackpadOnly && !hasMap && area.size.height >= 120
            VStack(spacing: hasStrip ? DeckLayout.keySpacing : 8) {
                if hasMap {
                    WorkspaceMap(session: session, availableHeight: area.size.height)
                } else if hasStrip {
                    WorkspaceStrip(session: session)
                }
                HStack(spacing: 6) {
                    touchSurface
                    if trackpadOnly, !hasMap, area.size.height >= 200, area.size.width >= 280,
                       session.externalDisplayMode != .externalOnly {
                        TrackpadZoom(session: session)
                    }
                }
                if hasTools {
                    TrackpadTools(session: session, hasStrip: hasStrip)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 8)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Only the background extends under the camera. The keys and their hit regions stay clear.
        .background {
            Color(uiColor: .secondarySystemBackground)
                .ignoresSafeArea()
                .accessibilityElement()
                .accessibilityIdentifier("input-deck")
                .accessibilityHidden(false)
        }
    }

    /// The strip takes the function row's place. fn and the digits still reach F1 to F12.
    private var hasStrip: Bool { docked && session.showsWorkspaceStrip }

    private var touchSurface: some View {
        GeometryReader { proxy in
            let whole = ViewRect(x: 0, y: 0, width: proxy.size.width, height: proxy.size.height)
            let layout = DeckLayout(in: whole.size, docked: docked, functionRow: !hasStrip)
            let growth = session.uiState.deckTrackpadGrowth
            let showsKeys = surface == .keyboard
            let trackpad = showsKeys ? layout.trackpadRegions : [whole]
            ZStack(alignment: .topLeading) {
                if showsKeys {
                    ForEach(layout.trackpadRegions, id: \.self) { region in
                        TrackpadSurface()
                            .overlay {
                                Label("Trackpad", image: .trackpad)
                                    .font(.footnote.weight(.medium))
                                    .foregroundStyle(.secondary)
                                    .accessibilityHidden(true)
                                    .allowsHitTesting(false)
                            }
                            .placed(at: region)
                    }
                    // Faded out, the keys stay: one that is held when the trackpad grows over it is
                    // let go by its own finger. The deck's capture view reads all touches on them.
                    MacKeyboardView(session: session, layout: layout)
                        .placed(at: layout.keys)
                        .opacity(1 - growth)
                        .accessibilityHidden(growth >= 1)
                        .transition(.opacity)
                    if growth > 0 {
                        TrackpadSurface().opacity(growth)
                    }
                } else {
                    TrackpadSurface()
                        .overlay {
                            if proxy.size.height >= 136, proxy.size.width >= 240 {
                                TrackpadHint()
                            }
                        }
                        .transition(.opacity)
                }
                InputCapture(
                    session: session,
                    surface: .deck,
                    accessibilityLabel: String(localized: "Trackpad"),
                    accessibilityHint: String(localized: "Tap to click. Tap with two fingers to right-click. Slide two fingers to scroll."),
                    deckLayout: layout,
                    deckShowsKeys: showsKeys,
                    trackpadFrames: trackpad.map(CGRect.init)
                )
            }
            // DeckLayout measures Mac keys and their touch targets from the same physical left edge.
            .transformEnvironment(\.layoutDirection) { direction in
                if showsKeys { direction = .leftToRight }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: growth)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: showsKeys)
        }
    }
}

private extension View {
    /// Puts the view at `rect` of a top-leading `ZStack`.
    func placed(at rect: ViewRect) -> some View {
        frame(width: rect.width, height: rect.height)
            .offset(x: rect.x, y: rect.y)
    }
}

/// The look of a trackpad on the deck, whatever its size. Touches are the deck's ``InputCapture``'s,
/// which lies over all of it; what it declines goes to the keys, never to this.
private struct TrackpadSurface: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 14)
            .fill(Color(uiColor: .tertiarySystemBackground))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.separator, lineWidth: 0.5) }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The hint sits under the capture view so the entire surface responds to a stroke.
private struct TrackpadHint: View {
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "hand.draw")
                .font(.title2)
                .padding(.bottom, 4)
            Text("Tap to click")
                .font(.subheadline.weight(.medium))
            Text("Slide two fingers to scroll")
                .font(.footnote)
        }
        .multilineTextAlignment(.center)
        .foregroundStyle(Color.supportingText)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
