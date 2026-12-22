// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0
// Modified 2026-12-13 for MiniBook.

public import Foundation
import Observation

/// The sessions that are open, and which one is on screen. There is one at a time: opening another
/// ends it.
@MainActor
@Observable
public final class SessionStore {
    public private(set) var sessions: [SessionModel] = []
    /// The session shown full screen over the library.
    public var presented: SessionModel?
    /// Set by a view while it holds work that opening a session would discard.
    @ObservationIgnored public var holdsUnsavedWork = false
    /// The computer ``request(_:)`` was for, while the view with the unsaved work asks about it.
    public var requested: ComputerConfiguration?
    /// A computer whose editor should open, set when a failed session asks to edit its connection.
    public var editRequest: UUID?

    @ObservationIgnored private let makeDependencies: () -> SessionModel.Dependencies
    /// Called when a session opens, whoever asked for it.
    @ObservationIgnored public var onSessionOpened: (() -> Void)?
    /// Called when a session closes, so the library can refresh thumbnails and dates.
    @ObservationIgnored public var onSessionClosed: (() -> Void)?
    /// Called when a session is left with nobody to see it (the app went to the background, or its
    /// Picture in Picture window closed there), or can be seen again. See ``hasDormantSession``.
    @ObservationIgnored public var onDormancyChanged: ((_ session: SessionModel) -> Void)?
    /// Whether a session needs time to end cleanly.
    public var hasDormantSession: Bool { sessions.contains(where: \.isDormant) }

    public init(dependencies: @escaping () -> SessionModel.Dependencies) {
        makeDependencies = dependencies
    }

    public var activeComputerIDs: Set<UUID> { Set(sessions.map(\.computer.id)) }

    public func session(id: UUID) -> SessionModel? {
        sessions.first { $0.id == id }
    }

    /// Opens a session for someone outside the app's own windows: Siri, a widget or a control. Work
    /// not saved yet is asked about first, by the view that holds it.
    public func request(_ computer: ComputerConfiguration) {
        if holdsUnsavedWork, presented == nil || presented?.computer.id != Self.opened(computer).id {
            requested = computer
        } else {
            open(computer)
        }
    }

    /// Opens a session with a computer and presents it; an already open one is brought back instead.
    /// One with another computer ends: nothing would show it any more, and it would go on sharing
    /// the clipboard.
    /// `kind` is what an unsaved computer was seen to be nearby; a saved one's is remembered.
    @discardableResult
    public func open(_ computer: ComputerConfiguration, kind: ComputerKind? = nil) -> SessionModel {
        let computer = Self.opened(computer)
        requested = nil
        if let existing = sessions.first(where: { $0.computer.id == computer.id }) {
            presented = existing
            return existing
        }
        for other in sessions { other.disconnect() }
        let dependencies = makeDependencies()
        let session = SessionModel(computer: computer, kind: kind, dependencies: computer.isDemo ? dependencies.forPractice() : dependencies)
        session.onClose = { [weak self] closed in self?.didClose(closed) }
        session.onDormancyChanged = { [weak self, weak session] in
            if let self, let session { self.onDormancyChanged?(session) }
        }
        sessions.append(session)
        presented = session
        session.start()
        onSessionOpened?()
        return session
    }

    /// Ends the session with a computer, or every session; returns the names of the computers.
    @discardableResult
    public func disconnect(from computer: ComputerConfiguration? = nil) -> [String] {
        let id = computer.map { Self.opened($0).id }
        let ending = sessions.filter { id == nil || $0.computer.id == id }
        for session in ending { session.disconnect() }
        return ending.map(\.computer.displayName)
    }

    /// What a session with `computer` is really with: the original “demo” address keeps working
    /// alongside the library's Try Demo action.
    private static func opened(_ computer: ComputerConfiguration) -> ComputerConfiguration {
        computer.isDemo || computer.isDemoAddress ? .demo : computer
    }

    // MARK: App life cycle, for every open session

    /// Call synchronously from the system's notification: drawing stops before anything is suspended.
    public func applicationWillResignActive() {
        for session in sessions { session.sceneDidResignActive() }
    }

    public func applicationDidEnterBackground() {
        for session in sessions { session.sceneDidEnterBackground() }
    }

    public func applicationWillEnterForeground() {
        for session in sessions { session.sceneWillEnterForeground() }
    }

    public func applicationDidBecomeActive() {
        for session in sessions { session.sceneDidBecomeActive() }
    }

    public func deviceLockChanged(isLocked: Bool) {
        for session in sessions { session.deviceLockChanged(isLocked: isLocked) }
    }

    /// The background grace period is over: see ``SessionModel/backgroundTimeExpired()``. Returns
    /// once every session has ended cleanly.
    public func backgroundTimeExpired() async {
        for session in sessions { await session.backgroundTimeExpired() }
    }

    private func didClose(_ session: SessionModel) {
        sessions.removeAll { $0.id == session.id }
        if presented?.id == session.id { presented = nil }
        if session.wantsEditor, !session.computer.isDemo { editRequest = session.computer.id }
        onSessionClosed?()
    }
}
