// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import UIKit
import MiniBookKit

/// Also used by the laptop toolbar, so changes apply to open sessions immediately.
struct LaptopKeyboardSettings: DynamicProperty {
    @AppStorage("keyboard.characterPreview") var previews = true
    @AppStorage("keyboard.haptics") var haptics = true
    @AppStorage("keyboard.clicks") var clicks = false
}

/// App-wide settings: input, the clipboard, the app's icon, and the licences of what it is built from.
struct SettingsView: View {
    let environment: AppEnvironment
    @Environment(\.dismiss) private var dismiss

    private var keyboard = LaptopKeyboardSettings()
    @State private var preferences = SessionPreferences()

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "–"
        let build = info?["CFBundleVersion"] as? String ?? "–"
        return "\(short) (\(build))"
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Default Input", selection: $preferences.defaultInputPanel) {
                        ForEach(InputPanel.shown, id: \.self) { panel in
                            Text(panel.title).tag(panel)
                        }
                    }
                    .accessibilityIdentifier("default-input-panel")
                    Toggle("Natural Scrolling", isOn: $preferences.naturalScrolling)
                        .accessibilityIdentifier("natural-scrolling")
                    VStack(alignment: .leading) {
                        // The slider says its own name; this one is for the eye.
                        Text("Trackpad Speed").accessibilityHidden(true)
                        Slider(value: $preferences.pointerSpeed, in: SessionPreferences.pointerSpeedRange, step: 0.25) {
                            Text("Trackpad Speed")
                        } minimumValueLabel: {
                            Image(systemName: "tortoise").accessibilityLabel("Slow")
                        } maximumValueLabel: {
                            Image(systemName: "hare").accessibilityLabel("Fast")
                        }
                        .accessibilityValue(preferences.pointerSpeed.formatted(.percent))
                    }
                    VStack(alignment: .leading) {
                        HStack {
                            Text("Pointer Momentum")
                            Spacer()
                            Text(preferences.pointerMomentum, format: .percent.precision(.fractionLength(0)))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        .accessibilityHidden(true)
                        Slider(value: $preferences.pointerMomentum, in: SessionPreferences.pointerMomentumRange, step: 0.1) {
                            Text("Pointer Momentum")
                        }
                        .accessibilityValue(preferences.pointerMomentum.formatted(.percent.precision(.fractionLength(0))))
                        .accessibilityIdentifier("pointer-momentum")
                    }
                    Picker("Secondary Display Position", selection: $preferences.secondaryDisplayEdge) {
                        ForEach(DisplayEdge.allCases, id: \.self) { edge in
                            Text(edge.title).tag(edge)
                        }
                    }
                    .accessibilityIdentifier("secondary-display-edge")
                } header: {
                    Text("Input")
                }
                Section {
                    Picker("Clipboard Sharing", selection: $preferences.clipboardMode) {
                        ForEach(ClipboardMode.allCases, id: \.self) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    .accessibilityIdentifier("clipboard-mode")
                } header: {
                    Text("Clipboard Sharing")
                }
                if PictureInPictureCoordinator.isSupported {
                    Section {
                        Toggle("Start Automatically", isOn: $preferences.startsPictureInPicture)
                            .accessibilityIdentifier("picture-in-picture-automatically")
                    } header: {
                        Text("Picture in Picture")
                    } footer: {
                        Text("Keeps your session live in a small window when you go to another app.")
                    }
                }
                Section("Mac Keyboard") {
                    Toggle("Character Preview", isOn: keyboard.$previews)
                        .accessibilityIdentifier("keyboard-previews")
                    Toggle("Key Haptics", isOn: keyboard.$haptics)
                        .accessibilityIdentifier("keyboard-haptics")
                    Toggle("Key Clicks", isOn: keyboard.$clicks)
                        .accessibilityIdentifier("keyboard-clicks")
                }
                if UIApplication.shared.supportsAlternateIcons {
                    Section("App Icon") { AppIconPicker() }
                }
                Section("About") {
                    LabeledContent {
                        Text(version)
                    } label: {
                        Label {
                            Text("MiniBook")
                        } icon: {
                            Image(AppIconChoice.shared.icon.picture)
                                .resizable()
                                .frame(width: 28, height: 28)
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("MiniBook version")
                    .accessibilityValue(version)
                    .accessibilityIdentifier("app-version")
                    if let label = Bundle.main.object(forInfoDictionaryKey: "MiniBookDevLabel") as? String {
                        LabeledContent { Text(verbatim: label) } label: { Text(verbatim: "Dev Build") }
                            .accessibilityIdentifier("dev-build")
                    }
                    if let policy = URL(string: "https://sree.world/minibook/privacy") {
                        Link(destination: policy) {
                            Label("Privacy Policy", systemImage: "hand.raised")
                        }
                        .accessibilityIdentifier("privacy-policy")
                    }
                    NavigationLink {
                        LicencesView()
                    } label: {
                        Label("Licences", systemImage: "doc.text")
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear { preferences = SessionPreferences(defaults: environment.defaults) }
            .onChange(of: preferences) { _, new in
                // Only the input settings are this screen's; the rest is written by sessions.
                var stored = SessionPreferences(defaults: environment.defaults)
                stored.defaultInputPanel = new.defaultInputPanel
                stored.naturalScrolling = new.naturalScrolling
                stored.pointerSpeed = new.pointerSpeed
                stored.pointerMomentum = new.pointerMomentum
                stored.secondaryDisplayEdge = new.secondaryDisplayEdge
                stored.clipboardMode = new.clipboardMode
                stored.startsPictureInPicture = new.startsPictureInPicture
                stored.save(to: environment.defaults)
            }
        }
    }
}

/// The notices of the third-party work MiniBook includes, as shipped in the app bundle.
struct LicencesView: View {
    private var notice: String {
        guard let url = Bundle.main.url(forResource: "NOTICE", withExtension: nil), let text = try? String(contentsOf: url, encoding: .utf8) else {
            return ""
        }
        return text
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("MiniBook is free software under the GNU General Public License, version 3 or later. It comes with no warranty.")
                Text(notice)
                    .font(.footnote.monospaced())
                    .textSelection(.enabled)
                    .accessibilityIdentifier("software-notices")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .navigationTitle("Licences")
        .navigationBarTitleDisplayMode(.inline)
    }
}
