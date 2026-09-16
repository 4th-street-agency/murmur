import Foundation

/// Expands spoken cues into stored text.
///
/// Cues match only as complete phrases. A cue that matched inside a longer word would
/// rewrite text the user never meant as a cue, and an expansion is not something the user
/// can easily undo mid-sentence.
public enum SnippetRule {
    public static func apply(_ text: String, snippets: [SnippetEntry]) -> String {
        guard !snippets.isEmpty, !text.isEmpty else { return text }

        var result = text
        // Longest cue first, so "my work email" wins over a shorter cue it contains.
        for snippet in snippets.sorted(by: { $0.cue.count > $1.cue.count }) {
            let cue = snippet.cue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cue.isEmpty else { continue }
            guard let pattern = try? NSRegularExpression(
                pattern: "\\b\(NSRegularExpression.escapedPattern(for: cue))\\b",
                options: [.caseInsensitive]
            ) else { continue }
            let range = NSRange(result.startIndex..., in: result)
            result = pattern.stringByReplacingMatches(
                in: result, options: [], range: range,
                withTemplate: NSRegularExpression.escapedTemplate(for: snippet.expansion)
            )
        }
        return result
    }
}
