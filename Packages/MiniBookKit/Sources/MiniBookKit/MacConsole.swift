// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// What a computer's own screen shows of the user's desktop, as the computer says when it is asked.
enum ScreenLock: Sendable, Hashable {
    /// Another desktop is on the screen, or none: another user's, or one nobody views.
    case elsewhere
    case unlocked
    /// Unlocked, and a password field of an app is open.
    case field
    /// Locked, with no password field open. On a Mac a key opens it, and it also closes a moment before the Mac
    /// is unlocked. An Omarchy desktop's takes nothing while a password is being checked.
    case locked
    /// Locked, and its password field is open.
    case asking

    var isLocked: Bool { self == .locked || self == .asking }
}

/// Who is at a Mac's own screen, as `IOConsoleUsers` in the I/O Registry tells it.
enum MacConsole {
    /// Whether the Mac's screen is locked with the session of `user` on it, who may go by the full name too.
    /// `nil` where the answer doesn't say so clearly.
    /// - Parameter byAccountName: A full name says nothing then. Unlike the account's own, several can have the same,
    ///   or one that is another account's name.
    static func lock(for user: String, byAccountName: Bool = false, from output: Data) -> ScreenLock? {
        guard !user.isEmpty, let sessions = try? PropertyListSerialization.propertyList(from: output, format: nil) as? [[String: Any]]
        else { return nil }
        let shown = sessions.filter { $0["kCGSSessionOnConsoleKey"] as? Bool == true }
        guard shown.count == 1, let session = shown.first, let isSignedIn = session["kCGSessionLoginDoneKey"] as? Bool else { return nil }
        guard isSignedIn else { return .elsewhere }
        guard let name = session["kCGSSessionUserNameKey"] as? String else { return nil }
        if name.caseInsensitiveCompare(user) != .orderedSame {
            guard let fullName = session["kCGSessionLongUserNameKey"] as? String, fullName.caseInsensitiveCompare(user) == .orderedSame
            else { return .elsewhere }
            if byAccountName { return nil }
        }
        // Either is left out where it isn't so.
        let isLocked = session["CGSSessionScreenIsLocked"] as? Bool == true, hasField = session["kCGSSessionSecureInputPID"] != nil
        return isLocked ? hasField ? .asking : .locked : hasField ? .field : .unlocked
    }
}
