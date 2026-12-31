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
    /// The computer ``request(_:)`` was for, while there is unsaved work to ask about.
    public var requested: ComputerConfiguration?
    /// The views with work that could be lost, the one on top last, and what each would be lost with:
    /// a window of the library or a session, by identifier.
    private var unsavedWork: [(view: UUID, place: UUID)] = []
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

    /// Opens a session for someone outside the app's own windows: Siri, a widget or a control. With
    /// unsaved work anywhere it is up to the window in front: one with nothing to lose opens the
    /// session (``canOpenRequest(in:)``), and otherwise the view with the work asks.
    public func request(_ computer: ComputerConfiguration) {
        if unsavedWork.isEmpty || presented?.computer.id == Self.opened(computer).id {
            open(computer)
        } else {
            requested = computer
        }
    }

    public func setUnsavedWork(_ isHeld: Bool, by view: UUID, in place: UUID) {
        unsavedWork.removeAll { $0.view == view }
        if isHeld { unsavedWork.append((view, place)) }
    }

    /// Whether this view asks about ``requested``, for all the work in its place. Work in the session
    /// on screen comes first: whichever window opened another would end it.
    public func asksAboutRequest(_ view: UUID, in place: UUID) -> Bool {
        requested != nil && (place == presented?.id || !sessionHoldsUnsavedWork)
            && unsavedWork.last { $0.place == place }?.view == view
    }

    private var sessionHoldsUnsavedWork: Bool {
        presented.map { holdsUnsavedWork(in: $0.id) } ?? false
    }

    public func holdsUnsavedWork(in place: UUID) -> Bool {
        unsavedWork.contains { $0.place == place }
    }

    /// Whether a session opened from this window of the library would discard nothing. Other windows
    /// keep their unsaved work, but the session on screen ends.
    public func canOpenRequest(in window: UUID) -> Bool {
        requested != nil && !holdsUnsavedWork(in: window) && !sessionHoldsUnsavedWork
    }

    /// Opens a session with a computer and presents it; an already open one is brought back instead,
    /// and connects again if it failed or ended, as when the Mac was put to sleep from it, or once it is
    /// asleep if it is still on its way there.
    /// One with another computer ends: nothing would show it any more, and it would go on sharing
    /// the clipboard.
    /// `kind` and `advertisedName` are what an unsaved computer was seen to be nearby; a saved one's are remembered.
    @discardableResult
    public func open(_ computer: ComputerConfiguration, kind: ComputerKind? = nil, advertisedName: String? = nil) -> SessionModel {
        let computer = Self.opened(computer)
        requested = nil
        editRequest = nil
        if let existing = sessions.first(where: { $0.computer.id == computer.id }) {
            presented = existing
            switch existing.phase {
            case .failed, .ended: existing.reconnect()
            default: existing.askedForAgain()
            }
            return existing
        }
        for other in sessions { other.disconnect() }
        let dependencies = makeDependencies()
        let session = SessionModel(
            computer: computer, kind: kind, advertisedName: advertisedName, dependencies: computer.isDemo ? dependencies.forPractice() : dependencies
        )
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

    /// Open sessions show their computers as chosen now. The rest of what was edited waits for the next session.
    func showChosenKinds() {
        for session in sessions { session.showChosenKind() }
    }

    /// Ends the session with a computer, or whichever is open; returns the name of its computer.
    @discardableResult
    public func disconnect(from computer: ComputerConfiguration? = nil) -> String? {
        let id = computer.map { Self.opened($0).id }
        guard let session = sessions.first(where: { id == nil || $0.computer.id == id }) else { return nil }
        session.disconnect()
        return session.title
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
