// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import RemoteDesktopInteraction
import SwiftUI

/// The computer's workspaces or apps, with the current one marked, at the top of every panel.
struct AppRow: View {
    let session: SessionModel
    /// The row has the place of the Mac keyboard's own top row, with Escape.
    var hasKeys = false

    static let height = SessionLayout.appRow

    var body: some View {
        Group {
            if session.showsWorkspaceStrip { WorkspaceStrip(session: session, hasKeys: hasKeys) } else { MacAppRow(session: session, hasKeys: hasKeys) }
        }
        .frame(height: WorkspaceStrip.height)
        .disabled(!session.acceptsInput)
    }
}

/// The same row on top of the iOS keyboard, which is as wide as the screen. Always laid out from left to right, as its `margins` are.
struct KeyboardAppRow: View {
    let session: SessionModel
    let margins: SessionLayout.PanelMargins
    static let height = AppRow.height

    var body: some View {
        AppRow(session: session)
            .padding(.leading, margins.leading + 8)
            .padding(.trailing, margins.trailing + 8)
            .frame(maxWidth: .infinity)
            .frame(height: Self.height)
            // Down behind the keyboard's rounded corners.
            .background(alignment: .top) {
                PanelShape(isFlush: true).fill(Color(uiColor: .secondarySystemBackground)).frame(height: Self.height + 40)
            }
            .environment(\.hasFlatKeys, true)
            .environment(\.colorScheme, .dark)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("keyboard-apps")
    }
}

/// A panel's outline: a card, or one that goes on to the bottom of the screen.
struct PanelShape: Shape {
    let isFlush: Bool
    static let radius: CGFloat = 24

    func path(in rect: CGRect) -> Path {
        let bottom = isFlush ? 0 : Self.radius
        return UnevenRoundedRectangle(topLeadingRadius: Self.radius, bottomLeadingRadius: bottom, bottomTrailingRadius: bottom, topTrailingRadius: Self.radius,
                                      style: .continuous).path(in: rect)
    }
}

/// A Mac's running apps by their icons. A tap brings one to the front, and holding one hides or quits it.
private struct MacAppRow: View {
    let session: SessionModel
    let hasKeys: Bool
    private var settings = LaptopKeyboardSettings()
    @State private var images = AppIconImages()
    @State private var presses = 0
    @Namespace private var front
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(session: SessionModel, hasKeys: Bool) {
        self.session = session
        self.hasKeys = hasKeys
    }

    var body: some View {
        HStack(spacing: WorkspaceRowLayout.spacing) {
            if hasKeys { RowKeys(session: session, presses: $presses) }
            apps
        }
        .sensoryFeedback(.impact(weight: .light), trigger: presses) { _, _ in settings.haptics }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("app-row")
        .onAppear { session.macDesk.beginWatching() }
        .onDisappear { session.macDesk.endWatching() }
    }

    private var apps: some View {
        let state = session.macDesk.state
        return Group {
            if let state {
                GeometryReader { proxy in
                    ScrollViewReader { scroller in
                        ScrollView(.horizontal) {
                            HStack(spacing: 4) {
                                ForEach(state.apps) { app in icon(app, isFront: app.id == state.frontApp).id(app.id) }
                            }
                            // In the middle while there is room for all of them.
                            .frame(minWidth: proxy.size.width)
                        }
                        .scrollIndicators(.hidden)
                        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                        .onChange(of: state.frontApp, initial: true) { _, app in if let app { scroller.scrollTo(app) } }
                        // In view as the row gets narrower too.
                        .onChange(of: proxy.size.width) { if let app = state.frontApp { scroller.scrollTo(app) } }
                    }
                }
            } else {
                ProgressView().accessibilityLabel("Asking the Mac for its apps…")
            }
        }
        .frame(maxWidth: .infinity)
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: state?.frontApp)
    }

    private func icon(_ app: MacState.App, isFront: Bool) -> some View {
        Button { act { session.switchToApp(app.id) } } label: {
            MacAppIcon(name: app.name, image: images.image(for: app.id, data: session.macDesk.icons[app.id]))
                .frame(width: 34, height: 34)
                .opacity(app.isHidden ? 0.45 : 1)
                .frame(width: 48, height: WorkspaceStrip.height)
                .background {
                    if isFront {
                        RoundedRectangle(cornerRadius: 13, style: .continuous).fill(.white.opacity(0.22)).flatOutline(cornerRadius: 13)
                            .matchedGeometryEffect(id: "front", in: front)
                    }
                }
                .contentShape(.rect)
        }
        .buttonStyle(StripButtonStyle())
        .contextMenu {
            Button("Hide", systemImage: "eye.slash") { act { session.hideApp(app.id) } }.disabled(app.isHidden)
            if app.canQuit { Button("Quit", systemImage: "xmark.circle") { act { session.quitApp(app.id) } } }
        }
        .accessibilityLabel(Text(verbatim: app.name))
        .accessibilityValue(isFront ? Text("In front") : app.isHidden ? Text("Hidden") : Text(verbatim: ""))
        .accessibilityAddTraits(isFront ? .isSelected : [])
        .accessibilityHint("Brings it to the front")
        .accessibilityShowsLargeContentViewer { Text(verbatim: app.name) }
        .accessibilityActions {
            if !app.isHidden { Button("Hide") { session.hideApp(app.id) } }
            if app.canQuit { Button("Quit") { session.quitApp(app.id) } }
        }
        .accessibilityIdentifier("row-app-\(app.id)")
    }

    private func act(_ body: () -> Void) {
        body()
        presses += 1
    }
}
