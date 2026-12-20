// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

@testable import MiniBookKit
import Testing

@Suite struct TailscaleAddressTests {
    @Test(arguments: [
        "studio-mac.tail1234.ts.net", "Studio-Mac.Tail1234.TS.NET", "studio-mac.tail1234.ts.net.",
        "100.64.0.0", "100.101.102.103", "100.127.255.255",
        "fd7a:115c:a1e0::", "FD7A:115C:A1E0::1", "fd7a:115c:a1e0:ab12:4843:cd96:6258:b240",
        "fd7a:115c:a1e0:ffff:ffff:ffff:ffff:ffff", "fd7a:115c:a1e0::100.101.102.103",
    ])
    func recognises(host: String) {
        #expect(TailscaleAddress.matches(host))
    }

    @Test(arguments: [
        "", "studio-mac", "studio-mac.local", "ts.net", "ts.net.", "ts.net.example.com", "studio.ts.net.example.com",
        "studio.notts.net", "studio-ts.net", "studio.ts.network", "studio.tail1234.ts.net..",
        "100.63.255.255", "100.128.0.0", "101.64.0.0", "10.100.64.1", "64.100.0.1", "100.64.0", "100.64.0.256",
        "100.64.0.1.example.com",
        "fd7a:115c:a1df:ffff:ffff:ffff:ffff:ffff", "fd7a:115c:a1e1::", "fd7a:115c::a1e0", "fe80::1", "::1",
    ])
    func leavesAlone(host: String) {
        #expect(!TailscaleAddress.matches(host))
    }
}
