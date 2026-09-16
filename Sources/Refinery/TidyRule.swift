import Foundation

/// Repairs spacing left by the rules that ran before it.
///
/// Runs last because every earlier rule can leave a double space where it removed a word,
/// or a floating comma where the word before it went away.
public enum TidyRule {
    public static func apply(_ text: String) -> String {
        guard !text.isEmpty else { return text }

        var result = text

        // Collapse runs of spaces and tabs. Newlines are content: a snippet expansion may
        // carry a deliberate line break, such as a signature.
        result = result.replacingOccurrences(
            of: "[ \\t]{2,}", with: " ", options: .regularExpression
        )

        // A space before punctuation is always wreckage from a removed word. Restricted to
        // punctuation that ends or separates a clause, so decimals like "1.50" survive:
        // the pattern requires whitespace before the mark, which "1.50" does not have.
        //
        // Known gap, left as is: this only strips whitespace *before* a mark, so a space
        // between punctuation and a following newline (e.g. a snippet expansion ending in
        // "Best, \nIsaac") is deliberately not tidied.
        result = result.replacingOccurrences(
            of: "[ \\t]+([,.;:!?])", with: "$1", options: .regularExpression
        )

        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
