// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import UIKit

/// Whether a finger on a panel's tiles or rows drags them. A slow drag scrolls a SwiftUI scroll view
/// without letting go of the button or switch under the finger, which then acts when the finger lifts.
@MainActor final class RowFinger {
    private var isDown = false
    private var hasMoved = false
    private var lifted: TimeInterval = 0
    /// About as far as a finger goes before a scroll view scrolls. Only up and down: a switch can be slid.
    private static let slop: CGFloat = 10

    /// Also just after it lifts, as that is when a button acts. The next touch starts afresh.
    var isDragging: Bool { hasMoved && (isDown || ProcessInfo.processInfo.systemUptime - lifted < 0.3) }

    func land() { (isDown, hasMoved) = (true, false) }
    func move(from start: CGPoint, to point: CGPoint) { if abs(point.y - start.y) > Self.slop { hasMoved = true } }
    func lift() { if isDown { (isDown, lifted) = (false, ProcessInfo.processInfo.systemUptime) } }
}

extension EnvironmentValues {
    /// Of the panel that the rows are in, if it watches it.
    @Entry var rowFinger: RowFinger?
}

/// Tells ``RowFinger`` of every touch on what this is in the background of.
struct RowFingerReader: UIViewRepresentable {
    let finger: RowFinger

    func makeUIView(context: Context) -> Probe { Probe(finger: finger) }
    func updateUIView(_ view: Probe, context: Context) {}
    static func dismantleUIView(_ view: Probe, coordinator: ()) { view.stop() }

    final class Probe: UIView {
        private let watcher: Watcher

        init(finger: RowFinger) {
            watcher = Watcher(finger: finger)
            super.init(frame: .zero)
            watcher.area = self
            isUserInteractionEnabled = false
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return stop() }
            let controller = sequence(first: self as UIResponder, next: \.next).first { $0 is UIViewController } as? UIViewController
            guard let view = controller?.view, watcher.view !== view else { return }
            stop()
            view.addGestureRecognizer(watcher)
        }

        func stop() {
            watcher.view?.removeGestureRecognizer(watcher)
            watcher.finger.lift()
        }
    }

    /// It never recognizes anything, so it takes the finger from nobody.
    final class Watcher: UIGestureRecognizer {
        let finger: RowFinger
        weak var area: UIView?
        /// Where each finger that is down landed. One can rest while another drags.
        private var starts: [UITouch: CGPoint] = [:]

        init(finger: RowFinger) {
            self.finger = finger
            super.init(target: nil, action: nil)
            cancelsTouchesInView = false
            delaysTouchesEnded = false
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            // The view it is on is all of the session.
            let own = touches.filter { touch in area.map { $0.bounds.contains(touch.location(in: $0)) } ?? false }
            if starts.isEmpty { if own.isEmpty { return } else { finger.land() } }
            for touch in own { starts[touch] = touch.location(in: nil) }
        }

        // On the screen: the row can go along with the finger.
        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
            for touch in touches { if let start = starts[touch] { finger.move(from: start, to: touch.location(in: nil)) } }
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
            touchesMoved(touches, with: event)
            lift(touches)
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
            lift(touches)
        }

        private func lift(_ touches: Set<UITouch>) {
            for touch in touches { starts[touch] = nil }
            if starts.isEmpty { state = .failed }
        }

        override func reset() {
            super.reset()
            starts = [:]
            finger.lift()
        }

        override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
        override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
    }
}

/// A button that a finger dragging the rows does not press.
struct RowPressStyle<Look: ButtonStyle>: PrimitiveButtonStyle {
    let finger: RowFinger
    let look: Look

    func makeBody(configuration: Configuration) -> some View {
        Button(role: configuration.role) { if !finger.isDragging { configuration.trigger() } } label: { configuration.label }
            .buttonStyle(look)
    }
}
