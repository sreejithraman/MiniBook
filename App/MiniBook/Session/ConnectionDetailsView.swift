// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import RemoteDesktopCore
import SwiftUI

/// How the session is connected, to read only. From the title, or from More while the title bar is hidden.
struct ConnectionDetailsView: View {
    let session: SessionModel
    /// Where no title bar says whose connection this is.
    var showsName = false
    /// Where the stream's readings come from, if there are any.
    var statistics: (any SessionStatisticsSource)?
    @ScaledMetric(relativeTo: .subheadline) private var iconWidth = DetailRow.iconWidth
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if showsName {
                Text(verbatim: session.title)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("connection-name")
            }
            protection
            if let info = session.info, !session.computer.isDemo {
                VStack(alignment: .leading, spacing: 12) {
                    DetailRow(title: "Mode", value: mode(info), systemImage: info.mode == .highPerformance ? "bolt" : "speedometer")
                    if let display = session.selectedDisplay {
                        DetailRow(title: displayTitle(display), value: resolution(display), systemImage: "display")
                    }
                    sound
                }
                if let statistics {
                    Divider()
                    StreamStatistics(source: statistics)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("connection-details-view")
    }

    @ViewBuilder
    private var protection: some View {
        switch session.protection {
        case .onDevice:
            lead("hand.tap", Text("On This Device"), Text("This demo runs entirely on your device."))
        case .tunnelled:
            lead("lock.shield", Text("Encrypted SSH Tunnel"), session.protocolName.map { Text(verbatim: $0) })
        case .encrypted:
            lead("lock.shield", Text("Direct Connection"), session.protocolName.map { Text("\($0) · Encrypted") })
        case .notSecure:
            lead("lock.open", Text("Not Secure"), Text(verbatim: SessionBanner.notEncryptedMessage), warns: true)
        case nil:
            lead("info.circle", Text(verbatim: session.statusLine), nil)
        }
    }

    private func lead(_ symbol: String, _ title: Text, _ detail: Text?, warns: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DetailRow.spacing(textSize)) {
            Image(systemName: symbol)
                .font(.title3.weight(.medium))
                .frame(width: iconWidth)
                .foregroundStyle(warns ? AnyShapeStyle(.orange) : AnyShapeStyle(.primary))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                title.font(.headline)
                detail?.font(.subheadline).foregroundStyle(Color.supportingText)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("connection-protection")
    }

    /// The warning above has no room for what carries an unencrypted session.
    private func mode(_ info: SessionInfo) -> String {
        guard session.protection == .notSecure, let name = session.protocolName else { return info.mode.title }
        return "\(info.mode.title) · \(name)"
    }

    private func displayTitle(_ display: RemoteDisplay) -> LocalizedStringKey {
        guard session.layout.displays.count > 1, let number = session.number(of: display.id) else { return "Display" }
        return "Display \(number)"
    }

    private func resolution(_ display: RemoteDisplay) -> String {
        let size = display.resolution
        return display.isHDR ? String(localized: "\(size) · HDR") : size
    }

    @ViewBuilder
    private var sound: some View {
        switch session.sound {
        case .on: DetailRow(title: "Sound", value: String(localized: "On"), systemImage: "speaker.wave.2")
        case .muted: DetailRow(title: "Sound", value: String(localized: "Muted"), systemImage: "speaker.slash")
        case .unavailable(let reason):
            DetailRow(title: "Sound", value: String(localized: "Unavailable"), systemImage: "speaker.slash", explanation: reason.explanation)
        }
    }
}

extension RemoteDisplay {
    /// "2560 × 1600", in pixels and without grouping.
    var resolution: String {
        let style = IntegerFormatStyle<Int>.number.grouping(.never)
        return "\(pixelSize.width.formatted(style)) × \(pixelSize.height.formatted(style))"
    }
}

/// A label and what it is, side by side while both fit.
private struct DetailRow: View {
    let title: LocalizedStringKey
    let value: String
    var systemImage: String?
    var explanation: String?
    /// The column of symbols that every line of the details keeps clear, and what is between it and the words.
    static let iconWidth: CGFloat = 22
    /// Less for the largest text, where a word has hardly the width it needs.
    static func spacing(_ textSize: DynamicTypeSize) -> CGFloat { textSize.isAccessibilitySize ? 4 : 10 }
    @Environment(\.dynamicTypeSize) private var textSize
    @ScaledMetric(relativeTo: .subheadline) private var iconWidth = DetailRow.iconWidth

    private var inset: CGFloat { systemImage == nil ? 0 : iconWidth + Self.spacing(textSize) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    label.fixedSize()
                    Spacer(minLength: 0)
                    text.fixedSize()
                }
                VStack(alignment: .leading, spacing: 2) {
                    label
                    text.padding(.leading, inset)
                }
            }
            if let explanation {
                Text(verbatim: explanation)
                    .font(.footnote)
                    .foregroundStyle(Color.supportingText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, inset)
            }
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var label: some View {
        if let systemImage {
            HStack(alignment: .firstTextBaseline, spacing: Self.spacing(textSize)) {
                Image(systemName: systemImage).frame(width: iconWidth).accessibilityHidden(true)
                Text(title)
            }
        } else {
            Text(title)
        }
    }

    private var text: some View {
        Text(verbatim: value).foregroundStyle(Color.supportingText).monospacedDigit()
    }
}

/// The stream's readings, taken only while they are open.
private struct StreamStatistics: View {
    let source: any SessionStatisticsSource
    @ScaledMetric(relativeTo: .subheadline) private var iconWidth = DetailRow.iconWidth
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var isOpen = false
    @State private var readings: [StreamReading] = []

    var body: some View {
        DisclosureGroup(isExpanded: $isOpen) {
            VStack(alignment: .leading, spacing: 12) {
                if readings.isEmpty { ProgressView() }
                ForEach(readings) { DetailRow(title: LocalizedStringKey($0.title), value: $0.value) }
            }
            .padding(.top, 12)
            .task {
                for await statistics in source.statistics() { readings = StreamReading.readings(of: statistics) }
            }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: DetailRow.spacing(textSize)) {
                Image(systemName: "waveform.path.ecg").frame(width: iconWidth).accessibilityHidden(true)
                Text("Stream Statistics")
            }
                .font(.subheadline)
                .frame(minHeight: 44)
        }
        .tint(.primary)
        .accessibilityIdentifier("stream-statistics")
    }
}
