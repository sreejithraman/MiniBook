// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// The hardware (MAC) address of a computer's Wi-Fi or Ethernet interface, which Wake on LAN is
/// addressed to.
public struct HardwareAddress: Sendable, Hashable, CustomStringConvertible {
    public let bytes: [UInt8]

    /// Reads `3c:22:fb:5d:9a:10`, the same with dashes, Cisco's `3c22.fb5d.9a10`, or twelve hex
    /// digits, in either case. `nil` for anything else, and for an address no single interface
    /// has: all zeros, or a group (multicast or broadcast) address.
    public init?(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let groups: [Substring]
        if trimmed.contains(":") || trimmed.contains("-") {
            groups = trimmed.split(separator: trimmed.contains(":") ? ":" : "-", omittingEmptySubsequences: false)
            guard groups.count == 6, groups.allSatisfy({ (1...2).contains($0.count) }) else { return nil }
        } else {
            let digits = trimmed.contains(".") ? Self.dotted(trimmed) : trimmed[...]
            guard let digits, digits.count == 12 else { return nil }
            groups = stride(from: 0, to: 12, by: 2).map { offset in
                let start = digits.index(digits.startIndex, offsetBy: offset)
                return digits[start..<digits.index(start, offsetBy: 2)]
            }
        }
        let bytes = groups.compactMap { group in group.allSatisfy(\.isHexDigit) ? UInt8(group, radix: 16) : nil }
        guard bytes.count == 6, bytes.contains(where: { $0 != 0 }), bytes[0] & 1 == 0 else { return nil }
        self.bytes = bytes
    }

    /// The twelve digits of Cisco's three groups of four.
    private static func dotted(_ text: String) -> Substring? {
        let groups = text.split(separator: ".", omittingEmptySubsequences: false)
        guard groups.count == 3, groups.allSatisfy({ $0.count == 4 }) else { return nil }
        return Substring(groups.joined())
    }

    /// `3c:22:fb:5d:9a:10`: how macOS shows it, and how it is saved.
    public var description: String {
        bytes.map { String(format: "%02x", $0) }.joined(separator: ":")
    }
}

/// Wakes a sleeping computer with a "magic packet": six bytes of `FF`, then the computer's hardware
/// address sixteen times, sent in a UDP datagram that every machine on the network receives. The
/// computer's network interface watches for it while the computer sleeps.
enum WakeOnLAN {
    /// The discard port, which Wake on LAN conventionally uses. The interface matches the packet's
    /// contents, whatever the port.
    static let port: UInt16 = 9

    static func magicPacket(for address: HardwareAddress) -> [UInt8] {
        [UInt8](repeating: 0xFF, count: 6) + Array([[UInt8]](repeating: address.bytes, count: 16).joined())
    }

    /// Whether `host` may be on the network this device is on, as far as the address shows: a
    /// Bonjour (`.local`) or home-network name, or a private or link-local IP address. Tailscale's
    /// addresses and names lead elsewhere; so does any other name, as far as can be told without
    /// asking.
    static func isOnLocalNetwork(_ host: String) -> Bool {
        let host = TailscaleAddress.withoutTrailingDot(host).lowercased()
        guard !TailscaleAddress.matches(host) else { return false }
        if let address = ipv4(host) {
            // 10/8, 172.16/12, 192.168/16 and link-local 169.254/16.
            return [(0x0A00_0000, 8), (0xAC10_0000, 12), (0xC0A8_0000, 16), (0xA9FE_0000, 16)].contains { network, bits in
                address >> (32 - bits) == UInt32(network) >> (32 - bits)
            }
        }
        if host.contains(":") {
            // Link-local (fe80::/10) and unique local (fc00::/7) IPv6 addresses, scoped or not.
            let unscoped = String(host.prefix { $0 != "%" })
            var address = in6_addr()
            guard !TailscaleAddress.isInRange(unscoped), inet_pton(AF_INET6, unscoped, &address) == 1 else { return false }
            let (first, second) = withUnsafeBytes(of: address) { ($0[0], $0[1]) }
            return (first == 0xFE && second & 0xC0 == 0x80) || first & 0xFE == 0xFC
        }
        return [".local", ".lan", ".home.arpa", ".internal"].contains { host.hasSuffix($0) }
    }

    /// A dotted IPv4 address as a number; `nil` for anything else.
    static func ipv4(_ host: String) -> UInt32? {
        var address = in_addr()
        guard inet_pton(AF_INET, host, &address) == 1 else { return nil }
        return UInt32(bigEndian: address.s_addr)
    }

    // MARK: Where the packet goes

    /// An IPv4 network interface of this device, as far as sending a magic packet needs it.
    struct Interface: Sendable, Hashable {
        var name: String
        var index: UInt32
        var address: UInt32
        var mask: UInt32
        var isUp: Bool

        var broadcast: UInt32 { address | ~mask }

        func contains(_ other: UInt32) -> Bool { other & mask == address & mask }
    }

    /// One datagram to send, out of `interface`: otherwise it would follow the default route,
    /// which on a phone may be the mobile network.
    struct Destination: Sendable, Hashable {
        var address: UInt32
        var interface: UInt32?
        /// To everyone on the network, which the system may refuse an app without Apple's multicast
        /// networking entitlement.
        var isBroadcast: Bool
    }

    /// Where to send a magic packet for a computer at `hosts`: everyone on each Wi-Fi or Ethernet
    /// network this device is on that the computer may be on (its broadcast address, and the
    /// all-ones one there), and the computer itself at each of its IPv4 addresses on that network.
    /// That last is a plain datagram to one machine, which needs no permission beyond Local
    /// Network, but only arrives while this device still knows the sleeping computer's hardware
    /// address. A computer known only by IP addresses is only on those addresses' networks; one
    /// with a name too may be on any. Nowhere at all when this device is on none of them.
    static func destinations(interfaces: [Interface], hosts: [String]) -> [Destination] {
        let local = hosts.filter(isOnLocalNetwork)
        let addresses = local.compactMap(ipv4)
        let mayBeAnywhere = addresses.count < local.count
        var destinations: [Destination] = []
        func add(_ destination: Destination) {
            if !destinations.contains(destination) { destinations.append(destination) }
        }
        // Wi-Fi and Ethernet are `en…` on Apple's systems; the rest are mobile data, VPNs,
        // Bluetooth, loopback and the like.
        for interface in interfaces where interface.isUp && interface.name.hasPrefix("en") && interface.mask != 0 {
            let here = addresses.filter(interface.contains)
            guard !here.isEmpty || mayBeAnywhere else { continue }
            add(Destination(address: interface.broadcast, interface: interface.index, isBroadcast: true))
            add(Destination(address: .max, interface: interface.index, isBroadcast: true))
            for address in here { add(Destination(address: address, interface: interface.index, isBroadcast: false)) }
        }
        return destinations
    }
}

/// Why a magic packet could not be sent.
public enum WakeError: Error, Sendable, Hashable {
    /// This device is on no Wi-Fi or Ethernet network the computer can be on.
    case noLocalNetwork
    /// The system refused every datagram: Local Network access is off, or (on a device, without
    /// Apple's multicast networking entitlement) the app may not broadcast.
    case notPermitted
    case failed(String)

    public var explanation: String {
        switch self {
        case .noLocalNetwork:
            String(localized: "This device isn’t on the computer’s Wi-Fi or Ethernet network.", bundle: #bundle)
        case .notPermitted:
            String(localized: "MiniBook isn’t allowed to send to this network. Check that Local Network access is on for MiniBook in Settings. Until it can wake the whole network, save the computer by its IP address so that it’s woken directly.", bundle: #bundle)
        case .failed(let detail):
            String(localized: "The wake message couldn’t be sent: \(detail)", bundle: #bundle)
        }
    }
}

/// Sends magic packets over UDP sockets.
enum WakeOnLANSender {
    /// Each datagram goes out this many times: UDP may lose one, and a sleeping interface that
    /// misses the first may catch a later one.
    static let copies = 3

    /// Sends the packet for `address` everywhere ``WakeOnLAN/destinations(interfaces:hosts:)``
    /// says. Succeeds when at least one datagram left this device; it cannot tell whether the
    /// computer heard it.
    static func wake(_ address: HardwareAddress, hosts: [String]) throws(WakeError) {
        let destinations = WakeOnLAN.destinations(interfaces: localInterfaces(), hosts: hosts)
        guard !destinations.isEmpty else { throw .noLocalNetwork }
        try send(WakeOnLAN.magicPacket(for: address), to: destinations)
    }

    /// `deliver` sends one destination its datagrams, and returns 0 or the `errno` of a failure.
    static func send(
        _ packet: [UInt8], to destinations: [WakeOnLAN.Destination], port: UInt16 = WakeOnLAN.port,
        deliver: ([UInt8], WakeOnLAN.Destination, UInt16) -> Int32 = WakeOnLANSender.sendDatagram
    ) throws(WakeError) {
        var sent = 0
        var refused = 0
        var lastError: Int32 = 0
        for destination in destinations {
            let error = deliver(packet, destination, port)
            if error == 0 {
                sent += 1
            } else {
                // Every destination is on a network this device is on, so one it calls unroutable
                // it may not send to: without Local Network access, or for a broadcast, without
                // the multicast entitlement.
                if error == EACCES || error == EPERM || error == EHOSTUNREACH { refused += 1 }
                lastError = error
            }
        }
        guard sent == 0 else { return }
        if refused == destinations.count { throw .notPermitted }
        throw .failed(String(cString: strerror(lastError)))
    }

    /// Sends ``copies`` of `packet` to one destination. Returns 0, or the `errno` of the first
    /// failure.
    static func sendDatagram(_ packet: [UInt8], to destination: WakeOnLAN.Destination, port: UInt16) -> Int32 {
        let socket = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard socket >= 0 else { return errno }
        defer { close(socket) }
        var on: Int32 = 1
        if destination.isBroadcast,
           setsockopt(socket, SOL_SOCKET, SO_BROADCAST, &on, socklen_t(MemoryLayout<Int32>.size)) != 0 {
            return errno
        }
        if var index = destination.interface,
           setsockopt(socket, IPPROTO_IP, IP_BOUND_IF, &index, socklen_t(MemoryLayout<UInt32>.size)) != 0 {
            return errno
        }
        var target = sockaddr_in()
        target.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        target.sin_family = sa_family_t(AF_INET)
        target.sin_port = port.bigEndian
        target.sin_addr.s_addr = destination.address.bigEndian
        for _ in 0..<copies {
            let result = packet.withUnsafeBytes { bytes in
                withUnsafePointer(to: &target) { pointer in
                    pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        sendto(socket, bytes.baseAddress, bytes.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            }
            if result < 0 { return errno }
        }
        return 0
    }

    /// This device's IPv4 interfaces.
    static func localInterfaces() -> [WakeOnLAN.Interface] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return [] }
        defer { freeifaddrs(list) }
        return sequence(first: list, next: { $0?.pointee.ifa_next }).compactMap { entry in
            guard let entry, let address = entry.pointee.ifa_addr, address.pointee.sa_family == sa_family_t(AF_INET),
                  let mask = entry.pointee.ifa_netmask
            else { return nil }
            let flags = entry.pointee.ifa_flags
            let name = String(cString: entry.pointee.ifa_name)
            return WakeOnLAN.Interface(
                name: name, index: if_nametoindex(name), address: ipv4(at: address), mask: ipv4(at: mask),
                isUp: flags & UInt32(IFF_UP) != 0 && flags & UInt32(IFF_RUNNING) != 0
            )
        }
    }

    /// The address in an IPv4 socket address. A mask's may be stored short, without its trailing
    /// zero bytes.
    private static func ipv4(at address: UnsafeMutablePointer<sockaddr>) -> UInt32 {
        let length = Int(address.pointee.sa_len)
        let offset = MemoryLayout<sockaddr_in>.offset(of: \.sin_addr)!
        let raw = UnsafeRawPointer(address)
        return (0..<4).reduce(0) { value, index in
            value << 8 | UInt32(offset + index < length ? raw.load(fromByteOffset: offset + index, as: UInt8.self) : 0)
        }
    }
}

/// Reads a Mac's own hardware address over SSH: that of the interface at the address the Mac is
/// saved by, if it is an IPv4 address one of its interfaces has, since a wake sent straight to that
/// address has to reach that interface. Otherwise that of the interface its default route uses,
/// which is the one on its home network. On a Mac that uses a private Wi-Fi address it is that
/// network's private address, as it should be.
enum MacHardwareAddressQuery {
    /// Two plain commands, so that any login shell runs them.
    static let command = "/sbin/route -n get default; /sbin/ifconfig"

    /// The address in the command's output for a Mac saved at `host`, if it has one.
    static func address(in output: String, savedAt host: String? = nil) -> HardwareAddress? {
        var interfaces: [(name: Substring, ether: HardwareAddress?, addresses: [UInt32])] = []
        var routeInterface: Substring?
        for line in output.split(whereSeparator: \.isNewline) {
            let fields = line.split(whereSeparator: \.isWhitespace)
            if fields.first == "interface:", fields.count > 1 {
                routeInterface = fields[1]
            } else if let first = line.first, !first.isWhitespace {
                // `ifconfig` starts each interface at the left margin ("en0: flags=…") and indents
                // its details. (`route` aligns its labels on their colons, so some of its lines
                // start there too: they are taken for interfaces with no addresses.)
                interfaces.append((line.prefix { $0 != ":" }, nil, []))
            } else if fields.count > 1, !interfaces.isEmpty {
                if fields[0] == "ether" {
                    interfaces[interfaces.count - 1].ether = HardwareAddress(String(fields[1]))
                } else if fields[0] == "inet", let address = WakeOnLAN.ipv4(String(fields[1])) {
                    interfaces[interfaces.count - 1].addresses.append(address)
                }
            }
        }
        if let saved = host.flatMap(WakeOnLAN.ipv4),
           let ether = interfaces.first(where: { $0.addresses.contains(saved) })?.ether {
            return ether
        }
        guard let routeInterface else { return nil }
        return interfaces.first { $0.name == routeInterface }?.ether
    }
}
