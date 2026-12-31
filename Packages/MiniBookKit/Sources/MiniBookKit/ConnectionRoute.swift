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
        guard !tunnel.isEnabled else { return [saved] }
        var routes = [saved]
        func add(_ kind: ConnectionRoute.Kind, _ endpoint: Endpoint, at index: Int) {
            guard !endpoint.host.isEmpty, !routes.contains(where: { Self.route(to: $0.configuration.endpoint) == Self.route(to: endpoint) }) else { return }
            routes.insert(ConnectionRoute(kind: kind, configuration: reached(at: endpoint)), at: index)
        }
        add(.away, Endpoint(host: awayHost, port: endpoint.port), at: 1)
        // Added last, so that an address the user entered is never taken for the nearby one.
        if let nearby { add(.nearby, nearby, at: 0) }
        return routes
    }

    /// The same computer, at another address.
    func reached(at endpoint: Endpoint) -> ComputerConfiguration {
        var computer = self
        computer.name = displayName
        // An SSH server that is the computer is at that address too.
        if tunnelServerIsComputer { computer.tunnel.host = "" }
        computer.host = endpoint.host
        computer.port = endpoint.port
        return computer
    }
}

/// Connects to a computer at whichever of its addresses works.
struct RouteConnector: Sendable {
    /// How long an address has to answer before the next one is tried alongside it. At home the
    /// near address answers well within it.
    static let headStart: Duration = .milliseconds(500)
    /// How long the other addresses still have once the computer itself has refused at one. It may
    /// listen at another only, which can be slow, or wait for the user to allow Local Network access.
    static let refusalGrace: Duration = .seconds(3)

    var ladder: ConnectionLadder
    var network: NetworkSurroundings
    var clock: any AppClock
    /// The user agreed to connect although the computer cannot prove its identity.
    var allowsUnverifiedIdentity = false
    /// Turns on the computer's display, if that can be done without asking the user anything; see
    /// ``DisplayWake``. Tried once, and only when the computer hung up as it does with its display off.
    var wakeDisplay: (@Sendable (ConnectionRoute) async -> DisplayWake?)?

    struct Connection: Sendable {
        var outcome: ConnectionLadder.Outcome
        var route: ConnectionRoute
    }

    /// With a single route this is the ladder's own attempt. With several, the first to accept a
    /// TCP connection is used, and one that turns out not to lead to the computer gives way to the rest.
    /// With `wakesFirst`, a computer that may be asleep on this network is woken first, and one told to
    /// sleep just now is given `timeToSleep` to get there.
    func connect(
        over routes: [ConnectionRoute], options: SessionOptions, isFirstContact: Bool, wakesFirst: Bool = false, timeToSleep: Duration = .zero,
        prompts: any PromptHandler & SecretAccessHolder, progress: @escaping @Sendable (ConnectionPhase) -> Void
    ) async throws(ConnectionFailure) -> Connection {
        if wakesFirst {
            await wakeIfAsleep(routes, timeToSleep: timeToSleep, progress: progress)
            if Task.isCancelled { throw .cancelled }
        }
        var remaining = routes
        var failures: [(route: ConnectionRoute, failure: ConnectionFailure)] = []
        var displayWake: DisplayWake?
        var wakeDisplay = wakeDisplay
        // The computer is known to be here: no other address is looked for.
        var retried: ConnectionRoute?
        attempts: while let first = retried ?? remaining.first {
            var route = first
            if retried == nil, remaining.count > 1 {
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
                var outcome = try await ladder.connect(
                    to: route.configuration, options: route.options(options, allowsUnverifiedIdentity: allowsUnverifiedIdentity),
                    // Only the saved address can introduce a computer as something other than a Mac.
                    isFirstContact: isFirstContact && route.kind == .saved,
                    prompts: nearbyPrompts ?? prompts, progress: progress
                )
                if let displayWake { outcome.displayWake = Task { displayWake } }
                return Connection(outcome: outcome, route: route)
            } catch {
                // The user was not asked for another password, which is not the same as cancelling.
                failure = error == .cancelled && nearbyPrompts?.declinedRetry == true ? .authenticationFailed(detail: nil) : error
            }
            if Task.isCancelled || failure == .cancelled { throw .cancelled }
            if case .closedUnanswered = failure, let wake = wakeDisplay {
                wakeDisplay = nil
                progress(.waking)
                displayWake = await wake(route)
                if Task.isCancelled { throw .cancelled }
                if displayWake != nil {
                    retried = route
                    continue
                }
            }
            guard givesWay(route, after: failure) else { throw Self.failureToShow([(route, failure)]) }
            failures.append((route, failure))
            remaining.removeAll { $0 == route }
            retried = nil
        }
        throw Task.isCancelled ? .cancelled : Self.failureToShow(failures)
    }

    /// Whether another address may still lead to the computer.
    private func givesWay(_ route: ConnectionRoute, after failure: ConnectionFailure) -> Bool {
        if route.kind == .nearby {
            // A Mac says these only after it proved its identity: this is the computer.
            switch failure {
            case .busy, .modeUnavailable: return false
            default: return true
            }
        }
        switch failure {
        case _ where failure.isFailureToReachHost: return true
        // Something took the connection and said nothing, which is not how the computer answers.
        case .timedOut(phase: .negotiating), .closedUnanswered: return true
        case .unsupportedServer, .otherProtocol, .protocolViolation, .serverNotAuthenticated, .identityUnverifiable, .notEncrypted:
            // Another machine has this address here. The next one has to prove that it is the
            // computer, unless the user waived that: then nothing more is tried.
            return !allowsUnverifiedIdentity
        default: return false
        }
    }

    /// What to tell the user when no address worked: what answered says more than what did not,
    /// and the address they saved more than the others. A refusal over Tailscale is the computer's
    /// own, so it says more than silence; one at a public address may be the home router's. A machine
    /// nearby may not be the computer, so it has its say only when nothing answered at the
    /// addresses they entered.
    private static func failureToShow(_ failures: [(route: ConnectionRoute, failure: ConnectionFailure)]) -> ConnectionFailure {
        let entered = failures.filter { $0.route.kind != .nearby }.sorted { $0.route.kind == .saved && $1.route.kind != .saved }
        let nearby = failures.first { failure in
            guard failure.route.kind == .nearby else { return false }
            switch failure.failure {
            case .authenticationFailed, .permissionDenied, .timedOut(phase: .waitingForRemoteUser), .busy, .modeUnavailable: return true
            default: return false
            }
        }
        let refused = entered.first {
            if case .refused(let host) = $0.failure { $0.route.kind == .saved || TailscaleAddress.matches(host) } else { false }
        }
        guard let shown = entered.first(where: { !$0.failure.isFailureToReachHost }) ?? nearby ?? refused ?? entered.first else { return .cancelled }
        if shown.route.kind == .away, case .identityUnverifiable = shown.failure {
            let computer = shown.route.configuration
            return .identityUnverifiable(detail: String(localized: "What answered at “\(computer.host.shownAsAddress)” can’t prove that it’s “\(computer.displayName)”. Your password wasn’t sent.", bundle: #bundle))
        }
        return shown.failure
    }

    /// Whether the computer itself is what turns this device away at `host`, rather than another machine
    /// with its address: over Tailscale. Without Tailscale here, an address like its own can be anyone's
    /// (see ``TailscaleAddress/matches(_:)``).
    private func isOverTailscale(_ host: String) -> Bool {
        TailscaleAddress.matches(host) && network.hasTailscaleAddress()
    }

    // MARK: Wake on LAN

    /// How long a computer that can be woken has to answer before it is taken to be asleep. A
    /// computer awake on this network answers well within it.
    static let wakeGrace: Duration = .seconds(1)
    /// How long each look for a woken computer may take, and how many there are, before connecting
    /// goes ahead as it would have anyway. A Mac takes a few seconds to wake, and its network a few
    /// more.
    static let wakeCheckInterval: Duration = .seconds(5)
    static let wakeChecks = 3

    /// The way to wake the computer, if it can be woken here: it has a hardware address saved, and
    /// one of its addresses may be on this network. Waking through an SSH tunnel, Tailscale or the
    /// internet is not attempted, since a magic packet stays on the network it is sent on.
    static func wakePlan(for routes: [ConnectionRoute]) -> (address: HardwareAddress, hosts: [String])? {
        guard let computer = routes.first?.configuration, !computer.isDemo, !computer.tunnel.isEnabled,
              let address = computer.wakeAddress else { return nil }
        let local = routes.map(\.configuration.host).filter(WakeOnLAN.isOnLocalNetwork)
        return local.isEmpty ? nil : (address, local)
    }

    /// Wakes a computer that does not answer at once, and waits a little for it before connecting.
    /// One that can't be woken here, or answers, is connected to without delay. One that refuses
    /// before it is woken is awake, and is left to say so; one that refuses afterwards may still be
    /// on its way up, and gets the whole wait. One that never answers is then connected to as it
    /// would have been, and fails as it would have, at most ``wakeCheckInterval`` × ``wakeChecks`` later.
    ///
    /// A computer told to sleep still answers for a moment, and a connection made then is lost with it.
    /// It is waited for to stop, up to `timeToSleep`.
    func wakeIfAsleep(_ routes: [ConnectionRoute], timeToSleep: Duration = .zero, progress: @Sendable (ConnectionPhase) -> Void) async {
        guard let plan = Self.wakePlan(for: routes) else { return }
        progress(.reachingHost)
        let ownHosts = plan.hosts + routes.map(\.configuration.host).filter(isOverTailscale)
        var isAwake = await answers(routes, within: Self.wakeGrace, countingRefusalsAt: ownHosts)
        var left = timeToSleep
        while isAwake, left > .zero, !Task.isCancelled {
            try? await clock.sleep(for: Self.wakeGrace)
            left -= Self.wakeGrace
            isAwake = await answers(routes, within: Self.wakeGrace, countingRefusalsAt: ownHosts)
        }
        guard !isAwake, !Task.isCancelled else { return }
        // Not sent (this device is on none of the computer's networks, or may not send):
        // connecting says what is wrong better than this.
        do { try await network.wake(plan.address, plan.hosts) } catch { return }
        progress(.waking)
        for _ in 0..<Self.wakeChecks {
            guard !Task.isCancelled, await !answers(routes, within: Self.wakeCheckInterval, countingRefusalsAt: []) else { return }
        }
    }

    /// Whether any of the routes answers within `limit`, all of them asked at once. A computer
    /// that accepts a connection is awake, and at one of `hosts` one that turns it away. So is one
    /// this device may not reach for want of Local Network access, as far as waking it goes:
    /// there is nothing to wait for. A look in which every route failed otherwise still takes
    /// `limit`, so that looking again is paced.
    private func answers(_ routes: [ConnectionRoute], within limit: Duration, countingRefusalsAt hosts: [String]) async -> Bool {
        await withTaskGroup(of: Bool?.self) { group in
            for endpoint in routes.map(\.configuration.endpoint) {
                let countsRefusal = hosts.contains(endpoint.host)
                group.addTask { [network] in
                    do {
                        try await (countsRefusal ? network.look : network.reach)(endpoint)
                        return true
                    } catch TransportError.refused where countsRefusal {
                        return true
                    } catch TransportError.localNetworkDenied {
                        return true
                    } catch {
                        return nil
                    }
                }
            }
            group.addTask { [clock] in
                try? await clock.sleep(for: limit)
                return false
            }
            for await case let answer? in group {
                group.cancelAll()
                return answer
            }
            return false
        }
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
        case refusalStands
    }

    /// Looks for the first route to accept a connection, each having a head start on the next. Once the
    /// computer itself has refused, the others get ``refusalGrace``: what is silent then is left without a
    /// failure of its own.
    func firstReachable(of routes: [ConnectionRoute]) async -> Race {
        await withTaskGroup(of: Event.self) { group in
            var started = 0
            func startNext(_ group: inout TaskGroup<Event>) {
                guard !Task.isCancelled, started < routes.count else { return }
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
                    if case .refused(let host) = failure, isOverTailscale(host) {
                        while started < routes.count, !Task.isCancelled { startNext(&group) }
                        group.addTask { [clock] in
                            try? await clock.sleep(for: Self.refusalGrace)
                            return .refusalStands
                        }
                    }
                case .refusalStands:
                    group.cancelAll()
                    return race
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
        case TransportError.refused: .refused(host: host)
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
