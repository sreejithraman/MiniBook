// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Testing

/// Polls `condition` every 10 ms; records an issue if it is still false after as many tries as fit in
/// `timeout`. On a busy Mac those take longer, as everything waited for does.
func until(_ what: String, timeout: Duration = .seconds(5), _ condition: () -> Bool) async {
    for _ in 0..<Int(timeout / .milliseconds(10)) {
        if condition() { return }
        try? await Task.sleep(for: .milliseconds(10))
    }
    if !condition() { Issue.record("timed out waiting for \(what)") }
}
