// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0
// Modified 2026-12-12 for MiniBook.

import MiniBookKit
import RemoteDesktopCore
import Testing

@Suite struct PresentationTests {
    @Test func aFailureWithoutAHostNamesNoEmptyQuotes() {
        let message = ConnectionFailure.unreachable(host: "", detail: "").message
        #expect(!message.contains("“”"))
        #expect(message.hasPrefix("The computer didn’t respond."))
        #expect(ConnectionFailure.unreachable(host: "studio.local", detail: "").message.hasPrefix("“studio.local” didn’t respond."))
    }

    private static let tailscaleHint = "If you connect through Tailscale, check that it’s connected on both devices."

    @Test(arguments: ["studio.tail1234.ts.net", "100.101.102.103", "fd7a:115c:a1e0::1"])
    func notReachingATailscaleAddressSuggestsCheckingTailscale(host: String) {
        let computer = ComputerConfiguration(host: host)
        let failures: [ConnectionFailure] = [.unreachable(host: host, detail: ""), .unreachable(host: "", detail: "offline"), .timedOut(phase: .reachingHost)]
        for failure in failures {
            #expect(failure.message(connectingTo: computer) == "\(failure.message)\n\n\(Self.tailscaleHint)")
        }
    }

    @Test(arguments: ["studio.local", "studio", "192.168.1.40", "ts.net.example.com"])
    func notReachingAnotherAddressKeepsTheGeneralMessage(host: String) {
        let computer = ComputerConfiguration(host: host)
        for failure in [ConnectionFailure.unreachable(host: host, detail: ""), .timedOut(phase: .reachingHost)] {
            #expect(failure.message(connectingTo: computer) == failure.message)
        }
    }

    @Test func failuresTailscaleDoesNotExplainDoNotMentionIt() {
        let computer = ComputerConfiguration(host: "studio.tail1234.ts.net")
        let failures: [ConnectionFailure] = [
            .timedOut(phase: .openingTunnel), .timedOut(phase: .negotiating), .timedOut(phase: .waitingForRemoteUser),
            .authenticationFailed(detail: nil), .tunnelFailed(detail: ""), .cancelled,
        ]
        for failure in failures {
            #expect(failure.message(connectingTo: computer) == failure.message, "\(failure)")
        }
    }

    @Test func theHintSaysWhichSideIsOffWhenThisDeviceCanTell() {
        let computer = ComputerConfiguration(host: "studio.tail1234.ts.net")
        let failure = ConnectionFailure.unreachable(host: computer.host, detail: "")
        #expect(failure.message(connectingTo: computer, tailscale: .off).hasSuffix("Tailscale looks off on this device. Turn it on, and MiniBook tries again when you return."))
        #expect(failure.message(connectingTo: computer, tailscale: .connected).hasSuffix("Check that it’s connected on the computer too."))
        let other = ComputerConfiguration(host: "studio.local")
        #expect(failure.message(connectingTo: other, tailscale: .off) == failure.message, "Tailscale has nothing to do with it")
    }

    /// Tailscale leads to the away address without the permission.
    @Test func withoutLocalNetworkAccessTheAwayAddressIsStillAWay() {
        var computer = ComputerConfiguration(host: "studio-mac.local")
        #expect(!ConnectionFailure.localNetworkDenied.mayInvolveTailscale(connectingTo: computer))
        computer.awayHost = "studio-mac.tail1234.ts.net"
        #expect(ConnectionFailure.localNetworkDenied.mayInvolveTailscale(connectingTo: computer))
    }

    @Test func anAwayAddressOnTailscaleCountsToo() {
        var computer = ComputerConfiguration(host: "studio.local")
        computer.awayHost = "studio.tail1234.ts.net"
        #expect(ConnectionFailure.unreachable(host: computer.host, detail: "").mayInvolveTailscale(connectingTo: computer))
    }

    @Test func notReachingAnSSHServerOnTailscaleSuggestsCheckingIt() {
        var computer = ComputerConfiguration(host: "studio.local")
        computer.tunnel.isEnabled = true
        computer.tunnel.host = "gateway.tail1234.ts.net"
        let failure = ConnectionFailure.tunnelServerUnreachable(detail: "It didn’t answer.")
        #expect(failure.message(connectingTo: computer) == "\(failure.message)\n\n\(Self.tailscaleHint)")
        #expect(failure.message(connectingTo: computer, tailscale: .connected).hasSuffix("Check that it’s connected on the SSH server too."))
        // The server answered: whatever is wrong is past it.
        #expect(!ConnectionFailure.tunnelFailed(detail: "").mayInvolveTailscale(connectingTo: computer))
        computer.tunnel.host = "gateway.example.com"
        #expect(failure.message(connectingTo: computer) == failure.message)
    }

    /// The SSH server reaches the computer then, and this device has already reached the server.
    @Test func aTunnelledConnectionDoesNotMentionTailscale() {
        var computer = ComputerConfiguration(host: "studio.tail1234.ts.net")
        computer.tunnel.isEnabled = true
        let failure = ConnectionFailure.unreachable(host: computer.host, detail: "")
        #expect(failure.message(connectingTo: computer) == failure.message)
    }

    @Test func anEmptyDetailLeavesNoTrailingSpace() {
        let failures: [ConnectionFailure] = [.tunnelFailed(detail: ""), .protocolViolation(detail: "")]
        for failure in failures {
            #expect(failure.message.hasSuffix("."), "\(failure)")
        }
        #expect(DisconnectReason.protocolViolation(detail: "").message.hasSuffix("."))
    }

    @Test func anEmptyReasonFromTheRemoteComputerIsReplacedWithOneThatSaysSomething() {
        #expect(DisconnectReason.remoteClosed(detail: "").message == DisconnectReason.remoteClosed(detail: nil).message)
        #expect(DisconnectReason.remoteClosed(detail: "Logged out.").message == "Logged out.")
    }

    @Test func transportFailuresAreWorded() {
        let failures: [TransportError] = [.timedOut, .closed, .localNetworkDenied, .addressInUse(port: 5900)]
        for failure in failures {
            #expect(failure.explanation.hasSuffix("."), "\(failure)")
            #expect(!failure.explanation.contains("("), "\(failure)")
        }
    }
}
