import Foundation

/// Replaces known spoken forms with their written forms.
///
/// The one property this must never lose: a substitution replaces a matched span and
/// changes nothing else. Decode-time vocabulary boosting was rejected for this plan
/// precisely because it rewrote whole spans, turning "Let's ship murmur today" into
/// "Let's Murmur" (spec section 1.2). A regex replacement of a bounded match cannot do that.
public enum VocabularyRule {
    public static func apply(_ text: String, vocabulary: [VocabularyEntry]) -> String {
        guard !vocabulary.isEmpty, !text.isEmpty else { return text }

        var result = text
        // Longest spoken form first, so "four th street" is matched before "street".
        for entry in vocabulary.sorted(by: { $0.spoken.count > $1.spoken.count }) {
            let spoken = entry.spoken.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !spoken.isEmpty else { continue }
            guard let pattern = try? NSRegularExpression(
                pattern: "\\b\(NSRegularExpression.escapedPattern(for: spoken))\\b",
                options: [.caseInsensitive]
            ) else { continue }
            let range = NSRange(result.startIndex..., in: result)
            result = pattern.stringByReplacingMatches(
                in: result, options: [], range: range,
                withTemplate: NSRegularExpression.escapedTemplate(for: entry.written)
            )
        }
        return result
    }
}
