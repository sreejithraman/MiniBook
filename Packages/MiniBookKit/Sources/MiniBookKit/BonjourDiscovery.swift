// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0
// Modified 2026-12-12 for MiniBook.

import dnssd
import Foundation
import Network
import Synchronization

// MARK: - Seam

/// One advertised service, as a browser reports it: not yet somewhere a connection can go.
struct BonjourService: Sendable, Hashable {
    /// The instance name: for a Mac, its computer name ("Jamie’s MacBook Air").
    var name: String
    /// For example "_rfb._tcp".
    var type: String
    /// For example "local.".
    var domain: String
}

/// Where a service is: the advertising machine's host name and the service's port.
struct BonjourAddress: Sendable, Hashable {
    var host: String
    var port: UInt16
}

enum BonjourBrowseEvent: Sendable, Hashable {
    /// Every service currently advertised; replaces the previous set.
    case services(Set<BonjourService>)
    /// The app may not use the local network. Terminal.
    case permissionDenied
    /// Browsing stopped for another reason. Terminal.
    case failed(String)
}

/// What discovery needs from the network. The live one is Network.framework and DNS-SD; tests script one.
protocol BonjourBrowsing: Sendable {
    /// Browses for one service type until the stream is dropped.
    func browse(type: String) -> AsyncStream<BonjourBrowseEvent>
    /// Asks the advertising machine for its host name and the service's port. `nil` if it does not answer.
    func resolve(_ service: BonjourService) async -> BonjourAddress?
    /// Asks the advertising machine for its hardware model ("MacBookAir10,1"), which a Mac
    /// publishes under the same name as its services. `nil` if it does not say.
    func model(of service: BonjourService) async -> String?
}

// MARK: - Mapping

/// The pure steps between what the network reports and what the library shows.
enum BonjourMapping {
    /// The service behind a browse result's endpoint; `nil` for endpoints that are not services.
    static func service(for endpoint: NWEndpoint) -> BonjourService? {
        guard case .service(let name, let type, let domain, _) = endpoint else { return nil }
        return BonjourService(name: name, type: type.hasSuffix(".") ? String(type.dropLast()) : type, domain: domain)
    }

    /// Whether an error is the system refusing local network access to this app.
    static func isPolicyDenied(_ error: NWError) -> Bool {
        if case .dns(let code) = error { return code == DNSServiceErrorType(kDNSServiceErr_PolicyDenied) }
        return false
    }

    /// What a browser's state means for discovery, if anything. A denied local-network permission
    /// shows up as "waiting" with the policy error, not as a failure.
    static func event(for state: NWBrowser.State) -> BonjourBrowseEvent? {
        switch state {
        case .waiting(let error):
            isPolicyDenied(error) ? .permissionDenied : nil
        case .failed(let error):
            isPolicyDenied(error) ? .permissionDenied : .failed(String(describing: error))
        default:
            nil
        }
    }

    /// A host name as connections take it: DNS-SD reports it fully qualified, with a trailing dot.
    static func host(fromTarget target: String) -> String {
        target.hasSuffix(".") ? String(target.dropLast()) : target
    }

    /// The `model` of a DNS TXT record's "key=value" strings. Keys ignore case; a record whose
    /// lengths run past its end is not trusted.
    static func model(fromTXT data: Data) -> String? {
        data.withUnsafeBytes { record in
            var length: UInt8 = 0
            guard let value = TXTRecordGetValuePtr(UInt16(clamping: record.count), record.baseAddress, "model", &length), length > 0 else { return nil }
            return String(decoding: UnsafeRawBufferPointer(start: value, count: Int(length)), as: UTF8.self)
        }
    }

    /// The machines to show: one per address, sorted by name.
    static func computers(
        _ resolved: [BonjourService: BonjourAddress], models: [BonjourService: String] = [:], backendID: String
    ) -> [DiscoveredComputer] {
        var seen = Set<String>()
        return resolved
            .map {
                DiscoveredComputer(
                    name: ComputerName.cleaned($0.key.name) ?? $0.value.host, host: $0.value.host, port: $0.value.port, backendID: backendID,
                    kind: models[$0.key].flatMap(ComputerKind.init(model:))
                )
            }
            .sorted {
                let order = $0.name.localizedStandardCompare($1.name)
                return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
            }
            .filter { seen.insert($0.id).inserted }
    }
}

// MARK: - Provider

/// Finds machines that advertise Screen Sharing or VNC (`_rfb._tcp`) with Bonjour.
///
/// Each machine is reported with its `.local` host name and port, which is what a connection needs
/// and stays valid when its address changes. Nothing touches the network until the stream returned
/// by ``browse()`` is first iterated, so the Local Network prompt appears when the user looks for
/// computers and not before. The app's Info.plist must list the service type under
/// `NSBonjourServices` and explain itself in `NSLocalNetworkUsageDescription`.
public struct BonjourDiscoveryProvider: DiscoveryProvider {
    public var serviceType: String
    /// The back end discovered machines are saved with. Screen Sharing by default: its connection
    /// ladder ends in plain VNC, so a machine that is not a Mac still connects.
    public var backendID: String
    let browser: any BonjourBrowsing
    /// How long to wait before asking an advertised machine for its address again, by attempt
    /// (1 for the first retry). A machine that does not answer at once (one waking from sleep, or
    /// asked while this app was suspended) is asked again for as long as it is advertised.
    let resolveRetryDelay: @Sendable (Int) -> Duration

    public init(serviceType: String = "_rfb._tcp", backendID: String = BackendID.appleScreenSharing) {
        self.init(browser: NetworkBonjourBrowser(), serviceType: serviceType, backendID: backendID)
    }

    init(
        browser: any BonjourBrowsing, serviceType: String = "_rfb._tcp", backendID: String = BackendID.appleScreenSharing,
        resolveRetryDelay: @escaping @Sendable (Int) -> Duration = { .seconds(min(1 << min($0, 5), 30)) }
    ) {
        self.browser = browser
        self.serviceType = serviceType
        self.backendID = backendID
        self.resolveRetryDelay = resolveRetryDelay
    }

    public func browse() -> AsyncStream<DiscoveryEvent> {
        let run = Run(browser: browser, serviceType: serviceType, backendID: backendID, resolveRetryDelay: resolveRetryDelay)
        // The run is owned by the stream: dropping the stream, or cancelling its consumer, stops it.
        return AsyncStream(unfolding: { await run.next() }, onCancel: { run.stop() })
    }

    /// One pass of browsing, started by the first request for an event.
    private final class Run: Sendable {
        private struct State {
            var channel: (events: AsyncStream<DiscoveryEvent>, task: Task<Void, Never>)?
            var isStopped = false
        }

        private let browser: any BonjourBrowsing
        private let serviceType: String
        private let backendID: String
        private let resolveRetryDelay: @Sendable (Int) -> Duration
        private let state = Mutex(State())

        init(browser: any BonjourBrowsing, serviceType: String, backendID: String, resolveRetryDelay: @escaping @Sendable (Int) -> Duration) {
            self.browser = browser
            self.serviceType = serviceType
            self.backendID = backendID
            self.resolveRetryDelay = resolveRetryDelay
        }

        deinit {
            stop()
        }

        func next() async -> DiscoveryEvent? {
            let events: AsyncStream<DiscoveryEvent>? = state.withLock { state in
                if state.isStopped { return nil }
                if state.channel == nil { state.channel = start() }
                return state.channel?.events
            }
            guard let events else { return nil }
            var iterator = events.makeAsyncIterator()
            return await iterator.next()
        }

        func stop() {
            state.withLock { state in
                state.isStopped = true
                state.channel?.task.cancel()
                state.channel = nil
            }
        }

        private enum Input: Sendable {
            case browse(BonjourBrowseEvent)
            case resolved(BonjourService, BonjourAddress?)
            /// `address` is where the service was when it was asked: an answer for an earlier
            /// address is about another machine.
            case described(BonjourService, at: BonjourAddress, model: String?, attempt: Int)
        }

        private func start() -> (events: AsyncStream<DiscoveryEvent>, task: Task<Void, Never>) {
            let (events, output) = AsyncStream<DiscoveryEvent>.makeStream(bufferingPolicy: .bufferingNewest(16))
            let (browser, serviceType, backendID, retryDelay) = (browser, serviceType, backendID, resolveRetryDelay)
            let task = Task {
                defer { output.finish() }
                await withTaskGroup(of: Void.self) { group in
                    let (inputs, input) = AsyncStream<Input>.makeStream()
                    group.addTask {
                        for await event in browser.browse(type: serviceType) { input.yield(.browse(event)) }
                        input.finish()
                    }
                    var advertised = Set<BonjourService>()
                    var resolving = Set<BonjourService>()
                    var resolved: [BonjourService: BonjourAddress] = [:]
                    var models: [BonjourService: String] = [:]
                    var failedResolves: [BonjourService: Int] = [:]
                    var reported: [DiscoveredComputer]?
                    func report() {
                        let computers = BonjourMapping.computers(resolved, models: models, backendID: backendID)
                        guard computers != reported else { return }
                        reported = computers
                        output.yield(.results(computers))
                    }
                    loop: for await item in inputs {
                        switch item {
                        case .browse(.services(let services)):
                            advertised = services
                            resolved = resolved.filter { services.contains($0.key) }
                            models = models.filter { services.contains($0.key) }
                            failedResolves = failedResolves.filter { services.contains($0.key) }
                            for service in services where resolved[service] == nil && !resolving.contains(service) {
                                resolving.insert(service)
                                group.addTask { input.yield(.resolved(service, await browser.resolve(service))) }
                            }
                            report()
                        case .browse(.permissionDenied):
                            output.yield(.permissionDenied)
                            break loop
                        case .browse(.failed):
                            // Nothing can be found any more; say so rather than show stale machines.
                            resolved = [:]
                            report()
                            break loop
                        case .resolved(let service, let address):
                            guard advertised.contains(service) else {
                                resolving.remove(service)
                                continue
                            }
                            if let address {
                                resolving.remove(service)
                                failedResolves[service] = nil
                                resolved[service] = address
                                report()
                                // Listed at once; which Mac it is follows, if it says.
                                group.addTask { input.yield(.described(service, at: address, model: await browser.model(of: service), attempt: 1)) }
                            } else {
                                // No answer: ask again later rather than leave the machine out until
                                // the person refreshes. It stays "resolving" meanwhile.
                                let attempt = (failedResolves[service] ?? 0) + 1
                                failedResolves[service] = attempt
                                let delay = retryDelay(attempt)
                                group.addTask {
                                    try? await Task.sleep(for: delay)
                                    guard !Task.isCancelled else { return }
                                    input.yield(.resolved(service, await browser.resolve(service)))
                                }
                            }
                        case .described(let service, let address, let model, let attempt):
                            guard resolved[service] == address else { continue }
                            guard let model else {
                                // One lost answer must not cost the icon; a machine that is no Mac
                                // never answers, so it is asked only once more.
                                guard attempt < 2 else { continue }
                                let delay = retryDelay(attempt)
                                group.addTask {
                                    try? await Task.sleep(for: delay)
                                    guard !Task.isCancelled else { return }
                                    input.yield(.described(service, at: address, model: await browser.model(of: service), attempt: attempt + 1))
                                }
                                continue
                            }
                            models[service] = model
                            report()
                        }
                    }
                    group.cancelAll()
                }
            }
            return (events, task)
        }
    }
}

// MARK: - Live

/// Browsing with `NWBrowser`; resolving and asking for models with DNS-SD, which answers from
/// what machines publish without connecting to them.
struct NetworkBonjourBrowser: BonjourBrowsing {
    var resolveTimeout: Duration = .seconds(5)
    var modelTimeout: Duration = .seconds(3)

    func browse(type: String) -> AsyncStream<BonjourBrowseEvent> {
        AsyncStream { continuation in
            let browser = NWBrowser(for: .bonjour(type: type, domain: nil), using: NWParameters())
            browser.stateUpdateHandler = { state in
                guard let event = BonjourMapping.event(for: state) else { return }
                continuation.yield(event)
                continuation.finish()
            }
            browser.browseResultsChangedHandler = { results, _ in
                continuation.yield(.services(Set(results.compactMap { BonjourMapping.service(for: $0.endpoint) })))
            }
            continuation.onTermination = { _ in browser.cancel() }
            browser.start(queue: DispatchQueue(label: "world.sree.minibook.bonjour"))
        }
    }

    func resolve(_ service: BonjourService) async -> BonjourAddress? {
        await DNSServiceQuery<BonjourAddress>.run(timeout: resolveTimeout) { context in
            var operation: DNSServiceRef?
            let status = DNSServiceResolve(
                &operation, 0, 0, service.name, service.type, service.domain,
                { _, _, _, status, _, target, port, _, _, context in
                    guard let context else { return }
                    let query = Unmanaged<DNSServiceQuery<BonjourAddress>>.fromOpaque(context).takeUnretainedValue()
                    guard status == kDNSServiceErr_NoError, let target else {
                        query.finish(nil)
                        return
                    }
                    query.finish(BonjourAddress(host: BonjourMapping.host(fromTarget: String(cString: target)), port: UInt16(bigEndian: port)))
                },
                context
            )
            return status == kDNSServiceErr_NoError ? operation : nil
        }
    }

    func model(of service: BonjourService) async -> String? {
        // The record the Finder takes a Mac's icon from: "<name>._device-info._tcp.local." with
        // "model=MacBookAir10,1". It cannot be browsed, only asked for by name.
        var fullName = [CChar](repeating: 0, count: Int(kDNSServiceMaxDomainName))
        guard DNSServiceConstructFullName(&fullName, service.name, "_device-info._tcp", service.domain) == kDNSServiceErr_NoError else { return nil }
        let name = String(decoding: fullName.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
        return await DNSServiceQuery<String>.run(timeout: modelTimeout) { context in
            var operation: DNSServiceRef?
            let status = DNSServiceQueryRecord(
                &operation, 0, 0, name, UInt16(kDNSServiceType_TXT), UInt16(kDNSServiceClass_IN),
                { _, flags, _, status, _, _, _, length, data, _, context in
                    guard let context else { return }
                    let query = Unmanaged<DNSServiceQuery<String>>.fromOpaque(context).takeUnretainedValue()
                    guard status == kDNSServiceErr_NoError else {
                        query.finish(nil)
                        return
                    }
                    // A record going away (or leaving the cache) is no answer: wait for one that comes.
                    guard flags & DNSServiceFlags(kDNSServiceFlagsAdd) != 0, let data else { return }
                    query.finish(BonjourMapping.model(fromTXT: Data(bytes: data, count: Int(length))))
                },
                context
            )
            return status == kDNSServiceErr_NoError ? operation : nil
        }
    }
}

/// One DNS-SD operation, ended by its first answer, a timeout or cancellation.
// @unchecked Sendable: every property is only touched on `queue`, where DNS-SD also calls back.
private final class DNSServiceQuery<Value: Sendable>: @unchecked Sendable {
    let queue = DispatchQueue(label: "world.sree.minibook.bonjour.query")
    private var operation: DNSServiceRef?
    private var continuation: CheckedContinuation<Value?, Never>?
    private var isFinished = false

    /// `start` begins the operation, handing DNS-SD the context its reply finds this query by, and
    /// returns it; `nil` if it did not start. The reply must call ``finish(_:)``.
    static func run(timeout: Duration, _ start: @escaping @Sendable (UnsafeMutableRawPointer) -> DNSServiceRef?) async -> Value? {
        let query = DNSServiceQuery()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                query.queue.async { query.start(timeout: timeout, continuation: continuation, start) }
            }
        } onCancel: {
            query.queue.async { query.finish(nil) }
        }
    }

    private func start(
        timeout: Duration, continuation: CheckedContinuation<Value?, Never>, _ start: (UnsafeMutableRawPointer) -> DNSServiceRef?
    ) {
        guard !isFinished else {
            continuation.resume(returning: nil)
            return
        }
        self.continuation = continuation
        // Unretained: `run` keeps this object alive until the continuation resumes, and `finish`
        // ends the operation before that, after which DNS-SD calls back no more.
        guard let operation = start(Unmanaged.passUnretained(self).toOpaque()) else {
            finish(nil)
            return
        }
        self.operation = operation
        guard DNSServiceSetDispatchQueue(operation, queue) == kDNSServiceErr_NoError else {
            finish(nil)
            return
        }
        queue.asyncAfter(deadline: .now() + .nanoseconds(Int(timeout / .nanoseconds(1)))) { self.finish(nil) }
    }

    func finish(_ value: Value?) {
        guard !isFinished else { return }
        isFinished = true
        if let operation {
            DNSServiceRefDeallocate(operation)
            self.operation = nil
        }
        continuation?.resume(returning: value)
        continuation = nil
    }
}
