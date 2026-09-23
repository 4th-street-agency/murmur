import Foundation

/// What the slash menu offers. Each one is the Markdown a line starts with.
public struct MarkdownBlock: Sendable, Equatable, Identifiable {
    public let name: String
    public let prefix: String
    public let symbol: String
    /// The Markdown a person could have typed instead, shown on the right of the row.
    public let hint: String
    /// Other words that should find this. "bullet" should find the bulleted list.
    public let aliases: [String]

    public var id: String { name }

    public init(
        name: String, prefix: String, symbol: String, hint: String = "", aliases: [String] = []
    ) {
        self.name = name
        self.prefix = prefix
        self.symbol = symbol
        self.hint = hint
        self.aliases = aliases
    }

    public static let all: [MarkdownBlock] = [
        MarkdownBlock(name: "Text", prefix: "", symbol: "textformat",
                      aliases: ["plain", "paragraph", "body"]),
        MarkdownBlock(name: "Heading 1", prefix: "# ", symbol: "textformat.size.larger",
                      hint: "#", aliases: ["h1", "title"]),
        MarkdownBlock(name: "Heading 2", prefix: "## ", symbol: "textformat.size",
                      hint: "##", aliases: ["h2", "section"]),
        MarkdownBlock(name: "Heading 3", prefix: "### ", symbol: "textformat.size.smaller",
                      hint: "###", aliases: ["h3"]),
        MarkdownBlock(name: "Bulleted list", prefix: "- ", symbol: "list.bullet",
                      hint: "-", aliases: ["bullet", "ul", "list"]),
        MarkdownBlock(name: "Numbered list", prefix: "1. ", symbol: "list.number",
                      hint: "1.", aliases: ["number", "ol", "ordered"]),
        MarkdownBlock(name: "To-do", prefix: "- [ ] ", symbol: "checklist",
                      hint: "[ ]", aliases: ["todo", "task", "checkbox"]),
        MarkdownBlock(name: "Quote", prefix: "> ", symbol: "text.quote",
                      hint: ">", aliases: ["blockquote", "citation"]),
        MarkdownBlock(name: "Divider", prefix: "---\n", symbol: "minus",
                      hint: "---", aliases: ["rule", "separator", "line", "hr"]),
        MarkdownBlock(name: "Code", prefix: "```\n", symbol: "chevron.left.forwardslash.chevron.right",
                      hint: "```", aliases: ["snippet", "monospace"]),
    ]

    /// The blocks worth showing for what has been typed after the slash.
    ///
    /// Prefix matches first, then matches anywhere, because someone typing "he" means
    /// Heading before they mean anything that merely contains those letters. An empty
    /// query is not a filter, so everything is offered.
    public static func matching(_ query: String, in blocks: [MarkdownBlock] = all) -> [MarkdownBlock] {
        let wanted = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !wanted.isEmpty else { return blocks }

        func terms(_ block: MarkdownBlock) -> [String] {
            ([block.name] + block.aliases).map { $0.lowercased() }
        }
        let starts = blocks.filter { terms($0).contains { $0.hasPrefix(wanted) } }
        let contains = blocks.filter { block in
            !starts.contains(block) && terms(block).contains { $0.contains(wanted) }
        }
        return starts + contains
    }
}
