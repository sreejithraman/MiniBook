// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import RemoteDesktopInteraction
import SwiftUI
import TipKit
import UIKit

/// A trackpad in the place of the system keyboard, under the row of Mac keys and as tall as the keyboard was.
/// UIKit swaps one for the other without closing either, so neither the row nor the desktop moves.
final class KeyboardTrackpadView: UIInputView {
    private let host: UIHostingController<KeyboardTrackpad>
    private var heightConstraint: NSLayoutConstraint?

    var height: CGFloat {
        didSet { if height != oldValue { heightConstraint?.constant = height } }
    }

    init(session: SessionModel, height: CGFloat) {
        self.height = height
        host = UIHostingController(rootView: KeyboardTrackpad(session: session))
        super.init(frame: CGRect(x: 0, y: 0, width: 320, height: height), inputViewStyle: .keyboard)
        allowsSelfSizing = true
        translatesAutoresizingMaskIntoConstraints = false
        let constraint = heightAnchor.constraint(equalToConstant: height)
        constraint.priority = UILayoutPriority(999)
        constraint.isActive = true
        heightConstraint = constraint
        host.view.backgroundColor = .clear
        host.safeAreaRegions = []
        addSubview(host.view)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // As wide as the keyboard, but for what its window keeps free at the sides.
        let insets = KeyboardAccessoryView.insets(of: self, session: host.rootView.session)
        host.view.frame = CGRect(x: insets.left, y: 0, width: max(0, bounds.width - insets.left - insets.right), height: bounds.height)
    }
}

struct KeyboardTrackpad: View {
    let session: SessionModel

    var body: some View {
        let hasTip = session.trackpadPage.isAboveTrackpad
        GeometryReader { proxy in
            let size = ViewSize(width: proxy.size.width, height: proxy.size.height)
            // A wider bar has Shift and Paste itself, and stays put.
            let shared = session.uiState.hasSharedKeys ? SharedKeyLayout(width: size.width) : nil
            let layout = shared == nil ? DeckLayout(in: size) : DeckLayout(sharedKeysIn: size)
            ZStack(alignment: .topLeading) {
                // The corners below follow the screen's own.
                TrackpadSurface(hasHint: !hasTip, bottomRadius: UIDevice.current.userInterfaceIdiom == .phone ? 36 : nil,
                                notch: shared?.notch)
                if shared != nil { SharedPadKeys(session: session, layout: layout) }
                InputCapture(
                    session: session,
                    surface: .deck,
                    accessibilityLabel: String(localized: "Trackpad"),
                    accessibilityHint: String(localized: "Tap to click. Tap with two fingers to right-click. Slide two fingers to scroll."),
                    deckLayout: layout,
                    deckShowsKeys: shared != nil,
                    trackpadFrames: shared == nil ? [CGRect(origin: .zero, size: proxy.size)] : layout.trackpadRegions.prefix(1).map(CGRect.init),
                    isInKeyboard: true
                )
                if let shared { SharedPadPaste(session: session, layout: layout).placed(at: shared.paste) }
            }
            .coordinateSpace(SharedPadKeys.space)
            // Shift and Paste are where the keyboard's row has them.
            .environment(\.layoutDirection, .leftToRight)
            .overlay(alignment: .top) {
                if hasTip {
                    TipView(PanelHoldTip(page: session.trackpadPage))
                        .frame(maxWidth: 340)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(8)
                        .padding(.top, shared == nil ? 0 : SharedKeyLayout.height)
                }
            }
        }
        .padding(.horizontal, SharedKeyLayout.sideMargin)
        .padding(.top, SharedKeyLayout.topMargin)
        .padding(.bottom, 12)
        .environment(\.colorScheme, .dark)
        .environment(\.sessionAccent, session.accent)
    }
}

/// For whoever used the map or the apps last. They are not on the toolbar while its row of keys is shown.
struct PanelHoldTip: Tip {
    let page: DeckPage

    var title: Text { page == .apps ? Text("Slide to Apps") : Text("Slide to Workspaces") }
    /// True for a bar with one button for the panels and for one with a button for each.
    var message: Text? {
        page == .apps ? Text("Touch and hold the keyboard button above, slide to Apps, then let go.")
            : Text("Touch and hold the keyboard button above, slide to Workspaces, then let go.")
    }
}
