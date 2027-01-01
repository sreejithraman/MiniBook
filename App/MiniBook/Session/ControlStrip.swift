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
/// where it is and ``ToolbarPlan`` what of it there is room for. The handle shrinks it to a pill and, held, takes it to another edge.
struct ControlStrip: View {
    let session: SessionModel
    let arrangement: ScreenArrangement
    /// The panels' own, which can go over the toolbar's place.
    let panelMove: PanelMove?

    /// The toolbar on its way to another edge.
    private struct Drag: Equatable {
        var toolbar: ToolbarDrag
        /// `nil`: it would go back to where it was.
        var landing: SessionLayout.Landing?
        /// It lies as it would where it was last near, and turns only as it comes near another place.
        var isUpright: Bool
        /// When it became a pill.
        let began: TimeInterval
    }

    /// One set of buttons. A row, a column and a pill are not the same buttons, so none makes its own way from one to another.
    /// A pill that turns stays the same one.
    private struct Face: Equatable, Identifiable {
        var isPill: Bool
        var vertical: Bool
        var plan: ToolbarPlan
        var id: Int { isPill ? 1 : vertical ? 2 : 0 }
    }

    @State private var drag: Drag?
    /// Until it has come to rest.
    @State private var isMoving = false
    /// What it had since then. They fade where they are laid out: a view that is removed would not follow the toolbar.
    @State private var formerFaces: [Face] = []
    /// The handle has been held for long enough, and the toolbar goes where the finger goes.
    @State private var isPickedUp = false
    #if DEBUG
    @State private var lostLeftOutline = false
    #endif
    @State private var isHandlePressed = false
    /// Where the finger came down on the handle.
    @State private var grabbed = CGPoint.zero
    @State private var collapses = 0
    @State private var landings = 0
    /// Only the last of several quick moves ends them.
    @State private var settles = 0
    /// Of the keys, whatever else becomes of the toolbar.
    @State private var firstKey: SessionCommand?
    /// Open while a finger is on the zoom control.
    @State private var zoomSlider: ZoomSlider?
    @State private var isZoomPressed = false
    @State private var zoomFrame: CGRect?
    @State private var pasteFrame: CGRect?
    /// How far down the middle of the tip is.
    @State private var tipMiddle = -CGFloat.infinity
    /// Open while a finger is on the panels' one button.
    @State private var panelList: PanelList?
    @State private var panelFrame: CGRect?
    @State private var previousTarget: PreviousTarget?
    /// The last time it made room for iOS's keyboard.
    @State private var shift: ToolbarShift?
    /// Where the toolbar arrives over the row of keys there was.
    @State private var formerKeys: PreviousTarget?
    private var settings = LaptopKeyboardSettings()
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(session: SessionModel, arrangement: ScreenArrangement, panelMove: PanelMove?) {
        self.session = session
        self.arrangement = arrangement
        self.panelMove = panelMove
    }

    nonisolated static var space: NamedCoordinateSpace { .named("toolbar") }
    nonisolated static var stage: NamedCoordinateSpace { .named("session-stage") }

    private var layout: SessionLayout { arrangement.layout }
    private var restingShape: ToolbarShape {
        ToolbarShape(of: layout.bar, edge: layout.edge, isLeftToRight: layoutDirection == .leftToRight)
    }

    var body: some View {
        let layout = layout, contents = arrangement.contents
        ZStack {
            if isPickedUp || drag != nil { landing(of: drag) }
            if let keys = layout.keys, !layout.isCollapsed, drag == nil {
                ToolbarKeys(session: session, vertical: false, length: keys.width - ToolbarPlan.padding, isMoving: isMoving, firstKey: $firstKey)
                    .padding(ToolbarPlan.padding / 2)
                    .toolbarGlass()
                    .environment(\.layoutDirection, layoutDirection)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("toolbar-keys")
                    .position(x: keys.midX, y: keys.midY)
                    .transition(.opacity)
            }
            bar
            keyboardSwitch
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
            // Nor is a tap meant for a key one on the toolbar that arrives there.
            if let keys = formerKeys?.frame {
                Color.clear.contentShape(.rect)
                    .onTapGesture {}
                    .frame(width: keys.width, height: keys.height)
                    .position(x: keys.midX, y: keys.midY)
                    .accessibilityHidden(true)
            }
            let isSent = isMoving || isPickedUp || drag != nil || session.uiState.isSidePanelDragged
            TravelGuard(layout.bar, shape: restingShape, pickedUp: isPickedUp, isSent: isSent, move: panelMove)
                .animation(.controls(), value: layout.bar)
            // Always there, and below the screen without them: a view that fades in takes no touches at first.
            let keys = layout.isCollapsed ? nil : layout.keys
            TravelGuard(keys ?? layout.bar.offsetBy(dx: 0, dy: 1000), shape: restingShape, pickedUp: isPickedUp, isSent: isSent || keys == nil, move: panelMove)
                .animation(.controls(), value: keys)
                .animation(.controls(), value: layout.bar)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier(PopoverShield(session: session))
        .onChange(of: layout.keys) { [bar = layout.bar] old, _ in
            formerKeys = old.flatMap { $0.intersects(bar) ? PreviousTarget(frame: $0.intersection(bar), bar: bar) : nil }
        }
        .task(id: formerKeys) {
            guard let formerKeys else { return }
            try? await Task.sleep(until: formerKeys.time + .seconds(Animation.controlsTime) + LastTouch.repeatTime, clock: .continuous)
            if !Task.isCancelled { self.formerKeys = nil }
        }
        .task(id: previousTarget) {
            guard let previousTarget else { return }
            try? await Task.sleep(until: previousTarget.time + LastTouch.repeatTime, clock: .continuous)
            if !Task.isCancelled { self.previousTarget = nil }
        }
        .coordinateSpace(Self.stage)
        #if DEBUG
        .onChange(of: drag?.landing?.edge) { old, new in
            // XCTest cannot query the outline while it holds the handle. Only count a change during that hold.
            guard isPickedUp, drag != nil, UserDefaults.standard.string(forKey: "MiniBookOpensDuringDrag") == "keyboard" else { return }
            lostLeftOutline = old == .left && new == nil && session.uiState.isKeyboardRequested
        }
        #endif
        // The position and drag use physical screen edges. The buttons keep the reading order.
        .environment(\.layoutDirection, .leftToRight)
        .environment(\.colorScheme, .dark)
        .leadsToMore(session, plan: layout.isCollapsed ? .collapsed : layout.plan)
        // Switching panels can move a side slot without changing the layout at the current edge.
        .onChange(of: arrangement) { old, new in
            guard old.screen.size == new.screen.size else { return cancelDrag() }
            guard isPickedUp, let point = drag?.toolbar.point else { return }
            follow(point, travel: CGSize(width: point.x - grabbed.x, height: point.y - grabbed.y))
        }
        .onChange(of: Place(screen: arrangement.screen.size, bar: layout.bar, handle: restingShape.handleFrame)) { old, new in
            // Not where the person put it, nor as the screen or the panel beside it takes another size.
            guard session.uiState.usesSystemKeyboard, old.screen == new.screen, !isMoving, drag == nil, !session.uiState.isSidePanelDragged
            else { return shift = nil }
            shift = ToolbarShift(from: old.bar, handle: old.handle, to: new.bar, after: shift, wait: LastTouch.handleTime,
                                 at: ProcessInfo.processInfo.systemUptime)
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: session.showsKeyboardSwitch)
        .onChange(of: SessionControls.Toolbar(length: layout.edge.isVertical ? layout.slot.height : layout.slot.width, isVertical: layout.edge.isVertical,
                                              plan: layout.plan, contents: contents), initial: true) { _, toolbar in session.controls.toolbar = toolbar }
        .transaction(value: layout.bar) { [bar = layout.bar] in
            $0.addAnimationCompletion { shift?.rest(at: bar, at: ProcessInfo.processInfo.systemUptime) }
        }
        .animation(session.uiState.isSidePanelDragged ? nil : motion, value: layout)
    }

    private var motion: Animation? { motion(for: Animation.controlsTime) }
    private func motion(for time: TimeInterval) -> Animation? { reduceMotion ? nil : .controls(for: time) }

    // MARK: The bar

    private var bar: some View {
        let layout = drag?.landing?.layout ?? self.layout, isLeftToRight = layoutDirection == .leftToRight, face = face(of: drag)
        let shape = drag.map { ToolbarShape(handle: $0.toolbar.point, length: arrangement.contents.pillLength, isUpright: $0.isUpright, isLeftToRight: isLeftToRight) }
            ?? restingShape
        return Moving(shape: shape) { shape in
            // By itself: once the toolbar is with the finger, its place changes without an animation, and that would end the turn.
            Turning(shape: shape) { bar($0, layout: layout, face: face) }.animation(motion, value: face.vertical)
        }
    }

    /// `shape` is what it is at this moment, for everything in it alike.
    private func bar(_ shape: ToolbarShape, layout: SessionLayout, face: Face) -> some View {
        let vertical = face.vertical, length = shape.shownLength(shortest: arrangement.contents.pillLength)
        let frame = shape.frame(isUpright: vertical, length: length), turn = shape.turn(from: vertical)
        let pivot = UnitPoint(x: (shape.handle.x - frame.minX) / frame.width, y: (shape.handle.y - frame.minY) / frame.height)
        let upright = shape.buttonTurn(from: vertical)
        // On the way out of the pill, use the bar's actual length. A separate fade can start after the bar has landed.
        let growing = !face.isPill && formerFaces.contains(where: \.isPill)
        let full = layout.edge.isVertical ? layout.bar.height : layout.bar.width
        let keepEnd = growing && length < full - 0.5
        let reveal = keepEnd ? min(1, max(0, (length - arrangement.contents.pillLength) / ToolbarPlan.button)) : 1
        return ZStack(alignment: vertical ? .bottom : .trailing) {
            ZStack {
                ForEach(formerFaces.filter { $0.id != face.id } + [face]) { item in
                    let isShown = item.id == face.id
                    let opacity = isShown ? reveal : (item.isPill && keepEnd ? 1 : 0)
                    Group {
                        if item.isPill {
                            pill(vertical: vertical, upright: upright).frame(width: frame.width, height: frame.height)
                        } else {
                            buttons(of: item, in: frame, of: shape, length: length, vertical: vertical, beneathPill: face.isPill || keepEnd)
                        }
                    }
                    .animation(growing || item.isPill ? nil : .easeOut(duration: 0.18)) { $0.opacity(opacity) }
                    .allowsHitTesting(isShown && !isPickedUp)
                    // `false` would show VoiceOver what is hidden inside, such as the handle’s mark.
                    .accessibilityHidden(true, isEnabled: !isShown)
                    .transition(growing || item.isPill ? .identity : .asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.18)), removal: .identity))
                }
            }
            .frame(width: frame.width, height: frame.height)
            .background(alignment: vertical ? .bottom : .trailing) { HandleEnd(vertical: vertical, isHeld: isPickedUp) }
            .clipShape(.capsule)
            ZStack { handle(vertical: vertical, upright: upright) }
                // By itself in the toolbar's, its element would become the toolbar's and stay as large as that.
                .accessibilityElement(children: .contain)
        }
        .frame(width: frame.width, height: frame.height)
        .toolbarGlass(isTurning: isMoving || turn != 0)
        .pasteButton(of: session, isShown: !isMoving)
        .keyboardButton(of: session, isShown: !isMoving && !face.isPill && face.plan.panels == .shown, choose: choose)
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
        // Keep the original grip. A new finger on the carried controls must not reach a button or the desktop.
        .overlay {
            if isPickedUp {
                Color.clear.contentShape(.rect).onTapGesture {}.accessibilityHidden(true).transition(.identity)
            }
        }
        // With Reduce Motion the outline alone says that the finger has it.
        .overlay { Capsule().strokeBorder(.white, lineWidth: 1.5).allowsHitTesting(false).animation(.easeOut(duration: 0.15)) { $0.opacity(isPickedUp ? 0.9 : 0) } }
        .animation(.easeOut(duration: 0.15)) { $0.scaleEffect(drag != nil && !reduceMotion ? 1.04 : 1, anchor: pivot) }
        .sensoryFeedback(.impact(weight: .medium), trigger: isPickedUp) { _, isPickedUp in settings.haptics && isPickedUp }
        .sensoryFeedback(.selection, trigger: drag.map { $0.landing?.edge }) { old, new in settings.haptics && old != nil && new?.flatMap(\.self) != nil }
        .sensoryFeedback(.impact(weight: .light), trigger: landings) { _, _ in settings.haptics }
        .sensoryFeedback(.impact(weight: .light), trigger: collapses) { _, _ in settings.haptics }
        .rotationEffect(.degrees(turn), anchor: pivot)
        .position(x: frame.midX, y: frame.midY)
        // Laid out the other way and turned back by as much, it looks the same. Only the turn is to be seen.
        .transaction(value: vertical) { $0.animation = nil }
    }

    /// All the buttons of a row or a column. They stay where they are beside the handle, and the far end passes over them.
    private func buttons(of item: Face, in frame: CGRect, of shape: ToolbarShape, length: CGFloat, vertical: Bool, beneathPill: Bool) -> some View {
        let own = shape.frame(isUpright: item.vertical, length: length), end: Alignment = item.vertical ? .bottom : .trailing
        let pivot = UnitPoint(x: (shape.isLeftToRight ? shape.handle.x - own.minX : own.maxX - shape.handle.x) / own.width,
                              y: (shape.handle.y - own.minY) / own.height)
        let angle: CGFloat = item.vertical == vertical ? 0 : vertical ? 90 : -90
        let visible = arrangement.contents.revealedButtons(length: length, beneathPill: beneathPill)
        let span = visible.upperBound - visible.lowerBound
        return sections(item.plan, vertical: item.vertical)
            .environment(\.toolbarButtonTurn, shape.buttonTurn(from: item.vertical))
            // However long it is, it is laid out from the end that has the handle.
            .frame(width: SessionLayout.thickness, height: SessionLayout.thickness, alignment: end)
            .frame(width: own.width, height: own.height, alignment: end)
            .mask(alignment: end) {
                Rectangle().frame(width: item.vertical ? own.width : span, height: item.vertical ? span : own.height)
                    .padding(item.vertical ? .bottom : .trailing, visible.lowerBound)
                    // At once, or a key would show through the button that comes in over it.
                    .transaction { $0.animation = nil }
            }
            .rotationEffect(.degrees(angle), anchor: pivot)
            // All of these count in the reading direction.
            .position(x: shape.isLeftToRight ? own.midX - frame.minX : frame.maxX - own.midX, y: own.midY - frame.minY)
    }

    private func face(of drag: Drag?) -> Face {
        guard let drag else { return Face(isPill: layout.isCollapsed, vertical: layout.edge.isVertical, plan: layout.plan) }
        return Face(isPill: true, vertical: drag.isUpright, plan: (drag.landing?.layout ?? layout).plan)
    }

    /// Before the toolbar takes another shape. The paste button is over it and could not fade with it.
    private func leaveFace() {
        isMoving = true
        let face = face(of: drag)
        formerFaces.removeAll { $0.id == face.id }
        formerFaces.append(face)
    }

    private func sections(_ plan: ToolbarPlan, vertical: Bool) -> some View {
        ToolbarStack(vertical: vertical) {
            ToolbarPanels(session: session, isFolded: plan.panels == .folded, vertical: vertical, list: $panelList, listFrame: listFrame, choose: choose)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: Self.stage) } action: { panelFrame = $0 }
            if plan.panels != .absent, plan.keys != .absent { ToolbarDivider(vertical: vertical) }
            keys(plan, vertical: vertical)
            if plan.panels != .absent || plan.keys != .absent { ToolbarDivider(vertical: vertical) }
            ToolbarActions(session: session, plan: plan) { pasteFrame = $0 } zoom: { zoomControl(vertical: vertical) }
            handlePlace(vertical: vertical)
        }
        .padding(vertical ? .vertical : .horizontal, ToolbarPlan.padding / 2)
        .fixedSize()
    }

    @ViewBuilder
    private func keys(_ plan: ToolbarPlan, vertical: Bool) -> some View {
        switch plan.keys {
        case .shown: ToolbarKeys(session: session, vertical: vertical, length: plan.keysLength, isMoving: isMoving, firstKey: $firstKey)
        case .folded: PinnedKeysButton(session: session, commands: SessionCommandCatalog.toolbarKeys(in: session.commandContext).filter { $0 != .pinnedKeys })
        case .absent: EmptyView()
        }
    }

    /// More stays beside the handle. Other kept controls ride in with the far end.
    private func pill(vertical: Bool, upright: CGFloat) -> some View {
        let keepsMore = arrangement.contents.keptButton == .more
        return ToolbarStack(vertical: vertical) {
            if keepsMore { Spacer(minLength: 0) }
            keptControl(vertical: vertical).rotationEffect(.degrees(upright))
            if !keepsMore { Spacer(minLength: 0) }
            if arrangement.contents.isTransferring { StripTransferIndicator(session: session).rotationEffect(.degrees(upright)) }
            handlePlace(vertical: vertical)
        }
        .padding(vertical ? .vertical : .horizontal, ToolbarPlan.padding / 2)
    }

    // MARK: Handle

    /// The handle is over it.
    private func handlePlace(vertical: Bool) -> some View {
        Color.clear.frame(width: vertical ? ToolbarPlan.button : ToolbarPlan.handle, height: vertical ? ToolbarPlan.handle : ToolbarPlan.button)
    }

    /// One view, whatever the toolbar becomes under the finger. ``HandleEnd`` is behind it.
    private func handle(vertical: Bool, upright: CGFloat) -> some View {
        let isCollapsed = layout.isCollapsed
        return HandleMark(vertical: vertical, isHeld: isPickedUp)
            .rotationEffect(.degrees(upright))
            .frame(width: vertical ? SessionLayout.thickness : HandleEnd.length, height: vertical ? HandleEnd.length : SessionLayout.thickness)
            .contentShape(.rect)
            .pressAndSlide(PressAndSlide(space: Self.stage, opensOnSlide: false, hidesLargeContent: true, isPressed: $isHandlePressed, onChange: handle))
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("Toolbar")
            .accessibilityValue(handleValue(isCollapsed: isCollapsed))
            .accessibilityHint(isCollapsed ? "Shows all its buttons. Touch and hold to move it." : "Makes it smaller. Touch and hold to move it.")
            .accessibilityAction { collapse() }
            .accessibilityActions {
                ForEach(DisplayEdge.allCases, id: \.self) { edge in
                    if edge != layout.edge { Button(edge.moveTitle) { move(to: ControlStripPosition(edge: edge)) } }
                }
            }
            .accessibilityIdentifier(isCollapsed ? "expand-controls" : "collapse-controls")
    }

    private func handleValue(isCollapsed: Bool) -> Text {
        #if DEBUG
        if lostLeftOutline { return Text(verbatim: "Left outline cleared during hold") }
        #endif
        return isCollapsed ? Text("Small") : Text(verbatim: "")
    }

    private func collapse() {
        previousTarget = PreviousTarget(frame: layout.bar, bar: layout.bar)
        leaveFace()
        settle { session.setControlsCollapsed(!layout.isCollapsed) }
        collapses += 1
    }

    private func handle(_ phase: PressAndSlide.Phase, at point: CGPoint) {
        let travel = CGSize(width: point.x - grabbed.x, height: point.y - grabbed.y)
        switch phase {
        case .tapped:
            if shift?.refuses(point, at: ProcessInfo.processInfo.systemUptime) == true { return }
            HandleTip().invalidate(reason: .actionPerformed)
            // The second of two quick taps can land before the toolbar has moved, and would undo the first.
            if previousTarget == nil || previousTarget?.page != nil { collapse() }
        case .opened:
            #if DEBUG
            lostLeftOutline = false
            #endif
            grabbed = point
            HandleTip().invalidate(reason: .actionPerformed)
            isPickedUp = true
        case .moved:
            // Put back meanwhile, as the screen turned, was folded or changed its size: no place on the new one was chosen.
            guard isPickedUp else { return }
            // A finger held still is never quite still.
            if drag != nil || hypot(travel.width, travel.height) > PressAndSlideRecognizer.slop { follow(point, travel: travel) }
        case .lifted:
            // Where the lit outline is, and not once more by the finger.
            guard isPickedUp, let place = drag?.landing?.position else { return putBack() }
            isPickedUp = false
            landings += 1
            move(to: place)
        case .cancelled: cancelDrag()
        }
    }

    private func cancelDrag() {
        #if DEBUG
        lostLeftOutline = false
        #endif
        putBack()
    }

    /// Without a move.
    private func putBack() {
        isPickedUp = false
        guard drag != nil else { return }
        leaveFace()
        settle { drag = nil }
    }

    private func follow(_ point: CGPoint, travel: CGSize) {
        if drag == nil {
            session.cancelToolbarKeys()
            leaveFace()
            #if DEBUG
            openForTest()
            #endif
        }
        let now = ProcessInfo.processInfo.systemUptime, began = drag?.began ?? now
        let landing = layout.landing(at: point, travel: travel, lit: drag.map { $0.landing?.edge } ?? layout.edge, arrange: arrangement.layout)
        var toolbar = drag?.toolbar ?? ToolbarDrag(at: point)
        toolbar.follow(point)
        // It catches up with the finger as it becomes small, and then stays with it. A change without an animation would end the
        // one before, which may have begun a few frames late.
        let left = began + Animation.controlsTime - now
        withAnimation(left > -0.05 ? motion(for: max(left, 0.03)) : nil) {
            drag = Drag(toolbar: toolbar, landing: landing,
                        isUpright: landing?.edge.isVertical ?? drag?.isUpright ?? layout.edge.isVertical, began: began)
        }
    }

    #if DEBUG
    /// XCTest can't do anything else while it holds a finger down.
    private func openForTest() {
        guard let page = UserDefaults.standard.string(forKey: "MiniBookOpensDuringDrag") else { return }
        Task {
            try? await Task.sleep(for: .seconds(4))
            session.setDeckPage(page == "keyboard" ? .keyboard : .trackpad)
        }
    }
    #endif

    private func settle(_ changes: () -> Void) {
        settles += 1
        let settle = settles
        withAnimation(motion) { changes() } completion: {
            guard drag == nil, settle == settles else { return }
            isMoving = false
            formerFaces = []
        }
    }

    private func move(to position: ControlStripPosition) {
        leaveFace()
        settle {
            drag = nil
            session.moveControls(to: position, columnEdge: arrangement.screen.column?.edge, pose: arrangement.screen.pose)
        }
    }

    /// The place it would go to, once the finger is near one. Nothing else, or there would be lines all over the desktop.
    private func landing(of drag: Drag?) -> some View {
        ZStack {
            if let landing = drag?.landing {
                LandingOutline(frame: landing.layout.slot).id(landing.edge).transition(.identity)
            }
            // Until the toolbar moves. It would cover this under the finger.
            Text("Drag to any side. Let go on the outline.")
                .font(.subheadline.weight(.medium))
                .multilineTextAlignment(.center)
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.black.opacity(0.6), in: .rect(cornerRadius: 14))
                .frame(maxWidth: min(420, max(0, layout.desktop.width - 32)))
                .environment(\.layoutDirection, layoutDirection)
                .position(x: layout.desktop.midX, y: layout.desktop.midY)
                .opacity(drag == nil ? 1 : 0)
                .animation(.easeOut(duration: 0.12), value: drag == nil)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .transition(.opacity.animation(.easeOut(duration: 0.15)))
    }

    // MARK: Panels

    /// False for the second of two quick taps on one button: it can land before the toolbar has moved, and would undo the first.
    private func choose(_ page: DeckPage, from frame: CGRect) {
        guard previousTarget?.page != page else { return }
        previousTarget = PreviousTarget(frame: frame, bar: layout.bar, page: page)
        if page == session.shownPage { session.setInputPanel(.hidden) } else { session.setDeckPage(page) }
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

    // MARK: Keyboard switch

    /// Beside the toolbar and over the desktop, which keeps its size and place.
    @ViewBuilder private var keyboardSwitch: some View {
        let isShown = session.showsKeyboardSwitch && drag == nil && !isPickedUp && panelList == nil && zoomSlider == nil
            && !session.controls.isMoreOpen && !session.controls.isShortcutsOpen && !session.uiState.isPasswordEntryPresented
        if isShown {
            // Beside a toolbar at the side it is at the lower end of the desktop, and so stays there as the keyboards change.
            let bar = layout.bar, anchor = layout.edge.isVertical ? CGRect(x: bar.minX, y: layout.desktop.maxY, width: bar.width, height: 0) : bar
            Placed(width: max(0, layout.desktop.width - 16), centre: { layout.centre(beside: anchor, size: $0) }) {
                KeyboardSwitch(session: session)
                    .geometryGroup()
                    .environment(\.layoutDirection, layoutDirection)
            }
            .transition(.opacity)
        }
    }

    // MARK: Tips

    /// On the stage, beside the toolbar: the bar takes no touches outside its own shape. One at a time.
    @ViewBuilder private var tips: some View {
        let isCollapsed = layout.isCollapsed, kept = arrangement.contents.keptButton
        let hasZoom = isCollapsed ? kept == .zoom : layout.plan.showsZoom
        let hasFolded = isCollapsed ? kept == .panels : layout.plan.panels == .folded
        let hasPaste = isCollapsed ? kept == .pasteMenu : layout.plan.showsPaste
        if drag == nil, panelList == nil, !session.showsKeyboardSwitch, !session.controls.isShortcutsOpen, !session.controls.isMoreOpen {
            if hasPaste, let pasteFrame, PasteSettingTip().shouldDisplay {
                tip(PasteSettingTip(), beside: pasteFrame)
            } else if hasFolded, let panelFrame, PanelHoldTip().shouldDisplay {
                tip(PanelHoldTip(), beside: panelFrame)
                // With a panel open it would be over the middle of the desktop.
            } else if !isPickedUp, !isCollapsed, session.shownPage == nil, HandleTip().shouldDisplay {
                tip(HandleTip(), beside: restingShape.handleFrame)
            } else if hasZoom, let zoomFrame {
                tip(ZoomTip(), beside: zoomFrame)
            }
        }
    }

    private func tip(_ tip: some Tip, beside frame: CGRect) -> some View {
        Placed(centre: { layout.centre(beside: frame, size: $0) }) {
            // The arrow is in the middle of its side. Near a corner the tip can't have its middle beside the control, nor
            // ever across the screen, and an arrow would point past it.
            TipView(tip, arrowEdge: layout.edge.isVertical && abs(tipMiddle - frame.midY) < 6 ? tipEdge : nil)
                .frame(width: 230)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: Self.stage).midY } action: { tipMiddle = $0 }
                // TipKit fills a tip's button with this and writes on it in white, whatever the colour. The app's own is nearly
                // white or nearly black. This one stands out from the dark tip, and the white from it.
                .tint(Color(white: 0.41))
                .environment(\.layoutDirection, layoutDirection)
        }
    }

    /// Puts its content where its size at that moment says. A size that is kept can be of another moment, such as the middle
    /// of a turn, and then a tip lies over the button it is about and takes its taps.
    private struct Placed: Layout {
        /// The most it may take of the width, for what can do with less.
        var width: CGFloat?
        let centre: (CGSize) -> CGPoint

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { proposal.replacingUnspecifiedDimensions() }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            for view in subviews {
                let proposal = ProposedViewSize(width: width, height: nil), centre = centre(view.sizeThatFits(proposal))
                view.place(at: CGPoint(x: bounds.minX + centre.x, y: bounds.minY + centre.y), anchor: .center, proposal: proposal)
            }
        }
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
                    if page != session.shownPage { session.setDeckPage(page) }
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
            .leadsToMore(session, plan: plan)
            .onChange(of: SessionControls.Toolbar(length: length, isVertical: false, plan: plan, contents: contents), initial: true) { _, toolbar in
                session.controls.toolbar = toolbar
            }
        }
        .frame(height: SessionLayout.thickness + 8)
        .environment(\.colorScheme, .dark)
        .modifier(PopoverShield(session: session))
        .measuresDeck(of: session)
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

extension Animation {
    static let controlsTime: TimeInterval = {
        #if DEBUG
        // For UI tests, which can't look at it that fast.
        if ProcessInfo.processInfo.arguments.contains("-MiniBookToolbarIsSlow") { return 30 }
        #endif
        return 0.28
    }()
    /// The toolbar's, the panels' and the desktop's, which move as one. Not a spring: what is left of an earlier one is added
    /// to it, and both end on time.
    static func controls(for time: TimeInterval = controlsTime) -> Animation { .timingCurve(0.22, 1, 0.36, 1, duration: time) }
}

/// Passes the shape on as it is at each moment of its way. Views that only know where it ends would each find their own way
/// there, and lose it with every move of a finger.
private struct Moving<Content: View>: View, Animatable {
    var shape: ToolbarShape
    @ViewBuilder var content: (ToolbarShape) -> Content

    nonisolated var animatableData: AnimatablePair<CGPoint.AnimatableData, CGFloat> {
        get { AnimatablePair(shape.handle.animatableData, shape.length) }
        set {
            shape.handle.animatableData = newValue.first
            shape.length = newValue.second
        }
    }

    var body: some View { content(shape) }
}

/// The same for the angle alone.
private struct Turning<Content: View>: View, Animatable {
    var shape: ToolbarShape
    @ViewBuilder var content: (ToolbarShape) -> Content

    nonisolated var animatableData: CGFloat {
        get { shape.angle }
        set { shape.angle = newValue }
    }

    var body: some View { content(shape) }
}

/// Six dots to take the toolbar by. Held, the ways it can go.
struct HandleMark: View {
    let vertical: Bool
    var isHeld = false

    var body: some View {
        ZStack {
            Path { path in
                for along in [-7.5, 0, 7.5] {
                    for across in [-3.75, 3.75] {
                        let centre = vertical ? CGPoint(x: 12 + along, y: 12 + across) : CGPoint(x: 12 + across, y: 12 + along)
                        path.addEllipse(in: CGRect(x: centre.x - 2.25, y: centre.y - 2.25, width: 4.5, height: 4.5))
                    }
                }
            }
            .fill(.white)
            .frame(width: 24, height: 24)
            .opacity(isHeld ? 0 : 1)
            Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.black)
                .opacity(isHeld ? 1 : 0)
        }
        .animation(.easeOut(duration: 0.12), value: isHeld)
        // The end is round, and the middle of what is seen of it is a little further in.
        .offset(x: vertical ? 0 : -1, y: vertical ? -1 : 0)
    }
}

/// The end of the toolbar that is the handle's stands out from the rest.
struct HandleEnd: View {
    static let length = ToolbarShape.handleLength
    let vertical: Bool
    var isHeld = false
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Rectangle()
            .fill(.white.opacity(isHeld ? 1 : contrast == .increased ? 0.32 : 0.17))
            .frame(width: vertical ? SessionLayout.thickness : Self.length, height: vertical ? Self.length : SessionLayout.thickness)
            .animation(.easeOut(duration: 0.12), value: isHeld)
    }
}

/// Where the toolbar lands.
private struct LandingOutline: View {
    let frame: CGRect

    var body: some View {
        Capsule()
            .strokeBorder(Self.line, lineWidth: 2)
            .background(Self.line.opacity(0.4), in: .capsule)
            .frame(width: frame.width, height: frame.height)
            .position(x: frame.midX, y: frame.midY)
            .animation(nil, value: frame)
    }

    private static let line = Color(red: 0.61, green: 0.78, blue: 0.94)
}

/// Said once: neither can be seen of the handle.
struct HandleTip: Tip {
    var title: Text { Text("Tap to shrink. Hold to move.") }
    var options: [any TipOption] { MaxDisplayCount(1) }
}

/// Where the toolbar and its handle are.
private struct Place: Equatable {
    var screen: CGSize
    var bar: CGRect
    var handle: CGRect
}

/// Where a control was before it changed what is under the finger.
private struct PreviousTarget: Equatable {
    var frame: CGRect
    /// The toolbar's place then: one that stays where it is takes the next touch as it comes.
    var bar: CGRect
    var page: DeckPage?
    var time = ContinuousClock.now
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
                guard new.subtracting(old).contains(where: { !SessionModel.isToolbarKey($0) }) else { return }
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

extension QualityPreset {
    var menuTitle: String {
        switch self {
        case .adaptive: String(localized: "Adaptive Quality")
        case .dataSaver: String(localized: "Data Saver")
        case .full: String(localized: "Full Quality")
        }
    }
}

struct QualityPicker: View {
    let session: SessionModel

    static func title(of preset: QualityPreset) -> String {
        preset.menuTitle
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

    @Environment(\.toolbarKey) private var key

    var body: some View {
        let fill = Color.white.opacity(isStrong ? 0.95 : 0.3)
        Group {
            if let key { ToolbarKeyShape(key: key, fill: fill) } else { Circle().fill(fill).padding(2) }
        }
        .allowsHitTesting(false)
    }

    static func symbol(isStrong: Bool) -> Color { isStrong ? .black.opacity(0.85) : .white }
}

extension View {
    /// `isTurning`: the system draws glass that is turned as a disc many times its size. It is a plain material for as long.
    func toolbarGlass(isTurning: Bool = false) -> some View { modifier(ToolbarGlass(isTurning: isTurning)) }

    /// Preserve the hit area of controls that move the strip when tapped.
    func controlStripTarget() -> some View {
        modifier(ControlStripTarget())
    }
}

private extension EnvironmentValues {
    @Entry var toolbarButtonTurn: CGFloat = 0
}

private struct ControlStripTarget: ViewModifier {
    @Environment(\.toolbarKey) private var key
    @Environment(\.toolbarButtonTurn) private var turn

    func body(content: Content) -> some View {
        let size = key?.target ?? CGSize(width: ToolbarPlan.button, height: ToolbarPlan.button)
        content.rotationEffect(.degrees(turn))
            .frame(width: size.width, height: size.height).contentShape(.rect)
    }
}

/// The system's own glass, or an opaque surface for those who asked for less transparency.
private struct ToolbarGlass: ViewModifier {
    let isTurning: Bool
    @Environment(\.accessibilityReduceTransparency) private var isOpaque
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        // Behind the buttons and not around them: the system can take a moment to draw glass of a new shape, and what is in
        // it would be gone for as long.
        content.background {
            if isOpaque {
                Capsule().fill(Color(white: 0.13))
            } else {
                if !isTurning {
                    // Just enough of it for white symbols over a white window.
                    Color.clear.glassEffect(.regular.tint(.black.opacity(contrast == .increased ? 0.45 : 0.12)), in: .capsule)
                        .transition(.identity)
                }
                // Over the glass until that is there.
                Capsule().fill(.regularMaterial)
                    .animation(isTurning ? nil : .easeIn(duration: 0.15).delay(0.1)) { $0.opacity(isTurning ? 1 : 0) }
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
