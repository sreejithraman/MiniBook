// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

import RemoteDesktopCore
import Synchronization

/// The events collected from one session, in order, each until it is taken. Filled off the main actor and emptied on
/// it. Events the collector hasn't received yet aren't here.
final class ArrivedEvents: Sendable {
    /// The connection attempt that the session came from.
    let attempt: Int
    private let events = Mutex<[SessionEvent]>([])

    init(attempt: Int) { self.attempt = attempt }

    var count: Int { events.withLock { $0.count } }

    func append(_ event: SessionEvent) { events.withLock { $0.append(event) } }

    func next() -> SessionEvent? { events.withLock { $0.isEmpty ? nil : $0.removeFirst() } }
}
