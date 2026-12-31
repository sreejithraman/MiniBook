// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import SwiftUI

/// A local field lets iOS finish dictation and input methods before any
/// keystrokes reach the remote app. The draft is discarded with the sheet.
struct ComposeTextSheet: View {
    let session: SessionModel
    @State private var text = ""
    @State private var confirmsDiscard = false
    @State private var confirmsLineBreaks = false
    @FocusState private var isEditing: Bool
    /// How many times the text has asked for the keyboard: once as it opens, and after each question.
    @State private var requests = 0
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @ScaledMetric(relativeTo: .body) private var lineHeight = 21.0

    private var sendsLineBreaks: Bool {
        !session.computer.isDemo && text.contains(where: \.isNewline)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                TextEditor(text: $text)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($isEditing)
                    .accessibilityLabel("Text to Send")
                    .accessibilityIdentifier("text-draft")
                    .scrollContentBackground(.hidden)
                    .overlay(alignment: .topLeading) {
                        if text.isEmpty {
                            Text("Type or dictate…")
                                .foregroundStyle(Color.supportingText)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 8)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, verticalSizeClass == .compact ? 0 : 4)
                    .frame(minHeight: max(44, lineHeight + 16))
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 18))
                // Keep at least one whole line of the draft visible above a landscape keyboard.
                ViewThatFits(in: .vertical) {
                    guidance
                        .font(.footnote)
                        .foregroundStyle(Color.supportingText)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 8)
                        .padding(.top, 8)
                    Color.clear.frame(height: 0)
                }
            }
            .padding(.horizontal)
            .padding(.vertical, verticalSizeClass == .compact ? 4 : 16)
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("Compose Text")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) {
                        if text.isEmpty { session.setPresentedTool(nil) } else { confirmsDiscard = true }
                    }
                    .accessibilityIdentifier("cancel-text")
                    .alert("Discard this draft?", isPresented: $confirmsDiscard) {
                        Button("Discard Draft", role: .destructive) { session.setPresentedTool(nil) }
                        Button("Keep Editing", role: .cancel) { requests += 1 }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send") {
                        if sendsLineBreaks {
                            confirmsLineBreaks = true
                        } else {
                            session.submitComposedText(text)
                        }
                    }
                    .disabled(text.isEmpty || !session.acceptsInput)
                    .accessibilityIdentifier("send-text")
                    .alert("Line breaks can run commands or send messages on \(session.title).", isPresented: $confirmsLineBreaks) {
                        Button("Send") { session.submitComposedText(text) }
                        Button("Keep Editing", role: .cancel) { requests += 1 }
                    }
                }
            }
            .task(id: requests) { await takeKeyboard() }
        }
        .interactiveDismissDisabled(!text.isEmpty)
        .holdsUnsavedWork(!text.isEmpty)
    }

    /// A request is refused while the text has no window yet or something else holds the keyboard, and iOS may not ask again.
    /// So this does for a moment, until the text has had it once: from then on hiding it is the person's choice.
    private func takeKeyboard() async {
        for _ in 0..<20 {
            guard !isEditing, !confirmsDiscard, !confirmsLineBreaks, session.uiState.isComposingText else { return }
            isEditing = true
            guard (try? await Task.sleep(for: .milliseconds(100))) != nil else { return }
        }
    }

    @ViewBuilder
    private var guidance: some View {
        if session.computer.isDemo {
            Text("Tap Send to try typing on the demo desktop. Use sample text here.")
        } else {
            Text("When you tap Send, MiniBook types the text at the cursor on \(session.title).")
        }
    }
}
