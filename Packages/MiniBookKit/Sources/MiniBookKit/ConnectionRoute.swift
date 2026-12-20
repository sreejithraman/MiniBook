// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import Synchronization

/// One of the addresses a computer may be reached at.
///
/// All of them are the same computer to the user, with one account and password, filed under the
/// address it was saved with. Whatever answers at another address therefore has to prove that it
/// knows that password, over an encrypted connection, before it is given anything; what cannot is
/// passed over.
struct ConnectionRoute: Sendable, Hashable {
    enum Kind: Sendable, Hashable {
        /// Where the computer was found on this network.
        case nearby
        /// The address it was saved with.
        case saved
        /// Its ``ComputerConfiguration/awayHost``.
        case away
    }

    var kind: Kind
    /// The computer, at this address.
    var configuration: ComputerConfiguration

    /// The options for a session at this address.
    func options(_ options: SessionOptions, allowsUnverifiedIdentity: Bool) -> SessionOptions {
        guard kind != .saved, !allowsUnverifiedIdentity else { return options }
        var options = options
        options.requiresServerAuthentication = true
        options.requiresEncryption = true
        return options
    }
}

extension ComputerConfiguration {
    /// The addresses to try, best first. `nearby` is where the computer seems to be on this network.
    func routes(nearby: Endpoint?) -> [ConnectionRoute] {
        let saved = ConnectionRoute(kind: .saved, configuration: self)
        guard !tunnel.isEnabled, !isDemo else { return [saved] }
        var routes: [ConnectionRoute] = []
        func add(_ kind: ConnectionRoute.Kind, _ endpoint: Endpoint) {
            guard !endpoint.host.isEmpty, !routes.contains(where: { Self.route(to: $0.configuration.endpoint) == Self.route(to: endpoint) }) else { return }
            var configuration = self
            configuration.name = displayName
            configuration.host = endpoint.host
            configuration.port = endpoint.port
            routes.append(ConnectionRoute(kind: kind, configuration: configuration))
        }
        routes.append(saved)
        add(.away, Endpoint(host: awayHost, port: endpoint.port))
        // Added last, so that an address the user entered is never taken for the nearby one.
        if let nearby {
            add(.nearby, nearby)
            if routes.last?.kind == .nearby { routes.insert(routes.removeLast(), at: 0) }
        }
        return routes
    }
}

/// Connects to a computer at whichever of its addresses works.
struct RouteConnector: Sendable {
    /// How long an address has to answer before the next one is tried alongside it. At home the
    /// near address answers well within it.
    static let headStart: Duration = .milliseconds(500)

    var ladder: ConnectionLadder
    var network: NetworkSurroundings
    var clock: any AppClock
    /// The user agreed to connect although the computer cannot prove its identity.
    var allowsUnverifiedIdentity = false
    var ownStream: OwnStreamWait?

    struct Connection: Sendable {
        var outcome: ConnectionLadder.Outcome
        var route: ConnectionRoute
    }

    struct Result: Sendable {
        var connection: Swift.Result<Connection, ConnectionFailure>
        /// Something nearby answered to the computer's name but was not accepted as the computer.
        var nearbyWasRefused = false
    }

    /// With a single route this is the ladder's own attempt. With several, the first to accept a
    /// TCP connection is used, and one that turns out not to lead to the computer gives way to the rest.
    func connect(
        over routes: [ConnectionRoute], options: SessionOptions, isFirstContact: Bool,
        prompts: any PromptHandler & SecretAccessHolder, progress: @escaping @Sendable (ConnectionPhase) -> Void
    ) async -> Result {
        var remaining = routes
        var failures: [(route: ConnectionRoute, failure: ConnectionFailure)] = []
        var nearbyWasRefused = false
        attempts: while let first = remaining.first {
            var route = first
            if remaining.count > 1 {
                progress(.reachingHost)
                let race = await firstReachable(of: remaining)
                // What did not answer just now is not asked again.
                failures += race.failures
                remaining.removeAll { route in race.failures.contains { $0.route == route } }
                guard let reached = race.reached else { break attempts }
                route = reached
            }
            let nearbyPrompts = route.kind == .nearby ? NearbyRoutePrompts(base: prompts) : nil
            let failure: ConnectionFailure
            do throws(ConnectionFailure) {
                let outcome = try await ladder.connect(
                    to: route.configuration, options: route.options(options, allowsUnverifiedIdentity: allowsUnverifiedIdentity),
                    // Only the saved address can introduce a computer as something other than a Mac.
                    isFirstContact: isFirstContact && route.kind == .saved, ownStream: ownStream,
                    prompts: nearbyPrompts ?? prompts, progress: progress
                )
                return Result(connection: .success(Connection(outcome: outcome, route: route)), nearbyWasRefused: nearbyWasRefused)
            } catch {
                failure = error
            }
            let wasDeclined = nearbyPrompts?.declinedRetry ?? false
            if Task.isCancelled || (failure == .cancelled && !wasDeclined) {
                return Result(connection: .failure(.cancelled), nearbyWasRefused: nearbyWasRefused)
            }
            if route.kind == .nearby, !failure.isFailureToReachHost { nearbyWasRefused = true }
            failures.append((route, failure))
            guard givesWay(route, after: failure) else { break }
            remaining.removeAll { $0 == route }
        }
        return Result(connection: .failure(Task.isCancelled ? .cancelled : Self.failureToShow(failures)), nearbyWasRefused: nearbyWasRefused)
    }

    /// Whether another address may still lead to the computer.
    private func givesWay(_ route: ConnectionRoute, after failure: ConnectionFailure) -> Bool {
        if route.kind == .nearby { return true }
        switch failure {
        case .localNetworkDenied: return true
        case _ where failure.isFailureToReachHost: return true
        case .unsupportedServer, .otherProtocol, .protocolViolation, .serverNotAuthenticated, .identityUnverifiable, .notEncrypted:
            // Another machine has this address here. The next one has to prove that it is the
            // computer, unless the user waived that: then nothing more is tried.
            return !allowsUnverifiedIdentity
        default: return false
        }
    }

    /// What to tell the user when no address worked: what answered says more than what did not,
    /// and the address they saved more than the others.
    private static func failureToShow(_ failures: [(route: ConnectionRoute, failure: ConnectionFailure)]) -> ConnectionFailure {
        let entered = failures.filter { $0.route.kind != .nearby }.sorted { $0.route.kind == .saved && $1.route.kind != .saved }
        guard let shown = entered.first(where: { !$0.failure.isFailureToReachHost && $0.failure != .localNetworkDenied }) ?? entered.first else {
            return failures.last?.failure ?? .cancelled
        }
        if shown.route.kind == .away, case .identityUnverifiable = shown.failure {
            let computer = shown.route.configuration
            return .identityUnverifiable(detail: String(localized: "What answered at “\(computer.host)” can’t prove that it’s “\(computer.displayName)”. Your password wasn’t sent.", bundle: #bundle))
        }
        return shown.failure
    }

    // MARK: Race

    struct Race: Sendable {
        /// The first to accept a connection.
        var reached: ConnectionRoute?
        /// The routes that were found not to lead anywhere before that.
        var failures: [(route: ConnectionRoute, failure: ConnectionFailure)] = []
    }

    private enum Event: Sendable {
        case reached(Int)
        case failed(Int, ConnectionFailure)
        case headStartOver(Int)
    }

    /// Looks for the first route to accept a connection, each having a head start on the next.
    func firstReachable(of routes: [ConnectionRoute]) async -> Race {
        await withTaskGroup(of: Event.self) { group in
            var started = 0
            func startNext(_ group: inout TaskGroup<Event>) {
                guard started < routes.count else { return }
                let (index, endpoint) = (started, routes[started].configuration.endpoint)
                started += 1
                group.addTask { [network] in
                    do {
                        try await network.reach(endpoint)
                        return .reached(index)
                    } catch {
                        return .failed(index, Self.failure(for: error, host: endpoint.host))
                    }
                }
                guard started < routes.count else { return }
                group.addTask { [clock] in
                    try? await clock.sleep(for: Self.headStart)
                    return .headStartOver(index)
                }
            }
            var race = Race()
            startNext(&group)
            while race.failures.count < routes.count, let event = await group.next() {
                switch event {
                case .reached(let index):
                    group.cancelAll()
                    race.reached = routes[index]
                    return race
                case .failed(let index, let failure):
                    race.failures.append((routes[index], failure))
                    if index == started - 1 { startNext(&group) }
                case .headStartOver(let index):
                    if index == started - 1 { startNext(&group) }
                }
            }
            group.cancelAll()
            return race
        }
    }

    private static func failure(for error: any Error, host: String) -> ConnectionFailure {
        switch error {
        case TransportError.localNetworkDenied: .localNetworkDenied
        case TransportError.timedOut: .timedOut(phase: .reachingHost)
        case let error as TransportError: .unreachable(host: host, detail: error.explanation)
        case is CancellationError: .cancelled
        default: .unreachable(host: host, detail: "")
        }
    }
}

/// Answers for a machine that only seems to be the computer: one wrong password and it is given up,
/// rather than the user being asked for another.
private final class NearbyRoutePrompts: SecretAccessHolder {
    private let base: any PromptHandler & SecretAccessHolder
    private let declined = Mutex(false)

    init(base: any PromptHandler & SecretAccessHolder) {
        self.base = base
    }

    var secretAccess: SecretAccess { base.secretAccess }
    var declinedRetry: Bool { declined.withLock { $0 } }

    func resolve(_ prompt: SessionPrompt) async -> PromptResponse {
        if case .credentials(let request) = prompt, request.attempt > 1 {
            declined.withLock { $0 = true }
            return .cancel
        }
        return await base.resolve(prompt)
    }
}
