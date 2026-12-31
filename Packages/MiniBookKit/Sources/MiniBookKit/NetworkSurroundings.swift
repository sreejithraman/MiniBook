// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Network
public import RemoteDesktopCore
import RemoteDesktopTransport
import Synchronization
import TailRemoteBackend

/// What this device can tell about its own Tailscale connection.
public enum TailscaleStatus: Sendable, Hashable {
    /// No sign of Tailscale, now or before: it may not even be installed.
    case unknown
    /// The device has a Tailscale address.
    case connected
    /// The device has no Tailscale address now, and had one before.
    case off
}

/// What the app asks of the network around this device, apart from its connections. Tests and the
/// simulated environment use ``quiet``, which touches nothing.
public struct NetworkSurroundings: Sendable {
    /// Whether this device has a Tailscale address right now.
    public var hasTailscaleAddress: @Sendable () -> Bool
    /// Yields each time the network changes to one that may reach further than before.
    public var changes: @Sendable () -> AsyncStream<Void>
    /// Returns once something accepts a TCP connection at the address, which is closed again
    /// without sending anything. Throws a ``TransportError`` when nothing does.
    public var reach: @Sendable (Endpoint) async throws -> Void
    /// As ``reach``, but throws ``TransportError/refused`` at the first refusal, where ``reach``
    /// tries again for a few seconds: it tells within a moment that a computer is awake.
    public var look: @Sendable (Endpoint) async throws -> Void
    /// The full MagicDNS name (`….ts.net`) of the machine at a Tailscale address or short name.
    public var fullTailscaleName: @Sendable (String) async -> String?
    var tailRemoteClock: any AppClock = SystemClock()
    var tailRemoteKind: @Sendable (String, Bool) async -> ComputerKind?
    /// Sends a Wake-on-LAN packet for the hardware address over each Wi-Fi or Ethernet network this
    /// device is on that a computer at `hosts` can be on, and to the computer itself at any of
    /// those that is an IP address there. Returns once it is sent; nothing says whether the
    /// computer heard it.
    public var wake: @Sendable (_ address: HardwareAddress, _ hosts: [String]) async throws(WakeError) -> Void

    public init(
        hasTailscaleAddress: @escaping @Sendable () -> Bool = { false },
        changes: @escaping @Sendable () -> AsyncStream<Void> = { AsyncStream { $0.finish() } },
        reach: @escaping @Sendable (Endpoint) async throws -> Void = { _ in },
        look: (@Sendable (Endpoint) async throws -> Void)? = nil,
        fullTailscaleName: @escaping @Sendable (String) async -> String? = { _ in nil },
        tailRemoteKind: @escaping @Sendable (String, Bool) async -> ComputerKind? = { _, _ in nil },
        wake: @escaping @Sendable (HardwareAddress, [String]) async throws(WakeError) -> Void = { _, _ in }
    ) {
        self.hasTailscaleAddress = hasTailscaleAddress
        self.changes = changes
        self.reach = reach
        self.look = look ?? reach
        self.fullTailscaleName = fullTailscaleName
        self.tailRemoteKind = tailRemoteKind
        self.wake = wake
    }

    /// No Tailscale, a network that never changes, every address reachable, and every wake sent.
    public static let quiet = NetworkSurroundings()

    /// Only consider a name or address that the user gave us. A .local name can identify
    /// a different machine from the one with the same short name on Tailscale.
    static func canCheckTailRemote(_ host: String) -> Bool {
        TailscaleAddress.matches(host) || (!host.isEmpty && !host.contains { ".:/@".contains($0) })
    }

    struct TailRemoteLookup: Sendable {
        var name: String
        var kind: ComputerKind?
    }

    func checkTailRemote(_ host: String, control: Bool) async -> TailRemoteLookup? {
        guard Self.canCheckTailRemote(host), hasTailscaleAddress(), !Task.isCancelled else { return nil }
        // The resolver may outlive the lookup. Bound the whole wait, including DNS, for a quick Add.
        let (results, sender) = AsyncStream<TailRemoteLookup>.makeStream()
        let lookup = Task {
            defer { sender.finish() }
            let fullName = TailscaleAddress.isFullName(host) ? host : await fullTailscaleName(host)
            guard let fullName, !Task.isCancelled else { return }
            let name = TailscaleAddress.withoutTrailingDot(fullName).lowercased()
            guard TailRemoteBackend.host(from: "https://\(name):7443") == name else { return }
            sender.yield(TailRemoteLookup(name: name, kind: await tailRemoteKind(name, control)))
        }
        let timeout = Task {
            try await tailRemoteClock.sleep(for: .seconds(2))
            sender.finish()
        }
        defer { lookup.cancel(); timeout.cancel() }
        return await results.first(where: { _ in true })
    }

    /// A device whose Tailscale is as given, in a tailnet that knows every short name. With `isAsleep`
    /// no address answers.
    static func simulated(tailscale: TailscaleStatus, isAsleep: Bool = false, tailRemoteMac: Bool = false) -> NetworkSurroundings {
        var surroundings = isAsleep ? NetworkSurroundings(reach: { _ in throw TransportError.unreachable(detail: "") }) : quiet
        surroundings.hasTailscaleAddress = { tailscale == .connected }
        surroundings.fullTailscaleName = { host in
            TailscaleAddress.isInRange(host) ? "studio-mac.tail1234.ts.net" : "\(host.prefix { $0 != "." }).tail1234.ts.net"
        }
        surroundings.tailRemoteKind = { name, _ in
            guard !isAsleep else { return nil }
            if tailRemoteMac && name == "studio-mac.tail1234.ts.net" { return .mac }
            return name == "omarchy.tail1234.ts.net" ? .omarchy : nil
        }
        return surroundings
    }

    public static let live = NetworkSurroundings(
        hasTailscaleAddress: { TailscaleInterface.hasAddress() },
        changes: { pathChanges() },
        reach: { try await TCPByteStream.connect(to: $0).close() },
        look: { try await TCPByteStream.connect(to: $0, redialsRefusals: false).close() },
        fullTailscaleName: { host in
            await withCheckedContinuation { continuation in
                // The system's resolver blocks its thread.
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(returning: TailscaleNames.fullName(for: host, resolver: .system))
                }
            }
        },
        tailRemoteKind: { name, control in
            switch await TailRemoteBackend.availablePlatform(on: name, control: control) {
            case .linux: .omarchy
            case .macos: .mac
            case nil: nil
            }
        },
        wake: { address, hosts throws(WakeError) in
            try WakeOnLANSender.wake(address, hosts: hosts)
        }
    )

    /// What can be said about Tailscale on this device. "Off" is only said on a device that was
    /// seen connected before, which `defaults` remembers: installed is not the same as used here.
    func tailscaleStatus(remembering defaults: UserDefaults) -> TailscaleStatus {
        if hasTailscaleAddress() {
            defaults.set(true, forKey: Self.seenKey)
            return .connected
        }
        return defaults.bool(forKey: Self.seenKey) ? .off : .unknown
    }

    static let seenKey = "tailscale.seen"

    private static func pathChanges() -> AsyncStream<Void> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let monitor = NWPathMonitor()
            let isFirst = Mutex(true)
            monitor.pathUpdateHandler = { path in
                // The first update only describes the network as it is.
                let wasFirst = isFirst.withLock { first in
                    defer { first = false }
                    return first
                }
                if !wasFirst, path.status == .satisfied { continuation.yield() }
            }
            continuation.onTermination = { _ in monitor.cancel() }
            monitor.start(queue: DispatchQueue(label: "world.sree.minibook.network-changes"))
        }
    }
}

/// This device's own Tailscale address, if it has one.
enum TailscaleInterface {
    static func isTunnel(_ name: String) -> Bool {
        #if targetEnvironment(simulator)
        // x86Sim exposes the Linux host's Tailscale interface.
        if name == "tailscale0" { return true }
        #endif
        return name.hasPrefix("utun")
    }

    static func hasAddress() -> Bool {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return false }
        defer { freeifaddrs(list) }
        return sequence(first: list, next: { $0?.pointee.ifa_next }).contains { entry in
            // Only a VPN's interface counts: a mobile network may hand out 100.64.0.0/10 itself.
            guard let entry, isTunnel(String(cString: entry.pointee.ifa_name)),
                  entry.pointee.ifa_flags & UInt32(IFF_UP) != 0, let address = entry.pointee.ifa_addr
            else { return false }
            return SystemResolver.numeric(address).map(TailscaleAddress.isInRange) ?? false
        }
    }
}

/// Finds a machine's full MagicDNS name by asking the resolver, which is Tailscale's while it is
/// connected.
enum TailscaleNames {
    struct Resolver: Sendable {
        /// The literal addresses of a host name; a literal address is its own.
        var addresses: @Sendable (String) -> [String]
        /// The name a literal address is registered under.
        var name: @Sendable (String) -> String?

        static let system = Resolver(addresses: { SystemResolver.addresses(of: $0) }, name: { SystemResolver.name(of: $0) })
    }

    /// `host` is a Tailscale address, a short name, or the `.local` name of a machine whose short
    /// name Tailscale may know. Only a name that leads back to the same address is returned.
    static func fullName(for host: String, resolver: Resolver) -> String? {
        var query = TailscaleAddress.withoutTrailingDot(host)
        if query.lowercased().hasSuffix(".local") { query.removeLast(".local".count) }
        for address in resolver.addresses(query) where TailscaleAddress.isInRange(address) {
            guard let name = resolver.name(address).map(TailscaleAddress.withoutTrailingDot),
                  TailscaleAddress.isFullName(name), resolver.addresses(name).contains(address)
            else { continue }
            return name.lowercased()
        }
        return nil
    }
}

private enum SystemResolver {
    static func addresses(of host: String) -> [String] {
        var hints = addrinfo()
        hints.ai_socktype = SOCK_STREAM
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &list) == 0 else { return [] }
        defer { freeaddrinfo(list) }
        return sequence(first: list, next: { $0?.pointee.ai_next }).compactMap { $0?.pointee.ai_addr.flatMap(numeric) }
    }

    static func name(of address: String) -> String? {
        var hints = addrinfo()
        hints.ai_flags = AI_NUMERICHOST
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(address, nil, &hints, &list) == 0, let found = list?.pointee.ai_addr else { return nil }
        defer { freeaddrinfo(list) }
        return describe(found, flags: NI_NAMEREQD)
    }

    static func numeric(_ address: UnsafeMutablePointer<sockaddr>) -> String? {
        describe(address, flags: NI_NUMERICHOST)
    }

    private static func describe(_ address: UnsafeMutablePointer<sockaddr>, flags: Int32) -> String? {
        let family = Int32(address.pointee.sa_family)
        guard family == AF_INET || family == AF_INET6 else { return nil }
        var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        guard getnameinfo(address, socklen_t(address.pointee.sa_len), &buffer, socklen_t(buffer.count), nil, 0, flags) == 0 else { return nil }
        return String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
    }
}
