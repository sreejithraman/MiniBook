// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Who is at a Mac's own screen, as `ioreg -n Root -d1 -a` tells it.
enum MacConsole {
    enum Lock: Sendable, Hashable {
        case unlocked
        /// Locked, with no password field open. A key opens it. It also closes a moment before the Mac is
        /// unlocked.
        case locked
        /// Locked, and its password field is open.
        case asking
    }

    /// Whether the Mac's screen is locked with `user`'s session on it. `nil` where the answer doesn't say
    /// so clearly: another user's session is on the screen, or nobody's.
    static func lock(for user: String, from output: Data) -> Lock? {
        guard !user.isEmpty, let root = try? PropertyListSerialization.propertyList(from: output, format: nil) as? [String: Any],
              let sessions = root["IOConsoleUsers"] as? [[String: Any]]
        else { return nil }
        let shown = sessions.filter { $0["kCGSSessionOnConsoleKey"] as? Bool == true }
        guard shown.count == 1, let session = shown.first, session["kCGSessionLoginDoneKey"] as? Bool == true,
              let name = session["kCGSSessionUserNameKey"] as? String, name.caseInsensitiveCompare(user) == .orderedSame
        else { return nil }
        // Either is left out where it isn't so.
        guard session["CGSSessionScreenIsLocked"] as? Bool == true else { return .unlocked }
        return session["kCGSSessionSecureInputPID"] == nil ? .locked : .asking
    }
}
