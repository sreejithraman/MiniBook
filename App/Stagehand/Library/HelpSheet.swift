// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later
// Modified 2026-12-13 for Stagehand.

import RemoteDesktopCore
import SwiftUI
import StagehandKit

/// Short numbered instructions for something that has to be done on the Mac or in Settings.
struct HelpSheet: View {
    let topic: HelpTopic
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(Array(topic.steps.enumerated()), id: \.offset) { index, step in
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
                        Label("Tap + in Computers and enter the Mac’s VPN address or Tailscale name. Nearby discovery only looks on the local network.", systemImage: "plus.circle")
                    }
                }
            }
            .navigationTitle(topic.title)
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
