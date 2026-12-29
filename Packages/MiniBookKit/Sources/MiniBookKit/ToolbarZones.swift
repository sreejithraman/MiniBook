// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

public import Foundation

/// A button on the floating toolbar. A pin and the menu that offers the same action are distinct.
public enum ToolbarButton: Hashable, Sendable, Identifiable {
    case nothing
    case page(DeckPage)
    case connection, view, zoom, more, desktop, keys, pasteMenu, touchMode
    case pinned(SessionCommand)

    public var id: String {
        switch self {
        case .nothing: "nothing"
        case .page(let page): SessionCommand.desktopPage(page).id
        case .connection: "connection"
        case .view: "view"
        case .zoom: "zoom"
        case .more: "more"
        case .desktop: "desktop"
        case .keys: "keys"
        case .pasteMenu: "pasteMenu"
        case .touchMode: "touchMode"
        case .pinned(let command): "pinned.\(command.id)"
        }
    }

    static func preferenceKey(_ desktop: DesktopKind) -> String { "toolbar.kept.\(desktop.rawValue)" }
}

extension SessionModel {
    public var hasDesktopZone: Bool { offersInput && desktopKind != .other }

    /// All the buttons, including the ones that only fit on a longer edge.
    public var toolbarButtons: [ToolbarButton] {
        guard offersInput else { return [.nothing] }
        var buttons: [ToolbarButton] = [.nothing]
        buttons += deckPages.map(ToolbarButton.page)
        if hasDesktopZone { buttons.append(.desktop) }
        if hasPasteMenu { buttons.append(.pasteMenu) }
        buttons += [.touchMode, .connection]
        if layout.displays.count > 1 { buttons.append(.view) }
        buttons += [.zoom, .more]
        // Even on the laptop row, the picker configures the floating toolbar.
        var context = commandContext
        context.commandsBelow = []
        context.isDeckDocked = false
        let pins = SessionCommandCatalog.pinnedCommands(in: context)
        if !pins.isEmpty { buttons.append(.keys) }
        buttons += pins.map(ToolbarButton.pinned)
        return buttons
    }

    /// Resolve the saved identifier against this host's buttons. Never replay a saved combination
    /// that isn't on the toolbar, or take whatever is now in its place.
    public var keptButton: ToolbarButton {
        guard offersInput else { return .nothing }
        guard let id = uiState.keptButtonIDs[desktopKind] else { return .page(.keyboard) }
        return toolbarButtons.first { $0.id == id } ?? .page(.keyboard)
    }

    /// Something to reset: another list or order of pins, or another button beside the handle.
    public var hasCustomizedToolbar: Bool {
        let defaults = SessionCommandCatalog.defaultPins(for: desktopKind).map(\.id)
        return uiState.pinned[desktopKind].map { $0.ids != defaults } ?? false || uiState.keptButtonIDs[desktopKind] != nil
    }
}

/// What a session's toolbar has to show, and the room the desktop's name takes. The name is measured
/// by the view, since it depends on the text size and language.
public struct ToolbarContents: Sendable, Hashable {
    /// The Desktop zone's length with its name. `nil` where there is neither an app nor a workspace to switch.
    public var desktopLength: CGFloat?
    public var pinnedCount: Int
    /// The keyboard and the trackpad. None while only watching.
    public var pageCount: Int
    public var keptButton: ToolbarButton
    /// Control, Option and Command, which stay in place whatever panel is up.
    public var hasModifiers: Bool
    public var hasPaste: Bool
    /// A transfer's progress stands beside the handle, where nothing else shows it.
    public var isTransferring: Bool
    /// The fixed row above the laptop keyboard, which neither hides nor collapses.
    public var isLaptopRow: Bool
    /// The laptop row's switch for the preview of a pressed key.
    public var hasKeyPreviewToggle: Bool

    public init(desktopLength: CGFloat? = nil, pinnedCount: Int = 0, pageCount: Int = 2, keptButton: ToolbarButton = .page(.keyboard),
                hasModifiers: Bool = true, hasPaste: Bool = false,
                isTransferring: Bool = false, isLaptopRow: Bool = false, hasKeyPreviewToggle: Bool = false) {
        self.desktopLength = desktopLength
        self.pinnedCount = pinnedCount
        self.pageCount = pageCount
        self.keptButton = pageCount == 0 ? .nothing : keptButton
        self.hasModifiers = hasModifiers && pageCount > 0
        self.hasPaste = hasPaste
        self.isTransferring = isTransferring
        self.isLaptopRow = isLaptopRow
        self.hasKeyPreviewToggle = hasKeyPreviewToggle
    }
}

/// How the toolbar is shown at one length. The Desktop zone and More lead, the pinned commands and the
/// modifiers are in the middle, and the panels end it. What there is no room for is in Shortcuts or More.
///
/// The essential controls have their room first. Then come the first pinned commands that fit, with Shortcuts
/// for the rest. There are three islands where there is room, and one bar where there is not.
public struct ToolbarPlan: Sendable, Hashable {
    /// The app's or the workspace's name is beside its symbol.
    public var showsNames = true
    public var showsZoom = true
    public var showsTouchMode = true
    public var showsPaste = true
    public var showsModifiers = true
    /// How many of the pinned commands have a button of their own, from the start of the list.
    public var pinnedCount = 0
    /// The Shortcuts button, with the pinned commands that have none.
    public var showsKeys = false
    public var isJoined = false
    /// Along the toolbar. Across it a button is always ``button``.
    public var buttonLength: CGFloat = button
    /// Between the zones of the one bar, and between the pinned commands and the modifiers.
    public var dividerLength: CGFloat = divider

    public init(showsNames: Bool = true, showsZoom: Bool = true, showsTouchMode: Bool = true, showsPaste: Bool = true,
                showsModifiers: Bool = true, pinnedCount: Int = 0, showsKeys: Bool = false, isJoined: Bool = false,
                buttonLength: CGFloat = button, dividerLength: CGFloat = divider) {
        self.showsNames = showsNames
        self.showsZoom = showsZoom
        self.showsTouchMode = showsTouchMode
        self.showsPaste = showsPaste
        self.showsModifiers = showsModifiers
        self.pinnedCount = pinnedCount
        self.showsKeys = showsKeys
        self.isJoined = isJoined
        self.buttonLength = buttonLength
        self.dividerLength = dividerLength
    }

    public static let button: CGFloat = 44
    /// The least a button can be along the toolbar, where the row has nothing more to give up.
    static let leastButton: CGFloat = 36
    /// The Desktop zone with only its symbol.
    static let desktopSymbol: CGFloat = 52
    public static let divider: CGFloat = 9
    /// At both ends of an island together.
    public static let padding: CGFloat = 8
    /// The least room between two islands.
    public static let islandGap: CGFloat = 12
    /// While at least this many pinned commands have buttons, Zoom, Touch Mode and the names have theirs.
    static let fewestPinned = 3

    /// The visible button to move from or back to, including a menu holding an overflowed action.
    public func origin(of button: ToolbarButton, in contents: ToolbarContents, pins: [SessionCommand]) -> ToolbarButton {
        switch button {
        case .pinned(let command) where !pins.prefix(pinnedCount).contains(command): showsKeys ? .keys : .more
        case .keys where !showsKeys: pinnedCount > 0 ? pins.first.map(ToolbarButton.pinned) ?? .more : .more
        case .page(let page) where page.isAboveTrackpad: contents.desktopLength == nil ? .more : .desktop
        case .connection, .view: .more
        case .zoom where !showsZoom, .touchMode where !showsTouchMode, .pasteMenu where !showsPaste: .more
        default: button
        }
    }

    /// The handle shows at most one button alongside Expand. More has the rest.
    public static let collapsed = ToolbarPlan(showsNames: false, showsZoom: false, showsTouchMode: false, showsPaste: false, showsModifiers: false)

    /// The controls apart from the pinned commands, from the longest to the shortest, each with the fewest
    /// pinned commands it is worth showing with.
    private static func layouts(for contents: ToolbarContents, vertical: Bool) -> [(plan: ToolbarPlan, pinned: Int)] {
        let pinned = contents.pinnedCount
        var plan = ToolbarPlan(showsNames: !vertical && contents.desktopLength != nil, showsPaste: contents.hasPaste, showsModifiers: contents.hasModifiers)
        var layouts = [(plan, min(pinned, fewestPinned))]
        func next(_ least: Int, _ change: (inout ToolbarPlan) -> Void) {
            change(&plan)
            layouts.append((plan, least))
        }
        if plan.showsNames { next(min(pinned, fewestPinned)) { $0.showsNames = false } }
        next(min(pinned, 1)) { _ in }
        next(min(pinned, 1)) { $0.showsTouchMode = false }
        if plan.showsPaste { next(min(pinned, 1)) { $0.showsPaste = false } }
        next(0) { $0.showsZoom = false }
        next(0) { $0.isJoined = true }
        // The modifiers go behind Shortcuts together, never one of them, and only once closer zones do not help.
        if plan.showsModifiers { next(0) { $0.showsModifiers = false } }
        return layouts
    }

    private func showing(_ count: Int, in contents: ToolbarContents) -> ToolbarPlan {
        var plan = self
        // One pinned command takes the room that Shortcuts would.
        plan.pinnedCount = count == 0 && contents.pinnedCount == 1 && (showsModifiers || !contents.hasModifiers) ? 1 : count
        plan.showsKeys = plan.pinnedCount < contents.pinnedCount || contents.hasModifiers && !showsModifiers
        return plan
    }

    public static func fitting(_ length: CGFloat, contents: ToolbarContents, vertical: Bool = false) -> ToolbarPlan {
        var last = ToolbarPlan()
        for (layout, least) in layouts(for: contents, vertical: vertical) {
            var plan = layout.showing(least, in: contents)
            last = plan
            if plan.length(of: contents) > length {
                guard plan.isJoined else { continue }
                let fitted = plan.fittedButton(length, contents: contents)
                last.buttonLength = max(leastButton, fitted)
                if fitted >= leastButton { return last }
                if let closer = last.withCloserZones(length, contents: contents) { return closer }
                continue
            }
            // Without the modifiers Shortcuts is there in any case, and never without a pinned command if there is one.
            let most = contents.hasModifiers && !plan.showsModifiers ? contents.pinnedCount - 1 : contents.pinnedCount
            for count in stride(from: most, to: plan.pinnedCount, by: -1) {
                let longer = layout.showing(count, in: contents)
                if longer.length(of: contents) <= length {
                    plan = longer
                    break
                }
            }
            return plan
        }
        return last
    }

    /// The button's length with which the whole bar is `length` long.
    private func fittedButton(_ length: CGFloat, contents: ToolbarContents) -> CGFloat {
        // The length grows evenly with the button's.
        var (one, two) = (self, self)
        one.buttonLength = 1
        two.buttonLength = 2
        let perPoint = two.length(of: contents) - one.length(of: contents)
        return min(Self.button, 1 + (length - one.length(of: contents)) / perPoint)
    }

    /// The bar in `length` with its shortest buttons and less between its zones. `nil` if that is not enough.
    private func withCloserZones(_ length: CGFloat, contents: ToolbarContents) -> ToolbarPlan? {
        var plan = self
        plan.dividerLength = 0
        let room = length - plan.length(of: contents)
        plan.dividerLength = 1
        let dividers = plan.length(of: contents) - (length - room)
        guard room >= 0, dividers > 0 else { return nil }
        plan.dividerLength = min(Self.divider, room / dividers)
        return plan
    }

    /// The least room in which the toolbar works at all.
    static func leastLength(for contents: ToolbarContents) -> CGFloat {
        fitting(0, contents: contents, vertical: true).length(of: contents)
    }

    /// The Desktop zone's length. `nil` where there is no Desktop zone.
    public func desktopLength(of contents: ToolbarContents) -> CGFloat? {
        contents.desktopLength.map { showsNames ? $0 : isJoined ? buttonLength : Self.desktopSymbol }
    }

    /// The middle island has the pinned commands on one side of a divider and the modifiers on the other.
    public var dividesPins: Bool { pinnedCount > 0 && showsModifiers }

    /// The length of all the islands and the least gaps between them, or of the bar.
    public func length(of contents: ToolbarContents) -> CGFloat {
        let leading = (desktopLength(of: contents) ?? 0) + CGFloat([true, showsZoom, showsTouchMode].count { $0 }) * buttonLength
        let middle = CGFloat(pinnedCount + (showsModifiers ? 3 : 0) + [showsKeys, showsPaste].count { $0 }) * buttonLength
        // The preview switch, and Hide or Collapse, around the pages.
        let trailing = CGFloat(contents.pageCount + [contents.hasKeyPreviewToggle, !contents.isLaptopRow].count { $0 }) * buttonLength
        let zones = [leading, middle, trailing].filter { $0 > 0 }
        let inner = zones.reduce(0, +) + (dividesPins ? dividerLength : 0)
        let between = CGFloat(zones.count - 1)
        return isJoined ? inner + between * dividerLength + Self.padding
            : inner + CGFloat(zones.count) * Self.padding + between * Self.islandGap
    }
}

/// Reserve the same space on both sides of the modifiers when Escape, Tab and the arrows
/// move between the toolbar and the keyboard. The trackpad has the larger set of eligible pins.
public struct SharedToolbarLayout {
    public let plan: ToolbarPlan
    public let leadingSlots: Int
    public let hasTrailingSlot: Bool

    public init(width: CGFloat, contents: ToolbarContents, trackpadPins: Int) {
        var maximum = contents
        maximum.pinnedCount = trackpadPins
        var layout = ToolbarPlan.fitting(width, contents: maximum)
        // At the smallest widths the modifiers themselves can overflow. Keep them directly
        // available when dropping the last pin makes room for all three.
        if !layout.showsModifiers && contents.pinnedCount == 0 {
            layout = ToolbarPlan.fitting(width, contents: contents)
        }
        leadingSlots = layout.pinnedCount
        hasTrailingSlot = layout.showsKeys
        let visible = min(leadingSlots, contents.pinnedCount)
        // One remaining pin can take the place of Shortcuts without moving the modifiers.
        let single = hasTrailingSlot && layout.showsModifiers && contents.pinnedCount == visible + 1
        layout.pinnedCount = visible + (single ? 1 : 0)
        layout.showsKeys = layout.pinnedCount < contents.pinnedCount || (contents.hasModifiers && !layout.showsModifiers)
        plan = layout
    }
}

/// A finger sliding along the Desktop zone: what it is on, `steps` along from where it began.
public enum DesktopSlide {
    /// Points of travel from one app or workspace to the next.
    public static let step: CGFloat = 30

    /// Whole steps, either way.
    public static func steps(_ travel: CGFloat) -> Int { Int((travel / step).rounded(.towardZero)) }

    /// The workspace `steps` along from the current one, stopping at the ends. Where nobody knows
    /// which is current, the first step takes the first.
    public static func workspace(_ steps: Int, along numbers: [Int], from current: Int?) -> Int? {
        guard !numbers.isEmpty, let start = current.flatMap(numbers.firstIndex(of:)) ?? (steps > 0 ? -1 : nil) else { return nil }
        return numbers[min(max(start + steps, 0), numbers.count - 1)]
    }

    /// The `count` workspaces to show where there is no room for them all, with the selected one in the
    /// middle as far as the ends allow.
    public static func window(of numbers: [Int], around selected: Int?, count: Int) -> [Int] {
        guard count > 0, numbers.count > count else { return numbers }
        let middle = selected.flatMap(numbers.firstIndex(of:)) ?? 0
        let start = min(max(middle - count / 2, 0), numbers.count - count)
        return Array(numbers[start..<start + count])
    }
}
