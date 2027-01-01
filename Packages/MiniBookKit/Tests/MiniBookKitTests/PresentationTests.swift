// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0
// Modified 2026-12-12 for MiniBook.

import MiniBookKit
import RemoteDesktopCore
import RemoteDesktopTransport
import Testing

@Suite struct PresentationTests {
    @Test func aFailureWithoutAHostNamesNoEmptyQuotes() {
        let message = ConnectionFailure.unreachable(host: "", detail: "").message
        #expect(!message.contains("“”"))
        #expect(message.hasPrefix("The computer didn’t respond."))
        #expect(ConnectionFailure.unreachable(host: "studio.local", detail: "").message.hasPrefix("“studio.local” didn’t respond."))
    }

    @Test func aRefusalSaysSoAndWhatToTurnOn() {
        #expect(ConnectionFailure.refused(host: "studio.local").message == "“studio.local” refused the connection. Check that Screen Sharing is turned on.")
        #expect(ConnectionFailure.refused(host: "").message == "The computer refused the connection. Check that Screen Sharing is turned on.")
        #expect(ConnectionFailure.refused(host: "studio.local").recoveryActions.contains(.showHelp(topic: .enableScreenSharing)))

        let server = Endpoint(host: "studio.local", port: 22)
        let refusal = SSHConnectionError.unreachable(.refused)
        // The server may be any computer, a gateway too.
        #expect(refusal.tunnelFailure(server: server).message == "The SSH tunnel couldn’t be set up. The SSH server at studio.local:22 refused the connection. Check that SSH is turned on. On a Mac, that’s Remote Login.")
        #expect(refusal.fileAccessMessage(server: server) == "“studio.local” refused the SSH connection. Check that Remote Login is turned on.")
    }

    /// Omarchy has no Remote Login, and comes with SSH turned off.
    @Test(arguments: [(TransportError.refused, "refused the SSH connection"), (.timedOut, "didn’t answer over SSH")])
    func onOmarchySSHIsTurnedOnInItsMenu(error: TransportError, problem: String) {
        let failure = SSHConnectionError.unreachable(error)
        #expect(failure.fileAccessMessage(server: Endpoint(host: "omarchy", port: 22), on: .omarchy)
            == "“omarchy” \(problem). On Omarchy, turn on SSH in the Omarchy menu: Setup › Security › SSHD.")
        #expect(HelpTopic.enableRemoteLogin.title(on: .omarchy) == "How to Turn On SSH")
        #expect(HelpTopic.enableRemoteLogin.steps(on: .omarchy).contains { $0.contains("SSHD") })
        #expect(HelpTopic.enableRemoteLogin.steps(on: .macStudio) == HelpTopic.enableRemoteLogin.steps(on: nil))
    }

    @Test func settingUpOmarchyHasStepsOfItsOwn() {
        let topic = HelpTopic.enableScreenSharing
        #expect(topic.title(on: .omarchy) == "How to Set Up Omarchy" && topic.title(on: .mac) == topic.title(on: nil))
        #expect(topic.steps(on: .omarchy).joined().contains("wayshare setup") && !topic.steps(on: .omarchy).joined().contains("Mac"))
        #expect(topic.steps(on: .macMini) == topic.steps(on: nil))
    }

    @Test func tailRemoteSetupMatchesTheHostPlatform() {
        let topic = HelpTopic.enableScreenSharing
        let steps = topic.steps(on: .omarchy, usingTailRemote: true).joined()
        #expect(steps.contains("Tailscale") && steps.contains("tailremote-host.service"))
        #expect(steps.contains("https://") && steps.contains(".ts.net:7443"))
        #expect(!steps.contains("wayshare setup"))
        let mac = topic.steps(on: .mac, usingTailRemote: true).joined()
        #expect(mac.contains("Connection Method") && mac.contains("Screen Sharing") && !mac.contains("Use TailRemote"))
        #expect(mac.contains("TailRemote Display") && mac.contains("display remove"))
        #expect(mac.contains("Accessibility") && mac.contains("Screen Recording") && !mac.contains("systemctl"))
        let login = HelpTopic.enableRemoteLogin
        #expect(login.steps(on: .omarchy, usingTailRemote: true) == login.steps(on: .omarchy))
    }

    /// The computer that refused was reached, so only another of its addresses can need Tailscale.
    @Test func aRefusalSuggestsTailscaleOnlyForAnotherAddress() {
        var computer = ComputerConfiguration(host: "studio.tail1234.ts.net")
        let failure = ConnectionFailure.refused(host: computer.host)
        #expect(!failure.mayInvolveTailscale(connectingTo: computer))
        computer.awayHost = "100.101.102.103"
        #expect(!failure.mayInvolveTailscale(connectingTo: computer), "Tailscale led to the computer")
        computer.host = "192.168.1.40"
        computer.awayHost = "studio.tail1234.ts.net"
        #expect(ConnectionFailure.refused(host: computer.host).mayInvolveTailscale(connectingTo: computer))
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
