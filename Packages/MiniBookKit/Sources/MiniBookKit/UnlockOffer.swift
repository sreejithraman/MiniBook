// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// The session's offer to type the computer's own password, while the remote machine asks for one.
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

    public init(reason: Reason, ownerCheck: OwnerCheck?) {
        self.reason = reason
        self.ownerCheck = ownerCheck
    }

    /// "Unlock with Face ID", "Fill Password" and so on.
    public var title: String {
        switch (reason, ownerCheck) {
        case (.lockScreen, nil): String(localized: "Unlock", bundle: #bundle)
        case (.lockScreen, let check?): String(localized: "Unlock with \(check.name)", bundle: #bundle)
        case (.passwordField, nil): String(localized: "Fill Password", bundle: #bundle)
        case (.passwordField, let check?): String(localized: "Fill Password with \(check.name)", bundle: #bundle)
        }
    }
}
