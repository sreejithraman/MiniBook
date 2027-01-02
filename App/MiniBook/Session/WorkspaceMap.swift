// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import RemoteDesktopInteraction
import SwiftUI

/// An Omarchy desktop's workspaces as cards with their windows on them, above the deck's trackpad.
/// A tap goes to a workspace or a window, a hold lists a workspace's windows, and a window dragged to
/// another card moves there. Until the windows can be seen the cards are only their numbers.
struct WorkspaceMap: View {
    let session: SessionModel
    /// The same whatever the map shows, so that the buttons and the trackpad below stay put.
    let cardsHeight: CGFloat
    var inDeck = false
    private var settings = LaptopKeyboardSettings()
    @State private var presses = 0
    @State private var drag: WindowDrag?
    @Namespace private var places
    @State private var images = AppIconImages()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize

    private static let spacing = CGFloat(WorkspaceMapLayout.rowSpacing)
    private static let space = "workspace-map"

    var body: some View {
        VStack(spacing: Self.spacing) {
            Group {
                // Nothing moves under a window on its way: the answers that come meanwhile are shown
                // once it is let go of.
                if let state = drag?.state ?? session.desk.state {
                    map(state)
                } else {
                    numbers
                }
            }
            .frame(height: cardsHeight)
            actions
        }
        // The cards cannot grow with the text.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .environment(\.windowListTextSize, textSize)
        .sensoryFeedback(.impact(weight: .light), trigger: presses) { _, _ in settings.haptics }
        .sensoryFeedback(.selection, trigger: drag?.target) { _, target in settings.haptics && target != nil }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("workspace-map")
        .onAppear { session.desk.beginWatching() }
        .onDisappear { session.desk.endWatching() }
    }

    // MARK: Cards

    private func map(_ state: HyprlandState) -> some View {
        GeometryReader { proxy in
            // As on the desktop's own bar. A window's menu can still send it to one that is not in use.
            let layout = WorkspaceMapLayout(
                workspaces: state.shownWorkspaces, current: state.currentWorkspace,
                empty: Set(state.shownWorkspaces.filter { state.windows[$0]?.isEmpty != false }), in: ViewSize(width: proxy.size.width, height: proxy.size.height),
                inDeck: inDeck
            )
            ZStack(alignment: .topLeading) {
                ForEach(layout.cards) { card in
                    WorkspaceCard(
                        workspace: card.workspace, state: state, size: card.frame.size, isTarget: drag?.target == card.workspace,
                        haptics: settings.haptics, draggedWindow: drag?.window.id, places: places, icon: icon(of:),
                        goToWorkspace: { act { session.goToWorkspace(card.workspace) } },
                        focus: { window in act { session.focusWindow(window) } },
                        move: { window, workspace in act { session.moveWindow(window.id, toWorkspace: workspace, on: state) } },
                        bring: { window in act { session.bringWindow(window.id) } },
                        unhide: { window in act { session.unhideWindow(window.id) } },
                        closeOffScreen: { windows in act { session.closeOffScreenWindows(windows) } },
                        dragging: { window in dragging(window, from: card.workspace, on: state, in: layout) }
                    )
                    .frame(width: card.frame.width, height: card.frame.height)
                    .offset(x: card.frame.x, y: card.frame.y)
                    // Its tile comes from another card, over those between.
                    .zIndex(card.workspace == state.currentWorkspace ? 1 : 0)
                }
                if let drag {
                    WindowTile(window: drag.window, image: icon(of: drag.window), isFocused: drag.window.id == state.focusedWindow)
                        .frame(width: 112, height: 40)
                        .background(Color(uiColor: .systemGray4), in: .rect(cornerRadius: KeyTone.cornerRadius))
                        .shadow(color: .black.opacity(0.5), radius: 10, y: 4)
                        // Above the finger, or it would hide the small card of an empty workspace.
                        .position(x: drag.location.x, y: drag.location.y - 38)
                        .zIndex(2)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .coordinateSpace(.named(Self.space))
            .animation(reduceMotion ? nil : .controls(), value: state)
        }
        // In the order of the desktop's own bar.
        .environment(\.layoutDirection, .leftToRight)
    }

    private func icon(of window: HyprlandState.Window) -> UIImage? {
        window.appID.flatMap { images.image(for: $0, data: session.desk.icons[$0]) }
    }

    private func dragging(_ window: HyprlandState.Window, from source: Int, on state: HyprlandState, in layout: WorkspaceMapLayout) -> WindowDragging {
        func target(at point: CGPoint) -> Int? {
            let workspace = layout.dropTarget(at: ViewPoint(x: point.x, y: point.y))
            return workspace == source ? nil : workspace
        }
        // Another finger on another tile changes nothing.
        return WindowDragging(space: .named(Self.space)) { location in
            guard drag == nil || drag?.window.id == window.id else { return }
            drag = location.map { WindowDrag(window: window, state: state, location: $0, target: target(at: $0)) }
        } onDrop: { location in
            guard drag?.window.id == window.id, let workspace = target(at: location) else { return }
            act { session.moveWindow(window.id, toWorkspace: workspace, on: state) }
        }
    }

    // MARK: Without SSH

    private var numbers: some View {
        VStack(spacing: Self.spacing) {
            HStack(spacing: Self.spacing) {
                ForEach(1...5, id: \.self) { number in
                    Button { act { session.goToWorkspace(number) } } label: {
                        Text(verbatim: "\(number)").font(.system(.title3, design: .rounded).weight(.semibold))
                    }
                    .accessibilityLabel("Workspace \(number)")
                    .accessibilityIdentifier("workspace-\(number)")
                }
            }
            .buttonStyle(KeyCapButtonStyle())
            if session.offersWindows {
                HStack(spacing: 12) {
                    Text("See each workspace’s windows here, and drag them between workspaces. Uses SSH.")
                        .font(.footnote)
                        .foregroundStyle(Color.supportingText)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if session.isOpeningWindows {
                        ProgressView().frame(width: 44, height: 44)
                    } else {
                        Button("Show Windows") { session.setShowsWindows(true) }
                            .buttonStyle(.compactAction)
                            .disabled(session.showsWindows)
                            .accessibilityIdentifier("map-show-windows")
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .deckPanel()
            }
        }
    }

    // MARK: Actions

    /// How much room the buttons have. The same for all: a name on only some of them looks broken.
    private enum ActionFace: CaseIterable {
        case beside, below, iconOnly
    }

    private var actions: some View {
        let commands = SessionCommandCatalog.workspaceMapActions(in: session.commandContext)
        // On an iPhone the names go under the icons, and beside the picture there is only room for the icons.
        return ViewThatFits(in: .horizontal) {
            ForEach(ActionFace.allCases, id: \.self) { face in
                EqualWidths(spacing: Self.spacing) {
                    ForEach(commands, id: \.self) { action($0, as: face) }
                }
            }
        }
        .buttonStyle(KeyCapButtonStyle())
        .frame(height: WorkspaceMapLayout.actionsHeight)
    }

    /// A short name, for six beside each other, and a symbol as the desktop's own pages have.
    private func face(of command: SessionCommand) -> (title: LocalizedStringKey, icon: Image) {
        switch command {
        case .omarchy(.menu): ("Menu", Image(.omarchy))
        case .omarchy(.apps): ("Apps", Image(systemName: "square.grid.2x2"))
        case .omarchy(.fullScreen): ("Full", Image(systemName: command.systemImage ?? ""))
        case .omarchy(.float): ("Float", Image(systemName: "macwindow.on.rectangle"))
        case .shortcut(OmarchyShortcut.layout): ("Layout", Image(systemName: layout?.symbolName ?? command.systemImage ?? ""))
        case .omarchy(.close): ("Close", Image(systemName: command.systemImage ?? ""))
        default: (LocalizedStringKey(command.title), Image(systemName: command.systemImage ?? ""))
        }
    }

    /// Of the workspace on screen, whose layout the button changes.
    private var layout: HyprlandState.Layout? { session.desk.state.flatMap { state in state.currentWorkspace.flatMap { state.layouts[$0] } } }

    private func action(_ command: SessionCommand, as size: ActionFace) -> some View {
        let (title, icon) = face(of: command)
        return Button { act { session.run(command) } } label: {
            Group {
                switch size {
                case .beside:
                    HStack(spacing: 6) {
                        icon
                        Text(title).font(.footnote.weight(.medium)).lineLimit(1).fixedSize()
                    }
                case .below:
                    VStack(spacing: 2) {
                        icon.frame(height: 17)
                        Text(title).font(.caption2.weight(.medium)).lineLimit(1).fixedSize()
                    }
                case .iconOnly: icon
                }
            }
            .font(.system(size: 15, weight: .medium))
            .padding(.horizontal, 4)
        }
        .accessibilityLabel(command.title)
        .accessibilityValue(command == .shortcut(OmarchyShortcut.layout) ? layout.map { Text($0.name) } ?? Text(verbatim: "") : Text(verbatim: ""))
        .accessibilityShowsLargeContentViewer { Label { Text(command.title) } icon: { icon } }
        .accessibilityIdentifier(command.mapIdentifier ?? "")
    }

    private func act(_ body: () -> Void) {
        body()
        presses += 1
    }
}

/// A row of views as wide as each other, whose ideal width leaves room for the widest.
private struct EqualWidths: Layout {
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ideal = subviews.map { $0.sizeThatFits(.unspecified) }
        let gaps = spacing * CGFloat(max(subviews.count - 1, 0))
        return CGSize(
            width: proposal.width ?? (ideal.map(\.width).max() ?? 0) * CGFloat(subviews.count) + gaps,
            height: proposal.height ?? ideal.map(\.height).max() ?? 0
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        // Beside the desktop the gaps give way before a button is narrower than a finger.
        let gaps = CGFloat(subviews.count - 1), spacing = gaps == 0 ? 0 : min(spacing, max(2, (bounds.width - 44 * CGFloat(subviews.count)) / gaps))
        let width = (bounds.width - spacing * CGFloat(subviews.count - 1)) / CGFloat(subviews.count)
        for (index, view) in subviews.enumerated() {
            view.place(at: CGPoint(x: bounds.minX + CGFloat(index) * (width + spacing), y: bounds.minY), proposal: ProposedViewSize(width: width, height: bounds.height))
        }
    }
}

extension View {
    /// The flat surface of a card or a panel above the deck's trackpad, in the tone of the keys.
    func deckPanel(_ fill: Color = KeyTone.flatFill) -> some View {
        background(fill, in: .rect(cornerRadius: KeyTone.surfaceRadius)).flatOutline(cornerRadius: KeyTone.surfaceRadius)
    }
}

extension HyprlandState.Layout {
    /// As the desktop's own bar marks it.
    var symbolName: String {
        switch self {
        case .tiling: "square"
        case .floating: "triangle"
        case .scrolling: "circle"
        }
    }

    var name: LocalizedStringResource {
        switch self {
        case .tiling: "Tiling"
        case .floating: "Floating"
        case .scrolling: "Scrolling"
        }
    }
}

/// A thin lit edge, around what has a picture that a tile would hide or that a dragged window is over.
struct MapCardMark: View {
    var width: CGFloat = 1.5
    @Environment(\.sessionAccent) private var accent

    var body: some View {
        RoundedRectangle(cornerRadius: KeyTone.surfaceRadius).strokeBorder(accent.mark, lineWidth: width)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// A window on its way to another workspace.
private struct WindowDrag {
    var window: HyprlandState.Window
    /// The desktop as it was when the window was picked up.
    var state: HyprlandState
    var location: CGPoint
    /// The workspace it would go to if let go of now.
    var target: Int?
}

/// A window's way to another workspace. No other gesture can take the finger from it.
private struct WindowDragging: UIGestureRecognizerRepresentable {
    let space: NamedCoordinateSpace
    /// Where the finger is, and `nil` once it is gone.
    let onChange: (CGPoint?) -> Void
    let onDrop: (CGPoint) -> Void

    final class Recognizer: UIPanGestureRecognizer {
        var onReset: () -> Void = {}

        override func canBePrevented(by recognizer: UIGestureRecognizer) -> Bool { false }

        // Also when the tile goes from under the finger.
        override func reset() {
            super.reset()
            onReset()
        }
    }

    func makeUIGestureRecognizer(context: Context) -> Recognizer {
        let recognizer = Recognizer()
        recognizer.maximumNumberOfTouches = 1
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: Recognizer, context: Context) {
        recognizer.onReset = { onChange(nil) }
    }

    func handleUIGestureRecognizerAction(_ recognizer: Recognizer, context: Context) {
        let location = context.converter.location(in: space)
        switch recognizer.state {
        case .began, .changed: onChange(location)
        case .ended: onDrop(location)
        default: break
        }
    }
}

private struct WorkspaceCard: View {
    let workspace: Int
    let state: HyprlandState
    let size: ViewSize
    let isTarget: Bool
    let haptics: Bool
    let draggedWindow: HyprlandState.Window.ID?
    /// Where the tile of the workspace on screen comes from.
    let places: Namespace.ID
    let icon: (HyprlandState.Window) -> UIImage?
    let goToWorkspace: () -> Void
    let focus: (HyprlandState.Window) -> Void
    let move: (HyprlandState.Window, Int) -> Void
    let bring: (HyprlandState.Window) -> Void
    let unhide: (HyprlandState.Window) -> Void
    let closeOffScreen: ([HyprlandState.Window]) -> Void
    let dragging: (HyprlandState.Window) -> WindowDragging

    private var isCurrent: Bool { workspace == state.currentWorkspace }
    /// An empty one that is only as large as a finger needs it.
    private var isSmall: Bool { !isCurrent && min(size.width, size.height) <= WorkspaceMapLayout.emptySide && state.windows[workspace]?.isEmpty != false }

    @Environment(\.sessionAccent) private var accent
    @State private var isListOpen = false
    @State private var slide = WindowListSlide()

    /// The windows that are on no card can be brought to the current one.
    private var showsAway: Bool { isCurrent && !(state.offScreen.isEmpty && state.hidden.isEmpty) }

    var body: some View {
        let all = state.windows[workspace] ?? []
        let awayPlace = showsAway ? WorkspaceMapLayout.awayPlace(in: size, windows: all.count) : nil
        let reserve = switch awayPlace {
        case nil, .bottom: 0.0
        case .header: WorkspaceMapLayout.awayWidth
        case .tightHeader: size.width
        }
        let tileArea = ViewSize(width: size.width, height: size.height - (awayPlace == .bottom ? WorkspaceMapLayout.headerHeight : 0))
        let layout = WorkspaceMapLayout.hasRoomForLayout(in: size.width, windows: all.count, headerReserve: reserve) ? state.layouts[workspace] : nil
        let startWidth = WorkspaceMapLayout.numberWidth + (layout == nil ? 0 : WorkspaceMapLayout.layoutWidth)
        let tiles = WorkspaceTiles(for: all, focused: state.focusedWindow, in: tileArea, headerReserve: reserve, numberWidth: startWidth)
        let numberWidth = startWidth + (tiles.more.map { $0.y == 0 ? $0.width : 0 } ?? 0)
        ZStack(alignment: .topLeading) {
            // The whole card goes to its workspace, wherever there is no window.
            Button { if !isListOpen, !slide.isHolding { goToWorkspace() } } label: {
                HStack(spacing: 5) {
                    Text(verbatim: "\(workspace)").font(.system(.callout, design: .rounded).weight(.semibold))
                    if let layout { Image(systemName: layout.symbolName).font(.system(size: 9, weight: .semibold)).opacity(0.7) }
                }
                .foregroundStyle(isCurrent ? accent.glyph : .primary)
                .fixedSize()
                .padding(.horizontal, isSmall ? 0 : size.width < 44 || awayPlace == .tightHeader ? 6 : 10)
                .frame(height: WorkspaceMapLayout.headerHeight)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isSmall ? .center : .topLeading)
                .contentShape(.rect)
            }
            .buttonStyle(StripButtonStyle())
            .accessibilityLabel("Workspace \(workspace)")
            .accessibilityValue([Text("^[\(all.count) window](inflect: true)"), state.layouts[workspace].map { Text($0.name) }].compactMap(\.self)
                .reduce(Text(verbatim: "")) { $0 == Text(verbatim: "") ? $1 : Text("\($0), \($1)") })
            .accessibilityAddTraits(isCurrent ? .isSelected : [])
            .accessibilityAction(named: "Show Windows") { if !all.isEmpty { isListOpen = true } }
            .accessibilityIdentifier("workspace-\(workspace)")
            switch awayPlace {
            case .bottom:
                away
                    .frame(width: size.width, height: WorkspaceMapLayout.headerHeight)
                    .offset(y: tileArea.height)
            case .header, .tightHeader:
                let start = awayPlace == .header ? numberWidth : WorkspaceMapLayout.tightNumberWidth
                away
                    .frame(width: max(0, size.width - start), height: WorkspaceMapLayout.headerHeight, alignment: .trailing)
                    .offset(x: start)
            case nil:
                EmptyView()
            }
            ForEach(Array(tiles.tiles.enumerated()), id: \.element.id) { index, item in
                tile(item)
                    .frame(width: item.target.width, height: item.target.height)
                    .offset(x: item.target.x, y: item.target.y)
                    .zIndex(Double(item.level + 1))
                    // Read in their order on the desktop, whichever is on top.
                    .accessibilitySortPriority(-Double(index + 1))
            }
            ForEach(WorkspaceTiles.Edge.allCases.filter(tiles.continues.contains), id: \.self) { edge in
                ContinuesMark(edge: edge)
                    .frame(width: tileArea.width, height: tileArea.height - WorkspaceMapLayout.headerHeight, alignment: edge.alignment)
                    .offset(y: WorkspaceMapLayout.headerHeight)
                    .zIndex(Double(tiles.tiles.count + 1))
            }
            if let more = tiles.more {
                overflow(tiles.rest, isAlone: tiles.tiles.isEmpty)
                    .accessibilitySortPriority(-Double(tiles.tiles.count + 1))
                    .frame(width: more.width, height: more.height)
                    .offset(x: more.x, y: more.y)
            }
        }
        // What goes on past the card ends at its edge.
        .clipShape(.rect(cornerRadius: KeyTone.surfaceRadius))
        .background {
            ZStack {
                if isCurrent {
                    RoundedRectangle(cornerRadius: KeyTone.surfaceRadius).fill(accent.tile)
                        .matchedGeometryEffect(id: "current", in: places)
                }
                if isTarget { RoundedRectangle(cornerRadius: KeyTone.surfaceRadius).fill(accent.solid.opacity(isSmall ? 0.6 : 0.25)) }
            }
        }
        .deckPanel(Color(uiColor: .tertiarySystemBackground))
        .overlay { if isTarget { MapCardMark(width: isSmall ? 3 : 1.5) } }
        // Held anywhere, also on a tile, which hides all but the start of a title.
        .gesture(Holding(slide: slide) {
            guard !all.isEmpty, draggedWindow == nil else { return false }
            isListOpen = true
            return true
        } onChoose: { id in
            isListOpen = false
            if let window = all.first(where: { $0.id == id }) { focus(window) }
        })
        .gesture(SecondaryClick { if !all.isEmpty { isListOpen = true } })
        .sensoryFeedback(.selection, trigger: slide.highlighted) { _, row in haptics && row != nil }
        .sensoryFeedback(.impact(weight: .medium), trigger: isListOpen) { _, isOpen in haptics && isOpen }
        .windowList(isPresented: $isListOpen) { rows(for: all, slide: slide) }
        .onChange(of: all.isEmpty) { _, isEmpty in if isEmpty { isListOpen = false } }
        .accessibilityElement(children: .contain)
    }

    private func tile(_ tile: WorkspaceTiles.Tile) -> some View {
        let window = tile.window
        let isFocused = window.id == state.focusedWindow
        let dragging = dragging(window)
        let detail = window.label == window.title ? window.app ?? "" : window.title
        // The finger that opened the list lifts on the tile too.
        return Button {
            guard !isListOpen, !slide.isHolding else { return }
            if tile.canBeTapped { focus(window) } else { goToWorkspace() }
        } label: {
            WindowTile(window: window, image: icon(window), isFocused: isFocused, isOnTile: isCurrent, isFloating: tile.isFloating, tabs: tile.tabs, cut: tile.cut, size: CGSize(width: tile.frame.width, height: tile.frame.height))
                .frame(width: tile.frame.width, height: tile.frame.height)
                .offset(x: tile.frame.x - tile.target.x, y: tile.frame.y - tile.target.y)
                .frame(width: tile.target.width, height: tile.target.height, alignment: .topLeading)
                .contentShape(.rect)
        }
            .buttonStyle(StripButtonStyle())
            .opacity(window.id == draggedWindow ? 0.35 : 1)
            .gesture(WindowDragging(space: dragging.space) { location in
                // Held first, the finger is on its way to a row of the list.
                if location == nil || !slide.isHolding && tile.canBeTapped { dragging.onChange(location) }
            } onDrop: { if !slide.isHolding { dragging.onDrop($0) } })
            // The tile has room for only one of them, and may show no more than the icon.
            .accessibilityLabel(Text(verbatim: window.label))
            .accessibilityValue(tile.tabs > 1 ? Text("\(detail), ^[\(tile.tabs) window](inflect: true) in tabs") : Text(verbatim: detail))
            .accessibilityHint(tile.canBeTapped ? "Drag to move it to another workspace" : "Use actions to move it to another workspace")
            // No finger has to find it.
            .accessibilityAction { focus(window) }
            .accessibilityAddTraits(isFocused ? .isSelected : [])
            .accessibilityShowsLargeContentViewer { Text(verbatim: window.title) }
            .accessibilityActions {
                moves(of: window)
            }
            .accessibilityIdentifier("window-\(window.id)")
    }

    private func moves(of window: HyprlandState.Window) -> some View {
        ForEach(state.allWorkspaces.filter { $0 != workspace }, id: \.self) { other in
            Button("Move to Workspace \(other)") { move(window, other) }
        }
    }

    /// The windows put away and those no monitor shows, beside the number of the workspace they can be
    /// brought to.
    private var away: some View {
        let hidden = state.hidden.values.map(\.count).reduce(0, +)
        let count = hidden + state.offScreen.count
        let name: LocalizedStringKey = hidden > 0 ? "\(count) hidden" : "\(count) off screen"
        let symbol = Image(systemName: hidden > 0 ? "eye.slash" : "questionmark.square.dashed")
        return WindowListButton(isHeld: { slide.isHolding || isListOpen }) {
            ForEach(HyprlandState.HiddenPlace.allCases, id: \.self) { place in
                if let windows = state.hidden[place] {
                    WindowListTitle(title: place == .minimized ? "Minimized" : "Scratchpad")
                    ForEach(windows) { window in
                        WindowListRow(window: window, image: icon(window), hint: "Brings it to this workspace") { unhide(window) } accessory: {}
                    }
                }
            }
            if !state.offScreen.isEmpty { offScreen }
        } label: {
            ViewThatFits(in: .horizontal) {
                Text(name)
                Label { Text(verbatim: "\(count)") } icon: { symbol }
                symbol
            }
            .font(.footnote.weight(.medium).monospacedDigit())
            .lineLimit(1)
            .labelIconToTitleSpacing(2)
            .padding(.leading, 2)
            .padding(.trailing, size.width < WorkspaceMapLayout.numberWidth + WorkspaceMapLayout.awayWidth ? 4 : 7)
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
        }
        .accessibilityLabel(name)
        .accessibilityHint(hidden > 0 ? "Choose a window to bring it to this workspace" : "")
        .accessibilityIdentifier(hidden > 0 ? "hidden-windows" : "off-screen-windows")
    }

    @ViewBuilder private var offScreen: some View {
        let messages = state.offScreen.filter(\.isMessage)
        WindowListTitle(title: "No screen shows these windows")
        ForEach(state.offScreen) { window in
            WindowListRow(window: window, image: icon(window), hint: "Brings it to this workspace") { bring(window) } accessory: {
                WindowListMenu(title: "More for \(window.title)", systemImage: "ellipsis") { dismiss in
                    Button("Bring Here", systemImage: "arrow.down.right.and.arrow.up.left") {
                        dismiss()
                        bring(window)
                    }
                    Button("Close", systemImage: "xmark", role: .destructive) {
                        dismiss()
                        closeOffScreen([window])
                    }
                }
            }
        }
        // Only Hyprland's own: any other window may have work in it that was not saved.
        if messages.count > 1 {
            WindowListButtonRow(title: "Close All Messages", systemImage: "xmark", role: .destructive) { closeOffScreen(messages) }
                .accessibilityIdentifier("close-all-messages")
        }
    }

    /// The windows of this workspace, in a list.
    private func rows(for windows: [HyprlandState.Window], slide: WindowListSlide? = nil) -> some View {
        ForEach(windows) { window in
            WindowListRow(window: window, image: icon(window), isFocused: window.id == state.focusedWindow, slide: slide) { focus(window) } accessory: {
                // Every workspace it can go to. The map has no card for an empty one after the first five to drag it to.
                WindowListMenu(title: "Move \(window.title) to Workspace", systemImage: "arrow.right.square") { dismiss in
                    Section("Move to Workspace") {
                        ForEach(state.allWorkspaces.filter { $0 != workspace }, id: \.self) { other in
                            Button("Workspace \(other)") {
                                dismiss()
                                move(window, other)
                            }
                        }
                    }
                }
                .accessibilityIdentifier("move-window-\(window.id)")
            }
        }
    }

    /// - Parameter isAlone: There is no tile on the card, and the button has their place.
    private func overflow(_ windows: [HyprlandState.Window], isAlone: Bool) -> some View {
        let hasFocus = windows.contains { $0.id == state.focusedWindow }
        return WindowListButton(isHeld: { slide.isHolding || isListOpen }) {
            rows(for: windows)
        } label: {
            ViewThatFits(in: .horizontal) {
                if isAlone {
                    Text("^[\(windows.count) window](inflect: true)").padding(.horizontal, 6)
                    Text(verbatim: "\(windows.count)")
                } else {
                    Text(verbatim: "+\(windows.count)")
                }
            }
                .lineLimit(1)
                .font(.footnote.weight(.medium).monospacedDigit())
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // Only where there is no room for a single tile.
                .foregroundStyle(hasFocus ? accent.glyph : .primary)
                .background(hasFocus ? accent.highlight : .clear, in: .rect(cornerRadius: KeyTone.cornerRadius))
                .contentShape(.rect)
        }
        .accessibilityLabel(isAlone ? Text("^[\(windows.count) window](inflect: true)") : Text("^[\(windows.count) more window](inflect: true) on Workspace \(workspace)"))
        .accessibilityIdentifier("more-windows-\(workspace)")
    }
}

private extension WorkspaceTiles.Edge {
    var alignment: Alignment {
        switch self {
        case .left: .leading
        case .right: .trailing
        case .top: .top
        case .bottom: .bottom
        }
    }
}

/// At the edge of a card whose layout has more windows there.
private struct ContinuesMark: View {
    let edge: WorkspaceTiles.Edge

    private var symbol: String {
        switch edge {
        case .left: "chevron.compact.left"
        case .right: "chevron.compact.right"
        case .top: "chevron.compact.up"
        case .bottom: "chevron.compact.down"
        }
    }

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct WindowTile: View {
    let window: HyprlandState.Window
    let image: UIImage?
    let isFocused: Bool
    /// On the lit tile of the workspace on screen, where the others step back from the one with the focus.
    var isOnTile = false
    /// Over others, which are not to show through.
    var isFloating = false
    var tabs = 1
    var cut: Set<WorkspaceTiles.Edge> = []
    var size = CGSize.zero
    @Environment(\.sessionAccent) private var accent
    @ScaledMetric(relativeTo: .caption2) private var digitWidth = 7.5
    @ScaledMetric(relativeTo: .caption2) private var digitHeight = 14

    /// The number of tabs is shown whole or not at all. VoiceOver says it either way.
    private var showsTabs: Bool {
        tabs > 1 && size.width >= CGFloat(String(tabs).count) * digitWidth + 14 && size.height >= digitHeight + 6
    }

    var body: some View {
        // By the size of the tile and never by the name, so that the tiles of a card look alike.
        ViewThatFits {
            if image != nil {
                nameBesideIcon(width: 110)
                VStack(spacing: 2) {
                    WindowIcon(window: window, image: image, side: 20)
                    Text(verbatim: window.label)
                }
                .frame(minWidth: 48, idealWidth: 48, maxWidth: .infinity)
                .padding(.horizontal, 4)
                nameBesideIcon(width: 62)
                WindowIcon(window: window, image: image, side: 22)
                WindowIcon(window: window, image: image, side: 14)
            }
            Text(verbatim: window.label)
                .frame(minWidth: 32, idealWidth: 32, maxWidth: .infinity)
                .padding(.horizontal, 6)
            // Nothing of a name is left on a tile this narrow but its dots.
            Text(verbatim: String((window.app ?? window.label).prefix(1)).uppercased())
            Color.clear
        }
            .font(.footnote.weight(.medium))
            .lineLimit(1)
            .truncationMode(.tail)
            // Clear of the number of tabs, and of the sign that the layout goes on.
            .padding(.leading, cut.contains(.left) ? 9 : 0)
            .padding(.trailing, showsTabs ? 17 : cut.contains(.right) ? 9 : 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(!isFocused ? .primary : isOnTile ? accent.glyph : accent.mark)
            .overlay(alignment: .topTrailing) {
                if showsTabs {
                    Text(verbatim: "\(tabs)")
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .padding(.horizontal, 4)
                        .background(Color(uiColor: .systemGray3), in: .capsule)
                        .foregroundStyle(.primary)
                        .padding(3)
                }
            }
            .background(fill, in: shape)
            .background(isFloating ? Color(uiColor: .systemGray5) : .clear, in: shape)
            .overlay { if isFloating { shape.stroke(.primary.opacity(0.25), lineWidth: 1) } }
            .clipShape(shape)
            .flatOutline(!isFloating && cut.isEmpty)
            .contentShape(.rect)
    }

    /// Square where the window goes on past the card.
    private var shape: UnevenRoundedRectangle {
        let radius = KeyTone.cornerRadius
        func corner(_ edges: WorkspaceTiles.Edge...) -> CGFloat { cut.isDisjoint(with: edges) ? radius : 0 }
        return UnevenRoundedRectangle(topLeadingRadius: corner(.left, .top), bottomLeadingRadius: corner(.left, .bottom),
                                      bottomTrailingRadius: corner(.right, .bottom), topTrailingRadius: corner(.right, .top))
    }

    /// Away from the lit tile the one with the focus brings its own ground along.
    private var fill: Color {
        guard isFocused else { return .primary.opacity(isOnTile ? 0.05 : 0.1) }
        return isOnTile ? accent.highlight : accent.body
    }

    private func nameBesideIcon(width: CGFloat) -> some View {
        HStack(spacing: 5) {
            WindowIcon(window: window, image: image, side: 18)
            Text(verbatim: window.label)
        }
        .frame(minWidth: width, idealWidth: width, maxWidth: .infinity)
        .padding(.horizontal, 6)
    }
}
