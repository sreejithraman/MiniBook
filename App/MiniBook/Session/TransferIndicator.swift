// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later
// Modified 2026-12-13. Show only the progress ring in the floating toolbar.

import SwiftUI
import MiniBookKit

/// File transfer progress on the control strip: a ring that fills as transfers go.
///
/// Files dropped on or dragged from the remote display move without the Files sheet open, so this
/// is where progress shows. It stays briefly after the last transfer to show the outcome; a tap
/// opens Files.
struct TransferIndicator: View {
    let activity: TransferQueue.Activity
    var action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var symbol: String {
        switch activity.phase {
        case .finished: "checkmark"
        case .failed: "exclamationmark"
        case .active:
            switch activity.direction {
            case .upload: "arrow.up"
            case .download: "arrow.down"
            case nil: "arrow.up.arrow.down"
            }
        }
    }

    private var isFailure: Bool {
        if case .failed = activity.phase { true } else { false }
    }

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .stroke(.primary.opacity(0.25), lineWidth: 2.5)
                Circle()
                    .trim(from: 0, to: activity.fraction)
                    .stroke(isFailure ? AnyShapeStyle(.yellow) : AnyShapeStyle(.primary), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(reduceMotion ? nil : .linear(duration: 0.2), value: activity.fraction)
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(isFailure ? AnyShapeStyle(.yellow) : AnyShapeStyle(.primary))
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
            }
            .frame(width: 26, height: 26)
            .controlStripTarget()
        }
        .buttonStyle(.plain)
        // A piece of a bar: it cannot grow with the text, so it is shown large while held instead.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityShowsLargeContentViewer { Label(activity.summary, systemImage: symbol) }
        .accessibilityLabel("File Transfers")
        .accessibilityValue(activity.summary)
        .accessibilityHint("Opens Files")
        .accessibilityAddTraits(.updatesFrequently)
        .accessibilityIdentifier("transfer-indicator")
    }
}

/// Says how the transfers ended. The indicator goes away by itself soon after, and a narrow or hidden
/// toolbar has none. A view of its own, for the same reason as ``StripTransferIndicator``.
struct TransferAnnouncer: View {
    let session: SessionModel

    var body: some View {
        Color.clear.onChange(of: session.transfers.tally) { told, tally in
            guard let ending = tally.outcome(since: told)?.ending else { return }
            AccessibilityNotification.Announcement(ending).post()
        }
    }
}

private extension TransferQueue.Activity {
    var summary: String {
        switch phase {
        case .active(let remaining):
            let percent = fraction.formatted(.percent.precision(.fractionLength(0)))
            return remaining == 1 ? String(localized: "1 transfer, \(percent) done") : String(localized: "\(remaining) transfers, \(percent) done")
        case .finished, .failed:
            return phase.ending ?? ""
        }
    }
}

private extension TransferQueue.Activity.Phase {
    /// How the transfers ended, once they have.
    var ending: String? {
        switch self {
        case .active: nil
        case .finished(let count): count == 1 ? String(localized: "Transfer finished") : String(localized: "\(count) transfers finished")
        case .failed(let count): count == 1 ? String(localized: "1 transfer failed") : String(localized: "\(count) transfers failed")
        }
    }
}
