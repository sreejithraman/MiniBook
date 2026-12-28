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

    var isDefault: Bool { previews && haptics && !clicks }

    func reset() { (previews, haptics, clicks) = (true, true, false) }
}

/// App-wide settings: input, the clipboard, the app's icon, and the licences of what it is built from.
/// They apply as they are changed.
struct SettingsView: View {
    let environment: AppEnvironment
    @Environment(\.dismiss) private var dismiss

    private var keyboard = LaptopKeyboardSettings()
    @State private var preferences = SessionPreferences()
    @State private var confirmsReset = false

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
                        // The slider says its own name and value; these are for the eye, and one above
                        // the other at the largest text sizes.
                        LabeledContent("Trackpad Speed") {
                            Text(preferences.pointerSpeed, format: .percent.precision(.fractionLength(0))).monospacedDigit()
                        }
                        .accessibilityHidden(true)
                        Slider(value: $preferences.pointerSpeed, in: SessionPreferences.pointerSpeedRange, step: 0.25) {
                            Text("Trackpad Speed")
                        } minimumValueLabel: {
                            Image(systemName: "tortoise").accessibilityLabel("Slow")
                        } maximumValueLabel: {
                            Image(systemName: "hare").accessibilityLabel("Fast")
                        }
                        .accessibilityValue(preferences.pointerSpeed.formatted(.percent.precision(.fractionLength(0))))
                        .accessibilityIdentifier("trackpad-speed")
                    }
                    VStack(alignment: .leading) {
                        LabeledContent("Pointer Momentum") {
                            Text(preferences.pointerMomentum, format: .percent.precision(.fractionLength(0))).monospacedDigit()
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
                } footer: {
                    Text(preferences.clipboardMode.explanation)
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
                Section {
                    Button("Reset to Defaults") { confirmsReset = true }
                        .disabled(isDefault)
                        .accessibilityIdentifier("reset-settings")
                } footer: {
                    Text(isDefault ? "Settings are at their defaults." : Self.resetScope)
                }
            }
            .formLayout()
            .alert("Reset MiniBook’s Settings?", isPresented: $confirmsReset) {
                Button("Cancel", role: .cancel) {}
                Button("Reset", role: .destructive, action: reset)
            } message: {
                if preferences.clipboardMode == .off {
                    Text("Clipboard sharing will resume, and copies from the computer will arrive automatically. Your saved computers, passwords, SSH keys, app icon and toolbars won’t change.")
                } else {
                    Text(Self.resetScope)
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
                stored.takeSettings(from: new)
                stored.save(to: environment.defaults)
            }
        }
    }

    private static let resetScope: LocalizedStringKey = "Your saved computers, passwords, SSH keys, app icon and toolbars won’t change."

    private var isDefault: Bool { preferences.hasDefaultSettings && keyboard.isDefault }

    private func reset() {
        preferences.resetSettings()
        keyboard.reset()
        AccessibilityNotification.Announcement(String(localized: "Settings are at their defaults.")).post()
    }
}

private extension ClipboardMode {
    var explanation: LocalizedStringKey {
        switch self {
        case .explicit: "Copies from the computer arrive automatically. This device sends only when you paste."
        case .automatic: "Copies from the computer arrive automatically. This device sends automatically on encrypted connections. Otherwise, paste to send."
        case .off: "Nothing is shared in either direction, even for computers with Share Clipboard turned on."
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
                // In lines of its own length: in a proportional font most fit across an iPhone.
                Text(verbatim: notice)
                    .font(.footnote)
                    .accessibilityIdentifier("software-notices")
            }
            .textSelection(.enabled)
            .frame(maxWidth: 560, alignment: .leading)
            .padding()
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Licences")
        .navigationBarTitleDisplayMode(.inline)
    }
}
