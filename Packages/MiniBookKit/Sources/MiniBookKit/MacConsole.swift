// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Who is at a Mac's own screen, as `IOConsoleUsers` in the I/O Registry tells it.
enum MacConsole {
    enum Lock: Sendable, Hashable {
        /// Another user's session is on the screen, or nobody's.
        case elsewhere
        case unlocked
        /// Unlocked, and a password field of an app is open.
        case field
        /// Locked, with no password field open. A key opens it. It also closes a moment before the Mac is
        /// unlocked.
        case locked
        /// Locked, and its password field is open.
        case asking

        var isLocked: Bool { self == .locked || self == .asking }
    }

    /// Whether the Mac's screen is locked with the session of `user` on it, who may go by the full name too.
    /// `nil` where the answer doesn't say so clearly.
    static func lock(for user: String, from output: Data) -> Lock? {
        guard !user.isEmpty, let sessions = try? PropertyListSerialization.propertyList(from: output, format: nil) as? [[String: Any]]
        else { return nil }
        let shown = sessions.filter { $0["kCGSSessionOnConsoleKey"] as? Bool == true }
        guard shown.count == 1, let session = shown.first, let isSignedIn = session["kCGSessionLoginDoneKey"] as? Bool else { return nil }
        guard isSignedIn else { return .elsewhere }
        guard let name = session["kCGSSessionUserNameKey"] as? String else { return nil }
        guard [name, session["kCGSessionLongUserNameKey"] as? String].contains(where: { $0?.caseInsensitiveCompare(user) == .orderedSame })
        else { return .elsewhere }
        // Either is left out where it isn't so.
        let isLocked = session["CGSSessionScreenIsLocked"] as? Bool == true, hasField = session["kCGSSessionSecureInputPID"] != nil
        return isLocked ? hasField ? .asking : .locked : hasField ? .field : .unlocked
    }
}
