import SwiftUI

/// Breaking a row of items into lines that fit.
///
/// Kept apart from the `Layout` below because `Layout.Subviews` cannot be built in a test,
/// so the arithmetic that decides where a line ends would otherwise be the one part of this
/// that nothing could check.
public enum FlowRows {
    public struct Row: Equatable, Sendable {
        public let indices: [Int]
        public let width: CGFloat
        public let height: CGFloat
    }

    /// The lines `sizes` fall into, in order, at this width.
    ///
    /// An item wider than the whole width still gets a line of its own. There is nowhere
    /// else for it to go, and dropping it would be worse than letting it overhang.
    public static func rows(of sizes: [CGSize], within width: CGFloat, spacing: CGFloat) -> [Row] {
        var rows: [Row] = []
        var indices: [Int] = []
        var lineWidth: CGFloat = 0
        var lineHeight: CGFloat = 0

        for (index, size) in sizes.enumerated() {
            let needed = indices.isEmpty ? size.width : lineWidth + spacing + size.width
            if !indices.isEmpty, needed > width {
                rows.append(Row(indices: indices, width: lineWidth, height: lineHeight))
                indices = []
                lineWidth = 0
                lineHeight = 0
            }
            lineWidth = indices.isEmpty ? size.width : lineWidth + spacing + size.width
            lineHeight = max(lineHeight, size.height)
            indices.append(index)
        }
        if !indices.isEmpty {
            rows.append(Row(indices: indices, width: lineWidth, height: lineHeight))
        }
        return rows
    }

    /// How tall those lines are together.
    public static func height(of rows: [Row], lineSpacing: CGFloat) -> CGFloat {
        guard !rows.isEmpty else { return 0 }
        return rows.map(\.height).reduce(0, +) + lineSpacing * CGFloat(rows.count - 1)
    }
}

/// A row of items that wraps onto another line instead of squashing.
///
/// An `HStack` given less room than it wants takes the room from whichever child will give
/// it up, and a chip holding a word will give it up down to one character per line. That is
/// what a tag row looked like in a narrow window: `#sdgds` stacked vertically, six lines
/// tall, unreadable.
///
/// Wrapping rather than scrolling, which the phone does, because the things beside the tags
/// here are controls. Scrolling a control out of sight on a window the user chose the width
/// of is a worse answer than using a second line.
public struct FlowLayout: Layout {
    public var spacing: CGFloat
    public var lineSpacing: CGFloat

    public init(spacing: CGFloat = 8, lineSpacing: CGFloat = 6) {
        self.spacing = spacing
        self.lineSpacing = lineSpacing
    }

    /// Every item is measured unconstrained, so each asks for the room its own content
    /// needs. That is the half of this that stops the squashing; wrapping is the other.
    private func sizes(of subviews: Subviews) -> [CGSize] {
        subviews.map { $0.sizeThatFits(.unspecified) }
    }

    public func sizeThatFits(
        proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) -> CGSize {
        let measured = sizes(of: subviews)
        let width = proposal.width ?? measured.map(\.width).reduce(0, +)
        let rows = FlowRows.rows(of: measured, within: width, spacing: spacing)
        return CGSize(
            width: proposal.width ?? (rows.map(\.width).max() ?? 0),
            height: FlowRows.height(of: rows, lineSpacing: lineSpacing))
    }

    public func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        let measured = sizes(of: subviews)
        let rows = FlowRows.rows(of: measured, within: bounds.width, spacing: spacing)
        var y = bounds.minY
        for row in rows {
            var x = bounds.minX
            for index in row.indices {
                let size = measured[index]
                subviews[index].place(
                    // Centred on its line, so a chip and a taller control sitting together
                    // share a baseline rather than one hanging off the top.
                    at: CGPoint(x: x, y: y + (row.height - size.height) / 2),
                    proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }
}
