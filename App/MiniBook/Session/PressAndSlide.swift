// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import UIKit

/// A control with more in it than a tap: held for a moment, or slid, it opens under the finger, and
/// lifting the finger closes it again. The zoom control and the switch between the keyboard, the
/// trackpad and the map work this way, so that one habit does for all of them, and so does the toolbar's handle.
///
/// It opens where the finger came down. Locations are in `space`. The control says what it is to VoiceOver itself.
struct PressAndSlide: UIGestureRecognizerRepresentable {
    enum Phase { case tapped, opened, moved, lifted, cancelled }

    let space: NamedCoordinateSpace
    /// Off, only sliding opens it, and one held still is as good as tapped. With ``opensOnSlide`` off
    /// too, a hold is nothing: it may be someone reading the control's name.
    var opensOnHold = true
    /// Off, a finger that moves before it opens is left to what is around the control. The toolbar's handle
    /// is held before it moves anything, so that a swipe that begins there stays the system's.
    var opensOnSlide = true
    /// At the largest text sizes, iOS shows the name of what a finger is held on, and of all it passes. Not while this has the finger.
    var hidesLargeContent = false
    @Binding var isPressed: Bool
    let onChange: (Phase, CGPoint) -> Void

    func makeUIGestureRecognizer(context: Context) -> PressAndSlideRecognizer {
        PressAndSlideRecognizer()
    }

    func updateUIGestureRecognizer(_ recognizer: PressAndSlideRecognizer, context: Context) {
        recognizer.onPress = { isPressed = $0 }
        recognizer.opensOnHold = opensOnHold
        recognizer.opensOnSlide = opensOnSlide
        recognizer.hidesLargeContent = hidesLargeContent
    }

    func handleUIGestureRecognizerAction(_ recognizer: PressAndSlideRecognizer, context: Context) {
        let location = context.converter.location(in: space)
        switch recognizer.state {
        case .began:
            let travel = recognizer.travel
            onChange(.opened, CGPoint(x: location.x - travel.width, y: location.y - travel.height))
            if travel != .zero { onChange(.moved, location) }
        case .changed: onChange(.moved, location)
        case .ended: onChange(recognizer.isTap ? .tapped : .lifted, location)
        case .cancelled: onChange(.cancelled, location)
        default: break
        }
    }
}

extension View {
    func pressAndSlide(_ gesture: PressAndSlide) -> some View { keepsItsTouches().gesture(gesture) }

    /// For a control with a gesture of its own, over a button that does nothing. SwiftUI gives a `Button` the touches just
    /// outside it, as far as 14 points into a neighbour that is not one and further under a wide fingertip, and the control
    /// has to keep its own.
    func keepsItsTouches() -> some View {
        background { Button {} label: { Color.clear.contentShape(.rect) }.buttonStyle(.plain)
                .accessibilityElement(children: .ignore).accessibilityHidden(true) }
    }
}

final class PressAndSlideRecognizer: UIGestureRecognizer {
    /// Longer than a tap, shorter than a menu's press.
    static let hold = Duration.milliseconds(350)
    /// How far a finger that is held still may stray.
    static let slop: CGFloat = 6

    var onPress: (Bool) -> Void = { _ in }
    var opensOnHold = true
    var opensOnSlide = true
    var hidesLargeContent = false
    private weak var largeContent: UIGestureRecognizer?
    private(set) var isTap = false
    /// From where the finger came down.
    private(set) var travel = CGSize.zero
    private var start = CGPoint.zero
    private var timer: Task<Void, Never>?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard numberOfTouches == 1, timer == nil, let touch = touches.first else {
            for touch in touches { ignore(touch, for: event) }
            return
        }
        start = touch.location(in: nil)
        if hidesLargeContent {
            let views = sequence(first: view ?? touch.view, next: { $0?.superview }).compactMap(\.self)
            largeContent = views.lazy.flatMap(\.interactions).compactMap { $0 as? UILargeContentViewerInteraction }.first?.gestureRecognizerForExclusionRelationship
            largeContent?.isEnabled = false
        }
        onPress(true)
        timer = Task { [weak self] in
            try? await Task.sleep(for: Self.hold)
            guard let self, !Task.isCancelled, self.state == .possible else { return }
            if self.opensOnHold { self.state = .began } else if !self.opensOnSlide { self.state = .failed }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = touches.first else { return }
        let point = touch.location(in: nil)
        travel = CGSize(width: point.x - start.x, height: point.y - start.y)
        guard state == .possible else {
            state = .changed
            return
        }
        if hypot(travel.width, travel.height) > Self.slop { state = opensOnSlide ? .began : .failed }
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
        largeContent?.isEnabled = true
        largeContent = nil
        timer?.cancel()
        timer = nil
        isTap = false
        travel = .zero
        onPress(false)
    }

    // The button under it takes the same tap, and once open it has the finger until it lifts.
    override func canBePrevented(by recognizer: UIGestureRecognizer) -> Bool { false }
}
