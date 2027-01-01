// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import MiniBookKit

/// Offers to type a password while the computer asks for one: the computer's own at its lock screen, and in a
/// Mac's password field that or another. It is typed, never put on a clipboard, after Face ID when the password
/// requires it. At a lock screen that is certain to take it Return follows. Anywhere else that is left to the
/// person, so they see it went where they meant.
struct UnlockControl: View {
    let session: SessionModel
    let offer: UnlockOffer

    var body: some View {
        Group {
            switch offer.reason {
            case .lockScreen: unlock
            case .passwordField: PasswordChoices(session: session, offer: offer)
            }
        }
        // A tap that began on one offer never ends on another.
        .id(offer.reason)
        .environment(\.colorScheme, .dark)
    }

    private var unlock: some View {
        Button { session.answerUnlockOffer(offer) } label: {
            Label(offer.title, systemImage: offer.ownerCheck?.symbol ?? "lock.open.fill")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
        }
        .buttonStyle(.glass)
        .accessibilityLabel(session.asked.label(offer.spokenTitle))
        .accessibilityHint("Types the password for “\(session.asked.name)”.")
        .accessibilityIdentifier("unlock-offer")
    }
}

/// The two passwords for a password field, side by side in one capsule, or one above the other where the words
/// are too wide for that.
private struct PasswordChoices: View {
    let session: SessionModel
    let offer: UnlockOffer

    var body: some View {
        Group {
            if offer.hasLoginPassword {
                ViewThatFits(in: .horizontal) {
                    row(other: Text("Other Password…"))
                    row(other: Text("Other…"))
                    VStack(spacing: 0) {
                        own.frame(maxWidth: .infinity)
                        Divider()
                        other(Text("Other Password…")).frame(maxWidth: .infinity)
                    }
                    .fixedSize()
                    .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 22))
                }
            } else {
                button(Label(offer.title, systemImage: "key.fill"), identifier: "enter-password") { session.enterPassword(for: offer) }
                    .accessibilityHint(Self.otherHint)
                    .fixedSize()
                    .glassEffect(.regular.interactive(), in: .capsule)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("password-choices")
    }

    private static var otherHint: Text { Text("Opens a field for a password from your password manager, or one you type.") }

    private func row(other title: Text) -> some View {
        HStack(spacing: 0) {
            own
            Divider()
            other(title)
        }
        .fixedSize()
        .glassEffect(.regular.interactive(), in: .capsule)
    }

    private var own: some View {
        // Without the symbol of Face ID, which reads as an emoji this small. VoiceOver says it.
        button(Text(offer.title), identifier: "unlock-offer") { session.answerUnlockOffer(offer) }
            .accessibilityLabel(session.asked.label(offer.spokenTitle))
            .accessibilityHint("Types the password for “\(session.asked.name)”.")
    }

    private func other(_ title: Text) -> some View {
        button(title, identifier: "other-password") { session.enterPassword(for: offer) }
            .accessibilityLabel("Other Password…")
            .accessibilityHint(Self.otherHint)
    }

    private func button(_ label: some View, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            label
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .frame(minHeight: 44)
                .frame(maxWidth: .infinity)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .accessibilityIdentifier(identifier)
    }
}

extension OwnerCheck {
    var symbol: String? {
        switch self {
        case .faceID: "faceid"
        case .touchID: "touchid"
        case .opticID: "opticid"
        case .passcode, .unavailable: nil
        }
    }
}

/// In the offer's place until the computer takes the password, which a Mac doesn't while its displays wake.
struct PasswordWait: View {
    let isMac: Bool

    private var title: String {
        isMac ? String(localized: "Getting Your Mac Ready…") : String(localized: "Getting Your Desktop Ready…")
    }

    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(title)
        }
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .glassEffect(.regular, in: .capsule)
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("password-wait")
        .onAppear { AccessibilityNotification.Announcement(title).post() }
    }
}

struct PasswordReturnButton: View {
    let session: SessionModel
    let button: PasswordReturn
    private let title = SessionCommand.key(.returnOrEnter).title

    var body: some View {
        Label(title, systemImage: "return")
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(minHeight: 44)
            .glassEffect(.regular.interactive(), in: .capsule)
            .dynamicTypeSize(...DynamicTypeSize.accessibility3)
            .accessibilityHidden(true)
            .keepsItsTouches()
            .overlay {
                ReturnKey(title: title) { session.pressPasswordReturn(button, beganAt: $0) }
                    .id(button)
            }
            .accessibilityElement(children: .contain)
    }
}

private struct ReturnKey: UIViewRepresentable {
    let title: String
    let press: (Double?) -> Void

    final class Key: UIButton {
        private let appeared = ProcessInfo.processInfo.systemUptime
        var beganAt: Double?

        override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
            guard touch.timestamp >= appeared + PasswordReturn.minimumAge, super.beginTracking(touch, with: event) else { return false }
            beganAt = touch.timestamp
            return true
        }

        override func cancelTracking(with event: UIEvent?) {
            beganAt = nil
            super.cancelTracking(with: event)
        }
    }

    func makeUIView(context: Context) -> Key {
        let key = Key()
        key.accessibilityIdentifier = "password-return"
        key.accessibilityLabel = title
        key.addAction(UIAction { [weak key] _ in
            press(key?.beganAt)
            key?.beganAt = nil
        }, for: .primaryActionTriggered)
        return key
    }

    func updateUIView(_ key: Key, context: Context) {}

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: Key, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}
