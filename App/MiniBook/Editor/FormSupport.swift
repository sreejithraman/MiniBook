// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import SwiftUI

extension View {
    /// The measurements MiniBook's forms and lists of settings share: comfortable rows, evenly spaced
    /// groups, and a column that stays readable in a wide window. With Reduce Motion their rows come and go
    /// at once: a disclosure group slides them in regardless.
    func formLayout() -> some View { modifier(FormLayout()) }
}

private struct FormLayout: ViewModifier {
    @State private var width: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let column: CGFloat = 560

    func body(content: Content) -> some View {
        content
            .environment(\.defaultMinListRowHeight, 48)
            .listSectionSpacing(24)
            .contentMargins(.horizontal, width > Self.column + 32 ? (width - Self.column) / 2 : nil, for: .scrollContent)
            .transaction { if reduceMotion { $0.animation = nil } }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}

/// A form row with what there is to say about its value right below it: what is wrong with it, or
/// otherwise what it is for.
struct ExplainedRow<Row: View>: View {
    var problem: String?
    var explanation: LocalizedStringKey?
    @ViewBuilder var row: Row

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            row
            if let problem {
                ProblemLabel(problem)
            } else if let explanation {
                FormCaption(explanation)
            }
        }
    }
}

/// What is wrong, with a symbol so that it is told apart without its colour.
struct ProblemLabel: View {
    let problem: String

    init(_ problem: String) { self.problem = problem }

    var body: some View {
        Label(problem, systemImage: "exclamationmark.circle")
            .labelStyle(.compact)
            .font(.footnote)
            .foregroundStyle(Color.errorText)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A short explanation, below the control it is about.
struct FormCaption: View {
    let text: Text

    init(_ text: LocalizedStringKey) { self.text = Text(text) }

    var body: some View {
        text
            .font(.footnote)
            .foregroundStyle(Color.supportingText)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The label of a row that opens more settings: its title, and in a few words what is set behind it.
struct SummaryLabel<Summary: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder var summary: Summary

    init(_ title: LocalizedStringKey, @ViewBuilder summary: () -> Summary) {
        self.title = title
        self.summary = summary()
    }

    var body: some View {
        LabeledContent {
            summary
                .font(.subheadline)
                .foregroundStyle(Color.supportingText)
        } label: {
            Text(title)
        }
    }
}

extension SummaryLabel where Summary == SummaryText {
    /// `problem` comes before `summary`: something behind the row needs attention.
    init(_ title: LocalizedStringKey, summary: String? = nil, problem: String? = nil) {
        self.init(title) { SummaryText(summary: summary, problem: problem) }
    }
}

struct SummaryText: View {
    let summary: String?
    let problem: String?

    var body: some View {
        if let problem {
            Text(verbatim: problem).foregroundStyle(Color.errorText)
        } else if let summary {
            Text(verbatim: summary)
        }
    }
}

/// A symbol right before its text. A list's own style lines the symbols of its rows up, which sets those
/// inside a row too far from their text.
struct CompactLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            configuration.icon
            configuration.title
        }
    }
}

extension LabelStyle where Self == CompactLabelStyle {
    static var compact: CompactLabelStyle { CompactLabelStyle() }
}
