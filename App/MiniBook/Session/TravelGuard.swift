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
    /// The same toolbar handle for both guards. The keys have no handle of their own.
    private var shape: ToolbarShape
    private let targetShape: ToolbarShape
    private let pickedUp: Bool
    private let isSent: Bool
    /// The panels' own, which can go over the toolbar's place.
    private let move: PanelMove?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(_ target: CGRect, shape: ToolbarShape, pickedUp: Bool, isSent: Bool, move: PanelMove?) {
        self.pickedUp = pickedUp
        (place, self.target, self.shape, targetShape, self.isSent, self.move) = (target, target, shape, shape, isSent, move)
    }

    nonisolated var animatableData: AnimatablePair<CGRect.AnimatableData, AnimatablePair<CGPoint.AnimatableData, CGFloat>> {
        get { AnimatablePair(place.animatableData, AnimatablePair(shape.handle.animatableData, shape.angle)) }
        set {
            place.animatableData = newValue.first
            shape.handle.animatableData = newValue.second.first
            shape.angle = newValue.second.second
        }
    }

    var body: some View {
        Gate(place: place, target: target, handle: ToolbarShape.visibleHandle(moving: shape, target: targetShape, reduceMotion: reduceMotion),
             pickedUp: pickedUp, isSent: isSent, move: move)
            .accessibilityHidden(true)
    }

    private struct Gate: UIViewRepresentable {
        let place: CGRect, target: CGRect
        let handle: ToolbarShape?
        let pickedUp: Bool
        let isSent: Bool
        let move: PanelMove?

        func makeUIView(context: Context) -> GateView { GateView() }
        func updateUIView(_ view: GateView, context: Context) {
            (view.place, view.handle, view.move) = (place, handle, move)
            view.pickedUp = pickedUp
            view.note(place, to: target, isSent: isSent)
        }
        static func dismantleUIView(_ view: GateView, coordinator: ()) { view.stop() }
    }

    final class GateView: UIView {
        var travel = ToolbarTravel(limit: Animation.controlsTime + 1.7)
        var place = CGRect.zero
        var handle: ToolbarShape?
        var pickedUp = false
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
            guard let event, event.type == .touches else { return nil }
            let isEarly = place.contains(point) && move?.refuses(point, at: event.timestamp) == true
            return travel.intercepts(point, at: event.timestamp, handle: handle, pickedUp: pickedUp, panelRefuses: isEarly) ? self : nil
        }
    }
}
