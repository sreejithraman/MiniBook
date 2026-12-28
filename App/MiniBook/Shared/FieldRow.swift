// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// A form row of a title and a field: side by side, field trailing. At accessibility text sizes, or where the two
/// don't fit on a line, the field goes under its title with the row's full width.
struct FieldRow<Field: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder var field: Field

    init(_ title: LocalizedStringKey, @ViewBuilder field: () -> Field) {
        self.title = title
        self.field = field()
    }

    var body: some View {
        LabeledContent(title) { field }.labeledContentStyle(FieldRowStyle())
    }
}

/// One layout for both arrangements, so that a field keeps its focus and selection when what is typed, the text size
/// or the window makes it move.
private struct FieldRowStyle: LabeledContentStyle {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var isStacked = false

    func makeBody(configuration: Configuration) -> some View {
        FieldRowLayout(alwaysStacks: dynamicTypeSize.isAccessibilitySize) {
            configuration.label
            configuration.content
                .multilineTextAlignment(isStacked ? .leading : .trailing)
                .onGeometryChange(for: Bool.self) { field in
                    let frame = field.frame(in: .named(FieldRowLayout.space))
                    return frame.minY > frame.height / 2
                } action: { isStacked = $0 }
        }
        .coordinateSpace(.named(FieldRowLayout.space))
    }
}

private struct FieldRowLayout: Layout {
    static let space = "field-row"
    let alwaysStacks: Bool
    private let gap: CGFloat = 12
    private let lineGap: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arranged(in: proposal.width, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let row = arranged(in: bounds.width, subviews)
        guard let title = subviews.first else { return }
        title.place(
            at: CGPoint(x: bounds.minX, y: row.isStacked ? bounds.minY : bounds.midY), anchor: row.isStacked ? .topLeading : .leading,
            proposal: ProposedViewSize(width: row.title.width, height: nil)
        )
        var y = bounds.minY + row.title.height + lineGap
        for (field, size) in zip(subviews.dropFirst(), row.fields) {
            let proposal = ProposedViewSize(width: row.fieldWidth, height: nil)
            if row.isStacked {
                field.place(at: CGPoint(x: bounds.minX, y: y), proposal: proposal)
                y += size.height + lineGap
            } else {
                field.place(at: CGPoint(x: bounds.maxX, y: bounds.midY), anchor: .trailing, proposal: proposal)
            }
        }
    }

    private struct Row {
        var isStacked: Bool
        var title: CGSize
        var fields: [CGSize]
        var fieldWidth: CGFloat?
        var size: CGSize
    }

    private func arranged(in width: CGFloat?, _ subviews: Subviews) -> Row {
        guard let title = subviews.first else { return Row(isStacked: false, title: .zero, fields: [], size: .zero) }
        let fields = subviews.dropFirst()
        let titleIdeal = title.sizeThatFits(.unspecified)
        let fieldIdeal = fields.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        let width = width ?? titleIdeal.width + gap + fieldIdeal
        if !alwaysStacks, fields.count <= 1, titleIdeal.width + gap + fieldIdeal <= width {
            let rest = width - titleIdeal.width - gap
            let sizes = fields.map { $0.sizeThatFits(ProposedViewSize(width: rest, height: nil)) }
            let height = max(titleIdeal.height, sizes.map(\.height).max() ?? 0)
            return Row(isStacked: false, title: titleIdeal, fields: sizes, fieldWidth: rest, size: CGSize(width: width, height: height))
        }
        let proposal = ProposedViewSize(width: width, height: nil)
        let titleSize = title.sizeThatFits(proposal), sizes = fields.map { $0.sizeThatFits(proposal) }
        let height = titleSize.height + sizes.reduce(0) { $0 + lineGap + $1.height }
        return Row(isStacked: true, title: titleSize, fields: sizes, fieldWidth: width, size: CGSize(width: width, height: height))
    }
}
