// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import SwiftUI
import MiniBookKit

/// Once Unlock has worked with a password that needs nobody's Face ID: offers to require it. The desktop can be
/// used meanwhile, and it is offered once for each computer.
struct OwnerCheckOffer: View {
    let session: SessionModel
    let check: OwnerCheck

    private var title: String { String(localized: "\(check.requirementTitle)?") }
    private var message: String {
        String(localized: "MiniBook can ask for it before it uses the passwords for “\(session.title)”.")
    }

    private var symbol: String {
        switch check {
        case .faceID: "faceid"
        case .touchID: "touchid"
        case .opticID: "opticid"
        case .passcode, .unavailable: "lock.fill"
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.title3).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                FloatingWords(id: check) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.subheadline.weight(.semibold))
                        Text(message).font(.footnote)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { answers }
                    VStack(alignment: .leading, spacing: 8) { answers }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: 420)
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        .glassEffect(.regular.tint(.black.opacity(0.4)), in: .rect(cornerRadius: 16))
        .contentShape(.rect(cornerRadius: 16))
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("owner-check-offer")
        .onAppear { AccessibilityNotification.Announcement("\(title) \(message)").post() }
    }

    @ViewBuilder private var answers: some View {
        Button { session.answerOwnerCheckOffer(isAccepted: true) } label: { label(check.requirementTitle).foregroundStyle(.black) }
            .buttonStyle(.borderedProminent)
            .tint(.white)
            .accessibilityIdentifier("owner-check-accept")
        Button { session.answerOwnerCheckOffer(isAccepted: false) } label: { label(String(localized: "Not Now")) }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("owner-check-decline")
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.subheadline.weight(.semibold)).lineLimit(1).fixedSize().frame(minHeight: 30)
    }
}
