import Foundation

/// What the slash menu offers. Each one is the Markdown a line starts with.
public struct MarkdownBlock: Sendable, Equatable, Identifiable {
    public let name: String
    /// A label for a bar with no room for "Bulleted list". Falls back to the full name.
    public let short: String
    public let prefix: String
    public let symbol: String
    /// The Markdown a person could have typed instead, shown on the right of the row.
    public let hint: String
    /// Other words that should find this. "bullet" should find the bulleted list.
    public let aliases: [String]

    public var id: String { name }

    public init(
        name: String, short: String? = nil, prefix: String, symbol: String,
        hint: String = "", aliases: [String] = []
    ) {
        self.name = name
        self.short = short ?? name
        self.prefix = prefix
        self.symbol = symbol
        self.hint = hint
        self.aliases = aliases
    }

    public static let all: [MarkdownBlock] = [
        MarkdownBlock(name: "Text", short: "Text", prefix: "", symbol: "textformat",
                      aliases: ["plain", "paragraph", "body"]),
        MarkdownBlock(name: "Heading 1", short: "H1", prefix: "# ", symbol: "textformat.size.larger",
                      hint: "#", aliases: ["h1", "title"]),
        MarkdownBlock(name: "Heading 2", short: "H2", prefix: "## ", symbol: "textformat.size",
                      hint: "##", aliases: ["h2", "section"]),
        MarkdownBlock(name: "Heading 3", short: "H3", prefix: "### ", symbol: "textformat.size.smaller",
                      hint: "###", aliases: ["h3"]),
        MarkdownBlock(name: "Bulleted list", short: "List", prefix: "- ", symbol: "list.bullet",
                      hint: "-", aliases: ["bullet", "ul", "list"]),
        MarkdownBlock(name: "Numbered list", short: "1. List", prefix: "1. ", symbol: "list.number",
                      hint: "1.", aliases: ["number", "ol", "ordered"]),
        MarkdownBlock(name: "To-do", short: "To-do", prefix: "- [ ] ", symbol: "checklist",
                      hint: "[ ]", aliases: ["todo", "task", "checkbox"]),
        MarkdownBlock(name: "Quote", short: "Quote", prefix: "> ", symbol: "text.quote",
                      hint: ">", aliases: ["blockquote", "citation"]),
        MarkdownBlock(name: "Divider", short: "Divider", prefix: "---\n", symbol: "minus",
                      hint: "---", aliases: ["rule", "separator", "line", "hr"]),
        MarkdownBlock(name: "Code", short: "Code", prefix: "```\n", symbol: "chevron.left.forwardslash.chevron.right",
                      hint: "```", aliases: ["snippet", "monospace"]),
    ]

    /// Whether this block is something a line starts with, rather than something inserted
    /// into the note.
    ///
    /// A divider and a code fence carry a newline, so they are not a property of the line
    /// the caret is on: they are new lines of their own. Everything else is a prefix that
    /// can be swapped for another.
    public var isLinePrefix: Bool { !prefix.contains("\n") }

    /// The prefixes a line can start with, longest first.
    ///
    /// The order is load-bearing here in a way it is not for headings. "- [ ] " starts
    /// with "- ", so asking shortest-first would call every to-do a bullet and strip
    /// three characters instead of six.
    public static var linePrefixes: [String] {
        all.filter { $0.isLinePrefix && !$0.prefix.isEmpty }
            .map(\.prefix)
            .sorted { $0.count > $1.count }
    }

    /// What this line already is, so a menu can show it and an edit can replace it.
    ///
    /// Plain text when nothing matches, which is a real answer rather than a missing one:
    /// text is one of the blocks and picking it is how a heading stops being one.
    public static func current(of line: String) -> MarkdownBlock {
        let prefix = linePrefixes.first { line.hasPrefix($0) } ?? ""
        return all.first { $0.prefix == prefix } ?? all[0]
    }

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
