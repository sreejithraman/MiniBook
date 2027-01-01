// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import RemoteDesktopCore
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
    @State private var position = ScrollPosition()
    @Namespace private var places
    @Environment(\.sessionAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityDifferentiateWithoutColor) private var marksWithoutColor

    init(session: SessionModel, hasKeys: Bool = true) {
        self.session = session
        self.hasKeys = hasKeys
    }

    static let height: CGFloat = 44
    private static let spacing: CGFloat = WorkspaceRowLayout.spacing
    private static let button: CGFloat = 44

    var body: some View {
        let context = session.commandContext
        HStack(spacing: Self.spacing) {
            if hasKeys { RowKeys(session: session, presses: $presses) }
            workspaces
            ForEach(SessionCommandCatalog.workspaceStripActions(in: context, seesWindows: session.desk.state != nil), id: \.self) { command in
                if command == .showWindows {
                    showWindows
                } else {
                    action(command)
                }
            }
        }
        .buttonStyle(TintedButtonStyle())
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
            let current = state?.currentWorkspace.flatMap(numbers.firstIndex)
            let layout = WorkspaceRowLayout(width: proxy.size.width, count: numbers.count, currentIndex: current,
                                            windows: current.flatMap { state?.windows[numbers[$0]]?.count } ?? 0)
            ScrollView(.horizontal) {
                HStack(spacing: Self.spacing) {
                    ForEach(numbers, id: \.self) { number in
                        Group {
                            if let state, number == state.currentWorkspace {
                                CurrentWorkspace(number: number, state: state, width: layout.current) { window in
                                    act { session.focusWindow(window) }
                                }
                            } else {
                                workspace(number, windows: state?.windows[number] ?? []).frame(width: layout.other)
                            }
                        }
                        .matchedGeometryEffect(id: number, in: places)
                    }
                }
                // One tile, which moves to the workspace on screen.
                .background {
                    if let current {
                        RoundedRectangle(cornerRadius: KeyTone.cornerRadius).fill(accent.fill)
                            .overlay {
                                if marksWithoutColor {
                                    RoundedRectangle(cornerRadius: KeyTone.cornerRadius).strokeBorder(.primary, lineWidth: 2)
                                }
                            }
                            .matchedGeometryEffect(id: numbers[current], in: places, isSource: false)
                            .accessibilityHidden(true)
                    }
                }
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .scrollTargetBehavior(RestingPlaces(layout: layout))
            .clipShape(.rect(cornerRadius: KeyTone.cornerRadius))
            .scrollPosition($position)
            // In view from the start, and as the row gets narrower.
            .onChange(of: layout, initial: true) { _, layout in
                // From the leading edge, also from right to left.
                if let offset = layout.offsetOfCurrent { position.scrollTo(x: offset) }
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
                    .opacity(0.75)
                    .padding(.bottom, 5)
                }
        }
        .buttonStyle(TintedButtonStyle(hasTile: true))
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

/// Escape at the start of the row, where that has the place of the keyboard's own top row.
struct RowKeys: View {
    let session: SessionModel
    @Binding var presses: Int

    var body: some View {
        ForEach(SessionCommandCatalog.workspaceStripLeading(in: session.commandContext), id: \.self) { command in
            Button {} label: {
                Text(command.keyCap ?? command.title).font(.system(.footnote, design: .rounded))
            }
            .buttonStyle(KeyCapButtonStyle())
            .frame(width: 50)
            // The row cannot grow with the text.
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .modifier(HeldKey(session: session, key: command.key, isEnabled: true) {
                // The Mac keyboard has feedback of its own for every key.
                if session.onDeckKey == nil, session.mayPress(command) { presses += 1 }
            } press: {
                session.run(command)
                presses += 1
            })
            .accessibilityLabel(command.title)
            .accessibilityIdentifier(command.stripIdentifier ?? "")
        }
    }
}

private extension SessionCommand {
    var key: KeyCode? { if case .key(let key) = self { key } else { nil } }
}

/// Where part of the next workspace shows at each edge with more behind it.
private struct RestingPlaces: ScrollTargetBehavior {
    let layout: WorkspaceRowLayout

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        if layout.scrolls { target.rect.origin.x = layout.rest(near: target.rect.minX) }
    }
}

/// In the theme's colour, so that nothing in the row is taken for a key. `hasTile`: on a faint tile of it.
private struct TintedButtonStyle: ButtonStyle {
    var hasTile = false
    @Environment(\.sessionAccent) private var accent

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(accent.mark)
            .background(accent.solid.opacity(configuration.isPressed ? 0.4 : hasTile ? 0.2 : 0), in: .rect(cornerRadius: KeyTone.cornerRadius))
            .flatOutline(hasTile)
            .contentShape(.rect)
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
    @Environment(\.accessibilityDifferentiateWithoutColor) private var marksWithoutColor
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let windows = state.windows[number] ?? []
        let shown = shown(of: windows)
        // One name is beside the number in the middle. More share the room.
        let isSpread = windows.count > 1
        let hasOnlyMenu = shown.isEmpty && isSpread
        HStack(spacing: 2) {
            Text(verbatim: "\(number)")
                .font(.system(.callout, design: .rounded).weight(.semibold))
                .frame(width: isSpread ? WorkspaceRowLayout.label - 4 : nil)
                .accessibilityLabel("Workspace \(number)")
                .accessibilityAddTraits(.isSelected)
                .accessibilityIdentifier("workspace-\(number)")
            if windows.isEmpty {
                Text("Empty")
                    .font(.footnote)
                    .padding(.horizontal, 6)
            }
            ForEach(shown) { window in
                Button { focus(window) } label: {
                    Text(verbatim: window.label)
                        .font(.footnote.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .padding(.horizontal, 6)
                        .frame(maxWidth: isSpread ? .infinity : nil, maxHeight: .infinity)
                        .background(.white.opacity(isSpread && window.id == state.focusedWindow ? 0.35 : 0), in: .rect(cornerRadius: KeyTone.cornerRadius - 3))
                        .overlay {
                            if isSpread, marksWithoutColor || contrast == .increased, window.id == state.focusedWindow {
                                RoundedRectangle(cornerRadius: KeyTone.cornerRadius - 3).strokeBorder(lineWidth: 1.5)
                            }
                        }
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
                    Group {
                        if hasOnlyMenu {
                            HStack(spacing: 3) {
                                Text(verbatim: (windows.first { $0.id == state.focusedWindow } ?? windows[0]).label).lineLimit(1).truncationMode(.tail)
                                Image(systemName: "chevron.down").imageScale(.small)
                            }
                            .padding(.horizontal, 6)
                        } else {
                            Text(verbatim: "+\(windows.count - shown.count)")
                        }
                    }
                        .font(.footnote.weight(.medium).monospacedDigit())
                        .frame(maxWidth: hasOnlyMenu ? .infinity : WorkspaceRowLayout.more)
                        .frame(maxHeight: .infinity)
                        .contentShape(.rect)
                }
                .tint(accent.onFill)
                .buttonStyle(StripButtonStyle())
                .accessibilityLabel("All Windows")
                .accessibilityIdentifier("all-windows")
            }
        }
        .foregroundStyle(accent.onFill)
        .padding(3)
        .frame(width: width, height: WorkspaceStrip.height)
        .accessibilityElement(children: .contain)
    }

    private func shown(of windows: [HyprlandState.Window]) -> [HyprlandState.Window] {
        let count = WorkspaceRowLayout.windowButtons(for: windows.count, in: width)
        guard count > 0, count < windows.count else { return count == 0 ? [] : windows }
        var shown = Array(windows.prefix(count))
        if let focused = windows.first(where: { $0.id == state.focusedWindow }), !shown.contains(focused) {
            shown[count - 1] = focused
        }
        return shown
    }
}
