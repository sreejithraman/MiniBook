// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import SwiftUI

/// What live dictation hears, over the top of the session, with the button that stops it. Each
/// phrase is typed on the computer as it settles; the bar shows the latest words, typed or not.
struct DictationBar: View {
    let session: SessionModel
    let state: DictationState

    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 10) {
            indicator
                .frame(width: 28, height: 28)
                .accessibilityHidden(true)
            content
                .frame(maxWidth: .infinity, alignment: .leading)
            if case .failed(let failure) = state.phase, failure.opensSettings {
                Button("Settings") { openURL(URL(string: UIApplication.openSettingsURLString)!) }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("dictation-settings")
            }
            Button(state.isFailed ? "Dismiss" : "Stop Dictation", systemImage: state.isFailed ? "xmark" : "stop.fill") {
                session.stopDictation()
            }
            .labelStyle(.iconOnly)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(.primary)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(.rect)
            .disabled(state.phase == .finishing)
            .accessibilityIdentifier(state.isFailed ? "dictation-dismiss" : "dictation-stop")
        }
        .padding(.leading, 14)
        .padding(.trailing, 4)
        .padding(.vertical, 2)
        .frame(maxWidth: 520)
        .modifier(FloatingPanel(cornerRadius: 26))
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("dictation-bar")
        // Nothing is announced while listening: VoiceOver's voice would be heard, and typed. Why
        // dictation stopped by itself is said once the microphone is closed.
        .onChange(of: state.isFailed) { _, failed in
            guard failed, case .failed(let failure) = state.phase else { return }
            AccessibilityNotification.Announcement(failure.message).post()
        }
    }

    @ViewBuilder
    private var indicator: some View {
        switch state.phase {
        case .starting, .finishing:
            ProgressView()
        case .listening:
            Image(systemName: "waveform")
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(.red)
                .symbolEffect(.variableColor.iterative, options: .repeating, isActive: !reduceMotion)
        case .failed:
            Image(systemName: "mic.slash.fill")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(.yellow)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch state.phase {
        case .failed(let failure):
            Text(failure.message)
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 8)
        default:
            let heard = state.heard
            Group {
                if heard.isEmpty {
                    Text(placeholder).foregroundStyle(.secondary)
                } else {
                    // The newest words matter: a long run is cut at its start.
                    Text(heard).truncationMode(.head)
                }
            }
            .lineLimit(1)
            .font(.subheadline)
            .accessibilityLabel("Dictation")
            .accessibilityValue(heard.isEmpty ? placeholder : heard)
            .accessibilityAddTraits(.updatesFrequently)
            .accessibilityIdentifier("dictation-heard")
        }
    }

    private var placeholder: String {
        switch state.phase {
        case .starting: String(localized: "Getting ready…")
        case .finishing: String(localized: "Typing the last words…")
        default: String(localized: "Listening. Words are typed on \(session.title) as you speak.")
        }
    }
}
