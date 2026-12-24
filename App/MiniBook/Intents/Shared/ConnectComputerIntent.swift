// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: GPL-3.0-or-later
//
// Built into the app and the widget extension. Both declare these intents so that a widget or control
// can offer them; the system runs them in the app, since they open it.

import AppIntents
import Foundation

/// Opens MiniBook and connects to a saved computer, or brings its open session back.
struct ConnectComputerIntent: OpenIntent {
    static let title = LocalizedStringResource("Connect to Computer", comment: "The Shortcuts action that connects to a saved computer.")
    static let description = IntentDescription(
        LocalizedStringResource("Opens MiniBook and connects to a saved computer.", comment: "What the Connect to Computer action does, in Shortcuts.")
    )
    static let supportedModes: IntentModes = .foreground(.immediate)
    /// Its picture of the computer's screen opens with it.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(
        title: LocalizedStringResource("Computer", comment: "The computer a Shortcuts action acts on."),
        // Also what someone reads when the computer they chose has been deleted: iOS asks for another.
        requestValueDialog: IntentDialog(LocalizedStringResource("Choose a computer that’s saved in MiniBook.", comment: "Siri or Shortcuts asks which computer to connect to, because none was chosen or the chosen one was deleted."))
    )
    var target: ComputerEntity

    static var parameterSummary: some ParameterSummary {
        Summary("Connect to \(\.$target)")
    }

    @Dependency private var computers: ComputerIntentServices

    init() {}

    init(computer: ComputerEntity) {
        target = computer
    }

    func perform() async throws -> some IntentResult {
        try await computers.connect(target.id)
        return .result()
    }
}

/// What a Connect control does: connects to its computer, or opens MiniBook at the library while it
/// has none chosen. A control has one action type whatever its configuration, so this one takes
/// either.
struct ControlConnectIntent: AppIntent {
    static let title = LocalizedStringResource("Connect to Computer", comment: "The Shortcuts action that connects to a saved computer.")
    static let supportedModes: IntentModes = .foreground(.immediate)
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    static let isDiscoverable = false

    @Parameter(title: LocalizedStringResource("Computer", comment: "The computer a Shortcuts action acts on."))
    var computer: ComputerEntity?

    @Dependency private var computers: ComputerIntentServices

    init() {}

    init(computer: ComputerEntity?) {
        self.computer = computer
    }

    func perform() async throws -> some IntentResult {
        if let computer { try await computers.connect(computer.id) }
        return .result()
    }
}
