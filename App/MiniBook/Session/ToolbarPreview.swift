// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import SwiftUI

/// A toolbar button's symbol or cap, which does nothing.
struct ToolbarFace: View {
    let session: SessionModel
    let button: ToolbarButton
    var size: CGFloat = 18

    var body: some View {
        switch button {
        case .nothing: Color.clear
        case .page(.trackpad): Image(.trackpad)
        case .page(.keyboard): symbol("keyboard")
        case .page(.workspaces): symbol("rectangle.split.3x1")
        case .page(.apps): symbol("square.grid.2x2")
        case .connection: symbol(SessionCommand.connection.systemImage)
        case .view: symbol(SessionCommand.view.systemImage)
        case .zoom: symbol(SessionCommand.zoom.systemImage)
        case .more: symbol("ellipsis")
        case .panels: ToolbarFace(session: session, button: .page(session.panelsButtonPage), size: size)
        case .keys: symbol(SessionCommand.pinnedKeys.systemImage)
        case .pasteMenu: symbol(SessionCommand.paste.systemImage)
        case .touchMode: symbol(SessionCommand.toggleInputMode.systemImage(isOn: session.isOn(.toggleInputMode)))
        case .pinned(let command): PinnedKeyFace(command: command, size: size)
        }
    }

    private func symbol(_ name: String?) -> some View {
        Image(systemName: name ?? "").font(.system(size: size, weight: .medium))
    }
}

extension SessionModel {
    func title(of button: ToolbarButton) -> String {
        switch button {
        case .nothing: String(localized: "Nothing")
        case .page(.keyboard): String(localized: "Keyboard")
        case .page(let page): title(of: page)
        case .connection: SessionCommand.connection.title
        case .view: SessionCommand.view.moreTitle(on: commandContext.desktop)
        case .zoom: SessionCommand.zoom.title
        case .more: String(localized: "More")
        case .panels: String(localized: "Last Panel")
        case .keys: SessionCommand.pinnedKeys.title
        case .pasteMenu: SessionCommand.paste.title
        case .touchMode: SessionCommand.toggleInputMode.title
        case .pinned(let command):
            if case .shortcut = command { command.shortcutTitle(on: commandContext.desktop) } else { title(of: command) }
        }
    }
}

private enum PreviewSurface {
    static let fill = Color(white: 0.17)

    static func handle(vertical: Bool = false) -> some View {
        HandleMark(vertical: vertical)
            .frame(width: vertical ? ToolbarPlan.button : ToolbarPlan.handle, height: vertical ? ToolbarPlan.handle : ToolbarPlan.button)
    }
}

/// The handle with what stays beside it.
struct HandlePreview: View {
    let session: SessionModel
    let button: ToolbarButton

    var body: some View {
        HStack(spacing: 0) {
            if button != .nothing { ToolbarFace(session: session, button: button).frame(width: ToolbarPlan.button, height: ToolbarPlan.button) }
            PreviewSurface.handle()
        }
        .padding(ToolbarPlan.padding / 2)
        .foregroundStyle(.white)
        .background(alignment: .trailing) { HandleEnd(vertical: false) }
        .background(PreviewSurface.fill)
        .clipShape(.capsule)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(button == .nothing ? Text("Handle alone") : Text("Handle and \(session.title(of: button))"))
    }
}

/// The editor's picture of the toolbar as it will be in the room it has now, its keys in order, and the handle.
/// It is made of faces alone, so nothing here can reach the computer.
struct ToolbarPreview: View {
    let session: SessionModel

    var body: some View {
        let keys = SessionCommandCatalog.toolbarKeys(in: session.commandContext)
        List {
            if let now = session.controls.toolbar {
                Section {
                    PlanPicture(session: session, toolbar: updated(now, keys: keys.count), keys: keys)
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.black)
                } header: {
                    Text("Toolbar")
                } footer: {
                    Text("As it fits this screen now. Nothing here is sent to the computer.")
                }
                Section {
                    ForEach(keys.filter { $0 != .pinnedKeys }, id: \.self) { command in
                        HStack(spacing: 12) {
                            PinnedKeyFace(command: command).frame(width: 36, height: 36).accessibilityHidden(true)
                            Text(session.title(of: command))
                        }
                        .accessibilityElement(children: .combine)
                    }
                } header: {
                    Text("Keys")
                } footer: {
                    Text("Swipe along the toolbar for those there is no room for.")
                }
            }
            if session.controls.toolbar?.contents.isLaptopRow != true {
                Section("When Collapsed") {
                    HandlePreview(session: session, button: session.keptButton).frame(maxWidth: .infinity)
                        .listRowBackground(Color.black)
                }
            }
        }
        .navigationTitle("Preview")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("toolbar-preview")
    }

    /// With the pins as they are being edited.
    private func updated(_ toolbar: SessionControls.Toolbar, keys: Int) -> SessionControls.Toolbar {
        var toolbar = toolbar
        guard toolbar.contents.keyCount != keys, toolbar.plan.keys != .absent else { return toolbar }
        toolbar.contents.keyCount = keys
        toolbar.plan = .fitting(toolbar.length, contents: toolbar.contents)
        return toolbar
    }
}

private struct PlanPicture: View {
    let session: SessionModel
    let toolbar: SessionControls.Toolbar
    let keys: [SessionCommand]

    private static let tallest: CGFloat = 420

    private var plan: ToolbarPlan { toolbar.plan }
    private var contents: ToolbarContents { toolbar.contents }

    var body: some View {
        let length = plan.length(of: contents)
        if toolbar.isVertical {
            let scale = min(1, Self.tallest / length)
            picture(length).scaleEffect(scale, anchor: .top).frame(width: SessionLayout.thickness, height: length * scale, alignment: .top)
        } else {
            GeometryReader { proxy in
                picture(length)
                    .scaleEffect(min(1, proxy.size.width / length))
                    .frame(width: proxy.size.width, height: proxy.size.height)
            }
            .frame(height: SessionLayout.thickness)
        }
    }

    private var row: ToolbarKeyRow { ToolbarKeyRow(length: plan.keysLength, count: keys.count) }

    /// Each section's faces.
    private var sections: [[ToolbarButton]] {
        let panels: [ToolbarButton] = switch plan.panels {
        case .shown: session.panelPages.map(ToolbarButton.page)
        case .folded: [.panels]
        case .absent: []
        }
        let shownKeys: [ToolbarButton] = switch plan.keys {
        case .shown: keys.prefix(row.shown).map(ToolbarButton.pinned)
        case .folded: [.keys]
        case .absent: []
        }
        let actions = (plan.showsTouchMode ? [ToolbarButton.touchMode] : []) + (plan.showsZoom ? [.zoom] : []) + (plan.showsPaste ? [.pasteMenu] : []) + [.more]
        return [panels, shownKeys, actions].filter { !$0.isEmpty }
    }

    private func picture(_ length: CGFloat) -> some View {
        let vertical = toolbar.isVertical, sections = sections, key = ToolbarKeyShape.Key(step: row.step, vertical: vertical)
        return ToolbarStack(vertical: vertical) {
            ForEach(sections.indices, id: \.self) { index in
                if index > 0 { Color.clear.frame(width: ToolbarPlan.divider, height: ToolbarPlan.divider) }
                let isKeys = plan.keys == .shown && sections[index].first.map { if case .pinned = $0 { true } else { false } } == true
                ToolbarStack(vertical: vertical) {
                    ForEach(sections[index]) { button in
                        Group {
                            if case .pinned(.modifier(let modifier)) = button { ToolbarModifierFace(session: session, modifier: modifier) }
                            else { ToolbarFace(session: session, button: button) }
                        }
                        .controlStripTarget()
                        .environment(\.toolbarKey, isKeys ? key : nil)
                        .background { if isKeys { ToolbarKeyShape(key: key) } }
                    }
                }
                .frame(width: isKeys && !vertical ? plan.keysLength : nil, height: isKeys && vertical ? plan.keysLength : nil, alignment: vertical ? .top : .leading)
                .clipped()
            }
            if !contents.isLaptopRow {
                PreviewSurface.handle(vertical: vertical)
            }
        }
        .frame(width: vertical ? SessionLayout.thickness : length, height: vertical ? length : SessionLayout.thickness)
        .background(alignment: vertical ? .bottom : .trailing) { if !contents.isLaptopRow { HandleEnd(vertical: vertical) } }
        .background(PreviewSurface.fill)
        .clipShape(.capsule)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(sections.flatMap { $0 }.map { session.title(of: $0) }.formatted(.list(type: .and))))
        .accessibilityIdentifier("toolbar-picture")
    }
}
