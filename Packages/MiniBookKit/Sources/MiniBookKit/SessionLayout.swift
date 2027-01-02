// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

public import Foundation
public import RemoteDesktopInteraction

/// Where a session's toolbar, its open panel and the desktop go on one screen, in points from its upper left corner.
///
/// Everything is worked out here at once, from one set of facts. The toolbar stands on the panel, so it can neither
/// float above it nor end up behind it, and the three panels share an edge, so changing between them moves nothing.
public struct SessionLayout: Sendable, Hashable {
    /// The strip an iPhone Duo keeps beside its camera, clock and signal.
    public struct Column: Sendable, Hashable {
        public var edge: DisplayEdge
        public var width: CGFloat
        /// What the camera, the clock and the signal leave of it.
        public var free: Range<CGFloat>
        /// In full screen the desktop has the column while nothing else is there, except for this much of it.
        public var covered: CGFloat?
        /// Where the column starts when the clock is away.
        public var cameraEnd: CGFloat?
        /// Of a camera in it, from the side of the screen.
        public var centre: CGFloat?

        public init(edge: DisplayEdge, width: CGFloat, free: Range<CGFloat>, covered: CGFloat? = nil, centre: CGFloat? = nil) {
            self.edge = edge
            self.width = width
            self.free = free
            self.covered = covered
            self.centre = centre
        }

        /// The middle of a toolbar in it, from the side of the screen: under the camera, and clear of the desktop.
        var middle: CGFloat {
            let margin = min(width, SessionLayout.thickness + 8) / 2
            return min(max(centre ?? width / 2, margin), width - margin)
        }

        /// The camera, the clock and the signal are all above or below this.
        func isFree(from top: CGFloat, to bottom: CGFloat) -> Bool { free.lowerBound <= top && bottom <= free.upperBound }
    }

    /// Whether the row of apps has the place of Escape and the function keys of MiniBook's own keyboard, and starts with Escape,
    /// or stands above them. The same whichever panel is open.
    public struct TopRow: Sendable, Hashable {
        public let replacesKeys: Bool
        /// What was asked about: the screen but for the desktop's shape, and the toolbar's place on it.
        let screen: Screen
        let place: ControlStripPosition

        init(replacesKeys: Bool, screen: Screen, place: ControlStripPosition) {
            self.replacesKeys = replacesKeys
            self.screen = Self.general(screen)
            self.place = place
        }

        func isOf(_ screen: Screen, place: ControlStripPosition) -> Bool { self.screen == Self.general(screen) && self.place == place }

        private static func general(_ screen: Screen) -> Screen {
            var screen = screen
            screen.aspect = 1.6
            return screen
        }
    }

    /// What gives way to iOS's keyboard on a screen or window that is too low for all of it.
    public struct Yielded: Sendable, Hashable {
        /// The toolbar's place is at a side, and it is at the bottom for now.
        public let toolbar: Bool
        /// The row of apps isn't there in any case, only where it costs the desktop nothing.
        public let row: Bool
        /// The way the device was held: it says nothing about another.
        let pose: ToolbarPose
    }

    public enum Panel: Sendable, Hashable, CaseIterable { case page, keyboard, trackpad, more }

    public struct Screen: Sendable, Hashable {
        public var size: CGSize
        /// With the title bar while it shows.
        public var safe: ViewInsets
        /// Nothing of the system's is at the bottom, so the desktop goes on to the edge.
        public var isFullScreen: Bool
        /// The system's window controls are in an upper corner.
        public var isWindowed: Bool
        /// Of a Duo held like a book, across the screen.
        public var fold: Range<CGFloat>?
        public var column: Column?
        /// The clock and signal can occupy a corner of the inner display. The rest of that edge is usable.
        fileprivate var status: CGRect?
        fileprivate var sizingDisplay = false

        public mutating func useInnerDisplay(occlusions: [CGRect]?) {
            guard !isWindowed else { return }
            column = nil
            guard let occlusions else { return }
            let bounds = occlusions.filter { $0.intersects(CGRect(origin: .zero, size: size)) && $0.maxY > safe.top }
                .reduce(CGRect.null) { $0.union($1) }
            // Keep the system margin if the obstruction extends down the side.
            guard bounds.isNull || (bounds.maxY < size.height / 2 && (bounds.maxX < size.width / 2 || bounds.minX > size.width / 2)) else { return }
            status = bounds.isNull ? nil : bounds
            if abs(safe.left - safe.right) > SessionLayout.thickness / 2 {
                let margin = min(safe.left, safe.right)
                safe.left = margin
                safe.right = margin
            }
        }
        /// How far up from the bottom of the screen its keyboard goes, on screen or not. The other panels go as far.
        public var keyboard: CGFloat
        /// It is MiniBook's own, which is a panel like the others: beside a toolbar at a side, never under it.
        public var hasOwnKeyboard: Bool
        /// The row of workspaces always has the place of its function keys, and costs nothing. A Mac's apps only do where there
        /// is no room for both, see ``TopRow``.
        public var keyboardHasRow: Bool
        /// What the keyboard covers now, once the system has said so. None of it with a hardware keyboard.
        public var risen: CGFloat?
        /// The desktop's width over its height.
        public var aspect: CGFloat
        public var isLeftToRight: Bool
        /// A panel below the desktop may have what that leaves empty above it, unless the toolbar is between the two. As on a Duo.
        public var hasTallPanels = false
        /// What shares the panel with the trackpad on the outer display.
        public enum PadContent: Sendable, Hashable { case trackpad, apps, workspaces, spaces, appNotice }
        public var padContent: PadContent?
        /// Reserve the same room on both pages, including before the first list of apps arrives.
        public struct BottomPanel: Sendable, Hashable {
            var content: PadContent
            var height: Double?
            public internal(set) var inlineNotice = true
        }
        public var bottomPanel: BottomPanel?
        /// The squares in the lower corners with which an iPad's window is resized, also the one that shows nothing. The system
        /// takes a finger there first.
        public var grip: CGFloat

        public init(size: CGSize, safe: ViewInsets = .zero, isFullScreen: Bool = false, isWindowed: Bool = false, fold: Range<CGFloat>? = nil,
                    column: Column? = nil, keyboard: CGFloat = 0, risen: CGFloat? = nil, aspect: CGFloat = 1.6, isLeftToRight: Bool = true, grip: CGFloat = 0,
                    hasOwnKeyboard: Bool = false, keyboardHasRow: Bool = false) {
            self.size = size
            self.safe = safe
            self.isFullScreen = isFullScreen
            self.isWindowed = isWindowed
            self.fold = fold
            // An open Duo has none while it is upright.
            self.column = min(size.width, size.height) >= 600 && size.height > size.width ? nil : column
            self.hasOwnKeyboard = hasOwnKeyboard
            self.keyboardHasRow = hasOwnKeyboard && keyboardHasRow
            self.keyboard = max(0, keyboard)
            self.risen = hasOwnKeyboard ? nil : risen.map { max(0, $0) }
            self.aspect = aspect.isFinite && aspect > 0 ? aspect : 1.6
            self.isLeftToRight = isLeftToRight
            self.grip = grip
        }

        /// In laptop pose the upper pane has no toolbar or panel of its own.
        public var dockedInsets: ViewInsets {
            let room = clear(CGRect(x: safe.left, y: safe.top, width: size.width - safe.left - safe.right, height: size.height - safe.top))
            return ViewInsets(top: room.minY, left: room.minX, bottom: safe.bottom, right: size.width - room.maxX)
        }

        /// Whichever side of the clock fits more of this desktop.
        fileprivate func clear(_ room: CGRect) -> CGRect {
            guard let status, room.intersects(status) else { return room }
            let beside = status.midX < size.width / 2 ? room.divided(atDistance: status.maxX - room.minX, from: .minXEdge).remainder
                : room.divided(atDistance: room.maxX - status.minX, from: .maxXEdge).remainder
            let below = room.divided(atDistance: status.maxY - room.minY, from: .minYEdge).remainder
            return min(below.width, below.height * aspect) > min(beside.width, beside.height * aspect) ? below : beside
        }

        /// Panels are beside the desktop, not below it.
        public var isWide: Bool { fold != nil || size.width > size.height && size.width >= 600 && size.height >= 220 }

        public var isUpright: Bool { size.height >= size.width }
        /// Which of the toolbar's remembered places is for this screen.
        public var pose: ToolbarPose { ToolbarPose(isShut: column != nil && min(size.width, size.height) < 600, isUpright: isUpright) }

        /// The home indicator is thinner than what the system keeps free for it.
        var panelMargin: CGFloat { safe.bottom > 20 ? safe.bottom - 12 : max(safe.bottom, 8) }
        /// A finger that comes down any lower is the system's: it would leave the app instead of moving the toolbar.
        var barMargin: CGFloat { max(safe.bottom, 8) }
    }

    /// What nothing to press may be in, of a panel that goes on to the bottom of the screen: beside the camera where the panel is as
    /// high up or as low down, and above the home indicator. In the reading order, as the panel is laid out.
    public struct PanelMargins: Sendable, Hashable {
        public let leading, trailing, bottom: CGFloat
        public static let zero = PanelMargins(leading: 0, trailing: 0, bottom: 0)
        /// With the usual room around a panel's contents, what the round corner of a shut Duo's screen takes of them.
        static let corner: CGFloat = 1

        private init(leading: CGFloat, trailing: CGFloat, bottom: CGFloat) {
            (self.leading, self.trailing, self.bottom) = (leading, trailing, bottom)
        }

        public init(of frame: CGRect, on screen: Screen) {
            let bottom = DeckLayout.bottomMargin(screen.safe.bottom)
            let column = screen.column.flatMap { $0.isFree(from: frame.minY, to: frame.maxY - bottom) ? $0.edge : nil }
            let left = max(0, (column == .left ? Self.corner : screen.safe.left) - frame.minX)
            let right = max(0, frame.maxX - (screen.size.width - (column == .right ? Self.corner : screen.safe.right)))
            self.init(leading: screen.isLeftToRight ? left : right, trailing: screen.isLeftToRight ? right : left, bottom: bottom)
        }
    }

    public let edge: DisplayEdge
    public let plan: ToolbarPlan
    /// The whole toolbar, also while it is folded into its pill.
    public let slot: CGRect
    /// The pill or the whole toolbar.
    public let bar: CGRect
    public let isCollapsed: Bool
    public let isInColumn: Bool
    /// The keys in a row of their own above the keyboard, where the toolbar beside the desktop has no room for them.
    public let keys: CGRect?
    /// It is beside the desktop, not below it.
    public let isPanelBeside: Bool
    /// Of the open panel. The keyboard's has the row of apps above the keys, if any.
    public let panel: CGRect?
    /// Decide which rows fit before sharing space between the desktop and the trackpad.
    public let basePanelHeight: CGFloat?
    /// The row of apps is at the top of the panel.
    public let showsAppRow: Bool
    /// `nil` without MiniBook's own keyboard, or with no row or panel.
    public let topRow: TopRow?
    /// `nil`: nothing does. The toolbar's own place stays as it is.
    public let yieldsToKeyboard: Yielded?
    /// What is left for the desktop.
    public let desktop: CGRect
    /// How wide the panel beside the desktop can be dragged. `nil` for one that is below it, or half of a book, or where there
    /// is only room for the least.
    public let panelWidths: ClosedRange<CGFloat>?
    public let panelHeights: ClosedRange<CGFloat>?
    public static let heightHandleInset: CGFloat = 16
    public static let heightHandleTarget: CGFloat = 32
    public let isPanelTall: Bool
    private var pictureBottomWithoutClock: CGFloat?

    /// The toolbar across its length, and with the room between it and what is beside it.
    public static let thickness: CGFloat = 52
    static let gap: CGFloat = 8
    /// As iPadOS 27 has it.
    public static let grip: CGFloat = 48
    static let depth = thickness + gap
    /// The row of apps with the room around it.
    public static let appRow: CGFloat = 50
    /// At both ends of that row of keys, as of a toolbar at the bottom.
    static let keysMargin: CGFloat = 12
    /// Beside a keyboard the keys go to a row of their own once fewer than this many fit.
    private static let fewestKeys: CGFloat = 3
    /// How much wider for its height the desktop has to be than what just fits before the function keys come back: at the border
    /// a small change of its shape would bring and take them each time. One Mac's display modes differ by less.
    static let returnMargin: CGFloat = 0.005
    /// How much more than it needs there has to be before what gave way to the keyboard comes back: one that changes its height
    /// by a little would move it each time.
    static let returnRoom: CGFloat = 12
    /// What the row of apps above iOS's keyboard leaves the desktop at least. A low window on an iPad has less.
    static let leastDesktop: CGFloat = 120
    /// How much of its width a desktop may lose for a Mac to have its apps and MiniBook's function keys too, as one of a MacBook
    /// with a notch does on an upright open Duo.
    static let bothRowsCost: CGFloat = 0.04

    /// `position`: where the person put the toolbar. `nil`: where it costs the desktop least.
    /// `hasAppRow`: the computer tells which apps or workspaces it has. `last`: the ``topRow`` of the layout before this one, and
    /// `lastYielded` its ``yieldsToKeyboard``.
    public init(_ screen: Screen, panel: Panel?, position: ControlStripPosition? = nil, collapsed: Bool = false, contents: ToolbarContents,
                hasAppRow: Bool = false, panelWidth: CGFloat? = nil, last: TopRow? = nil, lastYielded: Yielded? = nil) {
        let place = position ?? Self.automaticPosition(on: screen, contents: contents)
        let hasRow = hasAppRow && panel != nil
        var asked = screen
        if let last, last.replacesKeys, last.isOf(screen, place: place) { asked.aspect *= 1 - Self.returnMargin }
        let yielded = lastYielded.flatMap { $0.pose == screen.pose ? $0 : nil }
        // Above iOS's keyboard it is always there upright, and every panel is higher by it, so that changing between them moves nothing.
        let isForIOS = hasRow && screen.isUpright && !screen.hasOwnKeyboard
        let givesUpRow = isForIOS && Self.leftAboveApps(on: screen, place: place, contents: contents) < Self.leastDesktop + (yielded?.row == true ? Self.returnRoom : 0)
        let isRaised = hasRow && !screen.keyboardHasRow
            && (isForIOS && !givesUpRow || Self.hasRoomForApps(on: asked, place: place, contents: contents))
        self.init(screen, panel: panel, place: place, collapsed: collapsed, contents: contents, hasAppRow: hasAppRow, raisesPanels: isRaised,
                  topRow: hasRow && screen.hasOwnKeyboard ? TopRow(replacesKeys: !isRaised, screen: screen, place: place) : nil, panelWidth: panelWidth,
                  toolbarYielded: yielded?.toolbar == true, rowYields: givesUpRow)
    }

    /// The expanded toolbar at its saved edge and at each other edge where it fits.
    public static func displayPanes(on screen: Screen, position: ControlStripPosition?, contents: ToolbarContents,
                                    trackpad: Bool = false, hasAppRow: Bool = false, panelWidth: CGFloat? = nil)
        -> (size: CGSize, alternatives: [CGSize]) {
        var screen = screen
        // A changing clock or desktop aspect must not feed back into the next display request.
        screen.status = nil
        screen.risen = nil
        screen.aspect = 1.6
        screen.sizingDisplay = true
        func layout(_ position: ControlStripPosition?) -> SessionLayout {
            SessionLayout(screen, panel: trackpad ? .trackpad : nil, position: position, contents: contents,
                          hasAppRow: hasAppRow && !screen.hasOwnKeyboard, panelWidth: panelWidth)
        }
        let chosen = layout(position)
        var alternatives: [CGSize] = []
        for edge in DisplayEdge.allCases where edge != chosen.edge {
            let other = layout(.init(edge: edge))
            let size = other.desktop.size
            if other.edge == edge, size != chosen.desktop.size, !alternatives.contains(size) {
                alternatives.append(size)
            }
        }
        return (chosen.desktop.size, alternatives)
    }

    /// At the bottom of an upright screen. Otherwise at the edge that costs the desktop least, and at the bottom when that is close. Not by this computer's own
    /// shape, or the toolbar would change sides with the display.
    public static func automaticPosition(on screen: Screen, contents: ToolbarContents) -> ControlStripPosition {
        // Nothing else can use the column.
        if let column = screen.column { return ControlStripPosition(edge: column.edge) }
        if screen.isUpright { return ControlStripPosition(edge: .bottom) }
        var usual = screen
        usual.status = nil
        usual.aspect = 1.6
        usual.risen = nil
        let side = ControlStripPosition(edge: screen.isLeftToRight ? .right : .left, fraction: 0)
        let bottom = ControlStripPosition(edge: .bottom)
        func width(_ place: ControlStripPosition) -> CGFloat {
            SessionLayout(usual, panel: nil, place: place, collapsed: false, contents: contents, hasAppRow: false, raisesPanels: false, panelWidth: nil)
                .fittedWidth(aspect: usual.aspect)
        }
        let (beside, below) = (width(side), width(bottom))
        return beside > below * 1.05 ? side : bottom
    }

    /// With MiniBook's keyboard the computer's row is there in any case, and upright with iOS's, but for a low window. Otherwise iOS's
    /// keyboard has it above it only where the desktop keeps its size. Above MiniBook's function keys the desktop may be a little smaller.
    private static func hasRoomForApps(on screen: Screen, place: ControlStripPosition, contents: ToolbarContents) -> Bool {
        var usual = screen
        usual.risen = nil
        func width(raised: Bool) -> CGFloat {
            SessionLayout(usual, panel: .keyboard, place: place, collapsed: false, contents: contents, hasAppRow: true, raisesPanels: raised, panelWidth: nil)
                .fittedWidth(aspect: screen.aspect)
        }
        let (raised, usually) = (width(raised: true), width(raised: false))
        return raised >= (screen.hasOwnKeyboard ? usually * (1 - bothRowsCost) : usually - 1)
    }

    /// How high the desktop is with the row above a keyboard as high as the last one.
    private static func leftAboveApps(on screen: Screen, place: ControlStripPosition, contents: ToolbarContents) -> CGFloat {
        var usual = screen
        usual.risen = nil
        return SessionLayout(usual, panel: .keyboard, place: place, collapsed: false, contents: contents, hasAppRow: true, raisesPanels: true, panelWidth: nil)
            .desktop.height
    }

    private func fittedWidth(aspect: CGFloat) -> CGFloat { min(desktop.width, desktop.height * aspect) }

    private init(_ screen: Screen, panel kind: Panel?, place: ControlStripPosition, collapsed: Bool, contents: ToolbarContents, hasAppRow: Bool,
                 raisesPanels: Bool, topRow: TopRow? = nil, panelWidth: CGFloat?, toolbarYielded: Bool = false, rowYields: Bool = false) {
        self.topRow = topRow
        let (width, height, safe) = (screen.size.width, screen.size.height, screen.safe)
        let isWide = screen.isWide
        // What is free of the system and of what has been placed so far, and what the desktop has of it.
        var free = (left: safe.left, right: width - safe.right, top: safe.top + (screen.isWindowed ? 44 : 0), bottom: height - screen.panelMargin)
        var picture = (left: safe.left, right: width - safe.right, top: safe.top, bottom: height - (screen.isFullScreen ? 0 : safe.bottom))

        // iOS's keyboard is as wide as the screen, whatever is beside the desktop.
        let keyboard = min(kind == .keyboard ? screen.risen ?? screen.keyboard : screen.keyboard, height)
        var reach = keyboard + (raisesPanels && keyboard > 0 ? Self.appRow : 0)
        var panelTop = height - reach
        var panelFrame: CGRect?
        var isAcross = false
        if kind == .keyboard, !screen.hasOwnKeyboard, reach > 0 {
            panelFrame = CGRect(x: 0, y: panelTop, width: width, height: reach)
            isAcross = true
        }

        // Without room for even the shortest one at a side, such as beside the keyboard of a small phone, it is at the bottom.
        var edge = place.edge
        var column = screen.column.flatMap { $0.edge == edge ? $0 : nil }
        let barEnd = height - screen.barMargin
        let bottom = isAcross ? min(panelTop - Self.gap, barEnd) : barEnd
        func sideSpan(to bottom: CGFloat) -> Range<CGFloat> {
            var start = column.map { max($0.free.lowerBound + Self.gap, screen.isFullScreen ? 12 : 0) }
                ?? max(free.top, Self.gap) + (isWide ? 0 : Self.gap)
            if let status = screen.status, (status.midX < width / 2) == (edge == .left) {
                start = max(start, status.maxY + Self.gap)
            }
            let end = min(bottom, height - screen.grip)
            return start..<max(start, min(end, column.map { $0.free.upperBound } ?? end))
        }
        let least = ToolbarPlan.leastLength(for: contents, withoutKeys: isAcross) + (isAcross && toolbarYielded ? Self.returnRoom : 0)
        if edge.isVertical, sideSpan(to: bottom).length < least {
            edge = .bottom
            column = nil
        }
        let toolbarYields = isAcross && edge != place.edge
        yieldsToKeyboard = toolbarYields || rowYields ? Yielded(toolbar: toolbarYields, row: rowYields, pose: screen.pose) : nil
        let isInColumn = column != nil
        if let empty = screen.column, let covered = empty.covered, !isInColumn {
            // Nothing else is there: the desktop, or the panel beside it, goes on to what the camera covers.
            if empty.edge == .right {
                free.right = width - covered
                picture.right = free.right
            } else {
                free.left = covered
                picture.left = covered
            }
        }
        if isAcross {
            free.bottom = bottom
            picture.bottom = min(picture.bottom, bottom)
        }

        // A toolbar at a side comes first: the panel and the keys are beside it.
        var plan = ToolbarPlan()
        var slot = CGRect.zero
        var keysFrame: CGRect?
        if edge.isVertical {
            // The keyboard only takes from its lower end, and in the column the camera only from its upper one: what is at
            // the other end stays where it is.
            let whole = sideSpan(to: barEnd), share = isInColumn ? 1 : place.fraction
            var span = sideSpan(to: bottom)
            if isAcross {
                let start = whole.lowerBound + max(0, whole.length - ToolbarPlan.fitting(whole.length, contents: contents).length(of: contents)) * share
                if span.upperBound - start >= ToolbarPlan.leastLength(for: contents, withoutKeys: true) { span = start..<span.upperBound }
            }
            plan = .fitting(span.length, contents: contents)
            let isSplit = isAcross && contents.keyCount > 0 && plan.visibleKeys < min(Self.fewestKeys, CGFloat(contents.keyCount))
            // Upright the keys go across the whole screen, below a toolbar that can end above them with all it has beside them.
            var isAboveKeys = false
            if isSplit, screen.isUpright {
                let room = sideSpan(to: bottom - Self.depth), least = ToolbarPlan.withoutKeys(span.length, contents: contents).length(of: contents)
                if room.length >= least {
                    span = min(span.lowerBound, room.upperBound - least)..<room.upperBound
                    isAboveKeys = true
                }
            }
            if isSplit { plan = .withoutKeys(span.length, contents: contents) }
            let length = min(span.length, plan.length(of: contents))
            let start = isAcross ? span.lowerBound : min(whole.lowerBound + max(0, whole.length - length) * share, span.upperBound - length)
            let x = if let column {
                (column.edge == .right ? width - column.middle : column.middle) - Self.thickness / 2
            } else {
                edge == .right ? free.right - Self.depth : free.left + Self.gap
            }
            slot = CGRect(x: x, y: max(span.lowerBound, start), width: Self.thickness, height: length)
            if !isInColumn {
                if edge == .right { free.right = slot.minX - Self.gap } else { free.left = slot.maxX + Self.gap }
                if !collapsed {
                    if edge == .right { picture.right = free.right } else { picture.left = free.left }
                }
            }
            if isSplit, !collapsed {
                let longest = CGFloat(contents.keyCount) * ToolbarPlan.button + ToolbarPlan.padding
                let y = free.bottom - Self.thickness
                if screen.isUpright {
                    let margin = Self.keysMargin
                    let start = isAboveKeys || edge == .right ? margin : free.left, end = isAboveKeys || edge == .left ? width - margin : free.right
                    let length = min(max(0, end - start), longest)
                    keysFrame = CGRect(x: start + (end - start - length) / 2, y: y, width: length, height: Self.thickness)
                } else {
                    let room = Self.offHinge(free.left..<max(free.left, free.right), of: screen)
                    // In the middle of the keyboard, unless a fold leaves it only one side.
                    let middle = screen.fold == nil ? width / 2 : room.lowerBound + room.length / 2
                    let most = 2 * (min(middle - room.lowerBound, room.upperBound - middle) - 10)
                    let length = min(max(0, most), longest)
                    keysFrame = CGRect(x: middle - length / 2, y: y, width: length, height: Self.thickness)
                }
                free.bottom -= Self.depth
                picture.bottom = min(picture.bottom, free.bottom)
            }
        }

        let isBeside = kind != nil && kind != .keyboard && isWide
        let isBelow = kind != nil && (kind == .keyboard ? screen.hasOwnKeyboard : !isWide)
        if isBelow, kind == .trackpad || kind == .page, let panel = screen.bottomPanel,
           let heights = Self.heights(for: panel, on: screen, edge: edge, usual: reach) {
            panelHeights = heights.range
            reach = min(max(panel.height.map { CGFloat($0) } ?? heights.usual, heights.range.lowerBound), heights.range.upperBound)
            panelTop = height - reach
        } else {
            panelHeights = nil
        }
        if isBelow, !edge.isVertical {
            panelFrame = CGRect(x: 0, y: panelTop, width: width, height: reach)
            free.bottom = panelTop - Self.gap
            picture.bottom = min(picture.bottom, free.bottom)
        }

        if !edge.isVertical {
            let y = edge == .bottom ? min(free.bottom, barEnd) - Self.thickness : max(free.top, Self.gap)
            var room = Self.offHinge(free.left..<max(free.left, free.right), of: screen)
            if let status = screen.status, y < status.maxY {
                if status.midX < width / 2 { room = min(room.upperBound, max(room.lowerBound, status.maxX))..<room.upperBound }
                else { room = room.lowerBound..<max(room.lowerBound, min(room.upperBound, status.minX)) }
            }
            // Also above a panel, so that opening one moves no button.
            if edge == .bottom, screen.grip > 0 {
                let start = max(room.lowerBound, screen.grip - 12)
                room = start..<max(start, min(room.upperBound, width - screen.grip + 12))
            }
            let most = max(ToolbarPlan.button, room.length - 24)
            plan = .fitting(most, contents: contents)
            let length = min(most, plan.length(of: contents))
            slot = CGRect(x: room.lowerBound + 12 + (most - length) * place.fraction, y: y, width: length, height: Self.thickness)
            if edge == .bottom { free.bottom = slot.minY - Self.gap } else { free.top = slot.maxY + Self.gap }
            if !collapsed {
                if edge == .bottom { picture.bottom = min(picture.bottom, free.bottom) } else { picture.top = free.top }
            }
        }

        var widths: ClosedRange<CGFloat>?
        if isBeside {
            // On the side the toolbar is at, or else where a trailing thumb is.
            let isLeft = screen.fold == nil && edge.isVertical ? edge == .left : !screen.isLeftToRight
            let top = max(free.top, Self.gap)
            if let fold = screen.fold {
                let start: CGFloat = isLeft ? free.left + (isInColumn ? 0 : Self.gap) : fold.upperBound + Self.gap
                let end: CGFloat = isLeft ? fold.lowerBound - Self.gap : free.right - (isInColumn ? 0 : Self.gap)
                panelFrame = CGRect(x: start, y: top, width: max(0, end - start), height: max(0, free.bottom - top))
                if isLeft { picture.left = fold.upperBound + Self.gap } else { picture.right = fold.lowerBound - Self.gap }
            } else {
                let range = Self.panelWidths(in: free.right - free.left)
                let usual = min(max(width * 0.31, 320), 370)
                let length = min(max(panelWidth.flatMap { $0.isFinite ? $0 : nil } ?? usual, range.lowerBound), range.upperBound)
                if range.upperBound > range.lowerBound { widths = range }
                let x = isLeft ? free.left : free.right - length
                panelFrame = CGRect(x: x, y: top, width: length, height: free.bottom - top)
                if isLeft { picture.left = max(picture.left, x + length + Self.gap) } else { picture.right = min(picture.right, x - Self.gap) }
            }
            if let status = screen.status, let panel = panelFrame, panel.intersects(status) {
                let start = status.maxY + Self.gap
                panelFrame = CGRect(x: panel.minX, y: start, width: panel.width, height: max(0, panel.maxY - start))
            }
        } else if isBelow, edge.isVertical {
            let top = max(free.top, panelTop)
            if screen.hasOwnKeyboard {
                let left = edge == .left ? free.left : 0, right = edge == .right ? free.right : width
                panelFrame = CGRect(x: left, y: top, width: max(0, right - left), height: height - top)
            } else {
                // Across from the toolbar it goes on into the column, below the camera.
                let column = isInColumn ? nil : screen.column.flatMap { $0.isFree(from: top, to: free.bottom) ? $0.edge : nil }
                let left = column == .left ? 0 : free.left, right = column == .right ? width : free.right
                panelFrame = CGRect(x: left + Self.gap, y: top, width: max(0, right - left - 2 * Self.gap), height: free.bottom - top)
            }
            picture.bottom = min(picture.bottom, top - Self.gap)
        }

        self.edge = edge
        self.plan = plan
        self.slot = slot
        self.isInColumn = isInColumn
        isCollapsed = collapsed
        keys = keysFrame
        basePanelHeight = panelFrame?.height
        isPanelBeside = isBeside
        // Under a toolbar at the bottom it would have to take that along, and the keyboard has its own height.
        let automatic = panelHeights == nil || screen.bottomPanel?.height == nil
        isPanelTall = automatic && screen.hasTallPanels && isBelow && edge != .bottom && kind != .keyboard
        panelWidths = widths
        showsAppRow = hasAppRow && panelFrame != nil && kind != .more && (kind != .keyboard || raisesPanels || topRow != nil)
        bar = collapsed ? Self.pill(in: slot, edge: edge, contents: contents, isLeftToRight: screen.isLeftToRight) : slot
        var room = screen.clear(CGRect(x: picture.left, y: picture.top, width: max(0, picture.right - picture.left), height: max(0, picture.bottom - picture.top)))
        if screen.hasTallPanels, isBelow, kind != .keyboard, !isInColumn, let side = screen.column, let frame = panelFrame {
            let saving = edge.isVertical && panelHeights == nil ? Self.sparePad(in: frame, content: screen.padContent) : 0
            let limit = room.maxY + saving
            // Give back only the height that buys a larger picture. A tall desktop fits beside the camera,
            // a wide one below it. The collapsed handle can still be in the way on the way down.
            let aspect = screen.aspect
            func extended(_ rect: CGRect) -> CGRect {
                let height = screen.sizingDisplay ? limit - rect.minY : min(limit - rect.minY, rect.width / aspect)
                return CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: max(rect.height, height))
            }
            let beside = extended(room)
            if !collapsed || !bar.intersects(beside) { room = beside }
            if side.free.lowerBound > 0, side.free.upperBound >= limit {
                let left = side.edge == .left ? 0 : room.minX
                let right = side.edge == .right ? width : room.maxX
                func below(_ end: CGFloat) -> CGRect {
                    let top = max(room.minY, end + Self.gap)
                    return extended(CGRect(x: left, y: top, width: right - left, height: max(0, picture.bottom - top)))
                }
                // Choose the larger clear area for a new display. With an existing picture compare its fitted width.
                func capacity(_ rect: CGRect) -> CGFloat {
                    screen.sizingDisplay ? rect.width * rect.height : min(rect.width, rect.height * aspect)
                }
                let across = panelHeights != nil && screen.sizingDisplay
                let resizable = panelHeights != nil, toolbar = bar
                func fits(_ candidate: CGRect) -> Bool {
                    (!resizable || candidate.height >= Self.leastDesktop)
                        && (across || capacity(candidate) > capacity(room)) && (!collapsed || !toolbar.intersects(candidate))
                }
                var under = below(side.free.lowerBound)
                // An alert can bring the clock back. Fit around it without moving the controls under a finger.
                if resizable, isPanelTall, !screen.sizingDisplay, screen.pose == .shutUpright,
                   let end = side.cameraEnd, end > 0, end < side.free.lowerBound {
                    let usual = below(end)
                    if fits(usual) {
                        let bottom = usual.midY + min(usual.height, usual.width / aspect) / 2
                        pictureBottomWithoutClock = bottom
                        under.size.height = max(0, bottom - under.minY)
                    }
                }
                if fits(under) {
                    room = under
                }
            }
            panelFrame = frame.divided(atDistance: max(0, room.maxY - picture.bottom), from: .minYEdge).remainder
        }
        desktop = room
        panel = panelFrame
    }

    /// Measure from the bottom of the window so that opening another page keeps the handle in place.
    private static func heights(for panel: Screen.BottomPanel, on screen: Screen, edge: DisplayEdge, usual: CGFloat)
        -> (range: ClosedRange<CGFloat>, usual: CGFloat)? {
        let bottom = edge.isVertical && !screen.hasOwnKeyboard ? screen.panelMargin : DeckLayout.bottomMargin(screen.safe.bottom)
        let insets = bottom + 16 + heightHandleInset
        // The desktop can sit beside the clock. Only the panel and its toolbar have to start below it.
        let top = screen.safe.top + (screen.isWindowed ? 44 : 0)
        let desktopEnd = (edge == .top ? max(top, gap) : top) + leastDesktop
        let clockEnd = (screen.column?.free.lowerBound ?? 0) + gap
        let limit = screen.size.height - max(desktopEnd, clockEnd) - gap - (edge.isVertical ? 0 : depth)
        let actions = WorkspaceMapLayout.actionsHeight + 2 * WorkspaceMapLayout.rowSpacing
        // A short phone panel can show actions alone on a Mac or open the workspaces in Full View.
        let compact = screen.pose == .upright && !screen.hasTallPanels && !screen.hasOwnKeyboard
        let least: CGFloat
        var preferred = usual
        switch panel.content {
        case .spaces:
            // With MiniBook's keyboard the handle uses the gap below the shared row instead of the top inset.
            let row = screen.hasOwnKeyboard ? MacMapLayout.target + heightHandleTarget - heightHandleInset : appRow
            least = compact ? actions + DeckLayout.minimumPadHeight
                : row + MacMapLayout.minimumCard.height + actions + WorkspaceMapLayout.minimumTrackpad
            if screen.pose == .shutUpright { preferred = insets + appRow + MacMapLayout.rowHeight + actions + 128 }
        case .appNotice, .trackpad:
            let inline = screen.pose == .shutUpright && panel.content == .appNotice && panel.inlineNotice
            if panel.content == .trackpad {
                least = DeckLayout.minimumPadHeight
            } else if inline {
                least = DeckLayout.leastInlineHeight
            } else {
                least = compact ? actions + DeckLayout.minimumPadHeight : MacMapLayout.target + actions + WorkspaceMapLayout.minimumTrackpad
            }
            if screen.pose == .shutUpright && (inline || panel.content == .trackpad) {
                preferred = insets + 174
                if edge.isVertical, panel.content == .trackpad || edge == screen.column?.edge {
                    preferred = max(preferred, usual + heightHandleInset)
                }
            }
        case .workspaces:
            least = compact ? WorkspaceMapLayout.actionsHeight + WorkspaceRowLayout.gapBelow + DeckLayout.minimumPadHeight
                : WorkspaceMapLayout.leastWorkspaces + WorkspaceMapLayout.actionsHeight + WorkspaceMapLayout.rowSpacing
            if screen.pose == .shutUpright { preferred = insets + WorkspaceMapLayout.leastWorkspaces + actions + 128 }
        case .apps:
            least = appRow + DeckLayout.minimumPadHeight
        }
        guard limit > insets + least else { return nil }
        return ((insets + least)...limit, preferred)
    }

    private static func sparePad(in panel: CGRect, content: Screen.PadContent?) -> CGFloat {
        let available = panel.height - 16 - DeckLayout.minimumPadHeight
        switch content {
        case .trackpad: return max(0, available)
        case .apps: return max(0, available - appRow)
        case .workspaces: return max(0, available - (WorkspaceMapLayout.actionsHeight + WorkspaceRowLayout.gapBelow))
        case .appNotice:
            guard WorkspaceMapLayout.cardsHeight(inDeckOf: panel.height - 16) == nil else { return 0 }
            return max(0, panel.height - 16 - DeckLayout.leastInlineHeight)
        case .spaces:
            let deck = panel.height - 16 - appRow
            guard let cards = MacMapLayout.height(inDeckOf: deck) else { return 0 }
            return max(0, available - appRow - cards - WorkspaceMapLayout.actionsHeight - 2 * WorkspaceMapLayout.rowSpacing)
        case nil: return 0
        }
    }

    /// Across a book everything stays on the desktop's page.
    private static func offHinge(_ range: Range<CGFloat>, of screen: Screen) -> Range<CGFloat> {
        guard let fold = screen.fold else { return range }
        return screen.isLeftToRight ? range.lowerBound..<max(range.lowerBound, fold.lowerBound - gap)
            : min(range.upperBound, fold.upperBound + gap)..<range.upperBound
    }

    /// At the end that has the handle, which stays under the finger.
    static func pill(in slot: CGRect, edge: DisplayEdge, contents: ToolbarContents, isLeftToRight: Bool = true) -> CGRect {
        let length = contents.pillLength
        if edge.isVertical { return CGRect(x: slot.minX, y: slot.maxY - length, width: thickness, height: length) }
        return CGRect(x: isLeftToRight ? slot.maxX - length : slot.minX, y: slot.minY, width: length, height: thickness)
    }

    /// The row on top of a panel has six buttons in it, each as wide as a finger.
    static let leastPanelWidth: CGFloat = 300

    /// From what its own buttons need to half of what the toolbar leaves.
    private static func panelWidths(in room: CGFloat) -> ClosedRange<CGFloat> { leastPanelWidth...max(leastPanelWidth, (room / 2).rounded(.down)) }

    // MARK: Dragging

    /// The keys' guard stays mounted to animate in. Its starting frame can be on a tall screen.
    public func keyGuard(pickedUp: Bool) -> (target: CGRect, pickedUp: Bool) {
        (keys ?? bar.offsetBy(dx: 0, dy: 1000), pickedUp && keys != nil)
    }

    /// What a toolbar that is let go of would do.
    public struct Landing: Sendable, Hashable {
        /// Whose outline is lit.
        public var edge: DisplayEdge { layout.edge }
        public let layout: SessionLayout
        /// `nil`: it stays where it is.
        public let position: ControlStripPosition?
    }

    /// How near to a landing place its outline lights.
    static let nearness: CGFloat = 76
    /// How much nearer than the lit one another has to be, and how much further the lit one stays. At the border it would
    /// change with every move.
    static let lead: CGFloat = 20

    /// A finger that ends this near to where it came down has moved nothing: a hold can slip, and a person can think better
    /// of it. With a panel open the handle is nearer to a side of an upright screen than to its bottom, and a slip would
    /// take the toolbar there.
    public static let leastTravel: CGFloat = 24

    /// Where a finger at `point` on the handle would put the toolbar. `nil`: it is near no landing place, and the toolbar goes
    /// back to where it was. An edge that can't have the toolbar has none.
    /// - Parameter lit: The edge whose outline is lit, and at first its own.
    public func landing(at point: CGPoint, travel: CGSize, lit: DisplayEdge?, arrange: (ControlStripPosition) -> SessionLayout) -> Landing? {
        func distance(to slot: CGRect, at edge: DisplayEdge) -> CGFloat {
            hypot(max(slot.minX - point.x, 0, point.x - slot.maxX), max(slot.minY - point.y, 0, point.y - slot.maxY)) - (edge == lit ? Self.lead : 0)
        }
        guard hypot(travel.width, travel.height) >= Self.leastTravel else {
            return distance(to: slot, at: edge) < Self.nearness ? Landing(layout: self, position: nil) : nil
        }
        var (nearest, least): (Landing?, CGFloat) = (nil, Self.nearness)
        // The bottom before the others where it is a tie, as in a corner.
        for edge in [DisplayEdge.bottom, .right, .left, .top] {
            let position = position(at: edge, point: point, travel: travel, arrange: arrange), place = arrange(position)
            guard place.edge == edge else { continue }
            let score = distance(to: place.slot, at: edge)
            if score < least { (nearest, least) = (Landing(layout: place, position: position), score) }
        }
        return nearest
    }

    /// Where a toolbar dragged to `edge` and let go of at `point` is along it. On the edge it came from it has moved as far
    /// as the finger has. `arrange` lays the screen out with the toolbar somewhere.
    public func position(at edge: DisplayEdge, point: CGPoint, travel: CGSize, arrange: (ControlStripPosition) -> SessionLayout) -> ControlStripPosition {
        func start(_ slot: CGRect) -> CGFloat { edge.isVertical ? slot.minY : slot.minX }
        let first = arrange(ControlStripPosition(edge: edge, fraction: 0)).slot
        let room = start(arrange(ControlStripPosition(edge: edge, fraction: 1)).slot) - start(first)
        guard room > 1 else { return ControlStripPosition(edge: edge) }
        let length = edge.isVertical ? first.height : first.width
        let wanted = edge == self.edge ? start(slot) + (edge.isVertical ? travel.height : travel.width)
            : (edge.isVertical ? point.y : point.x) - length / 2
        return ControlStripPosition(edge: edge, fraction: (wanted - start(first)) / room)
    }

    // MARK: Beside the toolbar

    /// Where the middle of something of `size` goes to stand beside `anchor`, on the desktop's side of the toolbar. A panel
    /// beside the desktop is between the two, and it is over that.
    public func centre(beside anchor: CGRect, size: CGSize) -> CGPoint {
        let beside = panel.flatMap { $0.minX >= desktop.maxX || $0.maxX <= desktop.minX ? $0 : nil }
        let (half, room) = (CGSize(width: size.width / 2, height: size.height / 2), (beside.map(desktop.union) ?? desktop).insetBy(dx: 8, dy: 8))
        let point = switch edge {
        case .left: CGPoint(x: anchor.maxX + 10 + half.width, y: anchor.midY)
        case .right: CGPoint(x: anchor.minX - 10 - half.width, y: anchor.midY)
        case .top: CGPoint(x: anchor.midX, y: anchor.maxY + 10 + half.height)
        case .bottom: CGPoint(x: anchor.midX, y: anchor.minY - 10 - half.height)
        }
        return CGPoint(x: max(min(point.x, room.maxX - half.width), room.minX + half.width),
                       y: max(min(point.y, room.maxY - half.height), room.minY + half.height))
    }

    /// How much higher up the panel can begin than it has to: as far as the desktop, where that leaves room below it. Goes by where
    /// the desktop comes to rest, and changes neither its place nor its size.
    public func spareHeight(under viewport: ViewportModel, on screen: Screen) -> CGFloat {
        guard isPanelTall, let panel, !viewport.contentSize.isEmpty,
              viewport.viewSize == ViewSize(width: screen.size.width, height: screen.size.height) else { return 0 }
        var resting = viewport
        resting.safeAreaInsets = insets(in: screen.size)
        let bottom = max(resting.contentFrame.maxY, pictureBottomWithoutClock ?? 0)
        var top = max(bottom + Self.gap, desktop.minY)
        if let panelHeights { top = max(top, screen.size.height - panelHeights.upperBound) }
        // In the column it stays as far below the camera and the clock.
        if let column = screen.column, column.edge == .right ? panel.maxX > screen.size.width - column.width : panel.minX < column.width {
            top = max(top, column.free.lowerBound + Self.gap)
        }
        if let status = screen.status, status.maxX > panel.minX, status.minX < panel.maxX {
            top = max(top, status.maxY + Self.gap)
        }
        return max(0, panel.minY - top)
    }

    /// What the desktop keeps free of at each side of a screen of `size`.
    public func insets(in size: CGSize) -> ViewInsets {
        ViewInsets(top: desktop.minY, left: desktop.minX, bottom: size.height - desktop.maxY, right: size.width - desktop.maxX)
    }
}

/// The finger's travel from the original grip, including the movement before the toolbar became a pill.
public struct ToolbarDrag: Sendable, Hashable {
    public let start: CGPoint
    public private(set) var point: CGPoint
    public var travel: CGSize { CGSize(width: point.x - start.x, height: point.y - start.y) }

    public init(at point: CGPoint) { (start, self.point) = (point, point) }

    public mutating func follow(_ point: CGPoint) { self.point = point }
    public func hasMoved(beyond slop: CGFloat) -> Bool { hypot(travel.width, travel.height) > slop }
}

/// What there is to see of the toolbar at one moment: one shape that goes out from the handle. Becoming smaller, turning and
/// moving to another edge are all changes of it, and the handle is never anywhere else.
public struct ToolbarShape: Sendable, Hashable {
    /// The handle, along the toolbar.
    public static let handleLength = ToolbarPlan.handle + ToolbarPlan.padding / 2

    /// The middle of the handle.
    public var handle: CGPoint
    /// Of all of it, before a turn.
    public var length: CGFloat
    /// From 0, along the screen, to 90, upright.
    public var angle: CGFloat
    public let isLeftToRight: Bool

    public init(handle: CGPoint, length: CGFloat, isUpright: Bool, isLeftToRight: Bool = true) {
        (self.handle, self.length, angle, self.isLeftToRight) = (handle, length, isUpright ? 90 : 0, isLeftToRight)
    }

    /// At rest. A row has its handle at the trailing end and a column at the lower one.
    public init(of frame: CGRect, edge: DisplayEdge, isLeftToRight: Bool = true) {
        let isUpright = edge.isVertical, half = Self.handleLength / 2
        let handle = isUpright ? CGPoint(x: frame.midX, y: frame.maxY - half) : CGPoint(x: isLeftToRight ? frame.maxX - half : frame.minX + half, y: frame.midY)
        self.init(handle: handle, length: isUpright ? frame.height : frame.width, isUpright: isUpright, isLeftToRight: isLeftToRight)
    }

    /// A long one goes in to the handle while it turns, and out again, instead of sweeping across the screen.
    public func shownLength(shortest: CGFloat) -> CGFloat {
        let short = min(length, shortest)
        return short + (length - short) * abs(cos(2 * angle * .pi / 180))
    }

    /// As it is laid out, along or upright. Turned about the handle by ``turn(from:)`` it is what there is to see.
    public func frame(isUpright: Bool, length: CGFloat) -> CGRect {
        let thickness = SessionLayout.thickness, half = Self.handleLength / 2
        if isUpright { return CGRect(x: handle.x - thickness / 2, y: handle.y + half - length, width: thickness, height: length) }
        return CGRect(x: isLeftToRight ? handle.x + half - length : handle.x - half, y: handle.y - thickness / 2, width: length, height: thickness)
    }

    /// Clockwise, in degrees. From right to left a row goes out to the other side, and stands up the other way round.
    public func turn(from isUpright: Bool) -> CGFloat { (angle - (isUpright ? 90 : 0)) * (isLeftToRight ? 1 : -1) }

    /// Inside the bar, SwiftUI mirrors rotations in right-to-left layouts.
    public func buttonTurn(from isUpright: Bool) -> CGFloat { (isUpright ? 90 : 0) - angle }

    /// At rest, for the tip and for ``ToolbarShift``.
    public var handleFrame: CGRect { frame(isUpright: angle == 90, length: Self.handleLength) }

    /// Undo the turn about the handle, into the coordinates of a horizontal bar.
    public func containsHandle(_ point: CGPoint) -> Bool {
        let radians = turn(from: false) * .pi / 180
        let x = point.x - handle.x, y = point.y - handle.y
        return abs(x * cos(radians) + y * sin(radians)) < Self.handleLength / 2
            && abs(y * cos(radians) - x * sin(radians)) < SessionLayout.thickness / 2
    }

    /// The separate key row has no handle. With Reduce Motion the bar is at its destination immediately.
    public static func visibleHandle(moving: Self?, target: Self?, reduceMotion: Bool) -> Self? {
        reduceMotion ? target : moving
    }
}

private extension Range<CGFloat> {
    var length: CGFloat { upperBound - lowerBound }
}

extension DisplayEdge {
    public var isVertical: Bool { self == .left || self == .right }
}
