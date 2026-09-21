import SwiftUI

/// A generated summary, rendered as blocks.
///
/// Headings are handled a line at a time rather than by handing the whole string to
/// `AttributedString`'s full Markdown parser. That parser collapses the blank lines
/// between sections, and the blank lines are most of a summary's shape. Each line is
/// parsed for *inline* Markdown only, and its own prefix chooses the font.
///
/// Nothing here goes near `LocalizedStringKey`, which treats its contents as a format
/// string. Model output is data, and a percent sign in data is not a format specifier.
struct SummaryText: View {
    let markdown: String

    private struct Block: Identifiable {
        let id: Int
        let text: AttributedString
        let font: Font
        let topPadding: CGFloat
        let leadingPadding: CGFloat
    }

    /// Inline Markdown when it parses, the line itself when it does not.
    ///
    /// A summary that renders without its bold is still readable. One that renders as
    /// nothing is not, so parse failure falls back to the text rather than to empty.
    private static func inline(_ line: String) -> AttributedString {
        (try? AttributedString(
            markdown: line,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )) ?? AttributedString(line)
    }

    private var blocks: [Block] {
        var out: [Block] = []
        for raw in markdown.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            let isFirst = out.isEmpty

            if let body = line.dropPrefix("### ") {
                out.append(Block(id: out.count, text: Self.inline(String(body)),
                                 font: .system(size: 14, weight: .semibold),
                                 topPadding: isFirst ? 0 : 16, leadingPadding: 0))
            } else if let body = line.dropPrefix("## ") {
                out.append(Block(id: out.count, text: Self.inline(String(body)),
                                 font: .system(size: 16, weight: .semibold),
                                 topPadding: isFirst ? 0 : 18, leadingPadding: 0))
            } else if let body = line.dropPrefix("# ") {
                out.append(Block(id: out.count, text: Self.inline(String(body)),
                                 font: .system(size: 19, weight: .bold),
                                 topPadding: isFirst ? 0 : 20, leadingPadding: 0))
            } else if let body = line.dropPrefix("- ") ?? line.dropPrefix("* ") {
                var bullet = AttributedString("•   ")
                bullet.append(Self.inline(String(body)))
                out.append(Block(id: out.count, text: bullet,
                                 font: .system(size: 14),
                                 topPadding: 3, leadingPadding: 2))
            } else {
                out.append(Block(id: out.count, text: Self.inline(line),
                                 font: .system(size: 14),
                                 topPadding: isFirst ? 0 : 6, leadingPadding: 0))
            }
        }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(blocks) { block in
                Text(block.text)
                    .font(block.font)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, block.topPadding)
                    .padding(.leading, block.leadingPadding)
            }
        }
    }
}

private extension String {
    /// The rest of the line when it starts with `prefix`, otherwise nil.
    func dropPrefix(_ prefix: String) -> Substring? {
        hasPrefix(prefix) ? dropFirst(prefix.count) : nil
    }
}
