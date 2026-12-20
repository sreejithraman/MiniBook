// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import UIKit

/// A control with more in it than a tap: held for a moment, or slid, it opens under the finger, and
/// lifting the finger closes it again. The zoom control and the switch between the keyboard, the
/// trackpad and the map work this way, so that one habit does for all of them.
///
/// Locations are in `space`. The control says what it is to VoiceOver itself.
struct PressAndSlide: UIGestureRecognizerRepresentable {
    enum Phase { case tapped, opened, moved, lifted, cancelled }

    let space: NamedCoordinateSpace
    @Binding var isPressed: Bool
    let onChange: (Phase, CGPoint) -> Void

    func makeUIGestureRecognizer(context: Context) -> PressAndSlideRecognizer {
        PressAndSlideRecognizer()
    }

    func updateUIGestureRecognizer(_ recognizer: PressAndSlideRecognizer, context: Context) {
        recognizer.onPress = { isPressed = $0 }
    }

    func handleUIGestureRecognizerAction(_ recognizer: PressAndSlideRecognizer, context: Context) {
        let location = context.converter.location(in: space)
        switch recognizer.state {
        case .began: onChange(.opened, location)
        case .changed: onChange(.moved, location)
        case .ended: onChange(recognizer.isTap ? .tapped : .lifted, location)
        case .cancelled: onChange(.cancelled, location)
        default: break
        }
    }
}

final class PressAndSlideRecognizer: UIGestureRecognizer {
    /// Longer than a tap, shorter than a menu's press.
    static let hold = Duration.milliseconds(350)
    /// Less than the drag that moves the toolbar needs, which would otherwise take the finger.
    static let slop: CGFloat = 6

    var onPress: (Bool) -> Void = { _ in }
    private(set) var isTap = false
    private var start = CGPoint.zero
    private var timer: Task<Void, Never>?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard numberOfTouches == 1, timer == nil, let touch = touches.first else {
            for touch in touches { ignore(touch, for: event) }
            return
        }
        start = touch.location(in: nil)
        onPress(true)
        timer = Task { [weak self] in
            try? await Task.sleep(for: Self.hold)
            guard let self, !Task.isCancelled, self.state == .possible else { return }
            self.state = .began
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = touches.first else { return }
        guard state == .possible else {
            state = .changed
            return
        }
        let point = touch.location(in: nil)
        if hypot(point.x - start.x, point.y - start.y) > Self.slop { state = .began }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        isTap = state == .possible
        state = .ended
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        state = state == .possible ? .failed : .cancelled
    }

    override func reset() {
        super.reset()
        timer?.cancel()
        timer = nil
        isTap = false
        onPress(false)
    }

    // Open, it has the finger until it lifts.
    override func canBePrevented(by recognizer: UIGestureRecognizer) -> Bool { state == .possible }
}
