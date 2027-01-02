// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import RemoteDesktopInteraction
import SwiftUI
import MiniBookKit

/// How the device is folded, as far as layout is concerned.
///
/// This file and `SessionArrangement.swift` are the only places that use iPhone Duo API; everything
/// in them is behind `#available(iOS 27.1, *)`. The pose comes from the system's *division* reserved
/// region — where it says content should split — never from the hinge angle.
struct FoldContext: Hashable {
    enum Pose: Hashable {
        /// No active fold: closed, opened flat, or a device that does not fold.
        case flat
        /// An active fold running across the screen (laptop pose): the input deck gets the lower pane.
        case docked
        /// An active fold running down the screen (book pose, partly open): the desktop on one side of it and the
        /// trackpad on the other, until the person hides the trackpad.
        case book
    }

    var pose: Pose = .flat
    /// The fold's frame in the arrangement's coordinate space, when there is one.
    var division: CGRect?
    /// What the camera and the clock cover, in the coordinates of the whole screen. `nil` where the system
    /// does not say.
    var occlusions: [CGRect]?
    /// The least of it since the screen last changed. See ``CoveredArea``.
    var leastOcclusions: [CGRect]?
    /// The system has yet to say what is covered, a moment after the first layout.
    var isAwaitingOcclusions = false
    /// True when a test argument, not the system, produced this context.
    var isSimulated = false

    /// Reads the fold from the system for a view's geometry.
    @MainActor
    static func resolve(_ proxy: GeometryProxy) -> FoldContext {
        if #available(iOS 27.1, *) {
            guard let fold = proxy.reservedRegions(kind: .division).first(where: \.isActive) else { return FoldContext() }
            return FoldContext(pose: fold.frame.width >= fold.frame.height ? .docked : .book, division: fold.frame)
        }
        return FoldContext()
    }

    /// Reads what is covered. The view has to reach under it: the system only tells about its own frame.
    @MainActor
    static func occlusions(in proxy: GeometryProxy) -> [CGRect]? {
        guard #available(iOS 27.1, *) else { return nil }
        return proxy.reservedRegions(kind: .occlusion).filter(\.isActive).map(\.frame)
    }

    /// The column beside the camera and clock on the outer display, at either side of the screen.
    /// `nil` on every other screen, whose margins are the same at both sides. `insets` without the open panel's.
    func column(of size: CGSize, insets: ViewInsets, isFullScreen: Bool) -> SessionLayout.Column? {
        guard let occlusions, pose != .docked else { return nil }
        let isRight = insets.right > insets.left, width = isRight ? insets.right : insets.left
        guard width >= SessionLayout.thickness + 4, width - min(insets.left, insets.right) > SessionLayout.thickness / 2 else { return nil }
        let column = CGRect(x: isRight ? size.width - width : 0, y: 0, width: width, height: size.height)
        guard let free = DeckLayout.freeSpan(height: size.height, occluded: occlusions.filter { $0.intersects(column) }.map { Double($0.minY)..<Double($0.maxY) })
        else { return nil }
        // The desktop does not move for what comes and goes.
        let inColumn = (leastOcclusions ?? []).filter { $0.intersects(column) }
        let covered = inColumn.map { isRight ? size.width - $0.minX : $0.maxX }.max() ?? 0
        // A camera is round and clear of the column's sides. What goes on to them is for the clock and the signal.
        let camera = inColumn.first { abs($0.width - $0.height) < 2 && column.insetBy(dx: 1, dy: 1).contains($0) }
        var side = SessionLayout.Column(edge: isRight ? .right : .left, width: width, free: free.lowerBound..<free.upperBound,
                                        covered: isFullScreen ? min(covered, width) : nil,
                                        centre: camera.map { isRight ? size.width - $0.midX : $0.midX })
        let usual = DeckLayout.freeSpan(height: size.height, occluded: inColumn.map { Double($0.minY)..<Double($0.maxY) })
        side.cameraEnd = usual.map { CGFloat($0.lowerBound) }
        return side
    }

    /// The context a `-MiniBookFoldOverride` argument stands for, in a container of the given size.
    static func simulated(_ override: FoldOverride, in size: CGSize) -> FoldContext {
        let thickness = 12.0
        switch override {
        case .docked:
            return FoldContext(pose: .docked, division: CGRect(x: 0, y: (size.height - thickness) / 2, width: size.width, height: thickness), isSimulated: true)
        case .book:
            return FoldContext(pose: .book, division: CGRect(x: (size.width - thickness) / 2, y: 0, width: thickness, height: size.height), isSimulated: true)
        case .open:
            return FoldContext(isSimulated: true)
        }
    }
}

/// Where everything goes on this screen. The stage and the deck each work it out, from the same facts.
@MainActor
struct ScreenArrangement: Equatable {
    let screen: SessionLayout.Screen
    let contents: ToolbarContents
    let layout: SessionLayout
    /// The panel goes up by this much more than its place in ``layout``.
    let spareHeight: CGFloat
    private let position: ControlStripPosition?
    private let panel: SessionLayout.Panel?
    private let hasAppRow: Bool
    private let panelWidth: CGFloat?
    private let isCollapsed: Bool
    private let lastRow: SessionLayout.TopRow?
    private let lastYielded: SessionLayout.Yielded?

    /// `size` is the whole screen, or the app's window. `safe`: what is unsafe of it, with the title bar.
    init(of session: SessionModel, size: CGSize, safe: ViewInsets, fold: FoldContext, isLeftToRight: Bool) {
        let ui = session.uiState
        let isFullScreen = ui.showsFullScreen && !ui.isWindowed
        let window = ViewSize(width: size.width, height: size.height), picture = ui.viewport.contentSize
        let inner = Self.largeScreen(size) == .duo || (fold.pose != .flat && !fold.isSimulated)
        let column = inner ? nil : fold.column(of: size, insets: safe, isFullScreen: isFullScreen)
        // The fold is told in the coordinates of the safe area.
        let division = fold.pose == .book ? fold.division?.offsetBy(dx: safe.left, dy: 0) : nil
        let hasOwnKeyboard = ui.hasOwnKeyboard
        var screen = SessionLayout.Screen(
            size: size, safe: safe, isFullScreen: isFullScreen, isWindowed: ui.isWindowed, fold: division.map { $0.minX..<$0.maxX }, column: column,
            keyboard: hasOwnKeyboard ? DeckLayout.keyboardReach(in: window, bottomInset: safe.bottom, choice: ui.keyboardChoice)
                : ui.keyboardReaches.reach(in: window, bottomInset: safe.bottom),
            risen: ui.keyboardHeight(in: window).map { CGFloat($0) },
            aspect: picture.height > 0 ? CGFloat(picture.width) / CGFloat(picture.height) : 1.6, isLeftToRight: isLeftToRight,
            grip: UIDevice.current.userInterfaceIdiom == .pad ? SessionLayout.grip : 0, hasOwnKeyboard: hasOwnKeyboard,
            keyboardHasRow: session.showsWorkspaceStrip
        )
        if inner { screen.useInnerDisplay(occlusions: fold.occlusions) }
        screen.hasTallPanels = screen.column != nil || Self.largeScreen(size) == .duo
        panel = ui.isMoreOpen ? .more : ui.isPasswordEntryPresented ? nil : ui.isKeyboardRequested || ui.deckSurface == .keyboard ? .keyboard
            : !ui.hasOverlayDeck ? nil : session.trackpadPage.isAboveTrackpad ? .page : .trackpad
        hasAppRow = session.hasAppRow
        if screen.pose == .shutUpright {
            if panel == .trackpad {
                screen.padContent = !hasAppRow ? .trackpad : session.showsWorkspaceStrip ? .workspaces : .apps
            } else if panel == .page, session.trackpadPage == .apps, hasAppRow, session.macDesk.map != nil {
                screen.padContent = .spaces
            } else if panel == .page, session.trackpadPage == .apps, !hasAppRow, session.bottomPanel.inlineNotice {
                screen.padContent = .appNotice
            }
        }
        if panel == .trackpad || panel == .page { screen.bottomPanel = session.bottomPanel }
        self.screen = screen
        contents = session.toolbarContents()
        let place = ui.toolbarPlaces[screen.pose] ?? ToolbarPlace()
        position = place.position(on: screen)
        panelWidth = ui.sidePanelWidth.map { CGFloat($0) }
        isCollapsed = ui.areControlsCollapsed
        lastRow = ui.topRow
        lastYielded = ui.yieldedToKeyboard
        layout = SessionLayout(
            screen, panel: panel, position: position, collapsed: isCollapsed, contents: contents, hasAppRow: hasAppRow, panelWidth: panelWidth,
            last: lastRow, lastYielded: lastYielded
        )
        spareHeight = layout.spareHeight(under: ui.viewport, on: screen)
    }

    /// Whether this has room for MiniBook's own keyboard.
    static func largeScreen(_ size: CGSize) -> LargeScreen? { LargeScreen(size: size, isPad: UIDevice.current.userInterfaceIdiom == .pad) }

    /// Only the saved toolbar position counts. A drag previews other positions until the finger lifts.
    func displayPanes(for session: SessionModel, titleTop: CGFloat?, hasColumnTitle: Bool) -> (size: CGSize, alternatives: [CGSize]) {
        var usual = screen
        if let titleTop { usual.safe.top = titleTop }
        // A Duo can briefly show the navigation bar while changing screens. The session has its own title there.
        if hasColumnTitle { usual.safe.top = SessionScreen.columnTitleHeight }
        usual.isFullScreen = false
        usual.column?.covered = nil
        return session.displayPanes(on: usual, position: position, contents: contents)
    }

    /// With the toolbar somewhere else.
    func layout(at position: ControlStripPosition) -> SessionLayout {
        SessionLayout(screen, panel: panel, position: position, collapsed: isCollapsed, contents: contents, hasAppRow: hasAppRow, panelWidth: panelWidth, last: lastRow,
                      lastYielded: lastYielded)
    }
}

extension SessionModel {
    /// What the toolbar has to show of this session.
    func toolbarContents(isLaptopRow: Bool = false) -> ToolbarContents {
        ToolbarContents(
            panelCount: offersInput ? panelPages.count : 0, keyCount: SessionCommandCatalog.toolbarKeys(in: commandContext).count,
            hasTouchMode: offersInput, hasPaste: hasPasteMenu, keptButton: keptButton,
            // More shows it itself.
            isTransferring: marksMoreWithTransfers && keptButton != .more, isLaptopRow: isLaptopRow,
            keepsPanels: uiState.largeScreen != nil
        )
    }
}

extension EnvironmentValues {
    @Entry var foldContext = FoldContext()
}

/// Tells its content which side the system stands its bars up along, when it does: on the outer
/// display of a closed iPhone Duo the title bar becomes a column on the trailing side. `nil`
/// everywhere bars are horizontal, and on systems without the notion.
struct VerticalBarEdgeReader<Content: View>: View {
    @ViewBuilder var content: (HorizontalEdge?) -> Content

    var body: some View {
        if #available(iOS 27.1, *) {
            Reader(content: content)
        } else {
            content(nil)
        }
    }

    @available(iOS 27.1, *)
    private struct Reader<Inner: View>: View {
        @Environment(\.toolbarVerticalEdge) private var edge
        @ViewBuilder var content: (HorizontalEdge?) -> Inner

        var body: some View { content(edge) }
    }
}
