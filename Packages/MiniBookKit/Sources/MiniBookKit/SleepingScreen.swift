// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

/// Tells a remote screen that is asleep from one at work, by how long its picture has been black.
///
/// Omarchy turns its screens off five seconds after it locks, and on again at any key. Screen
/// sharing says nothing of it: the picture is just black, as if the connection had failed. Someone
/// who has just arrived wants the screen on, so it is woken for them. One that goes black later is
/// only reported, or a locked computer would be kept awake for as long as its picture is shown.
struct SleepingScreen {
    /// A black picture this soon after the user arrives is woken without asking.
    static let welcome = 15.0
    /// How long the picture must be black before the screen is woken, and before that is suggested.
    static let wakesAfter = 0.5
    static let reportedAfter = 2.0

    private var arrived: Double?
    private var darkSince: Double?
    private var isAnswered = false
    /// The screen has been black for a while and the user has not been told, or asked, since.
    private(set) var isReported = false

    /// The user connected, or came back to the app.
    mutating func userArrived(at time: Double) {
        self = SleepingScreen()
        arrived = time
    }

    /// The user asked for the screen to be woken. If it stays black there is nothing to wake.
    mutating func userAnswered() {
        isAnswered = true
        isReported = false
    }

    /// Takes whether there is nothing to see at `time`, in seconds. Returns true when the screen
    /// should be woken now.
    mutating func note(isDark: Bool, at time: Double) -> Bool {
        guard isDark else {
            darkSince = nil
            isAnswered = false
            isReported = false
            return false
        }
        let since = darkSince ?? time
        darkSince = since
        if let arrived, time - arrived <= Self.welcome {
            guard time - since >= Self.wakesAfter else { return false }
            // Once, and with time to come back before anything is said.
            self.arrived = nil
            darkSince = time
            return true
        }
        if time - since >= Self.reportedAfter, !isAnswered { isReported = true }
        return false
    }
}
