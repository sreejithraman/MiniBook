// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import SwiftUI

/// The Apps page where a phone's trackpad is only as tall as a short keyboard. A Mac's Spaces and apps have a row
/// each. What there is to say instead of them scrolls, beside the button that asks for them.
struct CompactAppsPage: View {
    let session: SessionModel
    let cardsHeight: CGFloat

    var body: some View {
        if hasNotice {
            VStack(spacing: CGFloat(WorkspaceMapLayout.rowSpacing)) {
                notice.frame(height: cardsHeight).deckPanel()
                MacAppsPage(session: session, cardsHeight: 0)
            }
        } else {
            MacAppsPage(session: session, cardsHeight: cardsHeight)
        }
    }

    /// There are no apps to show, nor any on the way.
    private var hasNotice: Bool {
        session.macDesk.state == nil && !session.isOpeningWindows && !(session.showsWindows && !session.macDesk.hasReplied)
    }

    private var notice: some View {
        HStack(spacing: 10) {
            ScrollView {
                Group {
                    if session.showsWindows {
                        Text("MiniBook signed in, but the Mac didn’t say which apps are open. It may be at its login window, or someone else may be using its screen. Meanwhile, the keys below act on the app in front.")
                    } else if session.offersWindows {
                        Text("See the Mac’s running apps here and switch between them. Uses SSH, so Remote Login needs to be on in the Mac’s System Settings › General › Sharing.")
                    } else {
                        Text("To see the Mac’s running apps here, turn on Remote Login in its System Settings › General › Sharing. Meanwhile, the keys below act on the app in front.")
                    }
                }
                .font(.footnote)
                .foregroundStyle(Color.supportingText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 10)
            }
            .scrollBounceBehavior(.basedOnSize)
            if !session.showsWindows, session.offersWindows {
                Button("Show Apps") { session.setShowsWindows(true) }
                    .font(.footnote.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .foregroundStyle(session.accent.glyph)
                    .tint(session.accent.tile)
                    .frame(minHeight: MacMapLayout.target)
                    .fixedSize()
                    .accessibilityIdentifier("apps-show")
            }
        }
        .padding(.horizontal, 12)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mac-apps-without-ssh")
    }
}
