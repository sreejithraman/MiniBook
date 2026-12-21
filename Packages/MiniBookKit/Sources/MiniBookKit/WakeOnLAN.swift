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
public enum WakeOnLAN {
    /// The discard port, which Wake on LAN conventionally uses. The interface matches the packet's
    /// contents, whatever the port.
    public static let port: UInt16 = 9

    public static func magicPacket(for address: HardwareAddress) -> [UInt8] {
        [UInt8](repeating: 0xFF, count: 6) + Array([[UInt8]](repeating: address.bytes, count: 16).joined())
    }

    /// Whether `host` is on the network this device is on, as far as the address shows: a
    /// Bonjour (`.local`) or home-network name, or a private or link-local IP address. Tailscale's
    /// addresses (100.64.0.0/10) and its names lead elsewhere; so does any other name, as far as
    /// can be told without asking.
    public static func isOnLocalNetwork(_ host: String) -> Bool {
        let host = TailscaleAddress.withoutTrailingDot(host).lowercased()
        if let octets = ipv4Octets(host) {
            switch (octets[0], octets[1]) {
            case (10, _), (192, 168), (169, 254): return true
            case (172, 16...31): return true
            default: return false
            }
        }
        if host.contains(":") {
            // Link-local (fe80::/10) and unique local (fc00::/7) IPv6 addresses.
            let first = host.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
            guard let group = UInt16(first, radix: 16) else { return false }
            return group & 0xFFC0 == 0xFE80 || group & 0xFE00 == 0xFC00
        }
        return [".local", ".lan", ".home.arpa", ".internal"].contains { host.hasSuffix($0) }
    }

    /// The four numbers of a dotted IPv4 address; `nil` for anything else.
    static func ipv4Octets(_ host: String) -> [UInt8]? {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        let octets = parts.compactMap { (1...3).contains($0.count) && $0.allSatisfy({ $0.isASCII && $0.isNumber }) ? UInt8($0) : nil }
        return octets.count == 4 ? octets : nil
    }

    // MARK: Where the packet goes

    /// A network interface of this device, as far as sending a magic packet needs it.
    struct Interface: Sendable, Hashable {
        var name: String
        var index: UInt32
        /// Its IPv4 address and that network's broadcast address, dotted.
        var address: String
        var broadcast: String?
        var isUp: Bool
        var isLoopback: Bool
    }

    /// One datagram to send. `interface` keeps a broadcast on that interface: otherwise it would
    /// follow the default route, which on a phone may be the mobile network.
    struct Destination: Sendable, Hashable {
        var address: String
        var interface: UInt32?
    }

    /// Where to send a magic packet: everyone on each Wi-Fi or Ethernet network this device is on
    /// (its broadcast address, and the all-ones one there), and `host` itself when it is an IPv4
    /// address. That last one is a plain datagram to one machine, which needs no permission beyond
    /// Local Network, but only arrives while this device still knows the sleeping computer's
    /// hardware address. Nowhere at all without Wi-Fi or Ethernet: then no computer here can hear it.
    static func destinations(interfaces: [Interface], host: String?) -> [Destination] {
        var destinations: [Destination] = []
        func add(_ destination: Destination) {
            if !destinations.contains(destination) { destinations.append(destination) }
        }
        // Wi-Fi and Ethernet are `en…` on Apple's systems; the rest are mobile data, VPNs,
        // Bluetooth and the like.
        for interface in interfaces where interface.isUp && !interface.isLoopback && interface.name.hasPrefix("en") {
            if let broadcast = interface.broadcast, ipv4Octets(broadcast) != nil {
                add(Destination(address: broadcast, interface: interface.index))
            }
            add(Destination(address: "255.255.255.255", interface: interface.index))
        }
        if !destinations.isEmpty, let host, ipv4Octets(host) != nil, isOnLocalNetwork(host) {
            add(Destination(address: host, interface: nil))
        }
        return destinations
    }
}

/// Why a magic packet could not be sent.
public enum WakeError: Error, Sendable, Hashable {
    /// This device is on no Wi-Fi or Ethernet network.
    case noLocalNetwork
    /// The system refused every datagram: Local Network access is off, or (on a device, without
    /// Apple's multicast networking entitlement) the app may not broadcast.
    case notPermitted
    case failed(String)

    public var explanation: String {
        switch self {
        case .noLocalNetwork:
            String(localized: "This device isn’t on a Wi-Fi or Ethernet network.", bundle: #bundle)
        case .notPermitted:
            String(localized: "MiniBook can’t send a wake to the whole network yet. Save the computer by its IP address to wake it directly, and check that Local Network access is on for MiniBook in Settings.", bundle: #bundle)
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

    /// Sends the packet for `address` everywhere ``WakeOnLAN/destinations(interfaces:host:)`` says.
    /// Succeeds when at least one datagram left this device; it cannot tell whether the computer
    /// heard it.
    static func wake(_ address: HardwareAddress, host: String?, port: UInt16 = WakeOnLAN.port) throws(WakeError) {
        let destinations = WakeOnLAN.destinations(interfaces: localInterfaces(), host: host)
        guard !destinations.isEmpty else { throw .noLocalNetwork }
        try send(WakeOnLAN.magicPacket(for: address), to: destinations, port: port)
    }

    static func send(_ packet: [UInt8], to destinations: [WakeOnLAN.Destination], port: UInt16) throws(WakeError) {
        var sent = 0
        var refused = 0
        var lastError: Int32 = 0
        for destination in destinations {
            let error = sendDatagram(packet, to: destination, port: port)
            if error == 0 {
                sent += 1
            } else {
                // Without the multicast entitlement a broadcast may be refused as unroutable.
                let isBroadcast = destination.interface != nil
                if error == EACCES || error == EPERM || (isBroadcast && error == EHOSTUNREACH) { refused += 1 }
                lastError = error
            }
        }
        guard sent == 0 else { return }
        if refused == destinations.count { throw .notPermitted }
        throw .failed(String(cString: strerror(lastError)))
    }

    /// Sends ``copies`` of `packet` to one destination. Returns 0, or the `errno` of the first
    /// failure.
    private static func sendDatagram(_ packet: [UInt8], to destination: WakeOnLAN.Destination, port: UInt16) -> Int32 {
        let socket = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard socket >= 0 else { return errno }
        defer { close(socket) }
        var on: Int32 = 1
        guard setsockopt(socket, SOL_SOCKET, SO_BROADCAST, &on, socklen_t(MemoryLayout<Int32>.size)) == 0 else { return errno }
        if var index = destination.interface,
           setsockopt(socket, IPPROTO_IP, IP_BOUND_IF, &index, socklen_t(MemoryLayout<UInt32>.size)) != 0 {
            return errno
        }
        var target = sockaddr_in()
        target.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        target.sin_family = sa_family_t(AF_INET)
        target.sin_port = port.bigEndian
        guard inet_pton(AF_INET, destination.address, &target.sin_addr) == 1 else { return EINVAL }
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
            guard let entry, let address = entry.pointee.ifa_addr, address.pointee.sa_family == sa_family_t(AF_INET) else { return nil }
            let flags = Int32(entry.pointee.ifa_flags)
            let name = String(cString: entry.pointee.ifa_name)
            // On a broadcast interface, `ifa_dstaddr` is its network's broadcast address.
            let broadcast = flags & IFF_BROADCAST != 0 ? entry.pointee.ifa_dstaddr.flatMap(dotted) : nil
            guard let dottedAddress = dotted(address) else { return nil }
            return WakeOnLAN.Interface(
                name: name, index: if_nametoindex(name), address: dottedAddress, broadcast: broadcast,
                isUp: flags & IFF_UP != 0 && flags & IFF_RUNNING != 0, isLoopback: flags & IFF_LOOPBACK != 0
            )
        }
    }

    private static func dotted(_ address: UnsafeMutablePointer<sockaddr>) -> String? {
        guard address.pointee.sa_family == sa_family_t(AF_INET) else { return nil }
        var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        let result = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { inet in
            withUnsafePointer(to: inet.pointee.sin_addr) { inet_ntop(AF_INET, $0, &buffer, socklen_t(buffer.count)) }
        }
        guard result != nil else { return nil }
        return String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
    }
}

/// Reads a Mac's own hardware address over SSH: that of the interface its default route uses,
/// which is the one on its home network, and which Wake on LAN has to reach. On a Mac that uses a
/// private Wi-Fi address it is that network's private address, as it should be.
enum MacHardwareAddressQuery {
    /// Two plain commands, so that any login shell runs them.
    static let command = "/sbin/route -n get default; /sbin/ifconfig"

    /// The address in the command's output, if it has one.
    static func address(in output: String) -> HardwareAddress? {
        let lines = output.split(whereSeparator: \.isNewline)
        guard let route = lines.first(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("interface:") }),
              let interface = route.split(separator: ":", maxSplits: 1).last?.trimmingCharacters(in: .whitespaces),
              !interface.isEmpty
        else { return nil }
        // `ifconfig` starts each interface at the left margin ("en0: flags=…") and indents its details.
        var inInterface = false
        for line in lines {
            if let first = line.first, !first.isWhitespace {
                inInterface = line.hasPrefix("\(interface):")
            } else if inInterface {
                let fields = line.split(whereSeparator: \.isWhitespace)
                if fields.first == "ether", fields.count > 1 { return HardwareAddress(String(fields[1])) }
            }
        }
        return nil
    }
}
