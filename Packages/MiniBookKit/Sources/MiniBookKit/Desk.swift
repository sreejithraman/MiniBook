// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

/// A desktop seen over SSH, as far as the session treats every kind of it alike. Watching is not part of it:
/// the toolbar watches the workspaces on every computer, and a Mac is asked about its Spaces only while the
/// Apps page is open.
@MainActor
protocol Desk: AnyObject {
    /// Called each time asking for what is on screen shows that the connection may be gone, with
    /// whether a desktop ever answered on it. Asking goes on until there is another, or none.
    var onConnectionLost: ((DeskLoss, Bool) -> Void)? { get set }

    /// Called with each answer of a desktop's, with its theme's colour or `nil` where it has none to tell.
    var onAccent: ((DesktopColor?) -> Void)? { get set }

    func connect(_ shell: (any SSHSessionHandle)?)

    /// The app was away, or the session had to reconnect: whatever ended that may have ended the
    /// connection too.
    func suspectConnection()

    /// Nothing is asked while the app is in the background.
    func setPaused(_ paused: Bool)

    /// Looks once, or waits for the look under way, and says whether there is a desktop to see.
    func look() async -> Bool
}

/// Why the connection may be of no more use.
enum DeskLoss: Sendable {
    case closed
    /// It may have ended unnoticed, and has not answered since.
    case silent
}
