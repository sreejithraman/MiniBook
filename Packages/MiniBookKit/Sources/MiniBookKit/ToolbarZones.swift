// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

public import Foundation

/// A button on the floating toolbar. A pin and the menu that offers the same action are distinct.
public enum ToolbarButton: Hashable, Sendable, Identifiable {
    case nothing
    /// Shows the panel used last, or hides it.
    case panels
    case page(DeckPage)
    case connection, view, zoom, more, keys, pasteMenu, touchMode
    case pinned(SessionCommand)

    public var id: String {
        switch self {
        case .nothing: "nothing"
        case .panels: "panels"
        case .page(let page): SessionCommand.desktopPage(page).id
        case .connection: "connection"
        case .view: "view"
        case .zoom: "zoom"
        case .more: "more"
        case .keys: "keys"
        case .pasteMenu: "pasteMenu"
        case .touchMode: "touchMode"
        case .pinned(let command): "pinned.\(command.id)"
        }
    }

    static func preferenceKey(_ desktop: DesktopKind) -> String { "toolbar.kept.\(desktop.rawValue)" }
}

extension SessionModel {
    /// All the buttons, including the ones that only fit on a longer edge.
    public var toolbarButtons: [ToolbarButton] {
        guard offersInput else { return [.nothing] }
        var buttons: [ToolbarButton] = [.nothing, .panels]
        buttons += deckPages.map(ToolbarButton.page)
        if hasPasteMenu { buttons.append(.pasteMenu) }
        buttons += [.touchMode, .connection]
        if layout.displays.count > 1 { buttons.append(.view) }
        buttons += [.zoom, .more]
        // Even on the laptop row, the picker configures the floating toolbar.
        var context = commandContext
        context.commandsBelow = []
        context.isDeckDocked = false
        let pins = SessionCommandCatalog.pinnedCommands(in: context)
        buttons.append(.keys)
        buttons += pins.map(ToolbarButton.pinned)
        return buttons
    }

    /// Resolve the saved identifier against this host's buttons. Never replay a saved combination
    /// that isn't on the toolbar, or take whatever is now in its place.
    public var keptButton: ToolbarButton {
        guard offersInput else { return .nothing }
        guard let id = uiState.keptButtonIDs[desktopKind] else { return .panels }
        return toolbarButtons.first { $0.id == id } ?? .panels
    }

    /// Something to reset: another list or order of pins, or another button beside the handle.
    public var hasCustomizedToolbar: Bool {
        let defaults = SessionCommandCatalog.defaultPins(for: desktopKind).map(\.id)
        return uiState.pinned[desktopKind].map { $0.ids != defaults } ?? false || uiState.keptButtonIDs[desktopKind] != nil
    }
}

/// What a session's toolbar has to show, whatever room there is.
public struct ToolbarContents: Sendable, Hashable {
    /// Apps or Workspaces, Keyboard and Trackpad. None while only watching.
    public var panelCount: Int
    /// The modifiers, the keys, the pinned commands and the arrows.
    public var keyCount: Int
    public var hasTouchMode: Bool
    public var hasPaste: Bool
    public var keptButton: ToolbarButton
    /// A transfer's progress stands in the pill, where nothing else shows it.
    public var isTransferring: Bool
    /// The row at the top of the lower half of a Duo folded like a laptop has no handle.
    public var isLaptopRow: Bool

    public init(panelCount: Int = 3, keyCount: Int = 11, hasTouchMode: Bool = true, hasPaste: Bool = true, keptButton: ToolbarButton = .panels,
                isTransferring: Bool = false, isLaptopRow: Bool = false) {
        self.panelCount = panelCount
        self.keyCount = panelCount == 0 ? 0 : keyCount
        self.hasTouchMode = hasTouchMode
        self.hasPaste = hasPaste
        self.keptButton = panelCount == 0 ? .nothing : keptButton
        self.isTransferring = isTransferring
        self.isLaptopRow = isLaptopRow
    }

    /// The toolbar shrunk to its handle and what the person keeps beside it.
    public var pillLength: CGFloat {
        ToolbarPlan.handle + ToolbarPlan.padding + CGFloat([keptButton != .nothing, isTransferring].count { $0 }) * ToolbarPlan.button
    }
}

/// How the toolbar is shown at one length: the panels, the keys, the actions and the handle, always in this order. Only the
/// keys scroll. What there is no room for is behind a button of its own section, or in More.
public struct ToolbarPlan: Sendable, Hashable {
    public enum Section: Sendable, Hashable {
        case shown
        /// Behind one button.
        case folded
        case absent
    }

    public var panels = Section.shown
    public var keys = Section.shown
    public var showsTouchMode = true
    public var showsZoom = true
    public var showsPaste = true
    /// The room the keys have to scroll in.
    public var keysLength: CGFloat = 0

    public init(panels: Section = .shown, keys: Section = .shown, showsTouchMode: Bool = true, showsZoom: Bool = true, showsPaste: Bool = true,
                keysLength: CGFloat = 0) {
        self.panels = panels
        self.keys = keys
        self.showsTouchMode = showsTouchMode
        self.showsZoom = showsZoom
        self.showsPaste = showsPaste
        self.keysLength = keysLength
    }

    public static let button: CGFloat = 44
    public static let divider: CGFloat = 11
    public static let handle: CGFloat = 30
    /// At both ends together.
    public static let padding: CGFloat = 8

    /// The pill shows at most one button beside the handle. More has the rest.
    public static let collapsed = ToolbarPlan(panels: .absent, keys: .absent, showsTouchMode: false, showsZoom: false, showsPaste: false)

    public var visibleKeys: CGFloat { keys == .shown ? keysLength / Self.button : 0 }

    /// Where a button that has folded away is now, to move from or back to.
    public func origin(of button: ToolbarButton) -> ToolbarButton {
        switch button {
        case .page where panels != .shown: panels == .folded ? .panels : .more
        case .panels where panels == .absent: .more
        case .pinned where keys != .shown: keys == .folded ? .keys : .more
        case .connection, .view: .more
        case .zoom where !showsZoom, .touchMode where !showsTouchMode, .pasteMenu where !showsPaste: .more
        default: button
        }
    }

    /// The first of these that fits: everything; Touch Mode and Zoom in More; the panels in one button; and
    /// the keys in one too, with Paste in More. Where even that is too long, the keys are in More as well.
    public static func fitting(_ length: CGFloat, contents: ToolbarContents) -> ToolbarPlan {
        let hasKeys = contents.keyCount > 0, hasPanels = contents.panelCount > 0
        let everything = ToolbarPlan(panels: hasPanels ? .shown : .absent, keys: hasKeys ? .shown : .absent, showsTouchMode: contents.hasTouchMode,
                                     showsPaste: contents.hasPaste)
        var fewerActions = everything
        fewerActions.showsTouchMode = false
        fewerActions.showsZoom = false
        var foldedPanels = fewerActions
        // The laptop's row keeps a button for each: its list would lie over the fold.
        if hasPanels, !contents.isLaptopRow { foldedPanels.panels = .folded }
        for (plan, least) in [(everything, 6), (fewerActions, 5), (foldedPanels, 3)] {
            guard let fitted = plan.with(least: least, in: length, contents: contents) else { continue }
            return fitted
        }
        var shortest = shortest(for: contents)
        // Half of a narrow phone, as in a book, has room for less than that.
        if shortest.length(of: contents) > length { shortest.keys = .absent }
        return shortest
    }

    private static func shortest(for contents: ToolbarContents) -> ToolbarPlan {
        ToolbarPlan(panels: contents.panelCount == 0 ? .absent : contents.isLaptopRow ? .shown : .folded, keys: contents.keyCount > 0 ? .folded : .absent,
                    showsTouchMode: false, showsZoom: false, showsPaste: false)
    }

    private func with(least: Int, in length: CGFloat, contents: ToolbarContents) -> ToolbarPlan? {
        let room = length - self.length(of: contents)
        let all = CGFloat(contents.keyCount) * Self.button
        guard room >= min(CGFloat(least) * Self.button, all) else { return nil }
        var plan = self
        plan.keysLength = min(room, all)
        return plan
    }

    /// Beside a keyboard that has the keys in a row of their own above it.
    static func withoutKeys(_ length: CGFloat, contents: ToolbarContents) -> ToolbarPlan {
        var plan = ToolbarPlan(panels: contents.panelCount > 0 ? .folded : .absent, keys: .absent, showsTouchMode: false, showsZoom: false,
                               showsPaste: contents.hasPaste)
        if plan.length(of: contents) > length { plan.showsPaste = false }
        return plan
    }

    /// The least room in which the toolbar works at all.
    static func leastLength(for contents: ToolbarContents, withoutKeys: Bool = false) -> CGFloat {
        (withoutKeys ? self.withoutKeys(0, contents: contents) : shortest(for: contents)).length(of: contents)
    }

    public var actionCount: Int { [showsTouchMode, showsZoom, showsPaste, true].count { $0 } }

    /// The panels' buttons, or the one they fold into.
    public func panelCount(of contents: ToolbarContents) -> Int {
        switch panels {
        case .shown: contents.panelCount
        case .folded: 1
        case .absent: 0
        }
    }

    public func length(of contents: ToolbarContents) -> CGFloat {
        let keysLength: CGFloat = switch keys {
        case .shown: self.keysLength
        case .folded: Self.button
        case .absent: 0
        }
        let sections = 1 + [panels != .absent, keys != .absent, !contents.isLaptopRow].count { $0 }
        return CGFloat(panelCount(of: contents) + actionCount) * Self.button + keysLength + CGFloat(sections - 1) * Self.divider
            + (contents.isLaptopRow ? 0 : Self.handle) + Self.padding
    }
}
