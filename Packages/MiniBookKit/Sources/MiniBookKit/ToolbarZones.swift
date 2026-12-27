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

    public var hasCustomizedToolbar: Bool { hasChosenPins || uiState.keptButtonIDs[desktopKind] != nil }
}

/// What a session's toolbar has to show, and the room its two names take. The names are measured
/// by the view, since they depend on the text size and language.
public struct ToolbarContents: Sendable, Hashable {
    /// The computer menu's length with its name.
    public var computerLength: CGFloat
    /// The Desktop zone's length with its name. `nil` where there is no Desktop zone.
    public var desktopLength: CGFloat?
    /// More than one display to choose from.
    public var hasDisplays: Bool
    public var pinnedCount: Int
    /// In the switch between the keyboard, the trackpad and so on. None while only watching.
    public var pageCount: Int
    public var keptButton: ToolbarButton
    /// One of them is the desktop's own, which a tap on the Desktop zone, where there is one, shows too.
    public var hasDesktopPage: Bool
    /// The Paste menu, which starts the Input zone at every length.
    public var hasPaste: Bool
    /// A transfer's progress stands beside More.
    public var isTransferring: Bool
    /// The fixed row above the laptop keyboard: without Hide, and with the computer menu at any width,
    /// as there is no title bar to have it instead.
    public var isLaptopRow: Bool
    /// The laptop row's switch for the preview of a pressed key.
    public var hasKeyPreviewToggle: Bool

    public init(computerLength: CGFloat = ToolbarPlan.button, desktopLength: CGFloat? = nil, hasDisplays: Bool = false,
                pinnedCount: Int = 0, pageCount: Int = 2, keptButton: ToolbarButton = .page(.keyboard),
                hasDesktopPage: Bool = false, hasPaste: Bool = false,
                isTransferring: Bool = false, isLaptopRow: Bool = false, hasKeyPreviewToggle: Bool = false) {
        self.computerLength = computerLength
        self.desktopLength = desktopLength
        self.hasDisplays = hasDisplays
        self.pinnedCount = pinnedCount
        self.pageCount = pageCount
        self.keptButton = pageCount == 0 ? .nothing : keptButton
        self.hasDesktopPage = hasDesktopPage
        self.hasPaste = hasPaste
        self.isTransferring = isTransferring
        self.isLaptopRow = isLaptopRow
        self.hasKeyPreviewToggle = hasKeyPreviewToggle
    }
}

/// How the toolbar's four zones (Session, Desktop, Pinned and Input) are shown at one length: the
/// first rung of ``ladder(for:vertical:)`` that fits. What a rung leaves out is in Keys or More.
///
/// There are three islands for as long as the buttons that are elsewhere too can make room for them:
/// Session and Desktop, Pinned, and Input. Then Pinned's Keys button goes to the end of the first, and
/// one bar is for where not even two fit. No button is ever smaller than ``button``.
public struct ToolbarPlan: Sendable, Hashable {
    /// The computer's and the desktop's names are beside their symbols.
    public var showsNames = true
    public var showsComputer = true
    public var showsDisplays = false
    public var showsZoom = true
    /// How many of the pinned keys have a button of their own, from the start of the list.
    public var pinnedCount = 0
    /// The Keys button, with the pinned keys that have none.
    public var showsKeys = false
    /// Keys, or the only pinned key, is at the end of the first island, not on one of its own.
    public var isKeysFolded = false
    public var showsTouchMode = true
    /// The desktop's own page is in the switch, beside the Desktop zone that opens it too.
    public var showsDesktopPage = true
    /// The Desktop zone is no longer than a button and the islands are closer together, for a phone narrower
    /// than most.
    public var isTight = false
    public var isJoined = false
    /// The progress of a transfer, while there is one. Without it, More has Files.
    public var showsTransfer = true

    public static let button: CGFloat = 44
    /// The Desktop zone with only its symbol.
    static let desktopSymbol: CGFloat = 52
    public static let divider: CGFloat = 9
    /// At both ends of an island together.
    public static let padding: CGFloat = 8
    /// The least room between two islands. With the shorter one, two still fit across 320 points.
    public var islandGap: CGFloat { isTight ? 7 : 12 }
    /// Fewer pinned keys than this are not worth their room beside a Keys button.
    static let fewestPinned = 3

    /// The visible button to move from or back to, including a menu holding an overflowed action.
    public func origin(of button: ToolbarButton, in contents: ToolbarContents, pins: [SessionCommand]) -> ToolbarButton {
        switch button {
        case .pinned(let command) where !pins.prefix(pinnedCount).contains(command): showsKeys ? .keys : .more
        case .keys where !showsKeys: pinnedCount > 0 ? pins.first.map(ToolbarButton.pinned) ?? .more : .more
        case .page(let page) where page.isAboveTrackpad && !showsDesktopPage: contents.desktopLength == nil ? .more : .desktop
        case .connection where !showsComputer, .view where !showsDisplays, .zoom where !showsZoom, .touchMode where !showsTouchMode: .more
        default: button
        }
    }

    /// The handle shows at most one button alongside Expand. More has the rest.
    public static let collapsed = ToolbarPlan(showsNames: false, showsComputer: false, showsZoom: false,
                                              showsTouchMode: false, showsDesktopPage: false, isTight: true)

    /// Every way to show `contents`, from the longest to the shortest.
    static func ladder(for contents: ToolbarContents, vertical: Bool) -> [ToolbarPlan] {
        let pinned = contents.pinnedCount
        var plan = ToolbarPlan(showsNames: !vertical, showsDisplays: contents.hasDisplays, pinnedCount: pinned)
        var ladder = [plan]
        func rung(_ change: (inout ToolbarPlan) -> Void) {
            change(&plan)
            if plan != ladder[ladder.count - 1] { ladder.append(plan) }
        }
        // The Keys button takes the first trimmed key's room, so two go at first.
        for count in stride(from: pinned - 2, through: fewestPinned, by: -1) {
            rung { ($0.pinnedCount, $0.showsKeys) = (count, true) }
        }
        rung { $0.showsNames = false }
        // One key is as long as the Keys button would be.
        if pinned > 1 { rung { ($0.pinnedCount, $0.showsKeys) = (0, true) } }
        rung { $0.showsTouchMode = false }
        rung {
            $0.showsDisplays = false
            if !contents.isLaptopRow { $0.showsComputer = false }
        }
        rung { $0.showsZoom = false }
        // A Mac over plain VNC has its page and no Desktop zone to open it from.
        let zoneHasPage = contents.desktopLength != nil
        if contents.hasDesktopPage, zoneHasPage { rung { $0.showsDesktopPage = false } }
        rung { $0.isTight = true }
        if contents.hasDesktopPage, !zoneHasPage { rung { $0.showsDesktopPage = false } }
        if pinned > 0 {
            rung { $0.isKeysFolded = true }
            rung { ($0.pinnedCount, $0.showsKeys, $0.isKeysFolded) = (0, false, false) }
        }
        rung { $0.isJoined = true }
        if contents.isTransferring { rung { $0.showsTransfer = false } }
        return ladder
    }

    public static func fitting(_ length: CGFloat, contents: ToolbarContents, vertical: Bool = false) -> ToolbarPlan {
        let ladder = ladder(for: contents, vertical: vertical)
        return ladder.first { $0.length(of: contents) <= length } ?? ladder[ladder.count - 1]
    }

    /// The least room in which the toolbar works at all.
    static func leastLength(for contents: ToolbarContents) -> CGFloat {
        let ladder = ladder(for: contents, vertical: true)
        return ladder[ladder.count - 1].length(of: contents)
    }

    /// The Desktop zone's length. `nil` where there is no Desktop zone.
    public func desktopLength(of contents: ToolbarContents) -> CGFloat? {
        contents.desktopLength.map { showsNames ? $0 : isTight ? Self.button : Self.desktopSymbol }
    }

    /// The length of all the islands and the least gaps between them, or of the bar.
    public func length(of contents: ToolbarContents) -> CGFloat {
        let sessionButtons = [showsDisplays, showsZoom, contents.isTransferring && showsTransfer, true].count { $0 }
        var session = CGFloat(sessionButtons) * Self.button
        if showsComputer { session += showsNames ? contents.computerLength : Self.button }
        let desktop = desktopLength(of: contents)
        let pinned = CGFloat(pinnedCount + (showsKeys ? 1 : 0)) * Self.button
        let pages = contents.pageCount - (contents.hasDesktopPage && !showsDesktopPage ? 1 : 0)
        // Paste, Touch Mode, the preview switch and Hide or Collapse, around the pages.
        let input = CGFloat(pages + [contents.hasPaste, showsTouchMode, contents.hasKeyPreviewToggle, !contents.isLaptopRow].count { $0 }) * Self.button

        let first = [session, desktop, isKeysFolded ? pinned : nil].compactMap(\.self)
        let islands = [first, isKeysFolded || pinned == 0 ? [] : [pinned], [input]].filter { !$0.isEmpty }
        let zones = islands.flatMap(\.self)
        let capsules = isJoined ? 1 : islands.count
        return zones.reduce(0, +) + CGFloat(zones.count - capsules) * Self.divider + CGFloat(capsules) * Self.padding
            + CGFloat(capsules - 1) * islandGap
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
