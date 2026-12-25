// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later
// Modified 2026-12-13 for MiniBook.

import RemoteDesktopCore
import SwiftUI
import MiniBookKit

/// Short numbered instructions for something that has to be done on the computer or in Settings.
struct HelpSheet: View {
    let topic: HelpTopic
    /// The computer's, where it is about one.
    var kind: ComputerKind?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(Array(topic.steps(on: kind).enumerated()), id: \.offset) { index, step in
                    Label {
                        Text(step)
                    } icon: {
                        Image(systemName: "\(index + 1).circle.fill")
                            .foregroundStyle(.tint)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Step \(index + 1): \(step)")
                }
                if topic == .enableScreenSharing {
                    Section("Away from Home") {
                        Label("Connect both devices to the same private network with Tailscale or your VPN.", systemImage: "network")
                        Label("Tap + in Computers and enter the computer’s VPN address or Tailscale name. Nearby discovery only looks on the local network.", systemImage: "plus.circle")
                        Label("If you use Tailscale, consider the computer’s full name, ending in .ts.net. Tailscale’s VPN On Demand can connect automatically for these names when its rule for your current network is set to Do Nothing.", systemImage: "network.badge.shield.half.filled")
                        Label("For a computer you also use at home, keep its name there as the address and enter the Tailscale or VPN name as its away address.", systemImage: "house")
                    }
                }
            }
            .navigationTitle(topic.title(on: kind))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents(topic == .enableScreenSharing ? [.large] : [.medium, .large])
    }
}
