// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import SwiftUI

/// What a view with unsaved work needs to ask about it when Siri, a widget or a control wants to
/// connect to another computer.
struct UnsavedWorkContext {
    let sessions: SessionStore
    /// What the work would be lost with: the library's window, or the session.
    let place: UUID
    /// Closes what the window shows, unsaved work included, and connects.
    let discardAndConnect: (ComputerConfiguration) -> Void
}

extension EnvironmentValues {
    @Entry var unsavedWorkContext: UnsavedWorkContext?
}

extension View {
    /// Marks a view that holds work connecting to another computer would discard. When Siri, a widget
    /// or a control asks for one meanwhile, the view asks before anything is lost.
    func holdsUnsavedWork(_ hasUnsavedWork: Bool) -> some View {
        modifier(UnsavedWork(hasUnsavedWork: hasUnsavedWork))
    }
}

private struct UnsavedWork: ViewModifier {
    var hasUnsavedWork: Bool
    @State private var id = UUID()
    @Environment(\.unsavedWorkContext) private var context

    func body(content: Content) -> some View {
        content
            .onChange(of: hasUnsavedWork, initial: true) { _, isHeld in register(isHeld) }
            .onDisappear { register(false) }
            // Without the computer's name: an alert on screen would keep it when another is asked for.
            .alert("Discard your changes and connect?", isPresented: .constant(asks)) {
                Button("Discard and Connect", role: .destructive) {
                    if let context, let computer = context.sessions.requested { context.discardAndConnect(computer) }
                }
                Button("Keep Editing", role: .cancel) { context?.sessions.requested = nil }
            }
    }

    private var asks: Bool {
        guard let context else { return false }
        return context.sessions.asksAboutRequest(id, in: context.place)
    }

    private func register(_ isHeld: Bool) {
        guard let context else { return }
        context.sessions.setUnsavedWork(isHeld, by: id, in: context.place)
    }
}
