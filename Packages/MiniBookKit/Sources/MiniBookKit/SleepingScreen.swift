// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

/// Tells a remote screen that is asleep from one at work, by how long its picture has been black.
///
/// Omarchy turns its screens off five seconds after it locks, and on again at any key. Screen
/// sharing says nothing of it: the picture is just black, as if the connection had failed. Someone
/// who has just arrived wants the screen on, so it is woken for them. One that goes black later is
/// only reported, or a locked computer would be kept awake for as long as its picture is shown.
struct SleepingScreen {
    /// A black picture this soon after the user arrives is woken without asking. Long enough for a
    /// lock screen that goes dark again before the user has found the keyboard.
    static let welcome = 15.0
    /// How long the picture must be black before the screen is woken, and before that is suggested.
    static let wakesAfter = 0.5
    static let reportedAfter = 2.0
    /// How long a woken screen gets to light up before anything more is said: a monitor takes seconds.
    static let wakingTime = 5.0
    static let answeredFor = 10.0

    private var arrived: Double?
    private var darkSince: Double?
    private var quietUntil = -Double.infinity
    /// The screen has been black for a while and the user has not been told, or asked, since.
    private(set) var isReported = false

    /// The user connected, or came back to the app.
    mutating func userArrived(at time: Double) {
        self = SleepingScreen()
        arrived = time
    }

    /// The picture is gone, and the next one says nothing of how long this one was black.
    mutating func pictureLost() {
        darkSince = nil
        isReported = false
    }

    /// The user asked for the screen to be woken. If it stays black they can ask again in a while.
    mutating func userAnswered(at time: Double) {
        arrived = nil
        quietUntil = time + Self.answeredFor
        isReported = false
    }

    /// Takes whether the picture is black at `time`, in seconds. Returns true when the screen
    /// should be woken now.
    mutating func note(isDark: Bool, at time: Double) -> Bool {
        guard isDark else {
            darkSince = nil
            quietUntil = -.infinity
            isReported = false
            return false
        }
        let since = darkSince ?? time
        darkSince = since
        if let arrived, time - arrived <= Self.welcome {
            guard time - since >= Self.wakesAfter else { return false }
            self.arrived = nil
            quietUntil = time + Self.wakingTime
            return true
        }
        if time - since >= Self.reportedAfter, time >= quietUntil { isReported = true }
        return false
    }
}
