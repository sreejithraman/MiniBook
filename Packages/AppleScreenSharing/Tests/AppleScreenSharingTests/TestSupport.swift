// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

@testable import AppleScreenSharing
import Testing

/// Polls `condition` every 10 ms; records an issue if it is still false after as many tries as fit in
/// `timeout`. On a busy Mac those take longer, as everything waited for does.
func until(_ what: String, timeout: Duration = .seconds(30), _ condition: () -> Bool) async {
    for _ in 0..<Int(timeout / .milliseconds(10)) {
        if condition() { return }
        try? await Task.sleep(for: .milliseconds(10))
    }
    if !condition() { Issue.record("timed out waiting for \(what)") }
}

extension AppleScreenSharingBackend {
    /// Gives a scripted Mac all the time a busy machine needs to answer, so only one that never
    /// does meets a limit. A test of a limit sets it.
    static var patient: AppleScreenSharingBackend {
        let limit = Duration.seconds(120)
        var backend = AppleScreenSharingBackend()
        backend.handshakeTimeout = limit
        backend.firstPictureTimeout = limit
        backend.sessionTiming.physicalLayoutGrace = limit
        backend.sessionTiming.displayChangeTimeout = limit
        backend.sessionTiming.firstDisplayConfigurationTimeout = limit
        backend.sessionTiming.offerTimeout = limit
        backend.sessionTiming.mediaSilenceLimit = limit
        backend.sessionTiming.mediaRepairLimit = limit
        backend.sessionTiming.mediaArrivalLimit = limit
        backend.sessionTiming.controlSilenceLimit = limit
        backend.sessionTiming.pasteboardFetchLimit = limit
        backend.sessionTiming.dropAnswerLimit = limit
        return backend
    }
}
