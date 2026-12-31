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
            if let host = session.tailRemoteOffer {
                VStack(spacing: 16) {
                    Text("Use TailRemote for “\(session.title)”?")
                        .font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                    if session.kind == .omarchy {
                        Text("TailRemote is available at \(host). MiniBook can use it over Tailscale without your computer password. Your WayShare settings will stay saved.")
                    } else {
                        Text("TailRemote is available at \(host). MiniBook can use it over Tailscale without your computer password. Your Screen Sharing settings will stay saved.")
                    }
                    Text("You can change this later in Edit Computer.")
                        .font(.subheadline)
                        .foregroundStyle(Color.supportingText)
                    if session.kind == .omarchy {
                        Button("Use TailRemote") { session.chooseTailRemote(true) }
                            .buttonStyle(.action(.primary))
                        Button("Keep Using WayShare") { session.chooseTailRemote(false) }
                            .buttonStyle(.action(.secondary))
                    } else {
                        Button("Keep Using Screen Sharing") { session.chooseTailRemote(false) }
                            .buttonStyle(.action(.primary))
                            .keyboardShortcut(.defaultAction)
                        Button("Use TailRemote") { session.chooseTailRemote(true) }
                            .buttonStyle(.action(.secondary))
                    }
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: 400)
                .padding()
            } else {
                steps
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("connecting")
    }

    private var steps: some View {
        VStack(spacing: 20) {
            Image(kind: session.shownKind)
                .font(.system(size: 48, weight: .medium))
                .foregroundStyle(session.accent.glyph)
                .frame(width: 96, height: 96)
                .background(session.accent.tile, in: .rect(cornerRadius: 24))
                .accessibilityHidden(true)
            VStack(spacing: 4) {
                Text(session.title)
                    .font(.title2.bold())
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                // Spoken as the progress bar's value.
                Text(step?.title ?? String(localized: "Connecting…"))
                    .font(.subheadline)
                    .foregroundStyle(Color.supportingText)
                    .accessibilityHidden(true)
                if let explanation = step?.explanation {
                    Text(explanation)
                        .font(.footnote)
                        .foregroundStyle(Color.supportingText)
                        .multilineTextAlignment(.center)
                        .accessibilityIdentifier("connecting-explanation")
                }
            }
            ProgressView(value: min(max(completedSteps, 0.3), totalSteps), total: totalSteps)
                .tint(.primary)
                // Only how full the bar is: a fade between two steps would show the words of both at once,
                // and a bar still on its way would cross them.
                .animation(.easeOut(duration: 0.15), value: step)
                .geometryGroup()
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

/// The ways forward from an interruption, stacked with the best one first.
struct RecoveryActions<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        // One arrangement, whatever would fit beside each other.
        ActionButtons { content }
    }
}

extension View {
    /// Lets the person feel once how the connection they asked for turned out.
    func playsConnectionFeedback(of session: SessionModel) -> some View {
        onChange(of: session.connectionFeedback, initial: true) {
            guard let feedback = session.takeConnectionFeedback() else { return }
            UINotificationFeedbackGenerator().notificationOccurred(feedback == .ready ? .success : .error)
        }
    }
}

/// A failed connection attempt, with the ways forward that the failure itself suggests.
struct FailureView: View {
    let session: SessionModel
    let failure: ConnectionFailure
    @State private var helpTopic: HelpTopic?
    @State private var asksAboutTunnel = false
    @Environment(\.openURL) private var openURL
    @Environment(\.launchOptions) private var launchOptions

    var body: some View {
        ScrollIfNeeded {
            message
        }
        .sheet(item: $helpTopic) { HelpSheet(topic: $0, kind: helpKind($0)) }
        .alert("Connect Without the SSH Tunnel?", isPresented: $asksAboutTunnel) {
            Button("Connect Without Tunnel") { session.perform(.connectWithoutTunnel) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This attempt goes straight to the computer, without the tunnel’s protection. Your saved settings won’t change.")
        }
        .playsConnectionFeedback(of: session)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("connection-failure")
    }

    private var message: some View {
        ContentUnavailableView {
            Label(failure.title, systemImage: failure.symbolName)
        } description: {
            // The title bar names the computer.
            Text(failure.message(connectingTo: session.computer, tailscale: session.tailscaleStatus, naming: nil))
        } actions: {
            let actions = failure.tailRemoteDidNotRespond(on: session.computer) ? [.retry, .editConnection] : failure.recoveryActions
            let tailscale = tailscaleApp
            // Nothing else helps while Tailscale is off, so turning it on comes first then.
            let leadsWithTailscale = tailscale != nil && session.tailscaleStatus == .off
            RecoveryActions {
                if let tailscale, leadsWithTailscale {
                    openTailscale(tailscale).buttonStyle(.action(.primary))
                }
                ForEach(Array(actions.enumerated()), id: \.offset) { index, action in
                    if index == 1, let tailscale, !leadsWithTailscale {
                        openTailscale(tailscale).buttonStyle(.action(.secondary))
                    }
                    if index == 0, !leadsWithTailscale {
                        button(for: action).buttonStyle(.action(.primary))
                    } else if case .showHelp = action {
                        button(for: action).buttonStyle(.action(.tertiary))
                    } else {
                        button(for: action).buttonStyle(.action(.secondary))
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
        switch action {
        case .showHelp(let topic): topic.title(on: helpKind(topic))
        // It asks first.
        case .connectWithoutTunnel: String(localized: "Connect Without SSH Tunnel…")
        default: action.title(on: session.likelyKind)
        }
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
            case .connectWithoutTunnel:
                asksAboutTunnel = true
            default:
                session.perform(action)
            }
        }
    }
}
