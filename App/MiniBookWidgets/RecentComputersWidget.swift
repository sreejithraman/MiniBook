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
        // The blocks reach the edges.
        .contentMarginsDisabled()
    }
}

struct RecentComputersEntry: TimelineEntry {
    var date: Date
    var computers: [ComputerSummary]
}

/// The app reloads the widget whenever its saved computers change, so one entry lasts until then.
struct RecentComputersProvider: TimelineProvider {
    /// What the gallery shows before anything is saved.
    static let sample = {
        func ago(_ hours: Double) -> Date { Date(timeIntervalSinceNow: -hours * 3600) }
        return [
            ComputerSummary(id: UUID(), name: String(localized: "Studio Mac", comment: "A sample computer name in the widget gallery."), kind: .macStudio, lastConnected: ago(2)),
            ComputerSummary(id: UUID(), name: String(localized: "Workstation", comment: "A sample computer name in the widget gallery."), kind: .omarchy, lastConnected: ago(26)),
            ComputerSummary(id: UUID(), name: String(localized: "MacBook Pro", comment: "A sample computer name in the widget gallery."), kind: .macBook, color: ComputerColor.purple.color, lastConnected: ago(75)),
            ComputerSummary(id: UUID(), name: String(localized: "Mac mini", comment: "A sample computer name in the widget gallery."), kind: .macMini, color: ComputerColor.orange.color, lastConnected: ago(100)),
        ]
    }()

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
    @Environment(\.displayScale) private var displayScale

    /// Two pixels, as one is lost on an iPad, whose Home Screen shows widgets smaller than they are drawn.
    private var line: CGFloat { 2 / displayScale }

    var body: some View {
        Group {
            if entry.computers.isEmpty {
                empty
            } else {
                blocks
            }
        }
        // Seen only as the line between the blocks.
        .containerBackground(entry.computers.isEmpty ? AnyShapeStyle(.background) : AnyShapeStyle(.black), for: .widget)
    }

    /// How many blocks each row has. They fill the widget however many there are; where a row has fewer,
    /// it is the first, so that the computer used last has the largest.
    private var rows: [Int] {
        let count = entry.computers.count
        switch family {
        case .systemSmall: return Array(repeating: 1, count: min(count, 3))
        case .systemMedium: return count < 4 ? [count] : [2, 2]
        default:
            guard count > 3 else { return Array(repeating: 1, count: count) }
            let shown = min(count, 8)
            return (shown.isMultiple(of: 2) ? [] : [1]) + Array(repeating: 2, count: shown / 2)
        }
    }

    private var blocks: some View {
        // The line keeps two computers of one colour apart.
        VStack(spacing: line) {
            ForEach(rows.indices, id: \.self) { row in
                let first = rows[..<row].reduce(0, +)
                HStack(spacing: line) {
                    ForEach(0..<rows[row], id: \.self) { column in
                        ComputerBlock(computer: entry.computers[first + column], isAlternate: !(row + column).isMultiple(of: 2))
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
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// One computer in its own colour, all of it a button that connects.
private struct ComputerBlock: View {
    var computer: ComputerSummary
    /// Every other block, told apart by its shade where the system takes the colours away.
    var isAlternate: Bool
    /// Has `privacy` in the version iOS shows while the device is locked, if its owner hides private
    /// content then.
    @Environment(\.redactionReasons) private var redactionReasons
    @Environment(\.widgetRenderingMode) private var renderingMode
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// Room for the widest, a Mac of unknown model's, so that names line up below each other.
    @ScaledMetric(relativeTo: .title2) private var pictureWidth = 34

    private var tones: DesktopColor.Block { computer.color.block(isDark: colorScheme == .dark) }
    private var hasColors: Bool { renderingMode == .fullColor }
    private var text: Color { hasColors ? Color(tones.text) : .primary }
    private var secondary: Color { hasColors ? Color(tones.secondary) : .primary.opacity(0.75) }

    var body: some View {
        Button(intent: ConnectComputerIntent(computer: ComputerEntity(computer))) {
            // The most that fits at this size of block and text. The name is always there.
            ViewThatFits(in: .vertical) {
                above(room: 70, picture: .system(.largeTitle).scaled(by: 1.5), name: .title2, used: .subheadline)
                above(room: 12, picture: .largeTitle, name: .subheadline, used: .caption)
                beside(lines: 2)
                beside(lines: 1)
                name(lines: 1)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .foregroundStyle(text)
            .background { background }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(ago(.middleOfSentence).map { Text("Used \($0)", comment: "For VoiceOver, when a computer in the Computers widget was last connected to: “Used 2 hours ago”, “Used yesterday”.") } ?? Text(verbatim: ""))
    }

    /// The picture above the name, with at least `room` between them.
    private func above(room: CGFloat, picture font: Font, name: Font, used: Font) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            picture.font(font)
                // A system symbol has some room at its sides; the Omarchy logo has none.
                .padding(.leading, computer.kind == .omarchy ? 0 : -3)
            Spacer(minLength: room)
            caption(lines: 2, name: name, used: used)
        }
        .padding(.vertical, 16)
    }

    private func beside(lines: Int) -> some View {
        HStack(spacing: 10) {
            // Text this large needs the room for the name.
            if !dynamicTypeSize.isAccessibilitySize {
                picture.font(.title2).frame(width: pictureWidth)
            }
            caption(lines: lines)
        }
        .padding(.vertical, 6)
    }

    private var picture: some View { Image(kind: computer.kind).fontWeight(.medium) }

    private func caption(lines: Int, name font: Font = .subheadline, used usedFont: Font = .caption) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            name(lines: lines, font: font)
            if let ago = ago(.beginningOfSentence) {
                ago.font(usedFont).foregroundStyle(secondary).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
    }

    private func name(lines: Int, font: Font = .subheadline) -> some View {
        let text = Text(computer.name)
        // A little smaller rather than broken across two lines, where that is enough.
        return ViewThatFits(in: .horizontal) {
            text.font(font.weight(.semibold)).lineLimit(1)
            text.font(font.weight(.semibold).scaled(by: 0.9)).lineLimit(1)
            if !computer.name.contains(" ") {
                text.font(font.weight(.semibold).scaled(by: 0.75)).lineLimit(1)
            }
            // Computers of the same name differ at the end, by their address.
            text.font(font.weight(.semibold)).lineLimit(lines).minimumScaleFactor(0.8).truncationMode(.middle)
        }
        .privacySensitive()
    }

    /// "2 hours ago", which the system keeps current by itself. None for a computer never connected to.
    private func ago(_ context: FormatStyleCapitalizationContext) -> Text? {
        computer.lastConnected.map {
            Text(.currentDate, format: Date.AnchoredRelativeFormatStyle(
                anchor: $0, allowedFields: [.year, .month, .week, .day, .hour, .minute], presentation: .named, unitsStyle: .wide, capitalizationContext: context))
        }
    }

    @ViewBuilder private var background: some View {
        if hasColors {
            LinearGradient(colors: [Color(tones.top), Color(tones.bottom)], startPoint: .top, endPoint: .bottom)
        } else {
            Color.primary.opacity(isAlternate ? 0.06 : 0.16)
        }
    }

    private var label: Text {
        // Hiding the text doesn't hide it here.
        redactionReasons.contains(.privacy)
            ? Text("Connect to Computer", comment: "A computer's button in the Computers widget, for VoiceOver, while its name is hidden because the device is locked.")
            : Text("Connect to \(computer.name)", comment: "A computer's button in the Computers widget, for VoiceOver.")
    }
}

#Preview(as: .systemMedium) {
    RecentComputersWidget()
} timeline: {
    RecentComputersEntry(date: .now, computers: RecentComputersProvider.sample)
    RecentComputersEntry(date: .now, computers: [])
}
