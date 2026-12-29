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
        case .desktop: symbol(DesktopZone.systemImage(for: session))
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
        case .page(let page): page.title
        case .connection: SessionCommand.connection.title
        case .view: SessionCommand.view.moreTitle(on: commandContext.desktop)
        case .zoom: SessionCommand.zoom.title
        case .more: String(localized: "More")
        case .desktop: showsWorkspaceStrip ? String(localized: "Workspace Switcher") : String(localized: "App Switcher")
        case .keys: SessionCommand.pinnedKeys.title
        case .pasteMenu: String(localized: "Paste Menu")
        case .touchMode: SessionCommand.toggleInputMode.title
        case .pinned(let command):
            if case .shortcut = command { command.shortcutTitle(on: commandContext.desktop) } else { title(of: command) }
        }
    }
}

/// The handle with what stays beside it.
struct HandlePreview: View {
    let session: SessionModel
    let button: ToolbarButton

    var body: some View {
        HStack(spacing: 0) {
            if button != .nothing { ToolbarFace(session: session, button: button).frame(width: ToolbarPlan.button, height: ToolbarPlan.button) }
            Image(systemName: "arrow.left.and.line.vertical.and.arrow.right")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.black)
                .frame(width: 38, height: 38)
                .background(.white.opacity(0.94), in: .capsule)
                .padding(3)
        }
        .foregroundStyle(.white)
        .background(PreviewSurface.fill, in: .capsule)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(button == .nothing ? Text("Handle alone") : Text("Handle and \(session.title(of: button))"))
    }
}

private enum PreviewSurface {
    static let fill = Color(white: 0.17)
}

/// The editor's picture of the toolbar as it will be in the room it has now, what goes to Shortcuts, and the handle.
/// It is made of faces alone, so nothing here can reach the computer.
struct ToolbarPreview: View {
    let session: SessionModel
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let accessory = KeyboardAccessoryBar.preview(of: session, textSize: textSize)
        let context = session.commandContext
        let pins = SessionCommandCatalog.pinnedCommands(in: context)
        let now = session.controls.toolbar
        let plan = now.map { ToolbarPlan.fitting($0.length, contents: contents($0.contents, pins: pins), vertical: $0.isVertical) }
        List {
            if accessory != nil || now != nil {
                Section {
                    Group {
                        if let accessory {
                            accessoryPicture(accessory.buttons)
                        } else if let now, let plan {
                            PlanPicture(session: session, plan: plan, contents: contents(now.contents, pins: pins), pins: pins, toolbar: now)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.black)
                } header: {
                    Text("Toolbar")
                } footer: {
                    Text("As it fits this screen now. Nothing here is sent to the computer.")
                }
                let folded = accessory?.folded ?? plan.map { SessionCommandCatalog.foldedCommands($0, in: context) } ?? []
                if !folded.isEmpty {
                    Section(SessionCommand.pinnedKeys.title) {
                        ForEach(folded, id: \.self) { command in
                            HStack(spacing: 12) {
                                PinnedKeyFace(command: command).frame(width: 36, height: 36).accessibilityHidden(true)
                                Text(session.title(of: command))
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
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

    private func accessoryPicture(_ buttons: [ToolbarButton]) -> some View {
        let names = buttons.filter { $0 != .nothing }.map { session.title(of: $0) } + [String(localized: "Hide Keyboard")]
        return GeometryReader { proxy in
            let width = CGFloat(buttons.count + 1) * ToolbarPlan.button + ToolbarPlan.padding
            HStack(spacing: 0) {
                ForEach(buttons.indices, id: \.self) { index in
                    Group {
                        if case .pinned(.modifier(let modifier)) = buttons[index] {
                            ToolbarModifierFace(session: session, modifier: modifier)
                        } else {
                            ToolbarFace(session: session, button: buttons[index])
                        }
                    }
                    .frame(width: ToolbarPlan.button)
                }
                Image(systemName: "keyboard.chevron.compact.down").frame(width: ToolbarPlan.button)
            }
            .frame(width: width, height: ToolbarPlan.button)
            .background(PreviewSurface.fill, in: .capsule)
            .foregroundStyle(.white)
            .environment(\.colorScheme, .dark)
            .scaleEffect(min(1, proxy.size.width / width))
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .frame(height: ToolbarPlan.button)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(names.formatted(.list(type: .and))))
        .accessibilityIdentifier("toolbar-picture")
    }

    private func contents(_ contents: ToolbarContents, pins: [SessionCommand]) -> ToolbarContents {
        var contents = contents
        contents.pinnedCount = pins.count
        return contents
    }
}

private struct PlanPicture: View {
    let session: SessionModel
    let plan: ToolbarPlan
    let contents: ToolbarContents
    let pins: [SessionCommand]
    let toolbar: SessionControls.Toolbar

    private static let tallest: CGFloat = 420

    var body: some View {
        let vertical = toolbar.isVertical
        let length = plan.isJoined ? plan.length(of: contents) : max(toolbar.length, plan.length(of: contents))
        if vertical {
            let scale = min(1, Self.tallest / length)
            picture(length).scaleEffect(scale, anchor: .top).frame(width: ToolbarPlan.button, height: length * scale, alignment: .top)
        } else {
            GeometryReader { proxy in
                let scale = min(1, proxy.size.width / length)
                picture(length)
                    .scaleEffect(scale)
                    .frame(width: proxy.size.width, height: proxy.size.height)
            }
            .frame(height: ToolbarPlan.button)
        }
    }

    private func picture(_ length: CGFloat) -> some View {
        let vertical = toolbar.isVertical
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        let zones = [leading, middle, trailing].filter { !$0.isEmpty }
        return layout {
            ForEach(zones.indices, id: \.self) { index in
                if index > 0 { if plan.isJoined { Color.clear.frame(width: plan.dividerLength, height: plan.dividerLength) } else { Spacer(minLength: ToolbarPlan.islandGap) } }
                layout { ForEach(zones[index].indices, id: \.self) { zones[index][$0] } }
                    .padding(vertical ? .vertical : .horizontal, plan.isJoined ? 0 : ToolbarPlan.padding / 2)
                    .background(plan.isJoined ? .clear : PreviewSurface.fill, in: .capsule)
            }
        }
        .padding(vertical ? .vertical : .horizontal, plan.isJoined ? ToolbarPlan.padding / 2 : 0)
        .frame(width: vertical ? ToolbarPlan.button : length, height: vertical ? length : ToolbarPlan.button)
        .background(plan.isJoined ? PreviewSurface.fill : .clear, in: .capsule)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(names.formatted(.list(type: .and))))
        .accessibilityIdentifier("toolbar-picture")
    }

    private var names: [String] {
        var names: [String] = []
        if contents.desktopLength != nil { names.append(session.title(of: ToolbarButton.desktop)) }
        names.append(session.title(of: ToolbarButton.more))
        if plan.showsZoom { names.append(session.title(of: ToolbarButton.zoom)) }
        if plan.showsTouchMode { names.append(session.title(of: ToolbarButton.touchMode)) }
        names += pins.prefix(plan.pinnedCount).map { session.title(of: $0) }
        if plan.showsModifiers { names += ToolbarModifier.all.map { session.title(of: SessionCommand.modifier($0)) } }
        if plan.showsKeys { names.append(session.title(of: ToolbarButton.keys)) }
        if plan.showsPaste { names.append(session.title(of: ToolbarButton.pasteMenu)) }
        if contents.hasKeyPreviewToggle { names.append(String(localized: "Character Preview")) }
        if contents.pageCount > 0 { names += [session.title(of: ToolbarButton.page(.keyboard)), session.title(of: ToolbarButton.page(.trackpad))] }
        return names
    }

    private func slot(_ view: some View, length: CGFloat? = nil) -> AnyView {
        let length = length ?? plan.buttonLength
        return AnyView(view.frame(width: toolbar.isVertical ? ToolbarPlan.button : length, height: toolbar.isVertical ? length : ToolbarPlan.button))
    }

    private func face(_ button: ToolbarButton) -> AnyView { slot(ToolbarFace(session: session, button: button)) }

    private var leading: [AnyView] {
        var views: [AnyView] = []
        if let length = plan.desktopLength(of: contents) { views.append(slot(ToolbarFace(session: session, button: .desktop), length: length)) }
        views.append(face(.more))
        if plan.showsZoom { views.append(face(.zoom)) }
        if plan.showsTouchMode { views.append(face(.touchMode)) }
        return views
    }

    private var middle: [AnyView] {
        var views = pins.prefix(plan.pinnedCount).map { face(.pinned($0)) }
        if plan.dividesPins { views.append(slot(Rectangle().fill(.white.opacity(0.3)).frame(width: toolbar.isVertical ? 18 : 1, height: toolbar.isVertical ? 1 : 18), length: plan.dividerLength)) }
        if plan.showsModifiers { views += ToolbarModifier.all.map { slot(ToolbarModifierFace(session: session, modifier: $0)) } }
        if plan.showsKeys { views.append(face(.keys)) }
        if plan.showsPaste { views.append(face(.pasteMenu)) }
        return views
    }

    private var trailing: [AnyView] {
        var views: [AnyView] = []
        if contents.hasKeyPreviewToggle { views.append(slot(Image(systemName: "character.cursor.ibeam").font(.system(size: 18, weight: .medium)))) }
        if contents.pageCount > 0 { views += [face(.page(.keyboard)), face(.page(.trackpad))] }
        if !contents.isLaptopRow { views.append(slot(Image(systemName: "arrow.right.and.line.vertical.and.arrow.left").font(.system(size: 16, weight: .semibold)))) }
        return views
    }
}
