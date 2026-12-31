// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopSimulated

/// A simulated Mac that locks a moment after the viewer connects, as a Mac's lock screen reports
/// itself: the lock-screen flag, and a secure text field with focus. It unlocks once its password has
/// been typed and Return pressed, and not before.
struct ScriptedLockScreen: Sendable {
    var password: String
    /// How long after connecting the screen locks.
    var delay: Duration = .seconds(2)
    /// The desktop that locks. One like this doesn't tell the session, and is asked over SSH.
    var desktop: ScriptedHyprland?
    /// The Mac that locks, which can be asked over SSH too. As for an ordinary lock, it tells the session only of
    /// a secure text field.
    var mac: ScriptedMac?
    /// An app's password field instead of a lock screen. It takes any password.
    var isAppsField = false
    /// The field closes by itself this long after it got focus, and opens again a little later.
    var closes: Duration?
    /// Its displays sleep, and wake for the first input in this time. Until then it loses all of it.
    var wakes: Duration?

    func play(on session: SimulatedSession) {
        Task { [weak session, self] in
            try? await Task.sleep(for: delay)
            // The session is held only for a moment at a time, so one let go of ends this too.
            var seen: Int
            do {
                guard let session, !session.state.isDisconnected else { return }
                set(isLocked: true, on: session)
                if wakes != nil { session.simulateTakingInput(false) }
                seen = session.receivedInput.count
            }
            if let wakes {
                while session?.receivedInput.count == seen { try? await Task.sleep(for: .milliseconds(50)) }
                try? await Task.sleep(for: wakes)
                session?.simulateTakingInput(true)
                seen = session?.receivedInput.count ?? 0
            }
            var typed = ""
            var end = closes.map { ContinuousClock.now + $0 }
            while true {
                try? await Task.sleep(for: .milliseconds(100))
                guard let session, !session.state.isDisconnected else { return }
                if let closes, let closed = end, .now >= closed {
                    unlock(session)
                    try? await Task.sleep(for: .seconds(6))
                    set(isLocked: true, on: session)
                    end = .now + closes
                }
                let input = session.receivedInput
                for event in input.dropFirst(seen) {
                    switch event {
                    case .text(let text):
                        for character in text {
                            if character.isNewline {
                                if typed == password || isAppsField { return unlock(session) }
                                typed = ""
                            } else {
                                typed.append(character)
                            }
                        }
                    case .key(let key) where key.phase == .down && !key.modifiers.hasCommand && !key.modifiers.hasControl:
                        switch key.key {
                        case .returnOrEnter?, .keypadEnter?:
                            if typed == password || isAppsField { return unlock(session) }
                            typed = ""
                        case .escape?:
                            typed = ""
                        case .deleteBackward?:
                            if !typed.isEmpty { typed.removeLast() }
                        default:
                            if let characters = key.characters, key.key?.modifier == nil { typed += characters }
                        }
                    default:
                        break
                    }
                }
                seen = input.count
            }
        }
    }

    private func unlock(_ session: SimulatedSession) {
        set(isLocked: false, on: session)
    }

    private func set(isLocked: Bool, on session: SimulatedSession) {
        if let desktop { return desktop.change { $0.isLocked = isLocked } }
        if isAppsField {
            mac?.change { $0.asksForPassword = isLocked }
            return session.simulateNotice(.remoteSecureInput(isLocked))
        }
        if let mac {
            mac.change { $0.isLocked = isLocked }
            return session.simulateNotice(.remoteSecureInput(isLocked))
        }
        let notices: [SessionNotice] = [.remoteScreenLocked(isLocked), .remoteSecureInput(isLocked)]
        for notice in isLocked ? notices : notices.reversed() { session.simulateNotice(notice) }
    }
}
