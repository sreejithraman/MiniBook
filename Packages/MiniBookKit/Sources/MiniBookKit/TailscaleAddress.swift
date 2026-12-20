// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Recognises the addresses Tailscale gives its devices.
enum TailscaleAddress {
    /// Whether `host` is a full MagicDNS name (`….ts.net`) or an address from Tailscale's ranges,
    /// 100.64.0.0/10 and fd7a:115c:a1e0::/48. Carriers use 100.64.0.0/10 for their own NAT too, so
    /// an IPv4 match only means that the address may be Tailscale's.
    static func matches(_ host: String) -> Bool {
        isFullName(host) || isInRange(host)
    }

    /// Whether `host` is a full MagicDNS name.
    static func isFullName(_ host: String) -> Bool {
        withoutTrailingDot(host).lowercased().hasSuffix(".ts.net")
    }

    /// Whether `address` is a literal address from Tailscale's ranges.
    static func isInRange(_ address: String) -> Bool {
        var v4 = in_addr()
        if inet_pton(AF_INET, address, &v4) == 1 {
            return UInt32(bigEndian: v4.s_addr) & 0xFFC0_0000 == 0x6440_0000
        }
        var v6 = in6_addr()
        if inet_pton(AF_INET6, address, &v6) == 1 {
            return withUnsafeBytes(of: v6) { $0.starts(with: [0xFD, 0x7A, 0x11, 0x5C, 0xA1, 0xE0]) }
        }
        return false
    }

    static func withoutTrailingDot(_ host: String) -> String {
        host.hasSuffix(".") ? String(host.dropLast()) : host
    }
}
