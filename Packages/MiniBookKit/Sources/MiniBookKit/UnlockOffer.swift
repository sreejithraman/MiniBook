// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// The session's offer to type a password while the remote machine asks for one: the computer's own, or in a
/// password field also another. See ``SessionModel/enterPassword(for:)`` for that.
/// See ``SessionModel/unlockOffer``.
public struct UnlockOffer: Sendable, Hashable {
    public enum Reason: Sendable, Hashable {
        /// The lock screen or login window is up.
        case lockScreen
        /// A secure text field has focus. An ordinary lock (⌃⌘Q) is reported only this way.
        case passwordField
    }

    public var reason: Reason
    /// What the device owner passes before the password is typed; nil when the password needs nothing.
    public var ownerCheck: OwnerCheck?
    /// The computer's own password is there to type. Without it only another one can be entered.
    public var hasLoginPassword: Bool
    /// Names the computer's own password.
    public var desktop: DesktopKind
    /// Tells one password field's request from the next one's.
    var request: Int

    public init(reason: Reason, ownerCheck: OwnerCheck?, hasLoginPassword: Bool = true, desktop: DesktopKind = .mac) {
        self.init(reason: reason, ownerCheck: ownerCheck, hasLoginPassword: hasLoginPassword, desktop: desktop, request: 0)
    }

    init(reason: Reason, ownerCheck: OwnerCheck?, hasLoginPassword: Bool = true, desktop: DesktopKind = .mac, request: Int) {
        self.reason = reason
        self.ownerCheck = ownerCheck
        self.hasLoginPassword = hasLoginPassword
        self.desktop = desktop
        self.request = request
    }

    /// "Unlock with Face ID", "Mac Password" and so on.
    public var title: String {
        switch (reason, ownerCheck) {
        case (.lockScreen, nil): String(localized: "Unlock", bundle: #bundle)
        case (.lockScreen, let check?): String(localized: "Unlock with \(check.name)", bundle: #bundle)
        case (.passwordField, _) where !hasLoginPassword: String(localized: "Enter Password…", bundle: #bundle)
        case (.passwordField, _):
            switch desktop {
            case .mac: String(localized: "Mac Password", bundle: #bundle)
            case .omarchy: String(localized: "Omarchy Password", bundle: #bundle)
            default: String(localized: "Login Password", bundle: #bundle)
            }
        }
    }

    /// The same for VoiceOver, with the owner check, which the button of a password field doesn't show.
    public var spokenTitle: String {
        guard reason == .passwordField, hasLoginPassword, let ownerCheck else { return title }
        return String(localized: "\(title) with \(ownerCheck.name)", bundle: #bundle)
    }
}

/// The Return button for one completed password entry.
public struct PasswordReturn: Hashable, Sendable {
    let id = UUID()
    public static let minimumAge = SessionModel.keysOnTheirWay
    let inputInterruptions: Int
    var ready = Double.infinity
    var expires = Double.infinity

    mutating func show(at now: Double, keysReturn: Double) {
        ready = max(now + Self.minimumAge, keysReturn)
        expires = now + 6
    }
}
