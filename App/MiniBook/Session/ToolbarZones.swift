// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import RemoteDesktopCore
import RemoteDesktopInteraction
import SwiftUI
import UIKit

// MARK: Measurement

extension SessionModel {
    fileprivate var isDesktopPageShown: Bool { desktopPage != nil && desktopPage == deckPage }

    /// What the toolbar has to show of this session, with its names measured at this text size.
    func toolbarContents(textSize: DynamicTypeSize, isLaptopRow: Bool = false, hasKeyPreviewToggle: Bool = false) -> ToolbarContents {
        let context = commandContext
        return ToolbarContents(
            // A Mac's apps, also one reached as a plain VNC server, or an Omarchy desktop's workspaces.
            desktopLength: offersInput && (hasDesktopZone || desktopPage != nil) ? DesktopZone.length(of: self, textSize: textSize) : nil,
            pinnedCount: SessionCommandCatalog.pinnedCommands(in: context).count,
            pageCount: offersInput ? 2 : 0,
            keptButton: keptButton,
            hasPaste: hasPasteMenu,
            // More shows it itself.
            isTransferring: marksMoreWithTransfers && keptButton != .more,
            isLaptopRow: isLaptopRow,
            hasKeyPreviewToggle: hasKeyPreviewToggle
        )
    }
}

/// The names beside the toolbar's symbols. The toolbar cannot grow in height, so they stop at the
/// largest size that is not an accessibility one, where the Large Content Viewer takes over.
private enum ToolbarName {
    static let largest = DynamicTypeSize.xxxLarge

    static func width(_ text: String, textSize: DynamicTypeSize) -> CGFloat {
        let size = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: traits(textSize)).pointSize
        let font = UIFont.systemFont(ofSize: size, weight: .semibold)
        return (text as NSString).size(withAttributes: [.font: font]).width.rounded(.up)
    }

    static func scaled(_ length: CGFloat, textSize: DynamicTypeSize) -> CGFloat {
        UIFontMetrics(forTextStyle: .subheadline).scaledValue(for: length, compatibleWith: traits(textSize))
    }

    private static func traits(_ textSize: DynamicTypeSize) -> UITraitCollection {
        UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(min(textSize, largest)))
    }
}

// MARK: Desktop

/// The workspaces under a sliding finger.
struct WorkspaceSlide: Equatable {
    var numbers: [Int]
    var current: Int?
    var selected: Int?
}

/// On a Mac, press and slide for ⌘Tab, with the app in front while the Apps page keeps it known. On an
/// Omarchy desktop, the workspace on screen, with a slide to another. A tap shows the desktop's own
/// page of the deck.
struct DesktopZone: View {
    let session: SessionModel
    let contents: ToolbarContents
    let plan: ToolbarPlan
    let vertical: Bool
    var isInColumn = false
    @Binding var isPressed: Bool
    @Binding var workspaces: WorkspaceSlide?
    /// Told before the panel opens beside the zone.
    let willSlide: () -> Void
    /// Told which page before a tap moves the toolbar from under the finger, and says whether it may.
    let willChange: (DeckPage) -> Bool

    @State private var start = CGPoint.zero
    @State private var icons = AppIconImages()

    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.sessionAccent) private var accent

    /// Not the zone's own: a transfer's progress can come or go beside it under the finger.
    fileprivate static let space = NamedCoordinateSpace.named("session-stage")
    private static let symbol: CGFloat = 26
    /// How far across from the zone a finger can lift and still have chosen.
    private static let reach: CGFloat = 120

    var body: some View {
        let length = plan.desktopLength(of: contents)
        let isOpen = session.appSwitchOffset != nil || workspaces != nil
        let isMarked = session.isDesktopPageShown && !isOpen
        HStack(spacing: 7) {
            symbol.frame(minWidth: Self.symbol)
            if plan.showsNames {
                Text(verbatim: Self.name(of: session))
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .dynamicTypeSize(...ToolbarName.largest)
            }
        }
        .foregroundStyle(isMarked ? accent.glyph : .primary)
        .frame(width: vertical ? ToolbarPlan.button : length, height: vertical ? length : ToolbarPlan.button)
        .background {
            RoundedRectangle(cornerRadius: KeyTone.cornerRadius)
                .fill(isMarked ? accent.tile : .white.opacity(isOpen ? 0.3 : isPressed ? 0.2 : isInColumn ? 0 : 0.12))
                .padding(vertical ? .horizontal : .vertical, 4)
        }
        .contentShape(.rect)
        // The largest text sizes show a control's name large while it is held.
        .pressAndSlide(PressAndSlide(space: Self.space, opensOnHold: session.hasDesktopZone && !textSize.isAccessibilitySize,
                                     opensOnSlide: session.hasDesktopZone, isPressed: $isPressed, onChange: follow))
        .sensoryFeedback(.selection, trigger: session.appSwitchOffset) { _, new in new != nil }
        .sensoryFeedback(.selection, trigger: workspaces?.selected) { _, new in new != nil }
        // The number on it is as fresh as the map's.
        .onAppear { session.desk.beginWatching() }
        .onDisappear {
            session.desk.endWatching()
            session.cancelAppSwitch()
            workspaces = nil
            isPressed = false
        }
        .modifier(DesktopZoneAccessibility(session: session, title: title, tap: tap))
    }

    @ViewBuilder private var symbol: some View {
        if let current = session.showsWorkspaceStrip ? session.desk.state?.currentWorkspace : nil {
            Text(verbatim: "\(current)")
                .font(.system(size: isInColumn ? 20 : 15, weight: .bold, design: .rounded))
                .frame(minWidth: 24, minHeight: 24)
                // In an iPhone Duo's column it is a button like the others, whose surface is all around it.
                .background(.white.opacity(isInColumn ? 0 : 0.22), in: .rect(cornerRadius: 6))
        } else if plan.showsNames, let app = session.frontApp, let icon = icons.image(for: app.id, data: session.macDesk.icons[app.id]) {
            Image(uiImage: icon).resizable().interpolation(.high).scaledToFit().frame(width: Self.symbol, height: Self.symbol)
        } else {
            Image(systemName: Self.systemImage(for: session)).font(.system(size: 17, weight: .medium))
        }
    }

    private var title: String {
        guard session.showsWorkspaceStrip else { return String(localized: "App Switcher") }
        return session.desk.state?.currentWorkspace.map { String(localized: "Workspace \($0)") } ?? String(localized: "Workspace Switcher")
    }

    private static func name(of session: SessionModel) -> String {
        guard session.showsWorkspaceStrip else { return session.frontApp?.name ?? String(localized: "Apps") }
        return session.desk.state?.currentWorkspace == nil ? String(localized: "Workspaces") : String(localized: "Workspace")
    }

    /// On an Omarchy desktop it stands for the current workspace's number while nobody knows that.
    static func systemImage(for session: SessionModel) -> String {
        session.showsWorkspaceStrip ? "number.square" : "square.grid.2x2"
    }

    static func length(of session: SessionModel, textSize: DynamicTypeSize) -> CGFloat {
        min(symbol + 7 + ToolbarName.width(name(of: session), textSize: textSize) + 24, ToolbarName.scaled(150, textSize: textSize))
    }

    private func follow(_ phase: PressAndSlide.Phase, _ location: CGPoint) {
        let steps = DesktopSlide.steps(vertical ? location.y - start.y : location.x - start.x)
        switch phase {
        case .tapped:
            if session.desktopPage.map(willChange) ?? true { tap() }
        case .opened:
            start = location
            willSlide()
            if session.showsWorkspaceStrip {
                let current = session.desk.state?.currentWorkspace
                workspaces = WorkspaceSlide(numbers: session.desk.shownWorkspaces, current: current, selected: current)
            } else {
                session.beginAppSwitch()
            }
        case .moved:
            if let slide = workspaces {
                workspaces?.selected = DesktopSlide.workspace(steps, along: slide.numbers, from: slide.current)
            } else {
                // A press alone is on the app used before, as ⌘Tab is.
                session.moveAppSwitch(to: 1 + steps)
            }
        case .lifted:
            // Away from the zone the finger has changed its mind.
            let distance = vertical ? location.x - start.x : location.y - start.y
            if abs(distance) > Self.reach { return follow(.cancelled, location) }
            follow(.moved, location)
            if let slide = workspaces, let number = slide.selected, number != slide.current { session.goToWorkspace(number) }
            workspaces = nil
            session.finishAppSwitch()
        case .cancelled:
            workspaces = nil
            session.cancelAppSwitch()
        }
    }

    private func tap() {
        if let page = session.desktopPage { session.run(.desktopPage(page)) } else { session.switchToPreviousApp() }
    }
}

/// VoiceOver's way to what a slide does.
private struct DesktopZoneAccessibility: ViewModifier {
    let session: SessionModel
    let title: String
    let tap: () -> Void

    func body(content: Content) -> some View {
        let isShown = session.isDesktopPageShown
        let element = content
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(isShown ? [.isButton, .isSelected] : .isButton)
            .accessibilityLabel(title)
            .accessibilityAction { tap() }
            .accessibilityShowsLargeContentViewer { Label(title, systemImage: DesktopZone.systemImage(for: session)) }
            .accessibilityIdentifier("desktop-zone")
        if session.showsWorkspaceStrip {
            let hinted = element.accessibilityHint(isShown ? "Hides the workspaces" : "Shows the workspaces")
            if let current = session.desk.state?.currentWorkspace {
                hinted.accessibilityAdjustableAction { direction in
                    let step = direction == .increment ? 1 : -1
                    guard let number = DesktopSlide.workspace(step, along: session.desk.shownWorkspaces, from: current),
                          number != current else { return }
                    session.goToWorkspace(number)
                }
            } else {
                // Without SSH nobody knows which one the next is from.
                hinted.accessibilityActions {
                    ForEach(session.desk.shownWorkspaces, id: \.self) { number in
                        Button("Workspace \(number)") { session.goToWorkspace(number) }
                    }
                }
            }
        } else {
            element.accessibilityValue(session.frontApp?.name ?? "")
                .accessibilityHint(session.desktopPage == nil ? "Switches to the app used before" : isShown ? "Hides the apps" : "Shows the apps")
                .accessibilityAction(named: "Switch to Last App") { session.switchToPreviousApp() }
        }
    }
}

/// What a finger sliding along the Desktop zone is on. The Mac draws its own switcher on the picture,
/// with its apps, so for ⌘Tab this says only what is held and how far along it is.
struct DesktopSlidePanel: View {
    let session: SessionModel
    let workspaces: WorkspaceSlide?
    /// The room across the picture.
    let room: CGFloat

    var body: some View {
        VStack(spacing: 8) {
            if let workspaces {
                numbers(workspaces)
                Text(workspaces.selected.map { String(localized: "Workspace \($0)") } ?? String(localized: "Slide to choose a workspace"))
            } else if let offset = session.appSwitchOffset {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.backward").foregroundStyle(offset < 1 ? .primary : .tertiary)
                    cap("command", isHeld: true)
                    cap("arrow.right.to.line", isHeld: false)
                    Image(systemName: "chevron.forward").foregroundStyle(offset > 1 ? .primary : .tertiary)
                }
                .font(.system(size: 15, weight: .semibold))
                Text("⌘ held · \(Self.place(of: offset))")
            }
        }
        .font(.footnote.weight(.semibold))
        .lineLimit(1)
        .foregroundStyle(.white)
        .padding(12)
        .fixedSize()
        .glassEffect(.regular.tint(.black.opacity(0.5)), in: .rect(cornerRadius: 22))
        .environment(\.colorScheme, .dark)
        // Workspaces and the Mac's switcher both run from left to right, as the finger does.
        .environment(\.layoutDirection, .leftToRight)
        .dynamicTypeSize(...ToolbarName.largest)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("desktop-slide")
    }

    private func numbers(_ slide: WorkspaceSlide) -> some View {
        // As big as the Mac's switcher has its icons, unless there are too many for the screen. The
        // smallest leave out those furthest from the finger.
        let spacing: CGFloat = 8, least: CGFloat = 24, width = room - 24 + spacing
        let numbers = DesktopSlide.window(of: slide.numbers, around: slide.selected, count: max(1, Int(width / (least + spacing))))
        let size = min(44, max(least, width / CGFloat(max(1, numbers.count)) - spacing))
        return HStack(spacing: spacing) {
            ForEach(numbers, id: \.self) { number in
                let isSelected = number == slide.selected
                Text(verbatim: "\(number)")
                    .font(.system(size: size * 0.45, weight: .bold, design: .rounded))
                    .foregroundStyle(isSelected ? .black : .white)
                    .frame(width: size, height: size)
                    .background(.white.opacity(isSelected ? 0.94 : 0.16), in: .rect(cornerRadius: size / 4))
            }
        }
    }

    private func cap(_ symbol: String, isHeld: Bool) -> some View {
        Image(systemName: symbol)
            .foregroundStyle(isHeld ? .black : .white)
            .frame(width: 40, height: 36)
            .background(.white.opacity(isHeld ? 0.94 : 0.16), in: .rect(cornerRadius: 9))
    }

    private static func place(of offset: Int) -> String {
        switch offset {
        case 0: String(localized: "This App")
        case 1: String(localized: "Last App")
        case 2...: String(localized: "\(offset) Apps Along")
        default: String(localized: "\(-offset) Back")
        }
    }
}

// MARK: Pinned

/// A pinned command's face: its symbol, or the words on its cap.
struct PinnedKeyFace: View {
    let command: SessionCommand
    /// Whether the command's state is on, for a symbol that shows it.
    var isOn: Bool?
    var size: CGFloat = 18

    var body: some View {
        if case .omarchy(.menu) = command {
            Image(.omarchy).font(.system(size: size, weight: .medium))
        } else if let symbol = command.pinnedImage(isOn: isOn) {
            Image(systemName: symbol).font(.system(size: size, weight: .medium))
        } else if let keys = command.combination, keys.symbols.count > 3 {
            // Too long for one line of a toolbar button.
            VStack(spacing: 0) {
                Text(verbatim: keys.modifiers.shortcutSymbols).font(.system(size: size - 7, weight: .semibold, design: .rounded))
                Text(verbatim: keys.keySymbol).font(.system(size: size - 5, weight: .semibold, design: .rounded))
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
        } else {
            Text(command.toolbarCap)
                .font(.system(size: size - 3, weight: .semibold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
    }
}

/// A control of the Pinned zone. Held, it opens the editor in place of what a tap does, also while a tap
/// would do nothing. A finger that moves takes the toolbar with it.
private struct PinnedZoneButton<Label: View>: View {
    let session: SessionModel
    let isEnabled: Bool
    let action: () -> Void
    @ViewBuilder let label: Label

    @State private var isPressed = false
    @State private var holds = 0
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        label
            .opacity(isEnabled ? (isPressed ? 0.6 : 1) : 0.35)
            // The largest text sizes show a control's name large while it is held. More has the editor.
            .pressAndSlide(PressAndSlide(space: DesktopZone.space, opensOnHold: !textSize.isAccessibilitySize, opensOnSlide: false,
                                         isPressed: $isPressed) { phase, _ in
                switch phase {
                case .tapped: if isEnabled { action() }
                case .opened: if session.run(.editToolbar) == .done { holds += 1 }
                case .moved, .lifted, .cancelled: break
                }
            })
            .sensoryFeedback(.impact, trigger: holds)
            // VoiceOver's activation is never a hold, and it says when a tap would do nothing.
            .accessibilityRepresentation { Button(action: action) { label }.disabled(!isEnabled) }
            .accessibilityAction(named: "Edit Toolbar") { session.run(.editToolbar) }
    }
}

extension SessionModel {
    /// A tap on a pinned command that showed its state as `isOn`. One that could not act by the time it
    /// was tapped says so.
    func press(_ command: SessionCommand, shownOn isOn: Bool) {
        let result = switch command {
        case .paste: pasteDeviceClipboard()
        case .fullScreen: withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : .smooth) { run(command, shownOn: isOn) }
        default: run(command, shownOn: isOn)
        }
        guard result != .done else { return }
        AccessibilityNotification.Announcement(String(localized: "\(title(of: command)) isn’t available right now.")).post()
    }
}

struct PinnedKeyButton: View {
    let session: SessionModel
    let command: SessionCommand
    let isEnabled: Bool

    var body: some View {
        let isOn = session.isOn(command)
        let title = session.title(of: command)
        PinnedZoneButton(session: session, isEnabled: isEnabled) { session.press(command, shownOn: isOn) } label: {
            PinnedKeyFace(command: command, isOn: isOn)
                .foregroundStyle(.primary)
                .controlStripTarget()
                .overlay(alignment: .bottom) {
                    // Where the symbol does not say so.
                    if isOn, command.pinnedImage(isOn: true) == command.pinnedImage(isOn: false) {
                        ToolbarDot()
                    }
                }
        }
        .accessibilityLabel(title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityShowsLargeContentViewer { VStack { PinnedKeyFace(command: command, isOn: isOn); Text(title) } }
        .accessibilityIdentifier(command.pinnedIdentifier)
    }
}

/// The pinned commands the toolbar has no room for, in a grid that opens from one button.
struct PinnedKeysButton: View {
    let session: SessionModel
    let commands: [SessionCommand]
    /// The toolbar has no room for its modifiers either.
    var offersModifiers = false
    var isEnabled = true
    /// On the row above the iOS keyboard, which would go if the grid took the keyboard from the session.
    var isOverKeyboard = false
    @State private var page = Page.pins
    @State private var isOpen = false
    /// Waits for the grid to go, since a sheet cannot open over it, with the state it showed.
    @State private var chosen: (command: SessionCommand, isOn: Bool)?
    /// After the grid has gone, in place of a command.
    @State private var wantsEditor = false
    @ScaledMetric(relativeTo: .caption) private var scaledCell: CGFloat = 88
    @Environment(\.sessionAccent) private var accent
    @Environment(\.dynamicTypeSize) private var textSize

    private static let spacing: CGFloat = 8

    /// The person's own, and the keys that no on-screen keyboard here has.
    private enum Page: Hashable { case pins, functionKeys, moreKeys }

    private var shown: [SessionCommand] {
        switch page {
        case .pins: (offersModifiers ? ToolbarModifier.all.map(SessionCommand.modifier) : []) + commands
        case .functionKeys: SessionCommandCatalog.keyPages[0].keys
        case .moreKeys: SessionCommandCatalog.keyPages.dropFirst().flatMap(\.keys)
        }
    }

    /// Three across and the toolbar fit between a folded iPhone Duo's edge and its clock.
    private var cell: CGFloat { min(scaledCell, 96) }

    var body: some View {
        let keys = SessionCommand.pinnedKeys
        let symbol = keys.systemImage(on: session.commandContext.desktop) ?? ""
        PinnedZoneButton(session: session, isEnabled: isEnabled) {
            page = .pins
            isOpen = true
        } label: { ControlStripGlyph(systemImage: symbol).background { if isOpen { ToolbarTile(fill: accent.tile) } }.foregroundStyle(isOpen ? accent.glyph : .primary) }
            .accessibilityLabel(keys.title)
            .accessibilityHint("Shows the keys there is no room for")
            .accessibilityShowsLargeContentViewer { Label(keys.title, systemImage: symbol) }
            .accessibilityIdentifier(keys.identifier() ?? "")
            .onChange(of: isOpen) { _, new in session.setShortcutsOpen(new) { isOpen = false } }
            .onDisappear { session.setShortcutsOpen(false) }
            .popover(isPresented: $isOpen) {
                panel.onDisappear {
                    if wantsEditor {
                        wantsEditor = false
                        session.run(.editToolbar)
                    }
                    guard let (command, isOn) = chosen else { return }
                    chosen = nil
                    session.setShortcutsOpen(false)
                    session.press(command, shownOn: isOn)
                }
            }
    }

    private var panel: some View {
        let isLarge = textSize.isAccessibilitySize
        // Names this large need a line each.
        let columns = isLarge ? 1 : 3
        let width = isLarge ? 280 : CGFloat(columns) * (cell + Self.spacing) - Self.spacing
        return VStack(spacing: 12) {
            let header = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout())
            header {
                Text(SessionCommand.pinnedKeys.title).font(.headline).accessibilityAddTraits(.isHeader)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Edit Toolbar") {
                    wantsEditor = true
                    isOpen = false
                }
                .font(.subheadline)
                .foregroundStyle(.primary)
                .frame(minHeight: 44)
                .disabled(!SessionCommandCatalog.isEnabled(.editToolbar, in: session.commandContext))
                .accessibilityIdentifier("edit-from-shortcuts")
            }
            .padding(.horizontal, 4)
            ScrollIfNeeded {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Self.spacing), count: columns), spacing: Self.spacing) {
                    ForEach(shown, id: \.self, content: key)
                }
            }
            Picker("Keys", selection: $page) {
                Text("Pinned").tag(Page.pins)
                Text("F1–F12").tag(Page.functionKeys)
                Text("More Keys").tag(Page.moreKeys)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("shortcut-pages")
        }
        // With its arrow at a side the popover has a little less.
        .frame(idealWidth: width, maxWidth: width)
        .padding(12)
        .background { if !isOverKeyboard { LocalFocus { isOpen = false } } }
        .presentationCompactAdaptation(.popover)
        .sessionPanelBackground()
        .environment(\.colorScheme, .dark)
    }

    private func key(_ command: SessionCommand) -> some View {
        let isLarge = textSize.isAccessibilitySize
        let isOn = session.isOn(command)
        let title = session.title(of: command)
        let layout = isLarge ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 4))
        let isEnabled = SessionCommandCatalog.isEnabled(command, in: session.shortcutsContext)
        // A key may be wanted again, or held to repeat, so it is read from when the finger lands.
        var held: KeyCode?
        if case .key(let key) = command, key.modifier == nil, key != .capsLock { held = key }
        var state: ModifierLatch.State?
        if case .modifier(let modifier) = command {
            held = modifier.key
            state = session.uiState.modifiers.state(of: modifier)
        }
        return Button {
            guard held == nil else { return }
            if case .key = command {
                session.press(command, shownOn: isOn)
            } else {
                // Anything else has changed what is on screen.
                chosen = (command, isOn)
                isOpen = false
            }
        } label: {
            layout {
                if case .modifier(let modifier) = command, let state {
                    ToolbarModifierFace(session: session, modifier: modifier, state: state)
                } else {
                    PinnedKeyFace(command: command, isOn: isOn, size: 20).frame(minWidth: isLarge ? 44 : 0)
                }
                Text(title).font(.caption).lineLimit(2).minimumScaleFactor(0.7)
                    .multilineTextAlignment(isLarge ? .leading : .center)
            }
            .padding(isLarge ? 10 : 4)
            .frame(maxWidth: .infinity, alignment: isLarge ? .leading : .center)
            // Room for a name on two lines, so that every key is as tall.
            .frame(minHeight: isLarge ? 44 : cell * 0.9)
            .background(.white.opacity(0.12), in: .rect(cornerRadius: 12))
            .overlay(alignment: .bottom) { if isOn, state == nil { ToolbarDot() } }
            .contentShape(.rect)
        }
        .buttonStyle(StripButtonStyle())
        .modifier(HeldKey(session: session, key: held, isEnabled: isEnabled) { session.press(command, shownOn: isOn) })
        .disabled(!isEnabled)
        .accessibilityLabel(title)
        .accessibilityValue(state?.value ?? Text(verbatim: ""))
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier(command.pinnedIdentifier)
    }
}

/// Has a button press a key for as long as a finger is on it, as the keys above the keyboard do.
/// Without a key the button is left as it is.
private struct HeldKey: ViewModifier {
    let session: SessionModel
    let key: KeyCode?
    let isEnabled: Bool
    /// Presses the key without a finger on it, as VoiceOver does.
    let press: () -> Void

    func body(content: Content) -> some View {
        if let key {
            content
                .gesture(KeyTouch { phase in
                    if isEnabled || phase != .began { session.touchAccessoryKey(key, phase) }
                })
                .accessibilityAction { press() }
                .onDisappear { session.touchAccessoryKey(key, .cancelled) }
        } else {
            content
        }
    }
}

// MARK: Modifiers

enum ToolbarModifier {
    /// Those that stay in place on the toolbar whatever panel is up. Shift is with the letters.
    static let all: [ModifierLatch.Modifier] = [.control, .option, .command]
}

private extension ModifierLatch.State {
    var value: Text {
        switch self {
        case .off: Text("Off")
        case .oneShot: Text("On for the next key")
        case .locked: Text("Locked")
        }
    }
}

private extension SessionCommand {
    var toolbarCap: String {
        if case .modifier(let modifier) = self { modifier.symbol } else { keyCap ?? title }
    }
}

/// A modifier for the next key or click, or until it is tapped again. Held, it goes with whatever is done meanwhile.
struct ToolbarModifierButton: View {
    let session: SessionModel
    let modifier: ModifierLatch.Modifier
    @State private var isPressed = false
    @Environment(\.sessionAccent) private var accent

    var body: some View {
        let state = session.uiState.modifiers.state(of: modifier, side: .left)
        let name = session.title(of: .modifier(modifier))
        let key = modifier.key ?? .function
        ToolbarModifierFace(session: session, modifier: modifier, state: state)
            .opacity(isPressed ? 0.6 : 1)
            .controlStripTarget()
            .gesture(KeyTouch { phase in
                isPressed = phase == .began
                session.touchAccessoryKey(key, phase)
            })
            .onDisappear { session.touchAccessoryKey(key, .cancelled) }
            .sensoryFeedback(.selection, trigger: state)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(state == .off ? .isButton : [.isButton, .isSelected])
            .accessibilityLabel(name)
            .accessibilityValue(state.value)
            .accessibilityAction { session.tapModifier(modifier) }
            .accessibilityShowsLargeContentViewer { Text(verbatim: "\(modifier.symbol)  \(name)") }
            .accessibilityIdentifier("toolbar-\(modifier.rawValue)")
    }
}

/// Off has no mark, the next key a dot and locked a lock, so that they differ without colour too.
struct ToolbarModifierFace: View {
    let session: SessionModel
    let modifier: ModifierLatch.Modifier
    var state = ModifierLatch.State.off
    @Environment(\.sessionAccent) private var accent

    var body: some View {
        Group {
            if session.callsCommandSuper, let label = ModifierKeyCap.pcLabel(of: modifier) {
                Text(label).font(.system(size: 13, weight: .semibold, design: .rounded)).minimumScaleFactor(0.6).lineLimit(1).padding(.horizontal, 5)
            } else {
                Text(verbatim: modifier.symbol).font(.system(size: 19, weight: .medium))
            }
        }
        .foregroundStyle(state == .off ? .primary : accent.glyph)
        .frame(maxWidth: ToolbarPlan.button, maxHeight: ToolbarPlan.button)
        .background { if state != .off { ToolbarTile(fill: accent.tile) } }
        .overlay(alignment: .bottom) { if state == .oneShot { ToolbarDot().padding(.bottom, 3) } }
        .overlay(alignment: .bottomTrailing) {
            if state == .locked {
                Image(systemName: "lock.fill").font(.system(size: 8, weight: .bold)).foregroundStyle(accent.glyph).padding(8)
            }
        }
    }
}

/// Takes the tap beside an open popover, which iOS gives to what is under it as well as closing the popover. Nothing
/// reaches the computer with it.
struct PopoverShield: ViewModifier {
    let session: SessionModel
    /// Over the content and no larger, for controls that would take the tap themselves.
    var isInFront = false
    @State private var isUp = false

    func body(content: Content) -> some View {
        let isOpen = session.controls.isShortcutsOpen || session.controls.isMoreOpen
        content
            .background {
                if !isInFront, isOpen || isUp {
                    // The laptop row is small, and what is open over it is beside the desktop and the deck.
                    Color.clear.contentShape(.rect).frame(width: 4000, height: 4000).onTapGesture {}.accessibilityHidden(true)
                }
            }
            .overlay {
                if isInFront, isOpen || isUp {
                    Color.clear.contentShape(.rect).onTapGesture {}.accessibilityHidden(true)
                }
            }
            .task(id: isOpen) {
                if isOpen {
                    isUp = true
                } else if isUp {
                    // Until the finger that closed it has gone.
                    try? await Task.sleep(for: .milliseconds(300))
                    if !Task.isCancelled { isUp = false }
                }
            }
    }
}
