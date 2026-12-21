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
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        return layout {
            if collapsed {
                if session.acceptsInput { keyboardButton }
            } else {
                InputModeButton(session: session, inMenu: false)
                if session.offersDevicePaste {
                    SessionPasteControl(session: session, tipArrowEdge: tipEdge(placement.edge))
                }
                groupDivider(spacing: placement.actions.groupSpacing, vertical: vertical)
                if placement.actions.inline.contains(.zoom) {
                    ZoomControl(session: session, space: Self.space, length: vertical ? placement.frame.height : placement.frame.width,
                                vertical: vertical, slider: $zoomSlider, isPressed: $isZoomPressed,
                                tipArrowEdge: tipEdge(placement.edge))
                }
                if !ui.isWindowed {
                    Group {
                        if ui.isFullScreen {
                            item("Exit Full Screen", systemImage: "arrow.down.right.and.arrow.up.left") { setFullScreen(false) }
                                .accessibilityIdentifier("exit-full-screen")
                        } else {
                            item("Full Screen", systemImage: "arrow.up.left.and.arrow.down.right") { setFullScreen(true) }
                                .accessibilityIdentifier("enter-full-screen")
                        }
                    }
                    .trackTarget($fullScreenFrame)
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
                InputModeButton(session: session, inMenu: false)
                if session.offersDevicePaste { SessionPasteControl(session: session) }
                groupDivider(spacing: gap)
                if actions.inline.contains(.zoom) {
                    ZoomControl(session: session, space: Self.space, length: proxy.size.width, slider: $zoomSlider,
                                isPressed: $isZoomPressed)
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
                case .apps:
                    Label("Apps", systemImage: "square.grid.2x2")
                        .accessibilityIdentifier("show-apps")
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
    private func item(_ title: LocalizedStringKey, systemImage: String, action: @escaping () -> Void) -> some View {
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

    @ViewBuilder
    private func additionalControls(_ actions: ControlStripActions) -> some View {
        if actions.inline.contains(.files) {
            item("Files…", systemImage: "folder") { session.setFilesPresented(true) }
                .accessibilityIdentifier("open-files")
        }
        if actions.inline.contains(.mute) {
            let muted = session.isAudioMuted
            item("Mute Sound", systemImage: muted ? "speaker.slash" : "speaker.wave.2") {
                session.setAudioMuted(!muted)
            }
            .accessibilityAddTraits(muted ? .isSelected : [])
            .accessibilityIdentifier("mute-sound")
        }
        SessionMoreMenu(session: session, strip: actions)
    }
}

private struct InputModeButton: View {
    let session: SessionModel
    let inMenu: Bool

    var body: some View {
        let direct = session.uiState.inputMode == .touch
        let symbol = direct ? "hand.tap" : "cursorarrow.motionlines"
        Group {
            if inMenu {
                Button("Touch Mode", systemImage: symbol) { session.toggleInputMode() }
            } else {
                Button { session.toggleInputMode() } label: { ControlStripGlyph(systemImage: symbol) }
                    .buttonStyle(StripButtonStyle())
                    .accessibilityLabel("Touch Mode")
                    .accessibilityShowsLargeContentViewer { Label("Touch Mode", systemImage: symbol) }
            }
        }
        .accessibilityValue(direct ? "Direct Input" : "Trackpad")
        .accessibilityHint("Switches between touching the screen directly and using it as a trackpad")
        .accessibilityIdentifier("toggle-input-mode")
        .disabled(session.externalDisplayMode == .externalOnly)
    }
}

/// Shared by the floating strip, the laptop deck and the bar attached to the iOS keyboard.
struct SessionMoreMenu: View {
    let session: SessionModel
    var strip: ControlStripActions?

    private var overflow: Set<ControlStripAction> {
        strip?.overflow ?? ControlStripActions.keyboard(available: session.controlStripActions,
                                                        transferring: session.transfers.hasActivity).overflow
    }

    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if strip?.inline.contains(.displays) == true {
            stripMenu("View", symbol: "display.2") { viewMenuContent(includesZoom: false) }
                .accessibilityIdentifier("view-menu")
        }
        if strip?.inline.contains(.quality) == true {
            stripMenu("Quality", symbol: "dial.medium") { qualityPicker.pickerStyle(.inline) }
                .accessibilityIdentifier("quality-menu")
        }
        moreMenu
    }

    private func stripMenu(_ title: LocalizedStringKey, symbol: String, @ViewBuilder content: () -> some View) -> some View {
        Menu(content: content) { ControlStripGlyph(systemImage: symbol) }
            .tint(.primary)
            .accessibilityLabel(title)
            .accessibilityShowsLargeContentViewer { Label(title, systemImage: symbol) }
    }

    private var qualityPicker: some View {
        Picker("Quality", systemImage: "dial.medium", selection: Binding(get: { session.quality }, set: { session.setQuality($0) })) {
            ForEach(session.features.qualityPresets, id: \.self) { preset in
                Text(preset == .adaptive ? "Adaptive Quality" : "Full Quality").tag(preset)
            }
        }
    }

    private var moreMenu: some View {
        stripMenu("More", symbol: "ellipsis") {
            if strip == nil {
                if session.uiState.accessoryPage != .keys {
                    Button("Modifier Keys") { session.setAccessoryPage(.keys) }
                }
                if session.uiState.accessoryPage != .functionKeys {
                    Button("Function Keys") { session.setAccessoryPage(.functionKeys) }
                }
                if session.uiState.accessoryPage != .moreKeys {
                    Button("More Keys") { session.setAccessoryPage(.moreKeys) }
                }
                InputModeButton(session: session, inMenu: true)
                if session.offersDevicePaste {
                    Menu("Paste", systemImage: "doc.on.clipboard") {
                        PastePasswordActions(session: session)
                    }
                }
                if !session.uiState.isWindowed {
                    if session.uiState.isFullScreen {
                        Button("Exit Full Screen", systemImage: "arrow.down.right.and.arrow.up.left") { session.setFullScreen(false) }
                            .accessibilityIdentifier("exit-full-screen")
                    } else {
                        Button("Full Screen", systemImage: "arrow.up.left.and.arrow.down.right") { session.setFullScreen(true) }
                            .accessibilityIdentifier("enter-full-screen")
                    }
                }
            }
            if session.acceptsInput {
                Button("Compose Text…", systemImage: "square.and.pencil") { session.setPresentedTool(.composeText) }
                    .disabled(!session.canPresent(.composeText))
                    .accessibilityIdentifier("compose-text")
            }
            if session.offersDictation {
                DictateButton(session: session)
            }
            if session.offersWindows {
                Toggle(isOn: Binding(get: { session.showsWindows }, set: { session.setShowsWindows($0) })) {
                    Label {
                        Text(session.showsAppsPage ? "Show Apps" : "Show Windows")
                        Text("Uses SSH")
                    } icon: {
                        Image(systemName: session.showsAppsPage ? "square.grid.2x2" : "macwindow.on.rectangle")
                    }
                }
                .accessibilityIdentifier("show-windows")
            }
            if strip != nil, session.uiState.canCollapseControls, session.deckPage != nil {
                Button("Hide Controls", systemImage: "chevron.right.2") { session.setControlsCollapsed(true) }
                    .accessibilityIdentifier("collapse-from-menu")
            }
            if !session.uiState.isDeckDocked {
                Button("Desktop Only", systemImage: "display") { session.showDesktopOnly() }
                    .accessibilityIdentifier("desktop-only")
            }
            if overflow.contains(.zoom) || overflow.contains(.displays) {
                Menu("View", systemImage: "display.2") { viewMenuContent(includesZoom: overflow.contains(.zoom)) }
                    .accessibilityIdentifier("view-menu")
            }
            if overflow.contains(.quality) {
                qualityPicker.pickerStyle(.menu)
                    .accessibilityIdentifier("quality-menu")
            }
            if session.canTogglePictureInPicture {
                let isActive = session.isPictureInPictureActive
                Button(isActive ? "Stop Picture in Picture" : "Picture in Picture", systemImage: isActive ? "pip.exit" : "pip.enter") {
                    session.togglePictureInPicture()
                }
                .accessibilityIdentifier("picture-in-picture")
            }
            if session.offersHDR {
                // Screen Sharing's symbol for the same setting. Off and disabled where HDR cannot
                // happen; the choice itself is kept for when it can.
                Toggle("High Dynamic Range", systemImage: "square.stack.3d.up", isOn: Binding(get: { session.isHDREnabled && session.isHDRAvailable }, set: { session.setHDREnabled($0) }))
                    .disabled(!session.isHDRAvailable)
                    .accessibilityIdentifier("high-dynamic-range")
            }
            if !session.features.remoteActions.isEmpty || session.features.curtain != .unavailable(.notSupportedByBackend) {
                Section("On the Computer") {
                    ForEach(session.features.remoteActions, id: \.self) { action in
                        Button(action.title, systemImage: action.symbolName) { session.perform(action) }
                    }
                    curtainControl
                }
            }
            Menu("Keyboard Shortcuts", systemImage: "command") {
                ForEach(ShortcutCatalog.Category.allCases, id: \.self) { category in
                    Section(category.title) {
                        ForEach(ShortcutCatalog.shortcuts(in: category)) { shortcut in
                            Button("\(shortcut.title)  \(shortcut.symbols)") { session.perform(shortcut) }
                        }
                    }
                }
            }
            .disabled(!session.acceptsInput)
            if overflow.contains(.files) {
                Button("Files…", systemImage: "folder") { session.setFilesPresented(true) }
                    .accessibilityIdentifier("open-files")
            }
            if overflow.contains(.mute) {
                Toggle("Mute Sound", systemImage: "speaker.slash", isOn: Binding(get: { session.isAudioMuted }, set: { session.setAudioMuted($0) }))
                    .accessibilityIdentifier("mute-sound")
            }
            Section {
                Button("Controls and Gestures", systemImage: "questionmark.circle") { session.setPresentedTool(.gestureGuide) }
                    .disabled(!session.canPresent(.gestureGuide))
                    .accessibilityIdentifier("guide-in-menu")
                Button("Disconnect", systemImage: "xmark.circle", role: .destructive) { session.disconnect() }
            }
        }
        .accessibilityIdentifier("more-menu")
    }

    /// Curtain mode hides the computer's own screen.
    @ViewBuilder
    private var curtainControl: some View {
        switch session.features.curtain {
        case .available:
            Toggle("Curtain Mode", systemImage: "lock.display", isOn: Binding(get: { session.features.isCurtained }, set: { session.setCurtained($0) }))
                .accessibilityIdentifier("curtain-mode")
        case .unavailable(.notSupportedByBackend):
            EmptyView()
        case .unavailable(let reason):
            // A menu shows the second text as a subtitle, which wraps.
            Button {} label: {
                Label {
                    Text("Curtain Mode")
                    Text(reason.explanation)
                } icon: {
                    Image(systemName: "lock.display")
                }
            }
            .disabled(true)
        }
    }

    @ViewBuilder
    private func viewMenuContent(includesZoom: Bool) -> some View {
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
        if session.dictation.map({ !$0.isFailed }) == true {
            Button("Stop Dictation", systemImage: "mic.slash") { session.stopDictation() }
                .disabled(session.dictation?.phase == .finishing)
                .accessibilityIdentifier("dictate")
        } else {
            Button("Dictate", systemImage: "mic") { session.startDictation() }
                .disabled(!session.canStartDictation)
                .accessibilityIdentifier("dictate")
        }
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
