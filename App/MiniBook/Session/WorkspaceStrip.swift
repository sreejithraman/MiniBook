// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import SwiftUI

/// Workspaces and window actions in thumb's reach, above the keys or the trackpad of the laptop
/// deck. Where the windows can be seen, the current workspace opens up to show them and the others
/// count theirs in dots.
struct WorkspaceStrip: View {
    let session: SessionModel
    private var settings = LaptopKeyboardSettings()
    @State private var presses = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let height: CGFloat = 44
    private static let spacing: CGFloat = 4
    private static let button: CGFloat = 44
    /// The narrowest the current workspace can be and still show one window beside its number.
    private static let minimumCurrent: CGFloat = 140

    init(session: SessionModel) {
        self.session = session
    }

    var body: some View {
        HStack(spacing: Self.spacing) {
            Button { act { session.pressKey(.escape) } } label: {
                Text("esc").font(.system(.footnote, design: .rounded))
            }
            .frame(width: 50)
            .accessibilityLabel("Escape")
            .accessibilityIdentifier("strip-escape")
            workspaces
            if session.desk.state == nil, session.offersWindows { showWindows }
            action(.fullScreen, systemImage: "arrow.up.left.and.arrow.down.right")
            action(.close, systemImage: "xmark")
            action(.menu, systemImage: "line.3.horizontal")
        }
        .buttonStyle(KeyCapButtonStyle())
        .frame(height: Self.height)
        // The row cannot grow with the text.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .sensoryFeedback(.impact(weight: .light), trigger: presses) { _, _ in settings.haptics }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("workspace-strip")
        .onAppear { session.desk.beginWatching() }
        .onDisappear { session.desk.endWatching() }
    }

    private var workspaces: some View {
        GeometryReader { proxy in
            let state = session.desk.state
            let numbers = state?.shownWorkspaces ?? Array(1...5)
            let gaps = Self.spacing * CGFloat(numbers.count - 1)
            let others = Self.button * CGFloat(numbers.count - 1)
            let current = max(Self.minimumCurrent, proxy.size.width - others - gaps)
            let even = max(Self.button, (proxy.size.width - gaps) / CGFloat(numbers.count))
            ScrollViewReader { scroller in
                ScrollView(.horizontal) {
                    HStack(spacing: Self.spacing) {
                        ForEach(numbers, id: \.self) { number in
                            Group {
                                if let state, number == state.currentWorkspace {
                                    CurrentWorkspace(number: number, state: state, width: current) { window in
                                        act { session.focusWindow(window) }
                                    }
                                } else {
                                    workspace(number, windows: state?.windows[number] ?? [])
                                        .frame(width: state?.currentWorkspace == nil ? even : Self.button)
                                }
                            }
                            .id(number)
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                .onChange(of: state?.currentWorkspace) { _, number in
                    if let number { scroller.scrollTo(number) }
                }
            }
            .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: state?.currentWorkspace)
        }
    }

    private func workspace(_ number: Int, windows: [HyprlandState.Window]) -> some View {
        Button { act { session.goToWorkspace(number) } } label: {
            Text(verbatim: "\(number)")
                .font(.system(.callout, design: .rounded).weight(.semibold))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .bottom) {
                    HStack(spacing: 3) {
                        ForEach(windows.prefix(4)) { _ in Circle().frame(width: 4, height: 4) }
                    }
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 5)
                }
        }
        .accessibilityLabel("Workspace \(number)")
        .accessibilityValue(session.desk.state == nil ? Text(verbatim: "") : Text("^[\(windows.count) window](inflect: true)"))
        .accessibilityIdentifier("workspace-\(number)")
    }

    /// Where the windows would be. Turning them off again is in the More menu.
    private var showWindows: some View {
        Button { session.setShowsWindows(true) } label: {
            if session.files.isSigningIn {
                ProgressView()
            } else {
                Image(systemName: "macwindow.on.rectangle").font(.system(size: 16, weight: .medium))
            }
        }
        .frame(width: Self.button)
        .disabled(session.showsWindows)
        .accessibilityLabel("Show Windows")
        .accessibilityHint("Signs in over SSH to show each workspace’s windows")
        .accessibilityShowsLargeContentViewer { Label("Show Windows", systemImage: "macwindow.on.rectangle") }
        .accessibilityIdentifier("strip-show-windows")
    }

    private func action(_ action: OmarchyShortcut, systemImage: String) -> some View {
        Button { act { session.perform(action) } } label: {
            Image(systemName: systemImage).font(.system(size: 16, weight: .medium))
        }
        .frame(width: Self.button)
        .accessibilityLabel(action.shortcut.title)
        .accessibilityShowsLargeContentViewer { Label(action.shortcut.title, systemImage: systemImage) }
        .accessibilityIdentifier("strip-\(action)")
    }

    private func act(_ body: () -> Void) {
        body()
        presses += 1
    }
}

/// The workspace on screen, with a button for each window on it. Those that do not fit are in a
/// menu at the end; the focused window is always among the buttons.
private struct CurrentWorkspace: View {
    let number: Int
    let state: HyprlandState
    let width: CGFloat
    let focus: (HyprlandState.Window) -> Void

    private static let label: CGFloat = 32
    private static let more: CGFloat = 40
    private static let minimumWindow: CGFloat = 68

    var body: some View {
        let windows = state.windows[number] ?? []
        let shown = shown(of: windows)
        HStack(spacing: 2) {
            Text(verbatim: "\(number)")
                .font(.system(.callout, design: .rounded).weight(.semibold))
                .frame(width: Self.label - 4)
                .accessibilityLabel("Workspace \(number)")
                .accessibilityAddTraits(.isSelected)
                .accessibilityIdentifier("workspace-\(number)")
            if windows.isEmpty {
                Text("Empty")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(shown) { window in
                Button { focus(window) } label: {
                    Text(verbatim: window.label)
                        .font(.footnote.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .padding(.horizontal, 6)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .foregroundStyle(window.id == state.focusedWindow ? Color.white : .primary)
                        .background(window.id == state.focusedWindow ? Color.prominentFill : .clear, in: .rect(cornerRadius: 5))
                        .contentShape(.rect)
                }
                .buttonStyle(StripButtonStyle())
                .accessibilityLabel(Text(verbatim: window.label))
                .accessibilityAddTraits(window.id == state.focusedWindow ? .isSelected : [])
                .accessibilityShowsLargeContentViewer { Text(verbatim: window.title.isEmpty ? window.label : window.title) }
                .accessibilityIdentifier("window-\(window.id)")
            }
            if shown.count < windows.count {
                Menu {
                    ForEach(windows) { window in
                        Toggle(isOn: Binding(get: { window.id == state.focusedWindow }, set: { _ in focus(window) })) {
                            Text(verbatim: window.title.isEmpty ? window.label : window.title)
                        }
                    }
                } label: {
                    Text(verbatim: "+\(windows.count - shown.count)")
                        .font(.footnote.weight(.medium).monospacedDigit())
                        .frame(width: Self.more)
                        .frame(maxHeight: .infinity)
                        .contentShape(.rect)
                }
                .tint(.primary)
                .buttonStyle(StripButtonStyle())
                .accessibilityLabel("All Windows")
                .accessibilityIdentifier("all-windows")
            }
        }
        .padding(3)
        .frame(width: width, height: WorkspaceStrip.height)
        .background(Color.prominentFill.opacity(0.35), in: .rect(cornerRadius: 6))
        .accessibilityElement(children: .contain)
    }

    private func shown(of windows: [HyprlandState.Window]) -> [HyprlandState.Window] {
        let room = width - Self.label - 6
        if CGFloat(windows.count) * Self.minimumWindow <= room { return windows }
        let count = max(1, Int((room - Self.more) / Self.minimumWindow))
        var shown = Array(windows.prefix(count))
        if let focused = windows.first(where: { $0.id == state.focusedWindow }), !shown.contains(focused) {
            shown[count - 1] = focused
        }
        return shown
    }
}
