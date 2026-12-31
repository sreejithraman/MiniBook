// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import SwiftUI

/// Workspaces and window actions in thumb's reach, above the keys or the trackpad of the laptop
/// deck. Where the windows can be seen, the current workspace opens up to show them and the others
/// count theirs in dots.
struct WorkspaceStrip: View {
    let session: SessionModel
    /// With Escape, where it has the place of the keyboard's own top row.
    var hasKeys = true
    private var settings = LaptopKeyboardSettings()
    @State private var presses = 0
    @Namespace private var places
    @Environment(\.sessionAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(session: SessionModel, hasKeys: Bool = true) {
        self.session = session
        self.hasKeys = hasKeys
    }

    private struct InView: Equatable {
        let workspace: Int?
        let width: CGFloat
    }

    static let height: CGFloat = 44
    private static let spacing: CGFloat = 4
    private static let button: CGFloat = 44
    /// The narrowest the current workspace can be and still show one window beside its number.
    private static let minimumCurrent: CGFloat = 140

    var body: some View {
        let context = session.commandContext
        HStack(spacing: Self.spacing) {
            ForEach(hasKeys ? SessionCommandCatalog.workspaceStripLeading(in: context) : [], id: \.self) { command in
                Button { act { session.run(command) } } label: {
                    Text(command.keyCap ?? command.title).font(.system(.footnote, design: .rounded))
                }
                .frame(width: 50)
                .accessibilityLabel(command.title)
                .accessibilityIdentifier(command.stripIdentifier ?? "")
            }
            workspaces
            ForEach(SessionCommandCatalog.workspaceStripActions(in: context, seesWindows: session.desk.state != nil), id: \.self) { command in
                if command == .showWindows {
                    showWindows
                } else {
                    action(command)
                }
            }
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
            let numbers = session.desk.shownWorkspaces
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
                            .matchedGeometryEffect(id: number, in: places)
                            .id(number)
                        }
                    }
                    // One tile, which moves to the workspace on screen.
                    .background {
                        if let number = state?.currentWorkspace, numbers.contains(number) {
                            RoundedRectangle(cornerRadius: KeyTone.cornerRadius).fill(accent.tile).flatOutline()
                                .matchedGeometryEffect(id: number, in: places, isSource: false)
                                .accessibilityHidden(true)
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                // In view from the start, and as the row gets narrower.
                .onChange(of: InView(workspace: state?.currentWorkspace, width: proxy.size.width), initial: true) { _, now in
                    if let number = now.workspace { scroller.scrollTo(number) }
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
        let command = SessionCommand.showWindows
        let symbol = command.systemImage ?? ""
        return Button { session.setShowsWindows(true) } label: {
            if session.isOpeningWindows {
                ProgressView()
            } else {
                Image(systemName: symbol).font(.system(size: 16, weight: .medium))
            }
        }
        .frame(width: Self.button)
        .disabled(session.isOn(command))
        .accessibilityLabel(command.title)
        .accessibilityHint("Signs in over SSH to show each workspace’s windows")
        .accessibilityShowsLargeContentViewer { Label(command.title, systemImage: symbol) }
        .accessibilityIdentifier(command.stripIdentifier ?? "")
    }

    private func action(_ command: SessionCommand) -> some View {
        // Omarchy's own mark where the command has no symbol.
        let icon = command.systemImage.map { Image(systemName: $0) } ?? Image(.omarchy)
        return Button { act { session.run(command) } } label: {
            icon.font(.system(size: 16, weight: .medium))
        }
        .frame(width: Self.button)
        .accessibilityLabel(command.title)
        .accessibilityShowsLargeContentViewer { Label { Text(command.title) } icon: { icon } }
        .accessibilityIdentifier(command.stripIdentifier ?? "")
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
    @Environment(\.sessionAccent) private var accent

    private static let label: CGFloat = 32
    private static let more: CGFloat = 40
    private static let minimumWindow: CGFloat = 68

    var body: some View {
        let windows = state.windows[number] ?? []
        let shown = shown(of: windows)
        HStack(spacing: 2) {
            Text(verbatim: "\(number)")
                .font(.system(.callout, design: .rounded).weight(.semibold))
                .foregroundStyle(accent.glyph)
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
                        .foregroundStyle(window.id == state.focusedWindow ? accent.glyph : .primary)
                        .background(window.id == state.focusedWindow ? accent.highlight : .clear, in: .rect(cornerRadius: KeyTone.cornerRadius - 3))
                        .contentShape(.rect)
                }
                .buttonStyle(StripButtonStyle())
                .accessibilityAddTraits(window.id == state.focusedWindow ? .isSelected : [])
                .accessibilityShowsLargeContentViewer { Text(verbatim: window.title) }
                .accessibilityIdentifier("window-\(window.id)")
            }
            if shown.count < windows.count {
                Menu {
                    ForEach(windows) { window in
                        Toggle(isOn: Binding(get: { window.id == state.focusedWindow }, set: { _ in focus(window) })) {
                            Text(verbatim: window.title)
                        }
                        .accessibilityIdentifier("listed-window-\(window.id)")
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
