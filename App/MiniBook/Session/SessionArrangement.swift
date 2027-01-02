// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later
// Modified 2026-12-13 for MiniBook.

import SwiftUI
import MiniBookKit

/// Arranges the remote display and the input deck.
///
/// The deck overlays the remote display until the device folds like a laptop. Then each gets its
/// own pane. Both layouts use the same renderer and keep input state in the session model.
struct SessionArrangement<Stage: View, Deck: View>: View {
    var foldOverride: FoldOverride?
    /// Told the pose whenever it changes, so that bars outside the arrangement can follow it.
    var onPoseChange: (FoldContext.Pose) -> Void = { _ in }
    /// Full screen puts the clock away.
    var isFullScreen = false
    @ViewBuilder var stage: Stage
    @ViewBuilder var deck: Deck
    @State private var covered = CoveredArea()
    @Environment(\.scenePhase) private var scenePhase
    /// The one report to wait for.
    @State private var wait: Wait?

    private struct Wait: Equatable {
        let area: CoveredArea
        let delay: Duration
    }

    private struct Report: Equatable {
        let regions: [CGRect]?
        let screen: CoveredArea.Screen
        let isInFront: Bool
    }

    private func context(_ proxy: GeometryProxy) -> FoldContext {
        if let foldOverride { return FoldContext.simulated(foldOverride, in: proxy.size) }
        var context = FoldContext.resolve(proxy)
        (context.occlusions, context.leastOcclusions) = (covered.regions, covered.least)
        if #available(iOS 27.1, *) { context.isAwaitingOcclusions = covered.regions == nil }
        return context
    }

    var body: some View {
        GeometryReader { proxy in
            let context = context(proxy)
            // A crossfade would keep two stages alive during rotation. The outgoing one can
            // reclaim keyboard focus and overwrite the new pane's last size.
            Group {
                if foldOverride != nil {
                    SimulatedFoldArrangement(context: context) { stage } deck: { deck }
                } else if context.pose == .docked {
                    // Laid out here from the reported fold rather than by the overlay style's own
                    // transition, which on iPhone Duo leaves the deck filling the screen, its top empty.
                    DockedArrangement(context: context) { stage } deck: { deck }
                        .environment(\.foldContext, context)
                        .transition(.identity)
                } else {
                    systemArrangement
                        .environment(\.foldContext, context)
                        .transition(.identity)
                }
            }
            .onChange(of: context.pose, initial: true) { _, pose in onPoseChange(pose) }
        }
        .background {
            GeometryReader { screen in
                let report = Report(regions: FoldContext.occlusions(in: screen), screen: .init(size: screen.size, isFullScreen: isFullScreen), isInFront: scenePhase == .active)
                Color.clear
                    .onChange(of: report, initial: true) { _, new in
                        let delay = covered.report(new.regions, on: new.screen, isInFront: new.isInFront)
                        wait = delay.map { Wait(area: covered, delay: $0) }
                    }
                    .task(id: wait) {
                        guard let wait, (try? await Task.sleep(for: wait.delay)) != nil else { return }
                        covered.settle()
                        self.wait = nil
                    }
            }
            // From right to left iOS gives the regions turned round, and the layout measures from the left.
            .environment(\.layoutDirection, .leftToRight)
            .ignoresSafeArea()
        }
        // The stand-in's fold is half the height offered here; a real fold does not move when a
        // keyboard comes up.
        .ignoresSafeArea(foldOverride == nil ? [] : .keyboard)
    }

    @ViewBuilder
    private var systemArrangement: some View {
        if #available(iOS 27.1, *) {
            ArrangementView {
                deck.overlayArrangementEdge(.bottom)
            } secondary: {
                stage
            }
            .arrangementViewStyle(.overlay.axes(.vertical))
        } else {
            ZStack {
                stage
                deck
            }
        }
    }
}

/// A stand-in for the hinge, selected with `-MiniBookFoldOverride` for tests that cannot move the
/// fold. Lays the panes out as the system is *expected* to when the device is
/// partly open, and labels itself on screen. It tests this app's layout, not the system's.
private struct SimulatedFoldArrangement<Stage: View, Deck: View>: View {
    let context: FoldContext
    @ViewBuilder var stage: Stage
    @ViewBuilder var deck: Deck

    var body: some View {
        Group {
            switch context.pose {
            case .docked:
                DockedArrangement(context: context) { stage } deck: { deck }
            case .book, .flat:
                ZStack {
                    stage
                    deck
                    if let division = context.division {
                        foldLine
                            .frame(width: division.width)
                            .allowsHitTesting(false)
                    }
                }
            }
        }
        .environment(\.foldContext, context)
        .overlay(alignment: .top) {
            Text("Simulated fold")
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(.yellow, in: .capsule)
                .foregroundStyle(.black)
                .padding(.top, 4)
                .accessibilityIdentifier("simulated-fold-label")
        }
    }

    private var foldLine: some View {
        Rectangle()
            .fill(.black)
            .overlay { Rectangle().fill(.white.opacity(0.18)).frame(width: context.pose == .docked ? nil : 1, height: context.pose == .docked ? 1 : nil) }
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }
}

/// The laptop pose: the remote display in the pane above the fold, the input deck in the pane below,
/// the fold itself left black. The panes come from the fold's frame, so each view is offered exactly
/// its pane whatever the system's own arrangement would have done.
private struct DockedArrangement<Stage: View, Deck: View>: View {
    let context: FoldContext
    @ViewBuilder var stage: Stage
    @ViewBuilder var deck: Deck

    var body: some View {
        GeometryReader { proxy in
            let fold = context.division ?? CGRect(x: 0, y: proxy.size.height / 2 - 6, width: proxy.size.width, height: 12)
            let deckTop = proxy.safeAreaInsets.top + fold.maxY
            let clearSides: Edge.Set = context.occlusions?.allSatisfy { $0.maxY <= deckTop } == true ? .horizontal : []
            VStack(spacing: 0) {
                stage
                    .frame(height: max(0, fold.minY))
                    .clipped()
                Color.black
                    .frame(height: max(0, fold.height))
                    .accessibilityHidden(true)
                deck
                    .frame(maxHeight: .infinity)
                    .ignoresSafeArea(.container, edges: clearSides)
            }
        }
        // The panes are the fold's, whatever comes up over them: a system keyboard covers the deck
        // rather than squeeze both panes into what it leaves above itself.
        .ignoresSafeArea(.keyboard)
    }
}
