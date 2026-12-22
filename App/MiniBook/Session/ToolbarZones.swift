// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import RemoteDesktopInteraction
import SwiftUI
import UIKit

// MARK: Measurement

extension SessionModel {
    /// What the toolbar has to show of this session, with its names measured at this text size.
    func toolbarContents(textSize: DynamicTypeSize, isLaptopRow: Bool = false, hasKeyPreviewToggle: Bool = false) -> ToolbarContents {
        let computer = ComputerMenu.length(of: ComputerMenu.name(of: self, isLaptopRow: isLaptopRow), textSize: textSize)
        let context = commandContext
        return ToolbarContents(
            computerLength: computer,
            // A Mac's apps, or an Omarchy desktop's workspaces. Other desktops have neither.
            desktopLength: offersInput && context.desktop != .other ? DesktopZone.length(of: self, textSize: textSize) : nil,
            hasDisplays: layout.displays.count > 1,
            pinnedCount: SessionCommandCatalog.pinnedCommands(in: context).count,
            pageCount: offersInput ? deckPages.count : 0,
            hasDesktopPage: offersInput && desktopPage != nil,
            isTransferring: transfers.hasActivity,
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

// MARK: Session

/// What the computer is, with its name where there is room, and its connection's menu.
struct ComputerMenu: View {
    let session: SessionModel
    let contents: ToolbarContents
    let plan: ToolbarPlan

    var body: some View {
        let warns = Self.warns(session, isLaptopRow: contents.isLaptopRow)
        Menu {
            SessionConnectionMenu(session: session)
        } label: {
            HStack(spacing: 6) {
                Group {
                    if warns {
                        Image(systemName: "lock.open.fill").foregroundStyle(.yellow)
                    } else {
                        Image(kind: session.kind)
                    }
                }
                .font(.system(size: 17, weight: .medium))
                if plan.showsNames {
                    Text(verbatim: Self.name(of: session, isLaptopRow: contents.isLaptopRow))
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: plan.showsNames ? contents.computerLength : ToolbarPlan.button, height: ToolbarPlan.button)
            .contentShape(.rect)
        }
        .dynamicTypeSize(...ToolbarName.largest)
        .tint(.primary)
        .accessibilityLabel(session.title)
        .accessibilityValue(session.statusLine)
        .accessibilityShowsLargeContentViewer { Label { Text(verbatim: session.title) } icon: { Image(kind: session.kind) } }
        .accessibilityIdentifier("connection-menu")
    }

    /// Folded like a laptop there is no title bar to say so.
    private static func warns(_ session: SessionModel, isLaptopRow: Bool) -> Bool {
        isLaptopRow && !session.computer.isDemo && session.info != nil && !session.isSessionEncrypted
    }

    static func name(of session: SessionModel, isLaptopRow: Bool) -> String {
        warns(session, isLaptopRow: isLaptopRow) ? String(localized: "Not Secure") : session.title
    }

    static func length(of name: String, textSize: DynamicTypeSize) -> CGFloat {
        // The symbol, the chevron, the gaps between them and a margin at each end.
        let fixed: CGFloat = 26 + 6 + 6 + 10 + 16
        return min(fixed + ToolbarName.width(name, textSize: textSize), ToolbarName.scaled(150, textSize: textSize))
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
    @Binding var isPressed: Bool
    @Binding var workspaces: WorkspaceSlide?
    /// Told before the panel opens beside the zone.
    var willSlide: () -> Void = {}
    /// Told before a tap moves the toolbar from under the finger.
    var willChange: () -> Void = {}

    @State private var start = CGPoint.zero
    @State private var icons = AppIconImages()
    @State private var taps = SecondTap()

    @Environment(\.dynamicTypeSize) private var textSize

    /// Not the zone's own: a transfer's progress can come or go beside it under the finger.
    private static let space = NamedCoordinateSpace.named("session-stage")
    private static let symbol: CGFloat = 26

    var body: some View {
        let length = plan.showsNames ? contents.desktopLength ?? ToolbarPlan.desktopSymbol : ToolbarPlan.desktopSymbol
        let isOpen = session.appSwitchOffset != nil || workspaces != nil
        HStack(spacing: 7) {
            symbol.frame(minWidth: Self.symbol)
            if plan.showsNames {
                Text(verbatim: Self.name(of: session))
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .dynamicTypeSize(...ToolbarName.largest)
            }
        }
        .foregroundStyle(.primary)
        .frame(width: vertical ? ToolbarPlan.button : length, height: vertical ? length : ToolbarPlan.button)
        .background {
            // Without a button in the switch, its page is this one's to mark.
            let isMarked = !plan.showsDesktopPage && session.desktopPage == session.deckPage
            Capsule().fill(isMarked && !isOpen ? Color.prominentFill : .white.opacity(isOpen ? 0.3 : isPressed ? 0.2 : 0.12))
                .padding(vertical ? .horizontal : .vertical, 4)
        }
        .contentShape(.rect)
        // The largest text sizes show a control's name large while it is held.
        .gesture(PressAndSlide(space: Self.space, opensOnHold: !textSize.isAccessibilitySize, isPressed: $isPressed, onChange: follow))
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
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .frame(minWidth: 24, minHeight: 24)
                .background(.white.opacity(0.22), in: .rect(cornerRadius: 6))
        } else if let app = session.shownFrontApp, let icon = icons.image(for: app.id, data: session.macDesk.icons[app.id]) {
            Image(uiImage: icon).resizable().interpolation(.high).scaledToFit().frame(width: Self.symbol, height: Self.symbol)
        } else {
            Image(systemName: Self.systemImage(for: session)).font(.system(size: 17, weight: .medium))
        }
    }

    private var title: String {
        guard session.showsWorkspaceStrip else { return String(localized: "App Switcher") }
        return session.desk.state?.currentWorkspace.map { String(localized: "Workspace \($0)") } ?? String(localized: "Workspaces")
    }

    private static func name(of session: SessionModel) -> String {
        guard session.showsWorkspaceStrip else { return session.shownFrontApp?.name ?? String(localized: "Apps") }
        return session.desk.state?.currentWorkspace == nil ? String(localized: "Workspaces") : String(localized: "Workspace")
    }

    static func systemImage(for session: SessionModel) -> String {
        session.showsWorkspaceStrip ? "rectangle.split.3x1" : "rectangle.on.rectangle"
    }

    static func length(of session: SessionModel, textSize: DynamicTypeSize) -> CGFloat {
        min(symbol + 7 + ToolbarName.width(name(of: session), textSize: textSize) + 24, ToolbarName.scaled(150, textSize: textSize))
    }

    private func follow(_ phase: PressAndSlide.Phase, _ location: CGPoint) {
        let steps = DesktopSlide.steps(vertical ? location.y - start.y : location.x - start.x)
        switch phase {
        case .tapped:
            if let page = session.desktopPage, taps.undoesTheFirst(on: page, in: session) { return }
            tap()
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
        guard let page = session.desktopPage else {
            session.switchToPreviousApp()
            return
        }
        willChange()
        if page != session.deckPage {
            session.setDeckPage(page)
        } else if session.uiState.isDeckDocked {
            session.setDeckPage(.keyboard)
        } else {
            session.setInputPanel(.hidden)
        }
    }
}

/// VoiceOver's way to what a slide does.
private struct DesktopZoneAccessibility: ViewModifier {
    let session: SessionModel
    let title: String
    let tap: () -> Void

    func body(content: Content) -> some View {
        let isShown = session.desktopPage != nil && session.desktopPage == session.deckPage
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
            element.accessibilityValue(session.shownFrontApp?.name ?? "")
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

/// A pinned key's face: its symbol, or the words on its cap.
private struct PinnedKeyFace: View {
    let command: SessionCommand
    var size: CGFloat = 18

    var body: some View {
        if let symbol = command.systemImage {
            Image(systemName: symbol).font(.system(size: size, weight: .medium))
        } else {
            Text(command.keyCap ?? command.title)
                .font(.system(size: size - 3, weight: .semibold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
    }
}

struct PinnedKeyButton: View {
    let session: SessionModel
    let command: SessionCommand

    var body: some View {
        Button { session.run(command) } label: {
            PinnedKeyFace(command: command)
                .foregroundStyle(.primary)
                .controlStripTarget()
        }
        .buttonStyle(StripButtonStyle())
        .accessibilityLabel(command.title)
        .accessibilityShowsLargeContentViewer { VStack { PinnedKeyFace(command: command); Text(command.title) } }
        .accessibilityIdentifier(command.pinnedIdentifier)
    }
}

/// The pinned keys the toolbar has no room for, in a grid that opens from one button.
struct PinnedKeysButton: View {
    let session: SessionModel
    let commands: [SessionCommand]
    @State private var isOpen = false
    @ScaledMetric(relativeTo: .caption) private var cell: CGFloat = 76
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let keys = SessionCommand.pinnedKeys
        Button { isOpen = true } label: { ControlStripGlyph(systemImage: keys.systemImage ?? "") }
            .buttonStyle(StripButtonStyle())
            .accessibilityLabel(keys.title)
            .accessibilityHint("Shows the keys there is no room for")
            .accessibilityShowsLargeContentViewer { Label(keys.title, systemImage: keys.systemImage ?? "") }
            .accessibilityIdentifier(keys.identifier() ?? "")
            .popover(isPresented: $isOpen) {
                Group {
                    // Names this large need a line each.
                    if textSize.isAccessibilitySize {
                        ScrollView { VStack(spacing: 8) { ForEach(commands, id: \.self, content: key) } }
                            .frame(width: 300)
                            .scrollBounceBehavior(.basedOnSize)
                    } else {
                        LazyVGrid(columns: Array(repeating: GridItem(.fixed(cell), spacing: 8), count: min(3, commands.count)), spacing: 8) {
                            ForEach(commands, id: \.self, content: key)
                        }
                    }
                }
                .padding(12)
                .presentationCompactAdaptation(.popover)
                .environment(\.colorScheme, .dark)
            }
    }

    private func key(_ command: SessionCommand) -> some View {
        let isLarge = textSize.isAccessibilitySize
        let layout = isLarge ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 4))
        return Button {
            session.run(command)
            // A key may be wanted again. A shortcut has changed what is on screen.
            if case .key = command {} else { isOpen = false }
        } label: {
            layout {
                PinnedKeyFace(command: command, size: 20).frame(minWidth: isLarge ? 44 : 0)
                Text(command.title).font(.caption).lineLimit(2).minimumScaleFactor(0.7)
                    .multilineTextAlignment(isLarge ? .leading : .center)
            }
            .padding(isLarge ? 10 : 4)
            .frame(maxWidth: .infinity, alignment: isLarge ? .leading : .center)
            // Room for a name on two lines, so that every key is as tall.
            .frame(minHeight: isLarge ? 44 : cell * 0.9)
            .background(.white.opacity(0.12), in: .rect(cornerRadius: 12))
            .contentShape(.rect)
        }
        .buttonStyle(StripButtonStyle())
        .accessibilityLabel(command.title)
        .accessibilityIdentifier(command.pinnedIdentifier)
    }
}
