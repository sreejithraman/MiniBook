// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Foundation
public import RemoteDesktopCore
import Synchronization

/// The Macs this device has just left, by computer.
///
/// When its last viewer leaves, macOS 27.3 throws out whoever has connected since, and lets nobody in
/// for 8 seconds: it takes the end of its own Live Activity for somebody there ending the session. How
/// soon that comes varies, and is mostly over in ``hold``. See
/// Docs/protocol/apple-screen-sharing.md, "Opening a Mac again straight after leaving it".
public final class RecentDepartures: Sendable {
    /// How long after a session's end a new one waits. High Performance takes longer to close.
    static let hold = 2.0
    static let highPerformanceHold = 5.0
    /// How long a Mac that has thrown a connection out goes on doing so, and a little more.
    static let block: Duration = .seconds(8.2)
    /// How long after a session's end a connection the Mac closes may have been closed for this. One with
    /// its display off can take 10 seconds to get to it.
    static let window = 20.0

    private struct Departure {
        var left: Double
        /// When a new connection may be made.
        var opensAt: Double
        var hasTurnedAway = false
    }

    private let departures = Mutex<[UUID: Departure]>([:])

    public init() {}

    /// `uptime` is ``AppClock/uptime``.
    func left(_ computer: UUID, mode: SessionMode, at uptime: Double) {
        let hold = mode == .highPerformance ? Self.highPerformanceHold : Self.hold
        departures.withLock { $0[computer] = Departure(left: uptime, opensAt: uptime + hold) }
    }

    /// The Mac let this device in again: what it closes from now on, it has another reason to.
    func forget(_ computer: UUID) {
        departures.withLock { $0[computer] = nil }
    }

    /// How long a new connection has to wait.
    func timeLeft(for computer: UUID, at uptime: Double) -> Duration {
        departures.withLock { $0[computer] }.map { .seconds(max(0, $0.opensAt - uptime)) } ?? .zero
    }

    /// The Mac closed a new connection without a word. Whether it may have done so only because this device
    /// has just left it, which is assumed once: then a new connection has to wait for ``block``.
    func turnedAway(from computer: UUID, at uptime: Double) -> Bool {
        departures.withLock { departures in
            guard let departure = departures[computer], !departure.hasTurnedAway, uptime - departure.left < Self.window else { return false }
            departures[computer]?.hasTurnedAway = true
            departures[computer]?.opensAt = uptime + Self.block / .seconds(1)
            return true
        }
    }
}

/// What the ladder does when a Mac this device has just left closes its new connection: waits until the
/// Mac lets it in again, and tries once more.
struct LastSessionWait: Sendable {
    /// See ``RecentDepartures/turnedAway(from:at:)``.
    var isStillClosing: @Sendable () -> Bool
    /// Called when the ladder steps down to another mode: the rung it gives up was a session too.
    var hasLeft: @Sendable (SessionMode) -> Void
    var clock: any AppClock
}
