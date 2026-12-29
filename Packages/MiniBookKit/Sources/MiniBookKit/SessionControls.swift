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
        public var contents: ToolbarContents

        public init(length: CGFloat, isVertical: Bool, contents: ToolbarContents) {
            self.length = length
            self.isVertical = isVertical
            self.contents = contents
        }
    }

    /// More is open, and has the keyboard.
    public private(set) var isMoreOpen = false
    /// It was opened from the row above the iOS keyboard, which goes while More is open.
    public private(set) var isMoreFromKeysRow = false
    /// The grid of Shortcuts is over the session.
    public var isShortcutsOpen: Bool { closeShortcuts != nil }
    fileprivate var closeShortcuts: (() -> Void)?
    /// The row above the iOS keyboard can turn to other pages of keys.
    public var hasKeyPages = true
    /// The width of that row, for More to know what it has in reach. The row itself goes while More is open.
    public var keysRowWidth: CGFloat = 0
    /// Of the button that opened it, on screen.
    public var moreFrame = CGRect.zero

    /// What the title bar offers while it shows.
    public var titleOffers: Set<SessionCommand> = [.connection]
    /// The title bar is hidden in the session's own layout. A sheet over it can have another size class.
    public var isTitleHidden = false

    /// A transfer failed that nobody has looked at yet. It stays marked after ``TransferQueue/activity`` has gone.
    public var hasUnreviewedTransferFailure = false

    public var toolbar: Toolbar?
    /// Of the pane below the fold, folded like a laptop.
    public var deckHeight: CGFloat?

    /// A title panel, its sheet or picker, and Shortcuts can close in either order. Each keeps the keys
    /// here until its own dismissal, even if the other one's dismissal arrives late.
    public var isLocalPanelOpen: Bool { isShortcutsOpen || hasTitlePanel }
    var hasTitlePanel: Bool { closePanel != nil }
    fileprivate var closePanel: (() -> Void)?

    /// A control of this app has the keyboard: keys must not reach the computer.
    public var hasFocus: Bool { isMoreOpen || isLocalPanelOpen }

    /// Escape, where the iOS keyboard stays up and the panel does not get it.
    public func escapeLocalPanel() { (closeShortcuts ?? closePanel)?() }

    /// What the title bar offers now.
    public var titleCommands: Set<SessionCommand> { isTitleHidden ? [] : titleOffers }

    fileprivate func openMore(fromKeysRow: Bool) {
        isMoreFromKeysRow = fromKeysRow
        isMoreOpen = true
    }

    public func closeMore() {
        if isMoreOpen { isMoreOpen = false }
    }

    private static let all = NSMapTable<SessionModel, SessionControls>.weakToStrongObjects()

    fileprivate static func of(_ session: SessionModel) -> SessionControls {
        if let controls = all.object(forKey: session) { return controls }
        let controls = SessionControls()
        all.setObject(controls, forKey: session)
        return controls
    }
}

extension SessionModel {
    public var controls: SessionControls { SessionControls.of(self) }

    /// Nothing but More may answer keys while it is open, so a key held on a hardware keyboard is let go
    /// of first: its key-up goes to More. Unused ones chosen on screen stay for the next key.
    public func openMore(fromKeysRow: Bool = false) {
        guard !controls.isMoreOpen, phase.showsRemoteDisplay else { return }
        letGoOfHardwareKeys()
        controls.openMore(fromKeysRow: fromKeysRow)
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

    /// The panels a finger held on the switch slides along: the desktop's own page leads.
    public var slidePages: [DeckPage] { (desktopPage.map { [$0] } ?? []) + [.keyboard, .trackpad] }
}
