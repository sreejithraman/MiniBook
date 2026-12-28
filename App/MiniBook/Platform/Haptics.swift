// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import AudioToolbox
import Observation
import MiniBookKit
import RemoteDesktopCore
import RemoteDesktopInteraction
import UIKit

/// Haptics for gesture milestones (click, long-press, drag start).
///
/// Trackpad feedback mimics a Mac trackpad: a crisp tick when the button goes down (click,
/// secondary click, drag start) and a lighter one when it comes up at the end of a drag.
@MainActor
final class GestureHaptics {
    private let press = UIImpactFeedbackGenerator(style: .rigid)
    private let impact = UIImpactFeedbackGenerator(style: .medium)

    func play(_ feedback: InteractionEffect.Feedback) {
        PointerHold.shared.isHolding = feedback == .dragBegan
        switch feedback {
        case .click, .secondaryClick, .dragBegan: press.impactOccurred(intensity: 0.9)
        case .dragEnded: press.impactOccurred(intensity: 0.5)
        case .longPress: impact.impactOccurred()
        }
    }
}

/// Something is being dragged on the remote desktop. Shown as well as felt, for a device or a person without haptics.
@MainActor
@Observable
final class PointerHold {
    static let shared = PointerHold()
    var isHolding = false
}

/// The four-way direction key: a tick as an arrow goes down, a lighter one back in the middle. Repeats, and the
/// finger landing and lifting, are silent.
@MainActor
final class DirectionHaptics {
    private let tick = UISelectionFeedbackGenerator()
    private let release = UIImpactFeedbackGenerator(style: .light)

    func changed(to direction: DirectionSlide.Direction?) {
        if direction != nil { tick.selectionChanged() } else { release.impactOccurred(intensity: 0.35) }
    }
}

/// One brief local response to a confirmed laptop key. System sounds leave the
/// session's audio route alone. They are loaded only if the user opts in.
@MainActor
final class LaptopKeyFeedback {
    private let impact = UIImpactFeedbackGenerator(style: .light)
    private let selection = UISelectionFeedbackGenerator()
    private var sounds: [String: SystemSoundID] = [:]

    init(clicks: Bool) {
        guard clicks else { return }
        for name in ["Key", "Space", "Return", "Delete"] {
            guard let url = Bundle.main.url(forResource: "Click" + name, withExtension: "wav") else { continue }
            var id: SystemSoundID = 0
            if AudioServicesCreateSystemSoundID(url as CFURL, &id) == noErr { sounds[name] = id }
        }
    }

    deinit {
        for id in sounds.values { AudioServicesDisposeSystemSoundID(id) }
    }

    func play(_ key: KeyCode, haptics: Bool) {
        // A modifier changes what is on; any other key is a press.
        if haptics { if key.modifier != nil { selection.selectionChanged() } else { impact.impactOccurred(intensity: 0.45) } }
        let name = switch key {
        case .space: "Space"
        case .returnOrEnter: "Return"
        case .deleteBackward: "Delete"
        default: "Key"
        }
        if let sound = sounds[name] { AudioServicesPlaySystemSound(sound) }
    }
}
