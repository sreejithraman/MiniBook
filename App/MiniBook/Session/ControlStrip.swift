// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later
// Modified 2026-12-21. Lay the session controls out in zones that adapt to the available space.

import RemoteDesktopCore
import RemoteDesktopInteraction
import SwiftUI
import TipKit
import UIKit
import MiniBookKit

/// A movable toolbar on the remote display, or a fixed row above the laptop keyboard. Its four zones
/// (Session, Desktop, Pinned and Input) are islands along the edge. ``ToolbarPlan`` decides what each of
/// them shows.
struct ControlStrip: View {
    let session: SessionModel
    /// No floating layout when the deck has a pane of its own.
    var placement: ControlStripLayout?

    @Namespace private var collapseMotion
    @State private var collapseFeedback = false
    @State private var showsMoveChoices = false
    private var keyboard = LaptopKeyboardSettings()
    /// Where the Desktop zone was as a finger began to slide along it.
    @State private var desktopFrame = CGRect.zero
    @State private var isPanelSwitchPressed = false
    @State private var isZoomPressed = false
    @State private var isDesktopPressed = false
    @State private var previousTarget: PreviousTarget?
    /// Open while a finger is on the zoom control.
    @State private var zoomSlider: ZoomSlider?
    @State private var zoomFrame: CGRect?
    @State private var zoomTipSize = CGSize.zero
    /// Open while a finger is on an Omarchy desktop's zone.
    @State private var workspaces: WorkspaceSlide?
    @State private var panelSize = CGSize.zero
    @GestureState private var translation: CGSize = .zero
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.sessionAccent) private var accent

    private static let space = NamedCoordinateSpace.named("toolbar")

    var body: some View {
        if let placement {
            ZStack {
                if !session.uiState.usesKeyboardToolbar {
                    floatingControls(placement)
                    zoomTip(placement)
                    slidePanel(room: placement.panelRoom) { placement.panelCentre(beside: desktopFrame, size: $0) }
                }
                // A second tap can reach a button or the desktop even after the strip has gone.
                if let previousTarget, session.uiState.usesKeyboardToolbar || previousTarget.toolbar != placement.frame {
                    Color.clear.contentShape(.rect)
                        .onTapGesture {}
                        .frame(width: previousTarget.frame.width, height: previousTarget.frame.height)
                        .position(x: previousTarget.frame.midX, y: previousTarget.frame.midY)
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
        let collapsed = placement.isCollapsed
        let vertical = placement.vertical
        return ZStack {
            if collapsed {
                stack(vertical: vertical) {
                    keptControl(placement)
                        .toolbarPosition(placement.contents.keptButton)
                    if session.transfers.hasActivity { StripTransferIndicator(session: session) }
                    end(placement)
                }
                .modifier(IslandSurface(placement: placement))
            } else {
                islands(placement.plan, contents: placement.contents, vertical: vertical,
                        length: vertical ? placement.frame.height : placement.frame.width)
            }
        }
        .environment(\.toolbarMotion, motion(for: placement))
        .frame(width: placement.frame.width, height: placement.frame.height)
        .overlay {
            if let zoomSlider {
                let track = placement.zoomTrack
                ZoomTrack(session: session, slider: zoomSlider, vertical: vertical, valueEdge: inward(from: placement.edge),
                          distance: placement.distanceFromDesktop)
                    .frame(width: track.width, height: track.height)
                    .offset(x: track.midX - placement.frame.midX, y: track.midY - placement.frame.midY)
            }
        }
        .coordinateSpace(Self.space)
        .environment(\.layoutDirection, layoutDirection)
        .highPriorityGesture(
            DragGesture(minimumDistance: 8, coordinateSpace: .named("session-stage"))
                .updating($translation) { drag, translation, _ in translation = drag.translation }
                .onEnded { drag in
                    session.moveControls(to: placement.drop(at: drag.location, translation: drag.translation), columnEdge: placement.columnEdge)
                },
            // A slide must not move the control under the finger.
            including: !isZoomPressed && !isPanelSwitchPressed && !isDesktopPressed ? .all : .subviews
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("control-strip")
        .sensoryFeedback(.impact(weight: .light), trigger: collapseFeedback)
        .position(placement.centre(translation: translation))
        .onChange(of: translation != .zero && placement.columnEdge != nil) { _, new in session.setToolbarDraggedPastTrackpad(new) }
        .onDisappear { session.setToolbarDraggedPastTrackpad(false) }
        .animation(reduceMotion ? nil : .snappy(duration: 0.28), value: collapsed)
        .animation(reduceMotion ? nil : .snappy, value: ui.controlStripPosition)
        .animation(reduceMotion ? nil : .snappy, value: placement.isInColumn)
        .animation(reduceMotion ? nil : .snappy, value: ui.inputInsets)
    }

    /// One capsule for Session and Desktop, one for Pinned and one for Input, spread along the edge.
    /// Touches between them reach the desktop. `length` is theirs together, which the zoom control's
    /// slide spans.
    private func islands(_ plan: ToolbarPlan, contents: ToolbarContents, vertical: Bool = false, length: CGFloat) -> some View {
        let hasPinned = plan.pinnedCount > 0 || plan.showsKeys
        return stack(vertical: vertical) {
            island(vertical: vertical) {
                sessionZone(plan, contents: contents, vertical: vertical, length: length)
                desktopZone(plan, contents: contents, vertical: vertical)
                if plan.isKeysFolded {
                    ZoneDivider(vertical: vertical)
                    pinnedKeys(plan)
                }
                if plan.isJoined {
                    ZoneDivider(vertical: vertical)
                    inputZone(plan, contents: contents, vertical: vertical)
                }
            }
            if hasPinned, !plan.isKeysFolded {
                Spacer(minLength: plan.islandGap)
                island(vertical: vertical) { pinnedKeys(plan) }
            }
            if !plan.isJoined {
                Spacer(minLength: plan.islandGap)
                island(vertical: vertical) { inputZone(plan, contents: contents, vertical: vertical) }
            }
        }
    }

    private func island(vertical: Bool, @ViewBuilder _ content: () -> some View) -> some View {
        stack(vertical: vertical, content)
            .padding(vertical ? .vertical : .horizontal, ToolbarPlan.padding / 2)
            // Otherwise the gaps would take room from the buttons.
            .fixedSize()
            // On its own, or the glass gives the Keys button an accessibility frame as big as the island.
            .accessibilityElement(children: .contain)
            .modifier(IslandSurface(placement: placement))
    }

    private func stack(vertical: Bool, @ViewBuilder _ content: () -> some View) -> some View {
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        return layout { content() }
    }

    // MARK: Laptop

    /// A row clear of every key and gesture. The switch at its end stays in place when the trackpad
    /// expands.
    private var laptopControls: some View {
        GeometryReader { proxy in
            let length = proxy.size.width - 16
            let contents = session.toolbarContents(
                textSize: dynamicTypeSize, isLaptopRow: true,
                hasKeyPreviewToggle: session.uiState.deckSurface == .keyboard && proxy.size.width >= 600
            )
            let plan = ToolbarPlan.fitting(length, contents: contents)
            islands(plan, contents: contents, length: length)
                .frame(width: length, height: ToolbarPlan.button)
                .overlay {
                    // Beyond this row are the fold and the keys, so the value is on the row itself.
                    if let zoomSlider { ZoomTrack(session: session, slider: zoomSlider) }
                }
                .coordinateSpace(Self.space)
                .frame(width: proxy.size.width, height: proxy.size.height)
                .overlay {
                    slidePanel(room: length) { size in
                        let half = size.width / 2
                        return CGPoint(x: min(max(desktopFrame.midX, 8 + half), proxy.size.width - 8 - half), y: -8 - size.height / 2)
                    }
                }
                .coordinateSpace(name: "session-stage")
        }
        .frame(height: 48)
        .modifier(FadesWhileTyping(session: session))
        // The panel stands over the fold, above the row.
        .zIndex(1)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("laptop-controls")
    }

    // MARK: Zones

    @ViewBuilder
    private func sessionZone(_ plan: ToolbarPlan, contents: ToolbarContents, vertical: Bool, length: CGFloat) -> some View {
        // Something is always before Zoom, for a finger on it to have room to slide that way.
        if plan.showsComputer {
            ComputerMenu(session: session, contents: contents, plan: plan).toolbarPosition(.connection)
        } else {
            SessionMoreMenu(session: session, plan: plan).toolbarPosition(.more)
        }
        if plan.showsDisplays {
            displayMenu.toolbarPosition(.view)
        }
        if plan.showsZoom {
            zoomControl(vertical: vertical, length: length).toolbarPosition(.zoom)
        }
        if contents.isTransferring, plan.showsTransfer { StripTransferIndicator(session: session) }
        if plan.showsComputer { SessionMoreMenu(session: session, plan: plan).toolbarPosition(.more) }
    }

    @ViewBuilder
    private func desktopZone(_ plan: ToolbarPlan, contents: ToolbarContents, vertical: Bool) -> some View {
        if contents.desktopLength != nil {
            ZoneDivider(vertical: vertical)
            desktopButton(plan, contents: contents, vertical: vertical).toolbarPosition(.desktop)
        }
    }

    private func desktopButton(_ plan: ToolbarPlan, contents: ToolbarContents, vertical: Bool) -> some View {
        Tracked { frame in
            DesktopZone(session: session, contents: contents, plan: plan, vertical: vertical, isInColumn: placement?.isInColumn ?? false,
                        isPressed: $isDesktopPressed, workspaces: $workspaces, willSlide: { desktopFrame = frame.wrappedValue }) {
                leavePage(from: frame.wrappedValue, for: $0, isTap: true)
            }
        }
        .takesInput(of: session)
    }

    @ViewBuilder
    private func pinnedKeys(_ plan: ToolbarPlan) -> some View {
        let context = session.commandContext
        ForEach(SessionCommandCatalog.pinnedCommands(in: context).prefix(plan.pinnedCount), id: \.self) { command in
            pinnedKey(command, in: context).toolbarPosition(.pinned(command))
        }
        if plan.showsKeys {
            keysButton(plan, in: context).toolbarPosition(.keys)
        }
    }

    private func pinnedKey(_ command: SessionCommand, in context: SessionCommandContext) -> some View {
        PinnedKeyButton(session: session, command: command, isEnabled: SessionCommandCatalog.isEnabled(command, in: context))
    }

    private func keysButton(_ plan: ToolbarPlan, in context: SessionCommandContext) -> some View {
        PinnedKeysButton(session: session, commands: SessionCommandCatalog.foldedCommands(plan, in: context),
                         isEnabled: SessionCommandCatalog.isEnabled(.pinnedKeys, in: context))
    }

    @ViewBuilder
    private func inputZone(_ plan: ToolbarPlan, contents: ToolbarContents, vertical: Bool) -> some View {
        if contents.hasPaste { PasteMenu(session: session).takesInput(of: session).toolbarPosition(.pasteMenu) }
        if plan.showsTouchMode { InputModeButton(session: session, inMenu: false).toolbarPosition(.touchMode) }
        if contents.hasKeyPreviewToggle { keyPreviewToggle }
        if session.offersInput {
            Tracked { frame in
                let pages = session.deckPages.filter { plan.showsDesktopPage || $0 != session.desktopPage }
                PanelSwitch(session: session, pages: pages, vertical: vertical, isPressed: $isPanelSwitchPressed) {
                    leavePage(from: frame.wrappedValue, for: $0, isTap: $1)
                }
            }
            .takesInput(of: session)
        }
        if let placement { end(placement) }
    }

    /// A choice of page moves most toolbars from under the finger. One that stays, at the top or beside
    /// the panel, takes the next touch as it comes. False for the second of two quick taps on one page's
    /// button: it can land before the toolbar has moved, and would undo the first.
    private func leavePage(from frame: CGRect, for page: DeckPage, isTap: Bool) -> Bool {
        // The laptop row stays where it is.
        guard let placement else { return true }
        if isTap, previousTarget?.page == page { return false }
        previousTarget = PreviousTarget(frame: frame, toolbar: placement.frame, page: page)
        return true
    }

    private var keyPreviewToggle: some View {
        let title: LocalizedStringKey = "Character Preview"
        return Button { keyboard.previews.toggle() } label: {
            ControlStripGlyph(systemImage: "character.cursor.ibeam")
                .overlay(alignment: .bottom) { if keyboard.previews { ToolbarDot() } }
        }
        .buttonStyle(StripButtonStyle())
        .accessibilityLabel(title)
        .accessibilityAddTraits(keyboard.previews ? [.isToggle, .isSelected] : .isToggle)
        .accessibilityShowsLargeContentViewer { Label(title, systemImage: "character.cursor.ibeam") }
        .accessibilityIdentifier("toggle-key-preview")
    }

    /// Hide the open panel first. The column has room for the whole toolbar, so its handle only moves it.
    private func end(_ placement: ControlStripLayout) -> some View {
        Tracked { frame in
            if !placement.isCollapsed, session.offersInput, session.deckPage != nil {
                hideButton(frame)
            } else if placement.isInColumn {
                // A Menu takes the drag as soon as the finger touches down.
                let symbol = "arrow.up.and.down.and.arrow.left.and.right"
                Button { showsMoveChoices = true } label: {
                    ControlStripGlyph(systemImage: symbol)
                }
                .buttonStyle(StripButtonStyle())
                .accessibilityLabel("Move Toolbar")
                .accessibilityShowsLargeContentViewer { Label("Move Toolbar", systemImage: symbol) }
                .accessibilityIdentifier("move-toolbar")
                .confirmationDialog("Move Toolbar", isPresented: $showsMoveChoices) {
                    moveActions(placement)
                }
            } else {
                grip(placement, frame: frame)
            }
        }
        .accessibilityHint("Drag to move the controls to another edge.")
        .accessibilityActions { moveActions(placement) }
    }

    @ViewBuilder
    private func moveActions(_ placement: ControlStripLayout) -> some View {
        if !placement.isInColumn || placement.edge != .left {
            Button("Move Left") { session.moveControls(to: .init(edge: .left), columnEdge: placement.columnEdge) }
        }
        if !placement.isInColumn || placement.edge != .right {
            Button("Move Right") { session.moveControls(to: .init(edge: .right), columnEdge: placement.columnEdge) }
        }
        Button("Move Up") { session.moveControls(to: .init(edge: .top), columnEdge: placement.columnEdge) }
        Button("Move Down") { session.moveControls(to: .init(edge: .bottom), columnEdge: placement.columnEdge) }
    }

    // MARK: Pieces

    /// What a slide along the Desktop zone is on. `centre` places it once its size is known.
    private func slidePanel(room: CGFloat, centre: @escaping (CGSize) -> CGPoint) -> some View {
        let isOpen = session.appSwitchOffset != nil || workspaces != nil
        return ZStack {
            if isOpen {
                DesktopSlidePanel(session: session, workspaces: workspaces, room: room)
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { panelSize = $0 }
                    .opacity(panelSize == .zero ? 0 : 1)
                    .position(centre(panelSize))
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isOpen)
        .allowsHitTesting(false)
    }

    /// On the stage, beside the toolbar: an island takes no touches outside its own shape.
    @ViewBuilder
    private func zoomTip(_ placement: ControlStripLayout) -> some View {
        if let zoomFrame, placement.isCollapsed ? placement.contents.keptButton == .zoom : placement.plan.showsZoom {
            // Across the screen the control is near the edge, too near for a tip with its arrow in the
            // middle. With the trackpad between them there is nothing beside the tip to point at.
            TipView(ZoomTip(), arrowEdge: placement.vertical && placement.distanceFromDesktop < 60 ? tipEdge(placement.edge) : nil)
                .frame(width: 230)
                .fixedSize(horizontal: false, vertical: true)
                .environment(\.layoutDirection, layoutDirection)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { zoomTipSize = $0 }
                .position(placement.panelCentre(beside: zoomFrame, size: zoomTipSize))
        }
    }

    private func grip(_ placement: ControlStripLayout, frame: Binding<CGRect>) -> some View {
        let collapsed = placement.isCollapsed
        let title: LocalizedStringKey = collapsed ? "Show Controls" : "Hide Controls"
        let arrows = if placement.vertical {
            collapsed ? "arrow.up.and.line.horizontal.and.arrow.down" : "arrow.down.and.line.horizontal.and.arrow.up"
        } else {
            collapsed ? "arrow.left.and.line.vertical.and.arrow.right" : "arrow.right.and.line.vertical.and.arrow.left"
        }
        return Button {
            previousTarget = PreviousTarget(frame: frame.wrappedValue)
            session.setControlsCollapsed(!collapsed)
            collapseFeedback.toggle()
        } label: {
            Image(systemName: arrows)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(collapsed ? Color.black : Color.white)
                .frame(minWidth: 30, maxWidth: 38, minHeight: 30, maxHeight: 38)
                .background(.white.opacity(collapsed ? 0.94 : 0.18), in: .capsule)
                .padding(3)
                .controlStripTarget()
        }
        .buttonStyle(StripButtonStyle())
        .accessibilityLabel(title)
        .accessibilityShowsLargeContentViewer { Label(title, systemImage: arrows) }
        .accessibilityIdentifier(collapsed ? "expand-controls" : "collapse-controls")
        .matchedGeometryEffect(id: "handle", in: collapseMotion, properties: reduceMotion ? [] : .position)
    }

    /// The side of a tip its arrow is on: the toolbar's side, seen from the tip.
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

    private var displayMenu: some View {
        let view = SessionCommand.view
        return StripMenu(title: view.title, systemImage: view.systemImage ?? "") { SessionViewMenu(session: session, includesZoom: false) }
            .accessibilityIdentifier(view.identifier() ?? "")
    }

    private func zoomControl(vertical: Bool, length: CGFloat, offset: CGFloat? = nil) -> some View {
        ZoomControl(session: session, space: Self.space, length: length, handleOffset: offset, vertical: vertical,
                    slider: $zoomSlider, isPressed: $isZoomPressed, isLaptopRow: placement == nil)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("session-stage")) } action: { zoomFrame = $0 }
    }

    @ViewBuilder
    private func keptControl(_ placement: ControlStripLayout) -> some View {
        let contents = placement.contents
        switch contents.keptButton {
        case .nothing: EmptyView()
        case .page(let page): pageButton(page).disabled(!session.acceptsInput)
        case .connection: ComputerMenu(session: session, contents: contents, plan: .collapsed)
        case .view: displayMenu
        case .zoom:
            let track = placement.zoomTrack
            zoomControl(vertical: placement.vertical, length: placement.vertical ? track.height : track.width,
                        offset: placement.vertical ? placement.frame.minY - track.minY : placement.frame.minX - track.minX)
        case .more: SessionMoreMenu(session: session, plan: .collapsed)
        case .desktop: desktopButton(.collapsed, contents: contents, vertical: placement.vertical)
        case .keys: keysButton(.collapsed, in: session.commandContext)
        case .pasteMenu: PasteMenu(session: session).takesInput(of: session)
        case .touchMode: InputModeButton(session: session, inMenu: false)
        case .pinned(let command): pinnedKey(command, in: session.commandContext).id(command)
        }
    }

    private func pageButton(_ page: DeckPage) -> some View {
        let isShown = session.visiblePage == page
        return Tracked { frame in
            Button {
                guard leavePage(from: frame.wrappedValue, for: page, isTap: true) else { return }
                if isShown { session.setInputPanel(.hidden) } else { session.setDeckPage(page) }
            } label: {
                page.glyph
                    .foregroundStyle(isShown ? accent.glyph : .primary)
                    .background {
                        if isShown { ToolbarTile(fill: accent.tile) }
                    }
            }
        }
        .buttonStyle(StripButtonStyle())
        .accessibilityLabel(page.title)
        .accessibilityAddTraits(isShown ? .isSelected : [])
        .accessibilityHint(isShown ? "Hides this panel" : "Shows this panel")
        .accessibilityIdentifier(page.controlIdentifier)
    }

    private func motion(for placement: ControlStripLayout) -> ToolbarMotion? {
        let button = placement.contents.keptButton
        guard !reduceMotion, button != .nothing else { return nil }
        let target = placement.isCollapsed ? button : placement.plan.origin(
            of: button, in: placement.contents, pins: SessionCommandCatalog.pinnedCommands(in: session.commandContext)
        )
        return ToolbarMotion(button: target, namespace: collapseMotion)
    }

    /// In the handle's place while a panel is up, as at the end of the row above the keyboard. The
    /// toolbar can still be moved by this button, and collapsed from More.
    private func hideButton(_ frame: Binding<CGRect>) -> some View {
        Button {
            previousTarget = PreviousTarget(frame: frame.wrappedValue)
            session.setInputPanel(.hidden)
        } label: {
            ControlStripGlyph(systemImage: "keyboard.chevron.compact.down")
        }
        .buttonStyle(StripButtonStyle())
        .accessibilityLabel("Hide Panel")
        .accessibilityShowsLargeContentViewer { Label("Hide Panel", systemImage: "keyboard.chevron.compact.down") }
        .accessibilityIdentifier("hide-panel")
    }
}

/// Dims the row above the Mac keyboard while keys are being typed. It comes back when it is touched, when
/// the typing stops and when the keyboard goes.
private struct FadesWhileTyping: ViewModifier {
    let session: SessionModel
    @State private var presses = 0
    @State private var isFaded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverOn
    @Environment(\.colorSchemeContrast) private var contrast

    /// More than a shortcut or a correction.
    private static let typing = 4
    private static let rest = Duration.seconds(2)

    private struct Pause: Equatable {
        let presses: Int
        let isHolding: Bool
    }

    /// Progress and a warning stay as they are.
    private var mayFade: Bool {
        !isVoiceOverOn && contrast != .increased && !session.transfers.hasActivity && !ComputerMenu.warns(session, isLaptopRow: true)
    }

    func body(content: Content) -> some View {
        let pressed = session.uiState.deckPressedKeys
        content
            .opacity(isFaded && mayFade ? 0.35 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: isFaded ? 0.5 : 0.15), value: isFaded)
            // The gaps between the islands bring it back too.
            .contentShape(.rect)
            // Beside the controls' own gestures: the touch that brings the row back also does its work.
            .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { _ in wake() }, including: isFaded ? .all : .subviews)
            .onChange(of: pressed) { old, new in
                guard !new.subtracting(old).isEmpty else { return }
                presses += 1
                if presses >= Self.typing { isFaded = true }
            }
            .onChange(of: session.uiState.deckSurface) { wake() }
            .task(id: Pause(presses: presses, isHolding: !pressed.isEmpty)) {
                guard presses > 0, pressed.isEmpty else { return }
                try? await Task.sleep(for: Self.rest)
                if !Task.isCancelled { wake() }
            }
    }

    private func wake() {
        presses = 0
        isFaded = false
    }
}

private struct ToolbarMotion {
    let button: ToolbarButton
    let namespace: Namespace.ID
}

private extension EnvironmentValues {
    @Entry var toolbarMotion: ToolbarMotion?
}

private struct ToolbarPosition: ViewModifier {
    let button: ToolbarButton
    @Environment(\.toolbarMotion) private var motion

    func body(content: Content) -> some View {
        if let motion, motion.button == button {
            content.matchedGeometryEffect(id: "kept", in: motion.namespace, properties: .position)
        } else {
            content
        }
    }
}

extension View {
    func toolbarPosition(_ button: ToolbarButton) -> some View {
        modifier(ToolbarPosition(button: button))
    }
}

/// Where a control was before it changed what is under the finger.
private struct PreviousTarget: Equatable {
    var frame: CGRect
    /// The toolbar's frame then and the page chosen, if the control stays as it is should the toolbar not move.
    var toolbar: CGRect?
    var page: DeckPage?
}

/// Glass over the picture, and on the deck or in an iPhone Duo's column a flat tile as the deck's keys are.
/// Its corners are around those of a ``ToolbarTile`` in it.
private struct IslandSurface: ViewModifier {
    /// `nil` for a toolbar that is never over the picture.
    let placement: ControlStripLayout?

    func body(content: Content) -> some View {
        if let placement {
            // One view on its way in and out of the column: the toolbar's accessibility frame would go on
            // to cover the place of a first one.
            content.background { if placement.isInColumn { tile } }.toolbarGlass(isOn: !placement.isInColumn)
        } else {
            content.background { tile }
        }
    }

    private var tile: some View {
        RoundedRectangle(cornerRadius: KeyTone.cornerRadius + 4).fill(KeyTone.flatFill).flatOutline(cornerRadius: KeyTone.cornerRadius + 4)
    }
}

private extension View {
    /// Dims a control with a gesture of its own, and passes it no touches, while the session takes no
    /// input.
    func takesInput(of session: SessionModel) -> some View {
        disabled(!session.acceptsInput)
            .allowsHitTesting(session.acceptsInput)
            .opacity(session.acceptsInput ? 1 : 0.35)
    }
}

/// Knows where its content is on the stage. The islands and the folded handle each draw their own
/// controls, and one on its way out must not give its place for the new one's.
private struct Tracked<Content: View>: View {
    @ViewBuilder let content: (Binding<CGRect>) -> Content
    @State private var frame = CGRect.zero

    var body: some View {
        content($frame)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("session-stage")) } action: { frame = $0 }
    }
}

private struct ZoneDivider: View {
    var vertical = false

    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.32))
            .frame(width: vertical ? 18 : 1, height: vertical ? 1 : 18)
            .frame(width: vertical ? ToolbarPlan.button : ToolbarPlan.divider, height: vertical ? ToolbarPlan.divider : ToolbarPlan.button)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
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

/// More, shared by the toolbar, the laptop row and the bar attached to the iOS keyboard.
/// What it holds comes from ``SessionCommandCatalog/moreMenu(_:in:)``.
struct SessionMoreMenu: View {
    let session: SessionModel
    /// What the toolbar it is on shows. The keys row has none.
    var plan: ToolbarPlan?

    var body: some View {
        let context = session.commandContext
        StripMenu(title: String(localized: "More"), systemImage: "ellipsis") {
            ForEach(SessionCommandCatalog.moreMenu(plan, in: context)) { group in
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
            SessionMenuItem(session: session, command: command, context: context, plan: plan)
        }
    }
}

/// One of the catalog's commands as an item of More.
private struct SessionMenuItem: View {
    let session: SessionModel
    let command: SessionCommand
    let context: SessionCommandContext
    let plan: ToolbarPlan?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isOn = session.isOn(command)
        let enabled = SessionCommandCatalog.isEnabled(command, in: context)
        let title = command.title(isOn: isOn)
        let symbol = command.systemImage(isOn: isOn, on: context.desktop) ?? ""
        switch command {
        case .accessoryPage:
            Button(title) { session.run(command) }
        case .toggleInputMode:
            InputModeButton(session: session, inMenu: true)
        case .paste:
            // Only on the keys row, which has the clipboard beside this.
            Menu("Paste Password", systemImage: "key") { PastePasswordActions(session: session) }
                .accessibilityIdentifier("paste-password-menu")
        case .fullScreen:
            Button(title, systemImage: symbol) { withAnimation(reduceMotion ? nil : .smooth) { _ = session.run(command) } }
                .accessibilityIdentifier(command.identifier(isOn: isOn) ?? "")
        case .pinnedKeys:
            if let plan {
                submenu(title, symbol, enabled: enabled) {
                    ForEach(SessionCommandCatalog.foldedCommands(plan, in: context), id: \.self) { key in
                        PinnedMenuItem(session: session, command: key)
                        .accessibilityIdentifier(key.pinnedIdentifier)
                    }
                }
                .accessibilityIdentifier(command.identifier() ?? "")
            }
        case .connection:
            Menu(title, systemImage: symbol) { SessionConnectionDetails(session: session) }
                .accessibilityIdentifier(command.identifier() ?? "")
        case .pictureInPicture, .collapseControls, .desktopOnly, .files:
            Button(title, systemImage: symbol) { session.run(command) }
                .accessibilityIdentifier(command.identifier(isOn: isOn) ?? "")
        case .dictate:
            DictateButton(session: session)
        case .composeText, .gestureGuide, .editToolbar:
            Button(title, systemImage: symbol) { session.run(command) }
                .disabled(!enabled)
                .accessibilityIdentifier(command.identifier() ?? "")
        case .showWindows, .showApps:
            Toggle(isOn: binding(isOn)) { explained(title, Text("Uses SSH"), symbol) }
                .accessibilityIdentifier(command.identifier() ?? "")
        case .view:
            Menu(title, systemImage: symbol) { SessionViewMenu(session: session, includesZoom: SessionCommandCatalog.viewMenuIncludesZoom(plan)) }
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
        case .desktopPage:
            Toggle(title, systemImage: symbol, isOn: binding(isOn))
                .disabled(!enabled)
                .accessibilityIdentifier(command.identifier() ?? "")
        case .remoteAction:
            Button(title, systemImage: symbol) { session.run(command) }
                .disabled(!enabled)
        case .curtain:
            curtainControl
        case .keyboardShortcuts:
            submenu(title, symbol, enabled: enabled) {
                let desktop = session.commandContext.desktop
                ForEach(SessionCommandCatalog.keyboardShortcuts(for: desktop)) { group in
                    if case .section(let title?) = group.kind {
                        Section(title) {
                            ForEach(group.commands, id: \.self) { shortcut in
                                Button(shortcut.shortcutTitle(on: desktop)) { session.run(shortcut) }
                            }
                        }
                    }
                }
            }
        case .disconnect:
            Button(title, systemImage: symbol, role: .destructive) { session.run(command) }
        case .inputPanel, .zoom, .key, .modifier, .omarchy, .shortcut, .recorded:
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
            Button {} label: { explained(command.title, Text(reason.explanation), command.systemImage ?? "") }
                .disabled(true)
        }
    }

    /// A menu shows the second text as a subtitle, which wraps, though not one inside a `Label`.
    @ViewBuilder
    private func explained(_ title: String, _ explanation: Text, _ symbol: String) -> some View {
        Text(title)
        explanation
        Image(systemName: symbol)
    }

    /// iOS doesn't dim a menu inside a menu. One that cannot be opened is a button, which it dims.
    @ViewBuilder
    private func submenu(_ title: String, _ symbol: String, enabled: Bool, @ViewBuilder content: () -> some View) -> some View {
        if enabled {
            Menu(title, systemImage: symbol, content: content)
        } else {
            Button(title, systemImage: symbol) {}.disabled(true)
        }
    }
}

/// A menu on the strip, drawn as one of its glyphs.
struct StripMenu<Content: View>: View {
    let title: String
    let systemImage: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        Menu(content: content) { ControlStripGlyph(systemImage: systemImage) }
            .tint(.primary)
            .accessibilityLabel(title)
            .accessibilityShowsLargeContentViewer { Label(title, systemImage: systemImage) }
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
            session.run(command, shownOn: isOn)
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

    var body: some View {
        if let activity = session.transfers.activity {
            TransferIndicator(activity: activity) { session.setFilesPresented(true) }
        }
    }
}

/// A glyph on the control strip, sized like a bar button's.
struct ControlStripGlyph: View {
    let systemImage: String

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 19, weight: .medium))
            .controlStripTarget()
    }
}

extension View {
    /// Dark enough for white glyphs, even over a white window on the remote desktop.
    fileprivate func toolbarGlass(isOn: Bool) -> some View {
        glassEffect(isOn ? .regular.tint(.black.opacity(0.4)) : .identity, in: .capsule)
            .contentShape(isOn ? AnyShape(.capsule) : AnyShape(.rect(cornerRadius: KeyTone.cornerRadius + 4)))
    }

    /// Preserve the hit area of controls that move the strip when tapped.
    /// Only the row above the keyboard shrinks them, on the narrowest phones.
    func controlStripTarget() -> some View {
        frame(minWidth: 36, idealWidth: 44, maxWidth: 44, minHeight: 36, idealHeight: 44, maxHeight: 44)
            .contentShape(.rect)
    }
}
