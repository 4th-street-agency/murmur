import Foundation

/// What the slash menu offers. Each one is the Markdown a line starts with.
public struct MarkdownBlock: Sendable, Equatable {
    public let name: String
    public let prefix: String
    public let symbol: String

    public init(name: String, prefix: String, symbol: String) {
        self.name = name
        self.prefix = prefix
        self.symbol = symbol
    }

    public static let all: [MarkdownBlock] = [
        MarkdownBlock(name: "Text", prefix: "", symbol: "textformat"),
        MarkdownBlock(name: "Heading 1", prefix: "# ", symbol: "textformat.size.larger"),
        MarkdownBlock(name: "Heading 2", prefix: "## ", symbol: "textformat.size"),
        MarkdownBlock(name: "Heading 3", prefix: "### ", symbol: "textformat.size.smaller"),
        MarkdownBlock(name: "Bulleted list", prefix: "- ", symbol: "list.bullet"),
        MarkdownBlock(name: "Numbered list", prefix: "1. ", symbol: "list.number"),
        MarkdownBlock(name: "To-do", prefix: "- [ ] ", symbol: "checklist"),
        MarkdownBlock(name: "Quote", prefix: "> ", symbol: "text.quote"),
        MarkdownBlock(name: "Divider", prefix: "---\n", symbol: "minus"),
        MarkdownBlock(name: "Code", prefix: "```\n", symbol: "chevron.left.forwardslash.chevron.right"),
    ]
}
