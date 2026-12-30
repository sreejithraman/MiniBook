// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later
// Modified 2026-12-29. One toolbar whose sections fold by its own length.

import RemoteDesktopCore
import RemoteDesktopInteraction
import SwiftUI
import TipKit
import UIKit
import MiniBookKit

/// The session's one toolbar: the panels, the keys, the actions and a handle, always in this order. ``SessionLayout`` says
/// where it is and ``ToolbarPlan`` what of it there is room for. The handle shrinks it to a pill and drags it to another edge.
struct ControlStrip: View {
    let session: SessionModel
    let arrangement: ScreenArrangement

    /// The toolbar on its way to another edge.
    private struct Drag: Equatable {
        var layout: SessionLayout
        var frame: CGRect
        var nearness: CGFloat
        /// It has grown enough to show what it will have there.
        var isGrown: Bool { nearness > 0.55 }
    }

    @State private var drag: Drag?
    /// Gone with the finger, also when the system takes it.
    @GestureState private var isDragging = false
    @State private var collapses = 0
    /// Of the keys, whatever else becomes of the toolbar.
    @State private var firstKey: SessionCommand?
    /// Open while a finger is on the zoom control.
    @State private var zoomSlider: ZoomSlider?
    @State private var isZoomPressed = false
    @State private var zoomFrame: CGRect?
    @State private var pasteFrame: CGRect?
    /// Open while a finger is on the panels' one button.
    @State private var panelList: PanelList?
    @State private var panelFrame: CGRect?
    @State private var tipSize = CGSize.zero
    @State private var previousTarget: PreviousTarget?
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    nonisolated static var space: NamedCoordinateSpace { .named("toolbar") }
    nonisolated static var stage: NamedCoordinateSpace { .named("session-stage") }

    private var layout: SessionLayout { arrangement.layout }

    var body: some View {
        let layout = layout, contents = arrangement.contents
        ZStack {
            if let drag { landing(drag) }
            if let keys = layout.keys, !layout.isCollapsed, drag == nil {
                ToolbarKeys(session: session, vertical: false, length: keys.width - ToolbarPlan.padding, firstKey: $firstKey)
                    .padding(ToolbarPlan.padding / 2)
                    .toolbarGlass()
                    .environment(\.layoutDirection, layoutDirection)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("toolbar-keys")
                    .position(x: keys.midX, y: keys.midY)
                    .transition(.opacity)
            }
            bar
            tips
            if let panelList { PanelChoices(session: session, list: panelList).transition(.opacity) }
            // A second tap can reach a key or the desktop even after the toolbar has gone.
            if let previousTarget, previousTarget.bar != layout.bar {
                Color.clear.contentShape(.rect)
                    .onTapGesture {}
                    .frame(width: previousTarget.frame.width, height: previousTarget.frame.height)
                    .position(x: previousTarget.frame.midX, y: previousTarget.frame.midY)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier(PopoverShield(session: session))
        .task(id: previousTarget) {
            guard previousTarget != nil else { return }
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { previousTarget = nil }
        }
        .coordinateSpace(Self.stage)
        // The position and drag use physical screen edges. The buttons keep the reading order.
        .environment(\.layoutDirection, .leftToRight)
        .environment(\.colorScheme, .dark)
        .morePresentation(session, plan: layout.isCollapsed ? .collapsed : layout.keys == nil ? layout.plan : layout.plan.withKeys, room: popoverRoom, isDocked: false)
        .onChange(of: SessionControls.Toolbar(length: layout.edge.isVertical ? layout.slot.height : layout.slot.width, isVertical: layout.edge.isVertical,
                                              plan: layout.plan, contents: contents), initial: true) { _, toolbar in session.controls.toolbar = toolbar }
        .animation(reduceMotion ? nil : .snappy(duration: 0.3), value: layout)
        .onChange(of: isDragging) { _, isDragging in
            if !isDragging, drag != nil { withAnimation(motion) { drag = nil } }
        }
    }

    private var popoverRoom: CGFloat? {
        guard !layout.edge.isVertical else { return nil }
        let screen = arrangement.screen
        // The arrow, and the margins iOS keeps.
        return max(layout.bar.minY - screen.safe.top, screen.size.height - screen.safe.bottom - layout.bar.maxY) - 32
    }

    private var motion: Animation? { reduceMotion ? nil : .snappy(duration: 0.3) }

    // MARK: The bar

    private var bar: some View {
        let layout = drag?.layout ?? self.layout
        let isPill = drag.map { self.layout.isCollapsed || !$0.isGrown } ?? layout.isCollapsed
        // Away from the edges it lies along the screen.
        let vertical = layout.edge.isVertical && (drag?.isGrown ?? true)
        let frame = drag?.frame ?? layout.bar
        return ZStack(alignment: vertical ? .bottom : .trailing) {
            ZStack {
                if isPill {
                    pill(vertical: vertical).transition(.opacity)
                } else {
                    sections(layout.plan, vertical: vertical).transition(.opacity)
                }
            }
            .frame(width: frame.width, height: frame.height, alignment: vertical ? .bottom : .trailing)
            .clipShape(.capsule)
            handle(vertical: vertical)
        }
        .frame(width: frame.width, height: frame.height)
        .toolbarGlass()
        .pasteButton(of: session)
        .overlay {
            if let zoomSlider {
                let slot = layout.slot
                ZoomTrack(session: session, slider: zoomSlider, vertical: vertical, valueEdge: inward, distance: distanceFromDesktop)
                    .frame(width: slot.width, height: slot.height)
                    .offset(x: slot.midX - frame.midX, y: slot.midY - frame.midY)
            }
        }
        .coordinateSpace(Self.space)
        .environment(\.layoutDirection, layoutDirection)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("control-strip")
        .sensoryFeedback(.impact(weight: .light), trigger: collapses)
        .sensoryFeedback(.selection, trigger: drag?.layout.edge) { old, new in old != nil && new != nil }
        .position(x: frame.midX, y: frame.midY)
        .animation(motion, value: isPill)
    }

    private func sections(_ plan: ToolbarPlan, vertical: Bool) -> some View {
        ToolbarStack(vertical: vertical) {
            ToolbarPanels(session: session, isFolded: plan.panels == .folded, vertical: vertical, list: $panelList, listFrame: listFrame, choose: choose)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: Self.stage) } action: { panelFrame = $0 }
            if plan.panels != .absent, plan.keys != .absent { ToolbarDivider(vertical: vertical) }
            keys(plan, vertical: vertical)
            if plan.panels != .absent || plan.keys != .absent { ToolbarDivider(vertical: vertical) }
            ToolbarActions(session: session, plan: plan) { pasteFrame = $0 } zoom: { zoomControl(vertical: vertical) }
            ToolbarDivider(vertical: vertical)
            Color.clear.frame(width: vertical ? ToolbarPlan.button : ToolbarPlan.handle, height: vertical ? ToolbarPlan.handle : ToolbarPlan.button)
        }
        .padding(vertical ? .vertical : .horizontal, ToolbarPlan.padding / 2)
        .fixedSize()
    }

    @ViewBuilder
    private func keys(_ plan: ToolbarPlan, vertical: Bool) -> some View {
        switch plan.keys {
        case .shown: ToolbarKeys(session: session, vertical: vertical, length: plan.keysLength, firstKey: $firstKey)
        case .folded: PinnedKeysButton(session: session, commands: SessionCommandCatalog.toolbarKeys(in: session.commandContext).filter { $0 != .pinnedKeys })
        case .absent: EmptyView()
        }
    }

    private func pill(vertical: Bool) -> some View {
        ToolbarStack(vertical: vertical) {
            keptControl(vertical: vertical)
            if arrangement.contents.isTransferring { StripTransferIndicator(session: session) }
            Color.clear.frame(width: vertical ? ToolbarPlan.button : ToolbarPlan.handle, height: vertical ? ToolbarPlan.handle : ToolbarPlan.button)
        }
        .padding(vertical ? .vertical : .horizontal, ToolbarPlan.padding / 2)
        .fixedSize()
    }

    // MARK: Handle

    /// One view, whatever the toolbar becomes under the finger.
    private func handle(vertical: Bool) -> some View {
        let isCollapsed = layout.isCollapsed
        let length = ToolbarPlan.handle + ToolbarPlan.padding / 2
        return Capsule()
            .fill(.white.opacity(isDragging ? 1 : 0.85))
            .frame(width: vertical ? 22 : 5, height: vertical ? 5 : 22)
            .offset(x: vertical ? 0 : layoutDirection == .leftToRight ? -2 : 2, y: vertical ? -2 : 0)
            .frame(width: vertical ? SessionLayout.thickness : length, height: vertical ? length : SessionLayout.thickness)
            .contentShape(.rect)
            .onTapGesture(perform: collapse)
            .gesture(
                DragGesture(minimumDistance: 6, coordinateSpace: Self.stage)
                    .updating($isDragging) { _, isDragging, _ in isDragging = true }
                    .onChanged { follow($0.location, travel: $0.translation) }
                    .onEnded { drop(at: $0.location, travel: $0.translation) }
            )
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("Toolbar")
            .accessibilityValue(isCollapsed ? Text("Small") : Text(verbatim: ""))
            .accessibilityHint(isCollapsed ? "Shows all its buttons" : "Makes it smaller")
            .accessibilityAction { collapse() }
            .accessibilityActions {
                ForEach(DisplayEdge.allCases, id: \.self) { edge in
                    if edge != layout.edge { Button(edge.moveTitle) { move(to: ControlStripPosition(edge: edge)) } }
                }
            }
            .accessibilityShowsLargeContentViewer { Label("Toolbar", systemImage: "arrow.up.and.down.and.arrow.left.and.right") }
            .accessibilityIdentifier(isCollapsed ? "expand-controls" : "collapse-controls")
    }

    private func collapse() {
        previousTarget = PreviousTarget(frame: layout.bar, bar: layout.bar)
        session.setControlsCollapsed(!layout.isCollapsed)
        collapses += 1
    }

    private func follow(_ point: CGPoint, travel: CGSize) {
        if drag == nil { session.cancelToolbarKeys() }
        let (edge, near) = SessionLayout.target(of: point, on: arrangement.screen, in: layout.bounds)
        // With Reduce Motion it stays small, and the outline alone says where it goes.
        let nearness = reduceMotion ? 0 : near
        let goal = arrangement.layout(at: layout.position(at: edge, point: point, travel: travel, arrange: arrangement.layout))
        let new = Drag(layout: goal, frame: SessionLayout.dragged(at: point, nearness: nearness, slot: goal.bar, contents: arrangement.contents), nearness: nearness)
        // It follows the finger at once, and takes time only for a new shape.
        let turns = drag == nil || drag?.layout.edge != new.layout.edge || drag?.isGrown != new.isGrown
        withAnimation(turns ? motion : nil) { drag = new }
    }

    private func drop(at point: CGPoint, travel: CGSize) {
        let (edge, _) = SessionLayout.target(of: point, on: arrangement.screen, in: layout.bounds)
        move(to: layout.position(at: edge, point: point, travel: travel, arrange: arrangement.layout))
    }

    private func move(to position: ControlStripPosition) {
        withAnimation(motion) {
            drag = nil
            session.moveControls(to: position, columnEdge: arrangement.screen.column?.edge, isShut: arrangement.isShut)
        }
    }

    /// Where it would go.
    private func landing(_ drag: Drag) -> some View {
        Capsule()
            .strokeBorder(.white.opacity(0.8), style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
            .background(.black.opacity(0.15), in: .capsule)
            .frame(width: drag.layout.bar.width, height: drag.layout.bar.height)
            .position(x: drag.layout.bar.midX, y: drag.layout.bar.midY)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    // MARK: Panels

    /// False for the second of two quick taps on one button: it can land before the toolbar has moved, and would undo the first.
    private func choose(_ page: DeckPage, from frame: CGRect) {
        guard previousTarget?.page != page else { return }
        previousTarget = PreviousTarget(frame: frame, bar: layout.bar, page: page)
        if page == session.deckPage { session.setInputPanel(.hidden) } else { session.setDeckPage(page) }
    }

    private func listFrame(beside anchor: CGRect) -> CGRect {
        let size = PanelList.size(for: session.panelPages.count)
        let centre = layout.centre(beside: anchor, size: size)
        return CGRect(x: centre.x - size.width / 2, y: centre.y - size.height / 2, width: size.width, height: size.height)
    }

    // MARK: Pieces

    private func zoomControl(vertical: Bool) -> some View {
        let slot = layout.slot, bar = layout.bar
        let offset = vertical ? bar.minY - slot.minY : bar.minX - slot.minX
        return ZoomControl(session: session, space: Self.space, length: vertical ? slot.height : slot.width, handleOffset: layout.isCollapsed ? offset : nil,
                           vertical: vertical, slider: $zoomSlider, isPressed: $isZoomPressed)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: Self.stage) } action: { zoomFrame = $0 }
    }

    @ViewBuilder
    private func keptControl(vertical: Bool) -> some View {
        switch arrangement.contents.keptButton {
        case .nothing: EmptyView()
        case .panels: ToolbarPanels(session: session, isFolded: true, vertical: vertical, list: $panelList, listFrame: listFrame, choose: choose)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: Self.stage) } action: { panelFrame = $0 }
        case .page(let page): PanelButton(session: session, page: page, choose: choose)
        case .connection: ConnectionButton(session: session)
        case .view:
            StripMenu(title: SessionCommand.view.title, systemImage: SessionCommand.view.systemImage ?? "") { SessionViewMenu(session: session, includesZoom: false) }
                .accessibilityIdentifier(SessionCommand.view.identifier() ?? "")
        case .zoom: zoomControl(vertical: vertical)
        case .more: SessionMoreMenu(session: session, plan: .collapsed)
        case .keys: PinnedKeysButton(session: session, commands: SessionCommandCatalog.toolbarKeys(in: session.commandContext).filter { $0 != .pinnedKeys })
        case .pasteMenu: PasteKey(session: session) { pasteFrame = $0 }.takesInput(of: session)
        case .touchMode: InputModeButton(session: session)
        case .pinned(let command): PinnedKeyButton(session: session, command: command).id(command)
        }
    }

    // MARK: Tips

    /// On the stage, beside the toolbar: the bar takes no touches outside its own shape. One at a time.
    @ViewBuilder private var tips: some View {
        let isCollapsed = layout.isCollapsed, kept = arrangement.contents.keptButton
        let hasZoom = isCollapsed ? kept == .zoom : layout.plan.showsZoom
        let hasFolded = isCollapsed ? kept == .panels : layout.plan.panels == .folded
        let hasPaste = isCollapsed ? kept == .pasteMenu : layout.plan.showsPaste
        if drag == nil, panelList == nil, !session.controls.isShortcutsOpen, !session.controls.isMoreOpen {
            if hasPaste, let pasteFrame, PasteSettingTip().shouldDisplay {
                tip(PasteSettingTip(), beside: pasteFrame)
            } else if hasFolded, let panelFrame, PanelHoldTip().shouldDisplay {
                tip(PanelHoldTip(), beside: panelFrame)
            } else if hasZoom, let zoomFrame {
                tip(ZoomTip(), beside: zoomFrame)
            }
        }
    }

    private func tip(_ tip: some Tip, beside frame: CGRect) -> some View {
        // Across the screen the control is near the edge, too near for a tip with its arrow in the middle.
        TipView(tip, arrowEdge: layout.edge.isVertical && distanceFromDesktop < 60 ? tipEdge : nil)
            .frame(width: 230)
            .fixedSize(horizontal: false, vertical: true)
            .environment(\.layoutDirection, layoutDirection)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { tipSize = $0 }
            .position(layout.centre(beside: frame, size: tipSize))
    }

    /// The side of a tip its arrow is on: the toolbar's side, seen from the tip.
    private var tipEdge: Edge {
        switch layout.edge {
        case .left: layoutDirection == .leftToRight ? .leading : .trailing
        case .right: layoutDirection == .leftToRight ? .trailing : .leading
        case .top: .top
        case .bottom: .bottom
        }
    }

    /// Towards the picture, in the physical directions the toolbar is laid out in.
    private var inward: Edge {
        switch layout.edge {
        case .left: .trailing
        case .right: .leading
        case .top: .bottom
        case .bottom: .top
        }
    }

    private var distanceFromDesktop: CGFloat {
        let (bar, desktop) = (layout.slot, layout.desktop)
        let distance = switch layout.edge {
        case .left: desktop.minX - bar.maxX
        case .right: bar.minX - desktop.maxX
        case .top: desktop.minY - bar.maxY
        case .bottom: bar.minY - desktop.maxY
        }
        return max(0, distance)
    }
}

/// The same toolbar as a fixed row on top of the lower half of an iPhone Duo folded like a laptop, clear of every key and
/// gesture. It has no handle.
struct LaptopStrip: View {
    let session: SessionModel
    @State private var firstKey: SessionCommand?
    @State private var zoomSlider: ZoomSlider?
    @State private var isZoomPressed = false

    var body: some View {
        GeometryReader { proxy in
            let contents = session.toolbarContents(isLaptopRow: true)
            let plan = ToolbarPlan.fitting(proxy.size.width - 16, contents: contents)
            let length = plan.length(of: contents)
            ToolbarStack(vertical: false) {
                ToolbarPanels(session: session, isFolded: false, vertical: false, list: .constant(nil), listFrame: { $0 }) { page, _ in
                    if page != session.deckPage { session.setDeckPage(page) }
                }
                if plan.panels != .absent { ToolbarDivider(vertical: false) }
                if plan.keys == .shown {
                    ToolbarKeys(session: session, vertical: false, length: plan.keysLength, firstKey: $firstKey)
                    ToolbarDivider(vertical: false)
                } else if plan.keys == .folded {
                    PinnedKeysButton(session: session, commands: SessionCommandCatalog.toolbarKeys(in: session.commandContext).filter { $0 != .pinnedKeys })
                    ToolbarDivider(vertical: false)
                }
                ToolbarActions(session: session, plan: plan) {
                    ZoomControl(session: session, space: ControlStrip.space, length: length, slider: $zoomSlider, isPressed: $isZoomPressed, isLaptopRow: true)
                }
            }
            .padding(.horizontal, ToolbarPlan.padding / 2)
            .frame(width: length, height: SessionLayout.thickness)
            .toolbarGlass()
            .pasteButton(of: session)
            .overlay {
                // Beyond this row are the fold and the keys, so the value is on the row itself.
                if let zoomSlider { ZoomTrack(session: session, slider: zoomSlider) }
            }
            .coordinateSpace(ControlStrip.space)
            .frame(width: proxy.size.width, height: proxy.size.height)
            .coordinateSpace(ControlStrip.stage)
            .modifier(FadesWhileTyping(session: session))
            .morePresentation(session, plan: plan, isDocked: true)
            .onChange(of: SessionControls.Toolbar(length: length, isVertical: false, plan: plan, contents: contents), initial: true) { _, toolbar in
                session.controls.toolbar = toolbar
            }
        }
        .frame(height: SessionLayout.thickness + 8)
        .environment(\.colorScheme, .dark)
        .modifier(PopoverShield(session: session))
        .zIndex(1)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("laptop-controls")
    }
}

/// The last section: the commands there is room for, and More.
private struct ToolbarActions<Zoom: View>: View {
    let session: SessionModel
    let plan: ToolbarPlan
    var onMovePaste: (CGRect) -> Void = { _ in }
    @ViewBuilder let zoom: Zoom

    var body: some View {
        if plan.showsTouchMode { InputModeButton(session: session) }
        if plan.showsZoom { zoom }
        if plan.showsPaste { PasteKey(session: session, onMove: onMovePaste).takesInput(of: session) }
        SessionMoreMenu(session: session, plan: plan)
    }
}

struct ToolbarStack<Content: View>: View {
    let vertical: Bool
    @ViewBuilder let content: Content

    var body: some View {
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        layout { content }
    }
}

private struct ToolbarDivider: View {
    let vertical: Bool

    var body: some View {
        Capsule()
            .fill(.primary.opacity(0.3))
            .frame(width: vertical ? 24 : 1, height: vertical ? 1 : 24)
            .frame(width: vertical ? ToolbarPlan.button : ToolbarPlan.divider, height: vertical ? ToolbarPlan.divider : ToolbarPlan.button)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Where a control was before it changed what is under the finger.
private struct PreviousTarget: Equatable {
    var frame: CGRect
    /// The toolbar's place then: one that stays where it is takes the next touch as it comes.
    var bar: CGRect
    var page: DeckPage?
}

private extension DisplayEdge {
    var moveTitle: LocalizedStringKey {
        switch self {
        case .left: "Move Left"
        case .right: "Move Right"
        case .top: "Move Up"
        case .bottom: "Move Down"
        }
    }
}

private extension ToolbarPlan {
    /// More goes by what is on screen: beside a keyboard the keys have a row of their own.
    var withKeys: ToolbarPlan {
        var plan = self
        plan.keys = .shown
        return plan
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
        !isVoiceOverOn && contrast != .increased && !session.marksMoreWithTransfers && !session.marksMoreAsNotSecure
    }

    func body(content: Content) -> some View {
        let pressed = session.uiState.deckPressedKeys
        content
            .opacity(isFaded && mayFade ? 0.35 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: isFaded ? 0.5 : 0.15), value: isFaded)
            // The room beside it brings it back too.
            .contentShape(.rect)
            // Beside the controls' own gestures: the touch that brings the row back also does its work.
            .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { _ in wake() }, including: isFaded ? .all : .subviews)
            .onChange(of: pressed) { old, new in
                // The toolbar's own keys are no typing.
                guard new.subtracting(old).contains(where: { !$0.hasPrefix(SessionModel.toolbarKeyPrefix) }) else { return }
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

extension View {
    /// Dims a control with a gesture of its own, and passes it no touches, while the session takes no
    /// input.
    func takesInput(of session: SessionModel) -> some View {
        disabled(!session.acceptsInput)
            .allowsHitTesting(session.acceptsInput)
            .opacity(session.acceptsInput ? 1 : 0.35)
    }
}

private struct InputModeButton: View {
    let session: SessionModel

    private let command = SessionCommand.toggleInputMode

    var body: some View {
        let direct = session.isOn(command)
        let symbol = command.systemImage(isOn: direct) ?? ""
        Button { session.run(command) } label: { ControlStripGlyph(systemImage: symbol) }
            .buttonStyle(StripButtonStyle())
            .accessibilityLabel(command.title)
            .accessibilityShowsLargeContentViewer { Label(command.title, systemImage: symbol) }
            .accessibilityValue(direct ? "Direct Input" : "Trackpad")
            .accessibilityHint("Switches between touching the screen directly and using it as a trackpad")
            .accessibilityIdentifier(command.identifier() ?? "")
            .disabled(!SessionCommandCatalog.isEnabled(command, in: session.commandContext))
    }
}

/// How the session is connected, for a toolbar that keeps this while it is collapsed.
private struct ConnectionButton: View {
    let session: SessionModel

    var body: some View {
        StripMenu(title: session.title, systemImage: session.marksMoreAsNotSecure ? "lock.open.fill" : SessionCommand.connection.systemImage ?? "") {
            SessionConnectionMenu(session: session)
        }
        .accessibilityValue(session.statusLine)
        .accessibilityIdentifier("connection-menu")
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

    static func title(of preset: QualityPreset) -> String {
        preset == .adaptive ? String(localized: "Adaptive Quality") : String(localized: "Full Quality")
    }

    var body: some View {
        let command = SessionCommand.quality
        Picker(command.title, systemImage: command.systemImage ?? "", selection: Binding(get: { session.quality }, set: { session.setQuality($0) })) {
            ForEach(session.features.qualityPresets, id: \.self) { preset in
                Text(Self.title(of: preset)).tag(preset)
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
        } else if session.controls.hasUnreviewedTransferFailure {
            Button { session.setFilesPresented(true) } label: {
                Image(systemName: "exclamationmark.circle").font(.system(size: 22, weight: .medium)).foregroundStyle(.yellow).controlStripTarget()
            }
            .buttonStyle(.plain)
            .accessibilityLabel("File Transfers")
            .accessibilityValue("Transfer failed")
            .accessibilityHint("Opens Files")
            .accessibilityShowsLargeContentViewer { Label("Transfer failed", systemImage: "exclamationmark.circle") }
            .accessibilityIdentifier("transfer-indicator")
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

/// Behind what is on in the toolbar: the open panel, or a modifier for what comes next. Nothing else there has a fill.
struct ToolbarFill: View {
    /// Until it is turned off, not for the next key alone.
    var isStrong = true

    var body: some View {
        Circle().fill(.white.opacity(isStrong ? 0.95 : 0.3)).padding(2)
            .allowsHitTesting(false)
    }

    static func symbol(isStrong: Bool) -> Color { isStrong ? .black.opacity(0.85) : .white }
}

extension View {
    func toolbarGlass() -> some View { modifier(ToolbarGlass()) }

    /// Preserve the hit area of controls that move the strip when tapped.
    func controlStripTarget() -> some View {
        frame(width: ToolbarPlan.button, height: ToolbarPlan.button).contentShape(.rect)
    }
}

/// The system's own glass, or an opaque surface for those who asked for less transparency.
private struct ToolbarGlass: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var isOpaque
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        Group {
            if isOpaque {
                content.background(Color(white: 0.13), in: .capsule)
            } else {
                // Just enough of it for white symbols over a white window.
                content.glassEffect(.regular.tint(.black.opacity(contrast == .increased ? 0.45 : 0.12)), in: .capsule)
            }
        }
        .overlay {
            if isOpaque || contrast == .increased {
                Capsule().strokeBorder(.white.opacity(contrast == .increased ? 0.7 : 0.25)).allowsHitTesting(false)
            }
        }
        .contentShape(.capsule)
    }
}
