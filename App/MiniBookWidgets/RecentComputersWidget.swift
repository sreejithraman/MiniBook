// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppIntents
import MiniBookDirectory
import SwiftUI
import WidgetKit

/// The saved computers, most recently used first; tapping one connects to it.
struct RecentComputersWidget: Widget {
    static let kind = "world.sree.minibook.recent-computers"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: RecentComputersProvider()) { entry in
            RecentComputersView(entry: entry)
        }
        .configurationDisplayName(Text("Computers", comment: "The name of the widget that lists saved computers."))
        .description(Text("Connect to a computer you used recently.", comment: "What the Computers widget does, in the widget gallery."))
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct RecentComputersEntry: TimelineEntry {
    var date: Date
    var computers: [ComputerSummary]
}

/// The app reloads the widget whenever its saved computers change, so one entry lasts until then.
struct RecentComputersProvider: TimelineProvider {
    /// What the gallery shows before anything is saved.
    static let sample = [
        ComputerSummary(id: UUID(), name: String(localized: "Studio Mac", comment: "A sample computer name in the widget gallery."), kind: .macStudio),
        ComputerSummary(id: UUID(), name: String(localized: "MacBook Pro", comment: "A sample computer name in the widget gallery."), kind: .macBook),
        ComputerSummary(id: UUID(), name: String(localized: "Mac mini", comment: "A sample computer name in the widget gallery."), kind: .macMini),
        ComputerSummary(id: UUID(), name: String(localized: "Workstation", comment: "A sample computer name in the widget gallery."), kind: .omarchy),
    ]

    func placeholder(in context: Context) -> RecentComputersEntry {
        RecentComputersEntry(date: .now, computers: Self.sample)
    }

    func getSnapshot(in context: Context, completion: @escaping (RecentComputersEntry) -> Void) {
        let computers = SharedContainer.directory.mostRecentFirst
        completion(RecentComputersEntry(date: .now, computers: computers.isEmpty && context.isPreview ? Self.sample : computers))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<RecentComputersEntry>) -> Void) {
        completion(Timeline(entries: [RecentComputersEntry(date: .now, computers: SharedContainer.directory.mostRecentFirst)], policy: .never))
    }
}

struct RecentComputersView: View {
    var entry: RecentComputersEntry
    @Environment(\.widgetFamily) private var family

    private var layout: (columns: Int, rows: Int) {
        switch family {
        case .systemSmall: (1, 3)
        case .systemMedium: (2, 2)
        default: (2, 4)
        }
    }

    var body: some View {
        Group {
            if entry.computers.isEmpty {
                empty
            } else {
                grid
            }
        }
        .containerBackground(.fill.tertiary, for: .widget)
    }

    private var grid: some View {
        let (columns, most) = layout
        let shown = Array(entry.computers.prefix(columns * most))
        // The rows there are computers for share the height, so two fill the widget as eight do.
        let rows = (shown.count + columns - 1) / columns
        return Grid(horizontalSpacing: 8, verticalSpacing: 8) {
            ForEach(0..<rows, id: \.self) { row in
                GridRow {
                    ForEach(0..<columns, id: \.self) { column in
                        let index = row * columns + column
                        if index < shown.count {
                            ComputerButton(computer: shown[index])
                        } else {
                            Color.clear
                        }
                    }
                }
            }
        }
    }

    private var empty: some View {
        VStack(spacing: 6) {
            Image(systemName: "display")
                .font(.title2)
                .foregroundStyle(.secondary)
            Text("No Computers Yet", comment: "The Computers widget before any computer is saved.")
                .font(.headline)
            Text("Add one in MiniBook.", comment: "What to do when the Computers widget has nothing to show.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
    }
}

private struct ComputerButton: View {
    var computer: ComputerSummary
    /// Has `privacy` in the version iOS shows while the device is locked, if its owner hides private
    /// content then.
    @Environment(\.redactionReasons) private var redactionReasons

    var body: some View {
        Button(intent: ConnectComputerIntent(computer: ComputerEntity(computer))) {
            HStack(spacing: 6) {
                KindPicture(kind: computer.kind)
                    // Any larger, and no room is left for the name.
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                // One line: a name broken across two reads as two computers.
                Text(computer.name)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .privacySensitive()
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.background.opacity(0.6), in: .rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var label: Text {
        // Hiding the text doesn't hide it here.
        redactionReasons.contains(.privacy)
            ? Text("Connect to Computer", comment: "A computer's button in the Computers widget, for VoiceOver, while its name is hidden because the device is locked.")
            : Text("Connect to \(computer.name)", comment: "A computer's button in the Computers widget, for VoiceOver.")
    }
}

private struct KindPicture: View {
    var kind: ComputerKind?
    /// Room for the widest, a Mac of unknown model's.
    @ScaledMetric(relativeTo: .body) private var width = 32

    var body: some View {
        Image(kind: kind)
            .font(.body.weight(.medium))
            .foregroundStyle(.tint)
            .frame(width: width)
    }
}

#Preview(as: .systemMedium) {
    RecentComputersWidget()
} timeline: {
    RecentComputersEntry(date: .now, computers: RecentComputersProvider.sample)
    RecentComputersEntry(date: .now, computers: [])
}
