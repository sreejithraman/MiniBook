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
    /// Goes on to adding the computer that is now set up, from where that is possible.
    var onAdd: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var usingTailRemote = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if topic == .enableScreenSharing {
                        Picker("Setup instructions", selection: $usingTailRemote) {
                            if kind == .omarchy {
                                Text(verbatim: "WayShare").tag(false)
                            } else {
                                Text("Screen Sharing").tag(false)
                            }
                            Text(verbatim: "TailRemote").tag(true)
                        }
                        .pickerStyle(.segmented)
                    }
                    ForEach(Array(topic.steps(on: kind, usingTailRemote: usingTailRemote).enumerated()), id: \.offset) { index, step in
                        Label {
                            Text(step)
                        } icon: {
                            Image(systemName: "\(index + 1).circle.fill")
                                .foregroundStyle(topic == .enableScreenSharing ? ComputerTint(kind: kind).symbol : .primary)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("Step \(index + 1): \(step)")
                    }
                    if usingTailRemote, let url = URL(string: kind == .omarchy
                        ? "https://github.com/LewisOrton/tailremote/blob/main/linux/README.md#install"
                        : "https://github.com/LewisOrton/tailremote#quick-start") {
                        Link("TailRemote installation guide", destination: url)
                    }
                } header: {
                    if topic == .enableScreenSharing {
                        HStack(spacing: 12) {
                            ComputerTile(kind: kind ?? .mac)
                            Text(kind == .omarchy ? "Set Up Omarchy" : "Set Up Your Mac")
                                .font(.title3.bold())
                                .foregroundStyle(Color.primary)
                                .accessibilityAddTraits(.isHeader)
                        }
                        .textCase(nil)
                        .padding(.bottom, 8)
                    }
                }
                if let onAdd {
                    Section {
                        ActionButtons {
                            Button("Add a Computer", systemImage: "plus", action: onAdd)
                                .buttonStyle(.action(.primary))
                                .accessibilityIdentifier("help-add-computer")
                        }
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
                if topic == .enableScreenSharing, !usingTailRemote {
                    Section("Away from Home") {
                        Label("Connect both devices to the same private network with Tailscale or your VPN.", systemImage: "network")
                        Label("Tap + in Computers and enter the computer’s VPN address or Tailscale name. Nearby discovery only looks on the local network.", systemImage: "plus.circle")
                        Label("If you use Tailscale, consider the computer’s full name, ending in .ts.net. Tailscale’s VPN On Demand can connect automatically for these names when its rule for your current network is set to Do Nothing.", systemImage: "network.badge.shield.half.filled")
                        Label("For a computer you also use at home, keep its name there as the address and enter the Tailscale or VPN name as its away address.", systemImage: "house")
                    }
                }
            }
            .navigationTitle(topic == .enableScreenSharing ? String(localized: "Setup Guide") : topic.title(on: kind))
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
