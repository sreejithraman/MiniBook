// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Synchronization

/// The High Performance streams this device has just let go of, by computer.
///
/// A Mac has one such stream to give, and takes a moment to free it: the connection has to finish
/// closing here, and then the Mac puts its displays back. A session opened meanwhile is told that
/// another viewer has the stream, though that viewer was this device.
public final class RecentStreams: Sendable {
    /// How long after a session's end the Mac may still count it. Closing takes a few seconds, and
    /// longer over a network that has just dropped.
    static let window = 60.0

    private let endings = Mutex<[UUID: Double]>([:])

    public init() {}

    /// `uptime` is ``AppClock/uptime``.
    func ended(with computer: UUID, at uptime: Double) {
        endings.withLock { $0[computer] = uptime }
    }

    func mayLinger(with computer: UUID, at uptime: Double) -> Bool {
        endings.withLock { $0[computer] }.map { uptime - $0 < Self.window } ?? false
    }
}

/// What the ladder does when the Mac's High Performance stream is taken: if this device may be the
/// one still holding it, waits for the Mac to free it and asks again before settling for less.
struct OwnStreamWait: Sendable {
    static let pause: Duration = .seconds(2)
    static let maximumRetries = 2

    var mayBeOwn: @Sendable () -> Bool
    var clock: any AppClock
}
