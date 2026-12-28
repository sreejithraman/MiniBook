// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import UIKit

extension View {
    /// Gives a sheet over the session the appearance the person chose, though the session itself is dark. The
    /// clock follows the sheet only where the sheet reaches under it, as on the outer display of an iPhone Duo.
    /// Everywhere else the clock stays over the session's black.
    func sessionSheetAppearance(_ colorScheme: ColorScheme, hidesStatusBar: Bool) -> some View {
        modifier(SessionSheetAppearance(colorScheme: colorScheme, hidesStatusBar: hidesStatusBar))
    }
}

private struct SessionSheetAppearance: ViewModifier {
    let colorScheme: ColorScheme
    let hidesStatusBar: Bool
    @State private var isUnderClock = false

    func body(content: Content) -> some View {
        content
            .background {
                GeometryReader { proxy in
                    Color.clear.onChange(of: !(FoldContext.occlusions(in: proxy) ?? []).isEmpty, initial: true) { _, isUnder in
                        isUnderClock = isUnder
                    }
                }
                .ignoresSafeArea()
            }
            .background { StatusBarOwner(isOwner: isUnderClock) }
            // The sheet decides this too once it has the status bar.
            .statusBarHidden(hidesStatusBar)
            .preferredColorScheme(colorScheme)
    }
}

/// Lets the sheet it is in decide how the status bar looks, instead of what is behind the sheet.
private struct StatusBarOwner: UIViewControllerRepresentable {
    let isOwner: Bool

    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) { controller.isOwner = isOwner }

    final class Controller: UIViewController {
        var isOwner = false { didSet { if isOwner != oldValue { update() } } }

        override func loadView() {
            view = UIView()
            view.isUserInteractionEnabled = false
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            update()
        }

        override func viewIsAppearing(_ animated: Bool) {
            super.viewIsAppearing(animated)
            update()
        }

        private func update() {
            var sheet: UIViewController = self
            while let parent = sheet.parent { sheet = parent }
            guard sheet !== self, sheet.presentingViewController != nil, sheet.modalPresentationCapturesStatusBarAppearance != isOwner else { return }
            sheet.modalPresentationCapturesStatusBarAppearance = isOwner
            sheet.setNeedsStatusBarAppearanceUpdate()
        }
    }
}
