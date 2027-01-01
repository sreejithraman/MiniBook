// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Input devices attached to this one.
public struct InputAccessories: OptionSet, Sendable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let keyboard = InputAccessories(rawValue: 1)
    /// A mouse or a trackpad. The Pencil is not one: it draws on the touch layout.
    public static let pointer = InputAccessories(rawValue: 2)
}

/// A way of holding or equipping the device that starts with an input panel of its own and remembers the
/// choice made in it, apart from the panel for everything else.
enum InputPanelContext: String, Sendable, Hashable {
    case standard
    /// Held like a book: the desktop on one side of the fold and the trackpad on the other.
    case book
    /// A mouse or trackpad does what the touch trackpad would.
    case pointer
    /// Nothing on the screen is needed, so nothing is kept free for a panel: that is all the room there is. The toolbar
    /// stays as the person left it. Apart from ``pointer``, as someone at a desk may want the trackpad with a mouse
    /// alone and not with both, or the other way round.
    case keyboardAndPointer

    init(isBook: Bool, accessories: InputAccessories) {
        self = if isBook { .book } else if !accessories.contains(.pointer) { .standard }
            else { accessories.contains(.keyboard) ? .keyboardAndPointer : .pointer }
    }

    /// `nil`: the panel the person last had.
    var defaultPanel: InputPanel? {
        switch self {
        case .standard: nil
        case .book: .trackpad
        case .pointer, .keyboardAndPointer: .hidden
        }
    }
}

/// Where the choices for each context are kept. Practice has none.
struct InputPanelStore: Sendable, Hashable {
    private final class Box: @unchecked Sendable {
        let defaults: UserDefaults
        init(_ defaults: UserDefaults) { self.defaults = defaults }
    }
    private let box: Box?

    static let heldPanelKey = "session.inputPanel.held"

    init(_ defaults: UserDefaults? = nil) { box = defaults.map(Box.init) }

    /// Two sets of preferences are the same whatever they were read from.
    static func == (_: Self, _: Self) -> Bool { true }
    func hash(into hasher: inout Hasher) {}

    private func key(_ context: InputPanelContext) -> String { "session.inputPanel.\(context.rawValue)" }

    func panel(in context: InputPanelContext) -> InputPanel? {
        box?.defaults.string(forKey: key(context)).flatMap(InputPanel.init(rawValue:))
    }

    /// Only whether the trackpad has its place there. A keyboard comes and goes.
    func remember(_ panel: InputPanel, in context: InputPanelContext) {
        guard context != .standard, panel == .trackpad || panel == .hidden else { return }
        box?.defaults.set(panel.rawValue, forKey: key(context))
    }

    private static let reachesKey = "session.keyboardHeights"
    var reaches: KeyboardReaches { KeyboardReaches(saved: box?.defaults.array(forKey: Self.reachesKey) as? [[Double]] ?? []) }
    func keep(_ reaches: KeyboardReaches) { box?.defaults.set(reaches.saved, forKey: Self.reachesKey) }

    /// The panel to come back to, which ``SessionPreferences/save(to:)`` keeps saving meanwhile.
    var heldPanel: InputPanel? { box?.defaults.string(forKey: Self.heldPanelKey).flatMap(InputPanel.init(rawValue:)) }
    func hold(_ panel: InputPanel?) { box?.defaults.set(panel?.rawValue, forKey: Self.heldPanelKey) }
}

extension SessionModel {
    /// Reported by the view layer when it appears and when the fold changes. The accessories count as they were
    /// when the session opened: one that connects later moves nothing.
    ///
    /// Folded like a laptop the lower pane has choices of its own (``setDeckDocked(_:)``).
    /// - Parameter isDiscovering: iOS may not have reported all that was attached yet.
    /// - Parameter isDocked: The deck can appear before the model has heard of the fold.
    public func setInputContext(isBook: Bool, accessories: InputAccessories, isDiscovering: Bool = false, isDocked: Bool = false) {
        let ui = uiState
        guard !computer.observeOnly else { return }
        defer { setHardwareKeyboard(accessories.contains(.keyboard)) }
        let docked = isDocked || ui.isDeckDocked
        // The laptop pane needs no provisional panel. Keep the settled devices for when it unfolds.
        if docked && isDiscovering { return }
        let isFirst = ui.openingAccessories == nil
        let opening = isFirst || ui.isOpeningUndecided ? accessories : ui.openingAccessories ?? accessories
        ui.openingAccessories = opening
        if !isDiscovering { ui.isOpeningUndecided = false }
        guard !docked else { return }
        let context = InputPanelContext(isBook: isBook, accessories: opening)
        guard isFirst || context != ui.panelContext else { return }
        if ui.panelContext == .standard { ui.standardPanel = ui.panelStore.heldPanel ?? chosenPanel }
        ui.panelContext = context
        // That was about the panel of the context before.
        ui.isKeyboardPutAway = false
        ui.panelStore.hold(context == .standard ? nil : ui.standardPanel)
        ui.applyPanel { setInputPanel(ui.panelStore.panel(in: context) ?? context.defaultPanel ?? ui.standardPanel) }
        putKeyboardAwayIfUnasked()
    }
}
