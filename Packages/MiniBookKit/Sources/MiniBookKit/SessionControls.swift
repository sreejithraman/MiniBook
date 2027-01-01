// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

public import Foundation
import Observation

/// What a session's own controls are doing, apart from what they do to the computer: whether More is open,
/// which commands the title bar has, and the room the toolbar has now.
@MainActor
@Observable
public final class SessionControls {
    /// The room and the contents of the toolbar on screen, for the editor to show what a change comes to.
    public struct Toolbar: Hashable, Sendable {
        public var length: CGFloat
        public var isVertical: Bool
        public var plan: ToolbarPlan
        public var contents: ToolbarContents

        public init(length: CGFloat, isVertical: Bool, plan: ToolbarPlan, contents: ToolbarContents) {
            self.length = length
            self.isVertical = isVertical
            self.plan = plan
            self.contents = contents
        }
    }

    private let ui: SessionUIState

    fileprivate init(_ ui: SessionUIState) { self.ui = ui }

    /// More has the panels' place, and the keyboard.
    public var isMoreOpen: Bool { ui.isMoreOpen }
    /// What there is on the toolbar and not in More.
    public var morePlan = ToolbarPlan()
    /// The grid of Shortcuts is over the session.
    public var isShortcutsOpen: Bool { closeShortcuts != nil }
    fileprivate var closeShortcuts: (() -> Void)?

    /// What the title bar offers while it shows.
    public var titleOffers: Set<SessionCommand> = [.connection]
    /// The title bar's buttons would be in the column beside the camera, which is the toolbar's: a shut iPhone Duo.
    public var isTitleInColumn = false
    /// The title bar is hidden in the session's own layout. A sheet over it can have another size class.
    public var isTitleHidden = false

    /// A transfer failed that nobody has looked at yet. It stays marked after ``TransferQueue/activity`` has gone.
    public var hasUnreviewedTransferFailure = false

    public var toolbar: Toolbar?
    @ObservationIgnored var hadToolbarNudge = false
    /// Of the pane below the fold, folded like a laptop.
    public var deckHeight: CGFloat?

    /// A title panel, its sheet or picker, and Shortcuts can close in either order. Each keeps the keys
    /// here until its own dismissal, even if the other one's dismissal arrives late.
    public var isLocalPanelOpen: Bool { isShortcutsOpen || hasTitlePanel }
    var hasTitlePanel: Bool { closePanel != nil }
    fileprivate var closePanel: (() -> Void)?

    /// A control of this app has the keyboard: keys must not reach the computer.
    public var hasFocus: Bool { isMoreOpen || isLocalPanelOpen }

    /// Escape, where the panel does not get it itself. What is in front goes first.
    public func escapeLocalPanel() { (closeShortcuts ?? closePanel ?? { self.closeMore() })() }

    /// What the title bar offers now.
    public var titleCommands: Set<SessionCommand> { isTitleHidden ? [] : titleOffers }

    /// Changes when VoiceOver goes back to More's button: not when something else took More's place.
    public private(set) var moreReturns = 0

    /// The panel that was open before is there again.
    public func closeMore() {
        guard ui.isMoreOpen else { return }
        ui.isMoreOpen = false
        moreReturns += 1
    }

    /// The system keyboard covers it, or does not come.
    public func moreGaveWay() {
        if ui.isMoreGivingWay { ui.isMoreGivingWay = false }
    }

    /// Closes it at once, where nothing comes up over it.
    public func dropMore() {
        if ui.isMoreOpen { ui.isMoreOpen = false }
        moreGaveWay()
    }

    private static let all = NSMapTable<SessionModel, SessionControls>.weakToStrongObjects()

    fileprivate static func of(_ session: SessionModel) -> SessionControls {
        if let controls = all.object(forKey: session) { return controls }
        let controls = SessionControls(session.uiState)
        all.setObject(controls, forKey: session)
        return controls
    }
}

extension SessionModel {
    public var controls: SessionControls { SessionControls.of(self) }

    /// Nothing but More may answer keys while it is open, so a key held on a hardware keyboard is let go
    /// of first: its key-up goes to More. Unused ones chosen on screen stay for the next key.
    public func openMore() {
        guard !controls.isMoreOpen, phase.showsRemoteDisplay else { return }
        letGoOfHardwareKeys()
        cancelGestures()
        uiState.isMoreOpen = true
    }

    /// Keys stay on this device while a panel of the title bar is open, also those of the iOS keyboard, which
    /// stays where it is.
    public func setLocalPanelOpen(_ isOpen: Bool, onEscape: @escaping () -> Void = {}) {
        if isOpen && !controls.isLocalPanelOpen { takeLocalPanelFocus() }
        controls.closePanel = isOpen ? onEscape : nil
    }

    /// Not Secure has to stay in sight. The title says so while it shows.
    public var marksMoreAsNotSecure: Bool {
        controls.isTitleHidden && !computer.isDemo && info != nil && !isSessionEncrypted
    }

    /// More leads to the transfers and shows how they go: the title's Files does while the title has it.
    public var marksMoreWithTransfers: Bool {
        (transfers.hasActivity || controls.hasUnreviewedTransferFailure) && !controls.titleCommands.contains(.files)
    }

    /// Keys stay on this device while the grid of Shortcuts is open, as they do for More.
    /// Over the iOS keyboard it leaves that up, and `onEscape` closes it.
    public func setShortcutsOpen(_ isOpen: Bool, onEscape: @escaping () -> Void = {}) {
        if isOpen && !controls.isLocalPanelOpen { takeLocalPanelFocus() }
        controls.closeShortcuts = isOpen ? onEscape : nil
    }

    /// The panel on screen, which More is in the place of while it is open.
    public var shownPage: DeckPage? { uiState.isMoreOpen ? nil : deckPage }

    /// The panels in the toolbar's order: the desktop's own page leads.
    public var panelPages: [DeckPage] { (desktopPage.map { [$0] } ?? []) + [.keyboard, .trackpad] }
}
