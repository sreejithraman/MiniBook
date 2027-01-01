// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import UIKit

/// Where a finger last came down in the window. VoiceOver's actions and keys leave nothing here.
@MainActor final class LastTouch {
    struct Landing: Equatable {
        let place: CGPoint
        let time: TimeInterval
    }

    /// How long a tap can be the second of two quick ones.
    nonisolated static let repeatTime = slowForTests ?? .milliseconds(400)
    /// The same where a panel opened under the finger. Longer, as a panel takes longer to come. Keep the two apart.
    nonisolated static let panelOpenerTime = slowForTests ?? .milliseconds(600)
    /// The same for the Return button after a password.
    nonisolated static let returnTime = slowForTests ?? .milliseconds(600)

    /// How long the toolbar's handle waits once the toolbar has made room for iOS's keyboard, in seconds.
    nonisolated static let handleTime: TimeInterval = {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-MiniBookHandleWaitIsLong") { return 10 }
        #endif
        return 0.6
    }()

    nonisolated private static var slowForTests: Duration? {
        #if DEBUG
        // UI tests can't tap again that fast.
        if ProcessInfo.processInfo.arguments.contains("-MiniBookRepeatTapIsSlow") { return .seconds(4) }
        #endif
        return nil
    }

    private var last: Landing?

    fileprivate func land(at place: CGPoint) { last = Landing(place: place, time: ProcessInfo.processInfo.systemUptime) }

    /// `nil` if it was too long ago to have caused what happens now.
    var recent: Landing? { last.flatMap { ProcessInfo.processInfo.systemUptime - $0.time < 1 ? $0 : nil } }
}

/// Tells ``LastTouch`` of every touch in the window that this is in.
struct LastTouchReader: UIViewRepresentable {
    let touch: LastTouch

    func makeUIView(context: Context) -> Probe { Probe(touch: touch) }
    func updateUIView(_ view: Probe, context: Context) {}
    static func dismantleUIView(_ view: Probe, coordinator: ()) { view.stop() }

    final class Probe: UIView {
        private let watcher: Watcher

        init(touch: LastTouch) {
            watcher = Watcher(touch: touch)
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard watcher.view !== window else { return }
            stop()
            window?.addGestureRecognizer(watcher)
        }

        func stop() { watcher.view?.removeGestureRecognizer(watcher) }
    }

    /// It never recognizes anything, so it takes the finger from nobody.
    final class Watcher: UIGestureRecognizer {
        private let touch: LastTouch

        init(touch: LastTouch) {
            self.touch = touch
            super.init(target: nil, action: nil)
            cancelsTouchesInView = false
            delaysTouchesEnded = false
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            if let first = touches.first { touch.land(at: first.location(in: nil)) }
            state = .failed
        }

        override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
        override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
    }
}
