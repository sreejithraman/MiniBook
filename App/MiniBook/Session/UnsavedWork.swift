// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import SwiftUI

extension View {
    /// Marks a view that holds work connecting to another computer would discard. When Siri, a widget
    /// or a control asks for one meanwhile, the view asks before anything is lost.
    func holdsUnsavedWork(_ hasUnsavedWork: Bool) -> some View {
        modifier(UnsavedWork(hasUnsavedWork: hasUnsavedWork))
    }
}

private struct UnsavedWork: ViewModifier {
    var hasUnsavedWork: Bool
    @Environment(SessionStore.self) private var sessions: SessionStore?

    func body(content: Content) -> some View {
        content
            .onChange(of: hasUnsavedWork, initial: true) { _, holds in sessions?.holdsUnsavedWork = holds }
            .onDisappear { sessions?.holdsUnsavedWork = false }
            .alert(
                "Discard your changes and connect to \(sessions?.requested?.displayName ?? "")?",
                isPresented: Binding { hasUnsavedWork && sessions?.requested != nil } set: { if !$0 { sessions?.requested = nil } },
                presenting: sessions?.requested
            ) { computer in
                Button("Discard and Connect", role: .destructive) { sessions?.open(computer) }
                Button("Keep Editing", role: .cancel) {}
            }
    }
}
