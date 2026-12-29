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
    weak var sharedRow: UIView? {
        didSet { setNeedsLayout() }
    }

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

    override func didMoveToWindow() {
        super.didMoveToWindow()
        setNeedsLayout()
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let session = host.rootView.session
        let insets = KeyboardAccessoryView.insets(of: self, session: session)
        let frame = CGRect(x: bounds.minX + insets.left, y: bounds.minY,
                           width: max(0, bounds.width - insets.left - insets.right), height: bounds.height)
        host.view.frame = frame
        let margins = session.uiState.hasSharedKeys ? keyInsets(in: frame) : .zero
        if host.rootView.keyInsets != margins { host.rootView.keyInsets = margins }
    }

    /// The accessory and input view of this responder can have different UIScreen instances.
    /// Map the hidden row through each window's own screen origin. Only the keys follow the row.
    private func keyInsets(in frame: CGRect) -> UIEdgeInsets {
        guard let sharedRow, let source = sharedRow.window?.screen.coordinateSpace,
              let target = window?.screen.coordinateSpace, !sharedRow.bounds.isEmpty else { return .zero }
        let span = sharedRow.convert(sharedRow.bounds, to: source)
            .offsetBy(dx: target.bounds.minX - source.bounds.minX, dy: target.bounds.minY - source.bounds.minY)
        let row = convert(span, from: target)
        let left = max(frame.minX, row.minX), right = min(frame.maxX, row.maxX)
        guard right - left >= SharedKeyLayout.minimumPadWidth + 2 * SharedKeyLayout.sideMargin else { return .zero }
        return UIEdgeInsets(top: 0, left: left - frame.minX, bottom: 0, right: frame.maxX - right)
    }
}

struct KeyboardTrackpad: View {
    let session: SessionModel
    var keyInsets: UIEdgeInsets = .zero

    var body: some View {
        let hasTip = session.trackpadPage.isAboveTrackpad
        GeometryReader { proxy in
            let size = ViewSize(width: proxy.size.width, height: proxy.size.height)
            // A wider bar has Shift and Paste itself, and stays put.
            let shared = session.uiState.hasSharedKeys
                ? SharedKeyLayout(width: size.width - keyInsets.left - keyInsets.right, originX: keyInsets.left,
                                  showsPaste: session.offersDevicePaste) : nil
            let layout = shared.map { DeckLayout(sharedKeysIn: size, row: $0) } ?? DeckLayout(in: size)
            let notch = shared?.notch(in: size.width)
            ZStack(alignment: .topLeading) {
                // The corners below follow the screen's own.
                TrackpadSurface(hasHint: !hasTip, bottomRadius: UIDevice.current.userInterfaceIdiom == .phone ? 36 : nil,
                                notch: notch?.size, afterNotch: notch.map { size.width - $0.maxX } ?? 0)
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
                if let shared, shared.showsPaste { SharedPadPaste(session: session, layout: layout).placed(at: shared.paste) }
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
