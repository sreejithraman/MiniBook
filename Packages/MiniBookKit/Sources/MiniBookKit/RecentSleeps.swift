// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Synchronization

/// The Macs this device has just told to sleep, by computer.
///
/// A Mac goes on answering for a moment, and a session opened then is lost with it, whether or not it
/// is the one the Mac was put to sleep from.
public final class RecentSleeps: Sendable {
    /// How long after it was told a Mac may still answer.
    static let window = 10.0

    private let times = Mutex<[UUID: Double]>([:])

    public init() {}

    /// `uptime` is ``AppClock/uptime``.
    func told(_ computer: UUID, at uptime: Double) {
        times.withLock { $0[computer] = uptime }
    }

    /// The Mac was not told after all.
    func forget(_ computer: UUID) {
        times.withLock { $0[computer] = nil }
    }

    /// How long the Mac may still take to fall asleep.
    func timeLeft(for computer: UUID, at uptime: Double) -> Duration {
        times.withLock { $0[computer] }.map { .seconds(max(0, $0 + Self.window - uptime)) } ?? .zero
    }
}
