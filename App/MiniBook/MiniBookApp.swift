// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import AppIntents
import SwiftUI
import TipKit
import UIKit
import MiniBookKit

@main
struct MiniBookApp: App {
    @State private var bootstrap: Bootstrap

    init() {
        let bootstrap = Bootstrap()
        _bootstrap = State(initialValue: bootstrap)
        // Before any intent runs: Siri and Shortcuts may launch the app only to perform one.
        let services = ComputerIntentServices.app(bootstrap)
        AppDependencyManager.shared.add(dependency: services)
    }

    var body: some Scene {
        WindowGroup(id: "library") {
            RootView(bootstrap: bootstrap) { environment in
                LibraryView(environment: environment)
            }
            // Main window only: an attached monitor belongs to the app, not to a window.
            .modifier(ExternalDisplayAccessory(controller: .shared))
        }
        .commands { MiniBookCommands() }

        WindowGroup(id: "session", for: SessionWindowID.self) { $window in
            RootView(bootstrap: bootstrap) { environment in
                SessionWindow(environment: environment, window: window)
            }
        }
    }
}

@MainActor
@Observable
final class Bootstrap {
    private(set) var environment: AppEnvironment?
    private var starting: Task<Void, Never>?
    private var lifecycle: SessionLifecycle?
    /// Shares the saved computers with the widgets, controls and Siri.
    private var publisher: ComputerDirectoryPublisher?
    private let store = ComputerStore()

    /// Makes the environment, once; a later call waits for the first to finish. The first window
    /// calls it, or an intent the app was launched for.
    func start() async {
        if starting == nil { starting = Task { await makeEnvironment() } }
        await starting?.value
    }

    /// The saved computers. Siri and Shortcuts may launch the app in the background only to ask for
    /// them, so this does without the environment, unless the computers are simulated along with it.
    func directory() async -> ComputerDirectory {
        if LaunchOptions(arguments: ProcessInfo.processInfo.arguments).isSimulated { await start() }
        let repository = try? environment?.repository ?? store.repository()
        return (try? repository?.directory()) ?? ComputerDirectory()
    }

    private func makeEnvironment() async {
        LegacyExternalDisplayHost.shared.start()
        let environment = await AppEnvironment.make(arguments: ProcessInfo.processInfo.arguments, pasteboard: SystemPasteboard(), store: store)
        if environment.options.isUITestMode {
            UIView.setAnimationsEnabled(false)
            // Each UI test starts from a first launch, tips included.
            try? Tips.resetDatastore()
        }
        try? Tips.configure([.displayFrequency(.immediate)])
        ExternalDisplayController.shared.preferredModeOverride = environment.options.externalDisplayMode
        lifecycle = SessionLifecycle(sessions: environment.sessions)
        PictureInPictureCoordinator.shared.sessions = environment.sessions
        // Not a simulated library, nor the empty one that stands in for one that could not be opened.
        if environment.repository.isPersistent {
            publisher = .app(repository: environment.repository)
        }
        self.environment = environment
        if environment.options.autoConnect {
            environment.sessions.open(environment.autoConnectComputer)
        }
    }
}

/// Forwards app lifecycle notifications to the open sessions and holds a background grace period
/// for them.
///
/// Handled synchronously on the posting thread: drawing has to stop before the system suspends
/// anything (see ``SessionModel/sceneDidResignActive()``), which SwiftUI's scene phase, delivered
/// on a later update, cannot promise.
@MainActor
private final class SessionLifecycle {
    private let sessions: SessionStore
    private var observers: [any NSObjectProtocol] = []
    private var backgroundTask = UIBackgroundTaskIdentifier.invalid
    private var graceTimer: Task<Void, Never>?
    /// Counts grace periods begun and called off, so that what is left of an old one does nothing.
    private var gracePeriods = 0
    /// iOS allows about 30 s of background work; sessions end earlier so their goodbyes reach the Mac.
    private static let gracePeriod = 25.0
    private static let goodbyeTime = 5.0

    init(sessions: SessionStore) {
        self.sessions = sessions
        let center = NotificationCenter.default
        let handlers: [(Notification.Name, @MainActor (SessionLifecycle) -> Void)] = [
            (UIApplication.willResignActiveNotification, { $0.sessions.applicationWillResignActive() }),
            (UIApplication.didEnterBackgroundNotification, { $0.sessions.applicationDidEnterBackground() }),
            (UIApplication.willEnterForegroundNotification, { $0.willEnterForeground() }),
            (UIApplication.didBecomeActiveNotification, { $0.sessions.applicationDidBecomeActive() }),
            (UIApplication.protectedDataWillBecomeUnavailableNotification, { $0.sessions.deviceLockChanged(isLocked: true) }),
            (UIApplication.protectedDataDidBecomeAvailableNotification, { $0.sessions.deviceLockChanged(isLocked: false) }),
        ]
        sessions.onDormancyChanged = { [weak self] in self?.dormancyChanged(of: $0) }
        for (name, handler) in handlers {
            observers.append(center.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                // UIApplication posts these on the main thread.
                MainActor.assumeIsolated {
                    if let self { handler(self) }
                }
            })
        }
    }

    /// Keeps the sessions nobody can see connected (suspended) for a grace period, then ends them
    /// cleanly; they reconnect when the app returns. One in Picture in Picture needs none until its
    /// window closes, and then gets a period of its own.
    private func dormancyChanged(of session: SessionModel) {
        if session.isDormant {
            beginGracePeriod()
        } else if !sessions.hasDormantSession {
            endGracePeriod()
        }
    }

    private func beginGracePeriod() {
        let earlier = backgroundTask
        graceTimer?.cancel()
        gracePeriods += 1
        let period = gracePeriods
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Screen sharing session") { [weak self] in
            MainActor.assumeIsolated { self?.graceEnded(period, waitingForGoodbyes: false) }
        }
        if earlier != .invalid { UIApplication.shared.endBackgroundTask(earlier) }
        guard backgroundTask != .invalid else {
            // No time to be had: the app may be suspended at any moment.
            graceEnded(period, waitingForGoodbyes: false)
            return
        }
        let remaining = UIApplication.shared.backgroundTimeRemaining - Self.goodbyeTime
        graceTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, min(Self.gracePeriod, remaining))))
            guard !Task.isCancelled else { return }
            self?.graceEnded(period, waitingForGoodbyes: true)
        }
    }

    private func endGracePeriod() {
        graceTimer?.cancel()
        graceTimer = nil
        gracePeriods += 1
        endBackgroundTask()
    }

    private func willEnterForeground() {
        endGracePeriod()
        sessions.applicationWillEnterForeground()
    }

    /// Ends the sessions, unless another period has begun or this one was called off since. From the
    /// system's expiration handler there is no time left to wait for them: the background task ends
    /// at once.
    private func graceEnded(_ period: Int, waitingForGoodbyes: Bool) {
        guard period == gracePeriods else { return }
        graceTimer?.cancel()
        graceTimer = nil
        let ending = Task { [weak self, sessions] in
            guard self?.gracePeriods == period else { return }
            await sessions.backgroundTimeExpired()
        }
        guard waitingForGoodbyes else {
            endBackgroundTask()
            return
        }
        Task { [weak self] in
            await ending.value
            guard let self, self.gracePeriods == period else { return }
            self.endBackgroundTask()
        }
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }
}

private struct RootView<Content: View>: View {
    let bootstrap: Bootstrap
    @ViewBuilder var content: (AppEnvironment) -> Content

    var body: some View {
        Group {
            if let environment = bootstrap.environment {
                content(environment)
                    .defaultAppStorage(environment.defaults)
                    .environment(\.launchOptions, environment.options)
                    .preferredColorScheme(environment.options.appearance.map { $0 == .dark ? .dark : .light })
                    .transaction { transaction in
                        if environment.options.isUITestMode { transaction.disablesAnimations = true }
                    }
            } else {
                Color(uiColor: .systemBackground).ignoresSafeArea()
            }
        }
        .task { await bootstrap.start() }
        #if DEBUG
        .task {
            if ProcessInfo.processInfo.arguments.contains("-MiniBookMeasurePasteboard") { await PasteboardMeasurement.run() }
        }
        #endif
    }
}

/// The content of a session window: the session it names, or a note that it is gone.
private struct SessionWindow: View {
    let environment: AppEnvironment
    let window: SessionWindowID?
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.scenePhase) private var scenePhase

    /// Whether someone waits for the library: to show a session, or to ask before it opens one.
    private var libraryIsNeeded: Bool {
        environment.options.isUITestMode || environment.sessions.presented != nil || environment.sessions.requested != nil
    }

    var body: some View {
        if let window, environment.sessions.session(id: window.sessionID) != nil {
            // The session itself stays in the main window; this one shows another of its displays.
            DisplayWindowContent(controller: .shared)
        } else {
            ContentUnavailableView("Session Ended", systemImage: "display", description: Text("This session is no longer open."))
                // Active, so that it is not taken for the window behind.
                .onChange(of: scenePhase == .active && libraryIsNeeded, initial: true) { _, givesWay in
                    if givesWay { giveWayToTheLibrary() }
                }
        }
    }

    /// The library shows sessions, and this window may be the only one on screen: when Siri, a widget
    /// or a control opens a session, or in a UI test, which starts from a first launch although the
    /// system restores a display window an earlier test opened, in front of the library's.
    private func giveWayToTheLibrary() {
        let application = UIApplication.shared
        let onScreen = application.connectedScenes.filter {
            $0.session.role == .windowApplication && [.foregroundActive, .foregroundInactive].contains($0.activationState)
        }
        guard onScreen.count < 2 else { return }
        let behind = application.openSessions.first { session in
            guard let state = session.scene?.activationState else { return true }
            return state == .background || state == .unattached
        }
        if let library = behind {
            application.activateSceneSession(for: UISceneSessionActivationRequest(session: library))
        } else {
            openWindow(id: "library")
        }
        dismissWindow()
    }
}

extension EnvironmentValues {
    /// What the launch arguments asked for (UI-test mode, fold override).
    @Entry var launchOptions = LaunchOptions()
}
