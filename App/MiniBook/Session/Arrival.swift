// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import UIKit

/// In the background of what moves into place: says when it is drawn there, frame by frame, and when it is gone. Neither is
/// guessed from how long the animation should take.
struct ArrivalReader: UIViewRepresentable {
    /// When it set out, if it is on its way.
    var start: TimeInterval?
    /// In the window.
    var target: CGRect
    let onArrival: (_ start: TimeInterval) -> Void
    let onRemoval: () -> Void

    func makeCoordinator() -> Removal { Removal() }
    func makeUIView(context: Context) -> Probe { Probe() }
    func updateUIView(_ view: Probe, context: Context) {
        (view.target, view.onArrival) = (target, onArrival)
        view.start = start
        context.coordinator.report = onRemoval
    }
    static func dismantleUIView(_ view: Probe, coordinator: Removal) {
        view.start = nil
        // Not while the views are being updated.
        Task { coordinator.report() }
    }

    @MainActor final class Removal { var report: () -> Void = {} }

    final class Probe: UIView {
        var target = CGRect.zero
        var onArrival: (TimeInterval) -> Void = { _ in }
        private var link: CADisplayLink?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        var start: TimeInterval? {
            didSet {
                guard start != oldValue else { return }
                link?.invalidate()
                link = start == nil ? nil : CADisplayLink(target: self, selector: #selector(look))
                link?.add(to: .main, forMode: .common)
            }
        }

        @objc private func look() {
            guard let start, isThere else { return }
            self.start = nil
            onArrival(start)
        }

        private var isThere: Bool {
            guard let window else { return false }
            let shown = layer.presentation() ?? layer
            let place = shown.convert(shown.bounds, to: window.layer.presentation() ?? window.layer)
            return zip([place.minX, place.maxX, place.minY, place.maxY], [target.minX, target.maxX, target.minY, target.maxY]).allSatisfy { abs($0 - $1) < 2 }
        }
    }
}
