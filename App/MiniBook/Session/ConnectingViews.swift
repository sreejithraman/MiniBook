// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later
// Modified 2026-12-13 for MiniBook.

import RemoteDesktopCore
import SwiftUI
import MiniBookKit

/// Shown while a connection attempt runs: which computer, how far along, and a way out.
struct ConnectingView: View {
    let session: SessionModel
    let step: ConnectionPhase?

    /// Steps a direct connection goes through; a tunnel adds one in front.
    private var totalSteps: Double { session.computer.tunnel.isEnabled ? 7 : 6 }

    private var completedSteps: Double {
        guard session.connectionProgress >= 0 else { return 0.3 }
        return Double(session.connectionProgress) + (session.computer.tunnel.isEnabled ? 1 : 0) - 0.5
    }

    var body: some View {
        ScrollIfNeeded {
            steps
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("connecting")
    }

    private var steps: some View {
        VStack(spacing: 20) {
            Image(kind: session.shownKind)
                .font(.system(size: 42, weight: .medium))
                .foregroundStyle(.tint)
                .frame(width: 90, height: 90)
                .background(.tint.opacity(0.10), in: .rect(cornerRadius: 26))
                .accessibilityHidden(true)
            VStack(spacing: 6) {
                Text(session.title)
                    .font(.title2.bold())
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                // Spoken as the progress bar's value.
                Text(step?.title ?? String(localized: "Connecting…"))
                    .font(.subheadline)
                    .foregroundStyle(Color.supportingText)
                    .contentTransition(.opacity)
                    .accessibilityHidden(true)
            }
            ProgressView(value: min(max(completedSteps, 0.3), totalSteps), total: totalSteps)
                .frame(maxWidth: 240)
                .accessibilityLabel("Connection Progress")
                .accessibilityValue(step?.title ?? String(localized: "Connecting"))
            if session.computer.tunnel.isEnabled {
                Label("SSH Tunnel", systemImage: "lock.fill")
                    .font(.footnote)
                    .foregroundStyle(Color.supportingText)
            }
        }
        .padding()
    }
}

/// A failed connection attempt, with the ways forward that the failure itself suggests.
struct FailureView: View {
    let session: SessionModel
    let failure: ConnectionFailure
    @State private var helpTopic: HelpTopic?
    @Environment(\.openURL) private var openURL
    @Environment(\.launchOptions) private var launchOptions

    var body: some View {
        ScrollIfNeeded {
            message
        }
        .sheet(item: $helpTopic) { HelpSheet(topic: $0, kind: helpKind($0)) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("connection-failure")
    }

    private var message: some View {
        ContentUnavailableView {
            Label(failure.title, systemImage: failure.symbolName)
        } description: {
            Text(failure.message(connectingTo: session.computer, tailscale: session.tailscaleStatus))
        } actions: {
            let actions = failure.recoveryActions
            let tailscale = tailscaleApp
            // Nothing else helps while Tailscale is off, so turning it on comes first then.
            let leadsWithTailscale = tailscale != nil && session.tailscaleStatus == .off
            ActionButtons {
                if let tailscale, leadsWithTailscale {
                    openTailscale(tailscale).buttonStyle(.borderedProminent).tint(.prominentFill)
                }
                ForEach(Array(actions.enumerated()), id: \.offset) { index, action in
                    if index == 1, let tailscale, !leadsWithTailscale {
                        openTailscale(tailscale).buttonStyle(.bordered)
                    }
                    if index == 0, !leadsWithTailscale {
                        button(for: action).buttonStyle(.borderedProminent).tint(.prominentFill)
                    } else if case .showHelp = action {
                        button(for: action)
                    } else {
                        button(for: action).buttonStyle(.bordered)
                    }
                }
            }
        }
    }

    /// Help with SSH is about the tunnel's server, which can be another computer.
    private func helpKind(_ topic: HelpTopic) -> ComputerKind? {
        topic == .enableRemoteLogin && !session.computer.tunnelServerIsComputer ? nil : session.likelyKind
    }

    private func title(of action: RecoveryAction) -> String {
        guard case .showHelp(let topic) = action else { return action.title(on: session.likelyKind) }
        return topic.title(on: helpKind(topic))
    }

    /// Opens the Tailscale app, where it is installed and may be what is off.
    private var tailscaleApp: URL? {
        guard failure.mayInvolveTailscale(connectingTo: session.computer), session.tailscaleStatus != .connected,
              let url = URL(string: "tailscale://"),
              // No simulator has the app; UI tests see the button all the same.
              launchOptions.isUITestMode || UIApplication.shared.canOpenURL(url)
        else { return nil }
        return url
    }

    private func openTailscale(_ url: URL) -> some View {
        Button("Open Tailscale") { openURL(url) }
            .accessibilityIdentifier("open-tailscale")
    }

    private func button(for action: RecoveryAction) -> some View {
        Button(title(of: action)) {
            switch action {
            case .showHelp(let topic):
                helpTopic = topic
            case .openSystemSettings:
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            default:
                session.perform(action)
            }
        }
    }
}
