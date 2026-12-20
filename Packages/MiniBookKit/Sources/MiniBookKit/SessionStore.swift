// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0
// Modified 2026-12-13 for MiniBook.

public import Foundation
import Observation

/// The sessions that are open, and which one is on screen.
@MainActor
@Observable
public final class SessionStore {
    public private(set) var sessions: [SessionModel] = []
    /// The session shown full screen over the library.
    public var presented: SessionModel?
    /// A computer whose editor should open, set when a failed session asks to edit its connection.
    public var editRequest: UUID?

    @ObservationIgnored private let makeDependencies: () -> SessionModel.Dependencies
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

    /// Opens a session with a computer and presents it; an already open one is brought back instead.
    /// `kind` is what an unsaved computer was seen to be nearby; a saved one's is remembered.
    @discardableResult
    public func open(_ computer: ComputerConfiguration, kind: ComputerKind? = nil) -> SessionModel {
        // Keep the original “demo” address working alongside the library's Try Demo action.
        let computer = computer.isDemo || computer.isDemoAddress ? .demo : computer
        if let existing = sessions.first(where: { $0.computer.id == computer.id }) {
            presented = existing
            return existing
        }
        let dependencies = makeDependencies()
        let session = SessionModel(computer: computer, kind: kind, dependencies: computer.isDemo ? dependencies.forPractice() : dependencies)
        session.onClose = { [weak self] closed in self?.didClose(closed) }
        session.onDormancyChanged = { [weak self, weak session] in
            if let self, let session { self.onDormancyChanged?(session) }
        }
        sessions.append(session)
        presented = session
        session.start()
        return session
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
