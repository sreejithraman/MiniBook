// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later
// Modified 2026-12-13. Group the movable session controls and adapt them to the available space.

import RemoteDesktopCore
import RemoteDesktopInteraction
import SwiftUI
import UIKit
import MiniBookKit

/// A movable toolbar on the remote display, or a fixed row above the laptop keyboard.
struct ControlStrip: View {
    let session: SessionModel
    /// No floating layout when the deck has a pane of its own.
    var placement: ControlStripLayout?

    @State private var collapseFeedback = false
    private var keyboard = LaptopKeyboardSettings()
    @State private var gripFrame = CGRect.zero
    @State private var keyboardFrame = CGRect.zero
    @State private var switchFrame = CGRect.zero
    @State private var isPanelSwitchPressed = false
    @State private var isZoomPressed = false
    @State private var fullScreenFrame = CGRect.zero
    @State private var previousTarget: CGRect?
    /// Open while a finger is on the zoom control.
    @State private var zoomSlider: ZoomSlider?
    @GestureState private var translation: CGSize = .zero
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let space = NamedCoordinateSpace.named("toolbar")

    var body: some View {
        if let placement {
            ZStack {
                if !session.uiState.usesKeyboardToolbar {
                    floatingControls(placement)
                }
                // A second tap can reach Paste or the desktop even after the strip has gone.
                if let previousTarget {
                    Color.clear.contentShape(.rect)
                        .onTapGesture {}
                        .frame(width: previousTarget.width, height: previousTarget.height)
                        .position(x: previousTarget.midX, y: previousTarget.midY)
                        .accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .task(id: previousTarget) {
                guard previousTarget != nil else { return }
                try? await Task.sleep(for: .milliseconds(400))
                if !Task.isCancelled { previousTarget = nil }
            }
            .coordinateSpace(name: "session-stage")
            // The position and drag use physical screen edges. The buttons keep the reading order.
            .environment(\.layoutDirection, .leftToRight)
            .environment(\.colorScheme, .dark)
        } else {
            laptopControls
        }
    }

    private func floatingControls(_ placement: ControlStripLayout) -> some View {
        let ui = session.uiState
        let collapsed = ui.areControlsCollapsed
        let vertical = placement.vertical
        let context = session.commandContext
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        return layout {
            if collapsed {
                if session.acceptsInput { keyboardButton }
            } else {
                ForEach(SessionCommandCatalog.inputCommands(in: context), id: \.self) { command in
                    control(command, placement: placement)
                }
                groupDivider(spacing: placement.actions.groupSpacing, vertical: vertical)
                ForEach(SessionCommandCatalog.viewCommands(placement.actions, floating: true, in: context), id: \.self) { command in
                    control(command, placement: placement)
                }
                if placement.actions.hasViewControls {
                    groupDivider(spacing: placement.actions.groupSpacing, vertical: vertical)
                }
            }
            if session.transfers.hasActivity {
                StripTransferIndicator(session: session, compact: true)
            }
            if !collapsed {
                additionalControls(placement.actions)
                if session.acceptsInput {
                    PanelSwitch(session: session, vertical: vertical, isPressed: $isPanelSwitchPressed) { previousTarget = switchFrame }
                        .trackTarget($switchFrame)
                }
            }
            Group {
                if !collapsed, session.acceptsInput, session.deckPage != nil {
                    hideButton(placement)
                } else {
                    grip(collapsed: collapsed, placement: placement)
                }
            }
            .accessibilityHint("Drag to move the controls to another edge.")
            .accessibilityAction(named: "Move Left") { session.moveControls(to: ControlStripPosition(edge: .left)) }
            .accessibilityAction(named: "Move Right") { session.moveControls(to: ControlStripPosition(edge: .right)) }
            .accessibilityAction(named: "Move Up") { session.moveControls(to: ControlStripPosition(edge: .top)) }
            .accessibilityAction(named: "Move Down") { session.moveControls(to: ControlStripPosition(edge: .bottom)) }
            .trackTarget($gripFrame)
        }
        .padding(vertical ? .vertical : .horizontal, collapsed ? 0 : 4)
        .frame(width: placement.frame.width, height: placement.frame.height)
        // Even a white window on the remote desktop needs to leave the white glyphs legible.
        .glassEffect(.regular.tint(.black.opacity(0.4)), in: .capsule)
        .overlay {
            if let zoomSlider {
                ZoomTrack(session: session, slider: zoomSlider, vertical: vertical, valueEdge: inward(from: placement.edge))
            }
        }
        .coordinateSpace(Self.space)
        .contentShape(.rect)
        .environment(\.layoutDirection, layoutDirection)
        .highPriorityGesture(
            DragGesture(minimumDistance: 8, coordinateSpace: .named("session-stage"))
                .updating($translation) { drag, translation, _ in translation = drag.translation }
                .onEnded { drag in
                    session.moveControls(to: placement.drop(at: drag.location, translation: drag.translation))
                },
            // A slide must not move the switch or the zoom track under the finger.
            including: !isZoomPressed && !isPanelSwitchPressed ? .all : .subviews
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("control-strip")
        .sensoryFeedback(.impact(weight: .light), trigger: collapseFeedback)
        .position(placement.centre(translation: translation))
        .animation(reduceMotion ? nil : .snappy(duration: 0.28), value: collapsed)
        .animation(reduceMotion ? nil : .snappy, value: ui.controlStripPosition)
        .animation(reduceMotion ? nil : .snappy, value: ui.inputInsets)
    }

    // MARK: Laptop

    /// Keep the panel picker in place when the trackpad expands, clear of every key and gesture.
    private var laptopControls: some View {
        GeometryReader { proxy in
            let showsPreviewToggle = session.uiState.deckSurface == .keyboard && proxy.size.width >= 600
            let context = session.commandContext
            let actions = ControlStripActions.laptop(
                width: proxy.size.width - (showsPreviewToggle ? 46 : 0), available: session.controlStripActions,
                acceptsInput: session.acceptsInput, transferring: session.transfers.hasActivity,
                allowsPaste: session.offersDevicePaste, pages: session.deckPages.count
            )
            // The row already adds two points on each side of a divider.
            let gap = max(0, actions.groupSpacing - 4)
            HStack(spacing: 2) {
                connectionMenu
                Spacer(minLength: 0)
                ForEach(SessionCommandCatalog.inputCommands(in: context), id: \.self) { command in
                    control(command, placement: nil)
                }
                groupDivider(spacing: gap)
                ForEach(SessionCommandCatalog.viewCommands(actions, floating: false, in: context), id: \.self) { command in
                    control(command, placement: nil, length: proxy.size.width)
                    groupDivider(spacing: gap)
                }
                if session.transfers.hasActivity {
                    StripTransferIndicator(session: session)
                }
                additionalControls(actions)
                if showsPreviewToggle {
                    Toggle("Character Preview", systemImage: "character.cursor.ibeam", isOn: keyboard.$previews)
                        .toggleStyle(.button)
                        .labelStyle(.iconOnly)
                        .buttonBorderShape(.circle)
                        .accessibilityIdentifier("toggle-key-preview")
                }
                deckPicker
                    .padding(.leading, 6)
                    .disabled(!session.acceptsInput)
            }
            .padding(.horizontal, 10)
            .frame(height: 48)
            .overlay {
                // Beyond this row are the fold and the keys, so the value is on the row itself.
                if let zoomSlider {
                    ZoomTrack(session: session, slider: zoomSlider).padding(.vertical, 2)
                }
            }
            .coordinateSpace(Self.space)
        }
        .frame(height: 48)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("laptop-controls")
    }

    private var connectionMenu: some View {
        let warning = !session.computer.isDemo && session.info != nil && !session.isSessionEncrypted
        return Menu {
            SessionConnectionMenu(session: session)
        } label: {
            HStack(spacing: 6) {
                if session.computer.isDemo {
                    Image(systemName: "play.circle").foregroundStyle(.secondary)
                } else if session.info != nil {
                    Image(systemName: warning ? "lock.open.fill" : "lock.fill")
                        .foregroundStyle(warning ? .yellow : Color.secondary)
                }
                Text(warning ? String(localized: "Not Secure") : session.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 5)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(.rect)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .tint(.primary)
        .accessibilityLabel(session.title)
        .accessibilityValue(session.statusLine)
        .accessibilityIdentifier("connection-menu")
    }

    private var deckPicker: some View {
        Picker("Keyboard and Trackpad", selection: Binding(
            get: { session.deckPage ?? .keyboard },
            set: { session.setDeckPage($0) }
        )) {
            ForEach(session.deckPages, id: \.self) { page in
                switch page {
                case .keyboard:
                    Label(InputPanel.deckKeyboard.title, systemImage: "keyboard")
                        .accessibilityIdentifier("show-mac-keyboard")
                case .trackpad:
                    Label(InputPanel.trackpad.title, image: .trackpad)
                        .accessibilityIdentifier("expand-trackpad")
                case .workspaces:
                    Label("Workspaces", systemImage: "rectangle.split.3x1")
                        .accessibilityIdentifier("show-workspaces")
                }
            }
        }
        .labelStyle(.iconOnly)
        .pickerStyle(.segmented)
        .fixedSize()
        .frame(minWidth: 48 * CGFloat(session.deckPages.count), minHeight: 44)
        // The picker handles its own gestures. Only taps in the extra space reach the background.
        .background {
            HStack(spacing: 0) {
                ForEach(session.deckPages, id: \.self) { page in
                    Color.clear.contentShape(.rect)
                        .onTapGesture { session.setDeckPage(page) }
                }
            }
            .accessibilityHidden(true)
        }
    }

    // MARK: Pieces

    private func groupDivider(spacing: CGFloat, vertical: Bool = false) -> some View {
        Rectangle()
            .fill(Color.primary.opacity(0.32))
            .frame(width: vertical ? 18 : 1, height: vertical ? 1 : 18)
            .frame(width: vertical ? 44 : spacing, height: vertical ? spacing : 44)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func grip(collapsed: Bool, placement: ControlStripLayout) -> some View {
        let title: LocalizedStringKey = collapsed ? "Show Controls" : "Hide Controls"
        let chevrons = placement.vertical ? "chevron.up.2" : "chevron.backward.2"
        return Button {
            previousTarget = gripFrame
            session.setControlsCollapsed(!collapsed)
            collapseFeedback.toggle()
        } label: {
            HStack(spacing: 3) {
                Image(systemName: chevrons)
                    .rotationEffect(.degrees(collapsed ? 180 : 0))
                if placement.collapseLabelWidth > 0 {
                    Text("Collapse")
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(collapsed ? Color.black : Color.white)
            .padding(.horizontal, 4)
            .frame(minWidth: 30, maxWidth: 38 + placement.collapseLabelWidth, maxHeight: 38)
            .background(.white.opacity(collapsed ? 0.94 : 0.18), in: .capsule)
            .padding(3)
            .contentShape(.rect)
        }
        .buttonStyle(StripButtonStyle())
        .accessibilityLabel(title)
        .accessibilityShowsLargeContentViewer { Label(title, systemImage: chevrons) }
        .accessibilityIdentifier(collapsed ? "expand-controls" : "collapse-controls")
    }

    private func tipEdge(_ edge: DisplayEdge) -> Edge {
        switch edge {
        case .left: layoutDirection == .leftToRight ? .leading : .trailing
        case .right: layoutDirection == .leftToRight ? .trailing : .leading
        case .top: .top
        case .bottom: .bottom
        }
    }

    /// Towards the picture from a toolbar at `edge`, in the physical directions it is laid out in.
    private func inward(from edge: DisplayEdge) -> Edge {
        switch edge {
        case .left: .trailing
        case .right: .leading
        case .top: .bottom
        case .bottom: .top
        }
    }

    private func glyph(_ systemImage: String) -> some View {
        ControlStripGlyph(systemImage: systemImage)
    }

    /// The strip cannot grow with the text size, so each glyph offers the Large Content Viewer.
    private func item(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { glyph(systemImage) }
            .buttonStyle(StripButtonStyle())
            .accessibilityLabel(title)
            .accessibilityShowsLargeContentViewer { Label(title, systemImage: systemImage) }
    }

    /// Collapsed, the keyboard stays in reach. It is where a tap on the handle leaves the finger.
    private var keyboardButton: some View {
        let isShown = session.deckPage == .keyboard
        return Button {
            previousTarget = keyboardFrame
            session.setInputPanel(isShown ? .hidden : .systemKeyboard)
        } label: {
            DeckPage.keyboard.glyph
                .background {
                    if isShown { Circle().fill(Color.prominentFill).padding(4) }
                }
        }
        .buttonStyle(StripButtonStyle())
        .accessibilityLabel(DeckPage.keyboard.title)
        .accessibilityAddTraits(isShown ? .isSelected : [])
        .accessibilityHint(isShown ? "Hides this panel" : "Shows this panel")
        .accessibilityIdentifier(DeckPage.keyboard.controlIdentifier)
        .trackTarget($keyboardFrame)
    }

    /// In the handle's place while a panel is up, as at the end of the row above the keyboard. The
    /// toolbar can still be moved by this button, and collapsed from More.
    private func hideButton(_ placement: ControlStripLayout) -> some View {
        Button {
            previousTarget = gripFrame
            session.setInputPanel(.hidden)
        } label: {
            HStack(spacing: 3) {
                ControlStripGlyph(systemImage: "keyboard.chevron.compact.down")
                if placement.collapseLabelWidth > 0 {
                    Text("Hide")
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(width: placement.collapseLabelWidth - 3, alignment: .leading)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(StripButtonStyle())
        .accessibilityLabel("Hide Panel")
        .accessibilityShowsLargeContentViewer { Label("Hide Panel", systemImage: "keyboard.chevron.compact.down") }
        .accessibilityIdentifier("hide-panel")
    }

    private func setFullScreen(_ fullScreen: Bool) {
        previousTarget = fullScreenFrame
        withAnimation(reduceMotion ? nil : .smooth) { session.setFullScreen(fullScreen) }
    }

    // MARK: Adaptive controls

    /// The commands given room on the toolbar, then More with the rest.
    @ViewBuilder
    private func additionalControls(_ actions: ControlStripActions) -> some View {
        ForEach(SessionCommandCatalog.promotedCommands(actions), id: \.self) { command in
            control(command, placement: nil)
        }
        SessionMoreMenu(session: session, strip: actions)
    }

    /// One of the catalog's commands on the toolbar (`placement`) or the laptop row. `length` is
    /// the laptop row's, which the zoom control's slide spans.
    @ViewBuilder
    private func control(_ command: SessionCommand, placement: ControlStripLayout?, length: CGFloat = 0) -> some View {
        let isOn = session.isOn(command)
        switch command {
        case .toggleInputMode:
            InputModeButton(session: session, inMenu: false)
        case .paste:
            if let placement {
                SessionPasteControl(session: session, tipArrowEdge: tipEdge(placement.edge))
            } else {
                SessionPasteControl(session: session)
            }
        case .zoom:
            if let placement {
                ZoomControl(session: session, space: Self.space,
                            length: placement.vertical ? placement.frame.height : placement.frame.width,
                            vertical: placement.vertical, slider: $zoomSlider, isPressed: $isZoomPressed,
                            tipArrowEdge: tipEdge(placement.edge))
            } else {
                ZoomControl(session: session, space: Self.space, length: length, slider: $zoomSlider,
                            isPressed: $isZoomPressed)
            }
        case .fullScreen:
            item(command.title(isOn: isOn), systemImage: command.systemImage(isOn: isOn) ?? "") { setFullScreen(!isOn) }
                .accessibilityIdentifier(command.identifier(isOn: isOn) ?? "")
                // Entering and leaving are two buttons, as VoiceOver and the transition expect.
                .id(isOn)
                .trackTarget($fullScreenFrame)
        case .files:
            item(command.title, systemImage: command.systemImage ?? "") { session.run(command) }
                .accessibilityIdentifier(command.identifier() ?? "")
        case .mute:
            item(command.title, systemImage: command.systemImage(isOn: isOn) ?? "") { session.run(command) }
                .accessibilityAddTraits(isOn ? .isSelected : [])
                .accessibilityIdentifier(command.identifier() ?? "")
        case .view:
            StripMenu(command: command) { SessionViewMenu(session: session, includesZoom: false) }
        case .quality:
            StripMenu(command: command) { QualityPicker(session: session).pickerStyle(.inline) }
        default:
            EmptyView()
        }
    }
}

private struct InputModeButton: View {
    let session: SessionModel
    let inMenu: Bool

    private let command = SessionCommand.toggleInputMode

    var body: some View {
        let direct = session.isOn(command)
        let symbol = command.systemImage(isOn: direct) ?? ""
        Group {
            if inMenu {
                Button(command.title, systemImage: symbol) { session.run(command) }
            } else {
                Button { session.run(command) } label: { ControlStripGlyph(systemImage: symbol) }
                    .buttonStyle(StripButtonStyle())
                    .accessibilityLabel(command.title)
                    .accessibilityShowsLargeContentViewer { Label(command.title, systemImage: symbol) }
            }
        }
        .accessibilityValue(direct ? "Direct Input" : "Trackpad")
        .accessibilityHint("Switches between touching the screen directly and using it as a trackpad")
        .accessibilityIdentifier(command.identifier() ?? "")
        .disabled(!SessionCommandCatalog.isEnabled(command, in: session.commandContext))
    }
}

/// More, shared by the floating strip, the laptop deck and the bar attached to the iOS keyboard.
/// What it holds comes from ``SessionCommandCatalog/moreMenu(_:in:)``.
struct SessionMoreMenu: View {
    let session: SessionModel
    var strip: ControlStripActions?

    var body: some View {
        let context = session.commandContext
        StripMenu(title: String(localized: "More"), systemImage: "ellipsis") {
            ForEach(SessionCommandCatalog.moreMenu(strip, in: context), id: \.self) { group in
                switch group.kind {
                case .inline:
                    items(group.commands, in: context)
                case .section(let title?):
                    Section(title) { items(group.commands, in: context) }
                case .section(nil):
                    Section { items(group.commands, in: context) }
                }
            }
        }
        .accessibilityIdentifier("more-menu")
    }

    private func items(_ commands: [SessionCommand], in context: SessionCommandContext) -> some View {
        ForEach(commands, id: \.self) { command in
            SessionMenuItem(session: session, command: command, context: context,
                            viewIncludesZoom: SessionCommandCatalog.viewMenuIncludesZoom(strip, in: context))
        }
    }
}

/// One of the catalog's commands as an item of More.
private struct SessionMenuItem: View {
    let session: SessionModel
    let command: SessionCommand
    let context: SessionCommandContext
    let viewIncludesZoom: Bool

    var body: some View {
        let isOn = session.isOn(command)
        let enabled = SessionCommandCatalog.isEnabled(command, in: context)
        let title = command.title(isOn: isOn)
        let symbol = command.systemImage(isOn: isOn) ?? ""
        switch command {
        case .accessoryPage:
            Button(title) { session.run(command) }
        case .toggleInputMode:
            InputModeButton(session: session, inMenu: true)
        case .paste:
            Menu(title, systemImage: symbol) {
                PastePasswordActions(session: session)
            }
        case .fullScreen, .pictureInPicture, .collapseControls, .desktopOnly, .files:
            Button(title, systemImage: symbol) { session.run(command) }
                .accessibilityIdentifier(command.identifier(isOn: isOn) ?? "")
        case .dictate:
            DictateButton(session: session)
        case .composeText, .gestureGuide:
            Button(title, systemImage: symbol) { session.run(command) }
                .disabled(!enabled)
                .accessibilityIdentifier(command.identifier() ?? "")
        case .showWindows:
            Toggle(isOn: binding(isOn)) {
                Label {
                    Text(title)
                    Text("Uses SSH")
                } icon: {
                    Image(systemName: symbol)
                }
            }
            .accessibilityIdentifier(command.identifier() ?? "")
        case .view:
            Menu(title, systemImage: symbol) { SessionViewMenu(session: session, includesZoom: viewIncludesZoom) }
                .accessibilityIdentifier(command.identifier() ?? "")
        case .quality:
            QualityPicker(session: session).pickerStyle(.menu)
                .accessibilityIdentifier(command.identifier() ?? "")
        case .highDynamicRange:
            // Screen Sharing's symbol for the same setting. Off and disabled where HDR cannot
            // happen; the choice itself is kept for when it can.
            Toggle(title, systemImage: symbol, isOn: binding(isOn))
                .disabled(!enabled)
                .accessibilityIdentifier(command.identifier() ?? "")
        case .mute:
            Toggle(title, systemImage: command.systemImage ?? "", isOn: binding(isOn))
                .accessibilityIdentifier(command.identifier() ?? "")
        case .remoteAction:
            Button(title, systemImage: symbol) { session.run(command) }
        case .curtain:
            curtainControl
        case .keyboardShortcuts:
            Menu(title, systemImage: symbol) {
                ForEach(ShortcutCatalog.Category.allCases, id: \.self) { category in
                    Section(category.title) {
                        ForEach(ShortcutCatalog.shortcuts(in: category)) { shortcut in
                            Button("\(shortcut.title)  \(shortcut.symbols)") { session.perform(shortcut) }
                        }
                    }
                }
            }
            .disabled(!enabled)
        case .disconnect:
            Button(title, systemImage: symbol, role: .destructive) { session.run(command) }
        case .zoom, .key, .modifier, .omarchy:
            EmptyView()
        }
    }

    /// A toggle's state, which running the command turns over.
    private func binding(_ isOn: Bool) -> Binding<Bool> {
        Binding(get: { isOn }, set: { if $0 != session.isOn(command) { session.run(command) } })
    }

    /// Curtain mode hides the computer's own screen.
    @ViewBuilder
    private var curtainControl: some View {
        switch session.features.curtain {
        case .available:
            Toggle(command.title, systemImage: command.systemImage ?? "", isOn: binding(session.isOn(command)))
                .accessibilityIdentifier(command.identifier() ?? "")
        case .unavailable(.notSupportedByBackend):
            EmptyView()
        case .unavailable(let reason):
            // A menu shows the second text as a subtitle, which wraps.
            Button {} label: {
                Label {
                    Text(command.title)
                    Text(reason.explanation)
                } icon: {
                    Image(systemName: command.systemImage ?? "")
                }
            }
            .disabled(true)
        }
    }
}

/// A menu on the strip, drawn as one of its glyphs.
struct StripMenu<Content: View>: View {
    let title: String
    let systemImage: String
    @ViewBuilder let content: () -> Content

    init(title: String, systemImage: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.systemImage = systemImage
        self.content = content
    }

    init(command: SessionCommand, @ViewBuilder content: @escaping () -> Content) {
        self.init(title: command.title, systemImage: command.systemImage ?? "", content: content)
        identifier = command.identifier()
    }

    private var identifier: String?

    var body: some View {
        let menu = Menu(content: content) { ControlStripGlyph(systemImage: systemImage) }
            .tint(.primary)
            .accessibilityLabel(title)
            .accessibilityShowsLargeContentViewer { Label(title, systemImage: systemImage) }
        if let identifier {
            menu.accessibilityIdentifier(identifier)
        } else {
            menu
        }
    }
}

struct QualityPicker: View {
    let session: SessionModel

    var body: some View {
        let command = SessionCommand.quality
        Picker(command.title, systemImage: command.systemImage ?? "", selection: Binding(get: { session.quality }, set: { session.setQuality($0) })) {
            ForEach(session.features.qualityPresets, id: \.self) { preset in
                Text(preset == .adaptive ? "Adaptive Quality" : "Full Quality").tag(preset)
            }
        }
    }
}

/// Zoom, the display shown and external screens.
struct SessionViewMenu: View {
    let session: SessionModel
    let includesZoom: Bool

    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if includesZoom {
            Button("Scale to Fit", systemImage: "arrow.up.left.and.down.right.magnifyingglass") { session.setScaleToFit(true) }
                .disabled(session.uiState.zoomMode == .fit)
                .accessibilityIdentifier("scale-to-fit")
            Button("Actual Size", systemImage: "1.magnifyingglass") { session.setZoomMode(.actualSize) }
                .accessibilityIdentifier("actual-size")
        }
        if session.layout.displays.count > 1 {
            Picker("Display", selection: Binding(get: { session.selectedDisplay?.id }, set: { if let id = $0 { session.selectDisplay(id) } })) {
                ForEach(session.layout.displays) { display in
                    Label(display.name, systemImage: "display").tag(Optional(display.id))
                }
            }
        }
        if session.layout.displays.count > 1, ExternalDisplayController.shared.offersDisplayWindow {
            Button("Show Other Display in New Window", systemImage: "macwindow.badge.plus") {
                let other = session.layout.displays.first { $0.id != session.selectedDisplay?.id } ?? session.layout.displays[0]
                openWindow(id: "session", value: SessionWindowID(sessionID: session.id, displayID: other.id.rawValue))
            }
            .accessibilityIdentifier("open-display-window")
        }
        if !session.availableExternalDisplayModes.isEmpty {
            Section(ExternalDisplayController.shared.isWindow ? "Other Window" : "External Display") {
                Picker("External Display", selection: Binding(get: { session.externalDisplayMode }, set: { session.setExternalDisplayMode($0) })) {
                    ForEach(session.availableExternalDisplayModes, id: \.self) { mode in
                        Label(mode.title, systemImage: mode.symbolName).tag(mode)
                    }
                }
                .pickerStyle(.inline)
                .accessibilityIdentifier("external-display-mode")
            }
        }
    }
}

/// Starts live dictation, or stops it while it runs.
struct DictateButton: View {
    let session: SessionModel

    var body: some View {
        let command = SessionCommand.dictate
        let isOn = session.isOn(command)
        Button(command.title(isOn: isOn), systemImage: command.systemImage(isOn: isOn) ?? "") {
            // Dictation can end by itself as Stop is tapped, which must not open the microphone again.
            if isOn { session.stopDictation() } else { session.startDictation() }
        }
        .disabled(!SessionCommandCatalog.isEnabled(command, in: session.commandContext))
        .accessibilityIdentifier(command.identifier() ?? "")
    }
}

/// A plain glyph button that dims while it cannot be used, as the system's bar buttons do.
struct StripButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(isEnabled ? (configuration.isPressed ? 0.6 : 1) : 0.35)
    }
}

/// A view of its own so that progress, which changes many times a second, redraws only this and not
/// the strip and its menus.
struct StripTransferIndicator: View {
    let session: SessionModel
    var compact = false

    var body: some View {
        if let activity = session.transfers.activity {
            TransferIndicator(activity: activity, compact: compact) { session.setFilesPresented(true) }
        }
    }
}

/// A glyph on the control strip, sized like a bar button's.
struct ControlStripGlyph: View {
    let systemImage: String

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 19, weight: .medium))
            .foregroundStyle(.primary)
            .controlStripTarget()
    }
}

extension View {
    /// Preserve the hit area of controls that move the strip when tapped.
    fileprivate func trackTarget(_ target: Binding<CGRect>) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .named("session-stage")) } action: { target.wrappedValue = $0 }
    }

    /// Shrink only on the narrowest phones, where the strip would run past the screen's edges.
    func controlStripTarget() -> some View {
        frame(minWidth: 36, idealWidth: 44, maxWidth: 44, minHeight: 36, idealHeight: 44, maxHeight: 44)
            .contentShape(.rect)
    }
}
