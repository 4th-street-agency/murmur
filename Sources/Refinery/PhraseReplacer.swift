import Foundation

/// Replaces whole-word phrases in one pass over the original text.
///
/// Sequential `stringByReplacingMatches` calls, one entry at a time over a mutable string,
/// let a later entry re-match text an earlier entry's replacement just wrote: with
/// ("ab" -> "xy z") and ("z" -> "Z"), the input "ab" came out as "xy Z". Both rules
/// promise the opposite, that a replacement rewrites its matched span and nothing else,
/// so every match here is found against the original input and the result is assembled
/// once, leaving replacement text untouchable.
enum PhraseReplacer {
    /// - Parameter pairs: phrase to find, and what to write in its place.
    static func replace(in text: String, pairs: [(find: String, write: String)]) -> String {
        guard !text.isEmpty, !pairs.isEmpty else { return text }

        // Longest phrase first, so "four th street" is preferred over "street"; ties and
        // later overlaps are resolved by discarding any match that starts inside one
        // already taken.
        let ordered = pairs
            .map { (find: $0.find.trimmingCharacters(in: .whitespacesAndNewlines), write: $0.write) }
            .filter { !$0.find.isEmpty }
            .sorted { $0.find.count > $1.find.count }

        var taken: [(range: Range<String.Index>, write: String)] = []
        for pair in ordered {
            guard let pattern = try? NSRegularExpression(
                pattern: "\\b\(NSRegularExpression.escapedPattern(for: pair.find))\\b",
                options: [.caseInsensitive]
            ) else { continue }
            let whole = NSRange(text.startIndex..., in: text)
            for match in pattern.matches(in: text, options: [], range: whole) {
                guard let range = Range(match.range, in: text) else { continue }
                let overlaps = taken.contains { $0.range.overlaps(range) }
                if !overlaps { taken.append((range, pair.write)) }
            }
        }
        guard !taken.isEmpty else { return text }

        var result = ""
        var cursor = text.startIndex
        for item in taken.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) {
            result += text[cursor..<item.range.lowerBound]
            result += item.write
            cursor = item.range.upperBound
        }
        result += text[cursor...]
        return result
    }
}
