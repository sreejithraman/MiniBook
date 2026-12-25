// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import MiniBookKit

/// Offers to type the computer's own password while the remote Mac asks for one: at its lock screen,
/// or in a password field. The password is typed, never put on a clipboard, after Face ID when the
/// password requires it. Return is left to the person, so they see it went where they meant.
struct UnlockControl: View {
    let session: SessionModel
    let offer: UnlockOffer

    var body: some View {
        Button { session.answerUnlockOffer() } label: {
            Label(offer.title, systemImage: systemImage)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
        }
        .buttonStyle(.glass)
        .environment(\.colorScheme, .dark)
        .accessibilityHint("Types the password for “\(session.title)”.")
        .accessibilityIdentifier("unlock-offer")
    }

    private var systemImage: String {
        switch offer.ownerCheck {
        case .faceID: "faceid"
        case .touchID: "touchid"
        case .opticID: "opticid"
        case .passcode, .unavailable, nil: offer.reason == .lockScreen ? "lock.open.fill" : "key.fill"
        }
    }
}

/// In the offer's place until the Mac takes the password, which it doesn't while its displays wake.
struct PasswordWait: View {
    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("Getting Your Mac Ready…")
        }
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .glassEffect(.regular, in: .capsule)
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("password-wait")
        .onAppear { AccessibilityNotification.Announcement(String(localized: "Getting Your Mac Ready…")).post() }
    }
}
