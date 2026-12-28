// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import RemoteDesktopInteraction
import SwiftUI

/// The Apps page where a phone's trackpad is only as tall as a short keyboard. A Mac's Spaces and apps have a row
/// each. What there is to say instead of them scrolls, and is as big as the person reads.
struct CompactAppsPage: View {
    let session: SessionModel
    let cardsHeight: CGFloat
    @Environment(\.dynamicTypeSize) private var textSize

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
        Group {
            if textSize.isAccessibilitySize {
                // Beside the button there would be a word in each line.
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        showApps
                        guidance.accessibilitySortPriority(1)
                    }
                    .padding(.vertical, 10)
                }
                .scrollIndicatorsFlash(onAppear: true)
            } else {
                HStack(spacing: 10) {
                    ScrollView { guidance.padding(.vertical, 10) }
                        .scrollBounceBehavior(.basedOnSize)
                        .scrollIndicatorsFlash(onAppear: true)
                    showApps
                }
            }
        }
        .padding(.horizontal, 12)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mac-apps-without-ssh")
    }

    private var guidance: some View {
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
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("apps-guidance")
    }

    @ViewBuilder private var showApps: some View {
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
}

/// Opens the page above a short trackpad in full: every workspace's map to drag windows on, or a Mac's Spaces with
/// their windows and its apps by name. It lies over the session, so nothing under it moves.
struct FullPageButton: View {
    let session: SessionModel
    /// Where it stands on the trackpad, a stroke that begins on it goes there.
    var onStroke: (([TouchSample]) -> Void)?
    @State private var isOpen = false
    /// Until just after the finger lifts, which the button takes for a tap.
    @State private var isStroking = false

    static let width = CGFloat(DeckLayout.fullPageButton.width)

    /// A question for the person has the same place on the screen.
    private var isInterrupted: Bool {
        session.prompts.pending != nil || session.windowSetup != nil || session.uiState.presentedTool != nil || session.uiState.isFilesPresented
    }

    var body: some View {
        Group {
            if onStroke == nil { button } else { button.gesture(PadStroke(isBesideButton: true, send: stroke)) }
        }
        .sheet(isPresented: Binding(get: { isOpen && !isInterrupted }, set: { isOpen = $0 })) { FullPage(session: session) }
        .onChange(of: isInterrupted) { _, isInterrupted in if isInterrupted { isOpen = false } }
    }

    private var button: some View {
        Button { if !isStroking { isOpen = true } } label: {
            Label("Full View", systemImage: "arrow.up.left.and.arrow.down.right")
                .labelStyle(.titleAndIcon)
                .labelIconToTitleSpacing(5)
                .font(.footnote.weight(.medium))
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                .padding(.horizontal, 6)
        }
        .buttonStyle(KeyCapButtonStyle())
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityShowsLargeContentViewer { Label("Full View", systemImage: "arrow.up.left.and.arrow.down.right") }
        .accessibilityIdentifier("full-page")
    }

    private func stroke(_ samples: [TouchSample]) {
        onStroke?(samples)
        isStroking = true
        guard samples.contains(where: { $0.phase == .ended || $0.phase == .cancelled }) else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(60))
            isStroking = false
        }
    }
}

private struct FullPage: View {
    let session: SessionModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let isApps = session.trackpadPage == .apps
        NavigationStack {
            GeometryReader { proxy in
                let cards = proxy.size.height - CGFloat(WorkspaceMapLayout.actionsHeight + WorkspaceMapLayout.rowSpacing)
                if cards > 0 {
                    if isApps { CompactAppsPage(session: session, cardsHeight: cards) } else { WorkspaceMap(session: session, cardsHeight: cards) }
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 8)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("full-page-content")
            .navigationTitle(isApps ? Text("Apps") : Text("Workspaces"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("full-page-done")
                }
            }
        }
        // A lower sheet is drawn smaller, and what is on it would be too small to tap.
        .presentationDetents([.large])
    }
}
