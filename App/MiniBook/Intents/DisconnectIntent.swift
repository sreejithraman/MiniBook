// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppIntents
import Foundation

/// Ends MiniBook's session with a computer, or every open session, without opening the app.
struct DisconnectIntent: AppIntent {
    static let title = LocalizedStringResource("Disconnect", comment: "The Shortcuts action that ends MiniBook's sessions.")
    static let description = IntentDescription(
        LocalizedStringResource(
            "Ends MiniBook’s session with a computer. With no computer chosen, ends every open session.",
            comment: "What the Disconnect action does, in Shortcuts."
        )
    )
    static let supportedModes: IntentModes = .background
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(
        title: LocalizedStringResource("Computer", comment: "The computer a Shortcuts action acts on."),
        description: LocalizedStringResource("Leave empty to end whichever session is open.", comment: "Help for the Disconnect action's computer.")
    )
    var computer: ComputerEntity?

    static var parameterSummary: some ParameterSummary {
        When(\.$computer, .hasAnyValue) {
            Summary("Disconnect from \(\.$computer)")
        } otherwise: {
            Summary("Disconnect \(\.$computer)")
        }
    }

    @Dependency private var computers: ComputerIntentServices

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let name = await computers.disconnect(computer?.id)
        // Nothing open is already what was asked for.
        if let name {
            return .result(dialog: IntentDialog(LocalizedStringResource("Disconnected from \(name).", comment: "Disconnect ended the session with one computer, named.")))
        } else if let computer {
            return .result(dialog: IntentDialog(LocalizedStringResource("\(computer.name) isn’t connected.", comment: "Disconnect found no session with the computer it was asked to end one with.")))
        } else {
            return .result(dialog: IntentDialog(LocalizedStringResource("No session is open.", comment: "Disconnect found nothing to end.")))
        }
    }
}
