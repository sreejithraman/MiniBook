// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import SwiftUI
import UIKit

/// A clear view over the whole stage that handles touches in the places of a ``ToolbarTravel``. It has the toolbar's animation,
/// also with Reduce Motion, as nobody sees it.
struct TravelGuard: View, Animatable {
    /// Where that part of the toolbar is at this moment.
    private var place: CGRect
    private let target: CGRect
    /// The toolbar itself at this moment. Its handle has a rule of its own. `nil` for the keys' own row, which has none.
    private var shape: ToolbarShape?
    private let targetShape: ToolbarShape?
    private let isSent: Bool
    /// The panels' own, which can go over the toolbar's place.
    private let move: PanelMove?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(_ target: CGRect, shape: ToolbarShape? = nil, isSent: Bool, move: PanelMove?) {
        (place, self.target, self.shape, targetShape, self.isSent, self.move) = (target, target, shape, shape, isSent, move)
    }

    nonisolated var animatableData: AnimatablePair<CGRect.AnimatableData, AnimatablePair<CGPoint.AnimatableData, CGFloat>> {
        get { AnimatablePair(place.animatableData, AnimatablePair(shape?.handle.animatableData ?? .zero, shape?.angle ?? 0)) }
        set {
            place.animatableData = newValue.first
            shape?.handle.animatableData = newValue.second.first
            shape?.angle = newValue.second.second
        }
    }

    var body: some View {
        // With Reduce Motion the toolbar is at its target at once.
        Gate(place: place, target: target, handle: (reduceMotion ? targetShape : shape)?.handleFrame ?? .null, isSent: isSent, move: move)
            .accessibilityHidden(true)
    }

    private struct Gate: UIViewRepresentable {
        let place: CGRect, target: CGRect
        let handle: CGRect
        let isSent: Bool
        let move: PanelMove?

        func makeUIView(context: Context) -> GateView { GateView() }
        func updateUIView(_ view: GateView, context: Context) {
            (view.place, view.handle, view.move) = (place, handle, move)
            view.note(place, to: target, isSent: isSent)
        }
        static func dismantleUIView(_ view: GateView, coordinator: ()) { view.stop() }
    }

    final class GateView: UIView {
        var travel = ToolbarTravel(limit: Animation.controlsTime + 1.7)
        var place = CGRect.zero
        var handle = CGRect.null
        var move: PanelMove?
        private var link: CADisplayLink?
        private var frames = 0

        func note(_ place: CGRect, to target: CGRect, isSent: Bool) {
            let wasUnseen = travel.isUnseen
            travel.note(place, to: target, isSent: isSent, at: ProcessInfo.processInfo.systemUptime)
            guard travel.isUnseen else { return stop() }
            if wasUnseen, link != nil { return }
            frames = 0
            link = CADisplayLink(target: self, selector: #selector(tick))
            link?.add(to: .main, forMode: .common)
        }

        func stop() {
            link?.invalidate()
            link = nil
        }

        /// The first comes before what has changed is on the screen.
        @objc private func tick() {
            frames += 1
            guard frames > 1 else { return }
            travel.isDrawn(at: ProcessInfo.processInfo.systemUptime)
            stop()
        }

        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            // Not the pointer as it passes, nor what accessibility asks.
            guard let event, event.type == .touches, !handle.contains(point) else { return nil }
            let isEarly = place.contains(point) && move?.refuses(point, at: event.timestamp) == true
            return isEarly || travel.refuses(point, at: event.timestamp) ? self : nil
        }
    }
}
